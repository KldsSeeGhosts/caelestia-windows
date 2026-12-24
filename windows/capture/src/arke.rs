//! Optional Arke v1 file-manager integration for capture reveal actions.
use serde_json::{json, Value};
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::{mpsc, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use windows::Win32::Foundation::{HWND, LPARAM, WPARAM};
use windows::Win32::UI::WindowsAndMessaging::{PostMessageW, WM_APP};
pub const WM_APP_REVEAL_FALLBACK: u32 = WM_APP + 8;
const API_TIMEOUT: Duration = Duration::from_millis(4000);
const DRAIN_TIMEOUT: Duration = Duration::from_millis(500);
const MAX_OUTPUT_BYTES: usize = 16384;
static PENDING_FALLBACKS: Mutex<Vec<PathBuf>> = Mutex::new(Vec::new());
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ApiOutcome { Accepted, Fallback, Unclear(&'static str) }
fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> { mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) }
fn shell_config_path() -> PathBuf {
    if let Some(dir) = std::env::var_os("CAELESTIA_CONFIG_DIR").filter(|value| !value.is_empty()) { return PathBuf::from(dir).join("shell.json") }
    std::env::var_os("LOCALAPPDATA").filter(|value| !value.is_empty())
        .map_or_else(PathBuf::new, |local| PathBuf::from(local).join(r"caelestia-windows\config\shell.json"))
}
fn settings_from_json(bytes: &[u8]) -> (bool, Option<String>) {
    let bytes = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes);
    let Ok(value) = serde_json::from_slice::<Value>(bytes) else { return (false, None) };
    let Some(config) = value.get("windows").and_then(|windows| windows.get("fileManager")) else { return (false, None) };
    (config.get("preferred").and_then(Value::as_str).is_some_and(|value| value.eq_ignore_ascii_case("arke")),
        config.get("arkePath").and_then(Value::as_str).map(str::to_owned))
}
fn load_shell_settings() -> (bool, Option<String>) {
    fs::read(shell_config_path()).ok().map_or((false, None), |bytes| settings_from_json(&bytes))
}
fn valid_executable_path(value: &str) -> bool {
    let bytes = value.as_bytes();
    bytes.len() >= 4 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':' && matches!(bytes[2], b'/' | b'\\')
        && Path::new(value).file_name().and_then(|leaf| leaf.to_str()) == Some("arke.exe")
}
fn fixed_candidates() -> Vec<PathBuf> {
    [(std::env::var_os("LOCALAPPDATA"), r"Programs\Arke\arke.exe"),
        (std::env::var_os("USERPROFILE"), r"scoop\apps\arke\current\arke.exe"),
        (std::env::var_os("ProgramFiles"), r"Arke\arke.exe")].into_iter()
    .filter_map(|(root, leaf)| root.filter(|value| !value.is_empty()).map(|root| PathBuf::from(root).join(leaf)))
    .collect()
}
fn resolve_executable(configured: Option<&str>, candidates: &[PathBuf], exists: impl Fn(&Path) -> bool) -> Option<PathBuf> {
    if let Some(configured) = configured.map(str::trim).filter(|value| !value.is_empty()) {
        let unquoted = configured.strip_prefix('"').and_then(|value| value.strip_suffix('"')).unwrap_or(configured).trim();
        if !valid_executable_path(unquoted) { return None }
        let path = PathBuf::from(unquoted);
        return exists(&path).then_some(path);
    }
    candidates.iter().find_map(|candidate| candidate.to_str().is_some_and(|text| valid_executable_path(text) && exists(candidate)).then(|| candidate.clone()))
}
fn reveal_request(path: &Path) -> Option<Value> {
    let text = path.to_str()?;
    if text.ends_with(['/', '\\']) || !path.is_absolute() || text.starts_with(r"\\?\") || text.starts_with(r"\\.\") { return None }
    let folder = path.parent()?.to_str()?;
    let name = path.file_name()?.to_str()?;
    (!folder.is_empty() && !name.is_empty()).then(|| json!({
        "v": 1, "cmd": "open", "path": folder.replace('/', "\\"), "select": [name],
    }))
}
fn evaluate_reply(stdout: &[u8], exit_code: i32) -> ApiOutcome {
    let Ok(text) = std::str::from_utf8(stdout) else { return ApiOutcome::Unclear("invalid-utf8") };
    let Ok(reply) = serde_json::from_str::<Value>(text.trim()) else { return ApiOutcome::Unclear("malformed-reply") };
    if reply.get("v").and_then(Value::as_i64) != Some(1) { return ApiOutcome::Unclear("unsupported-reply") }
    let error_code = reply.get("error").and_then(Value::as_object).and_then(|error| error.get("code")).and_then(Value::as_str);
    if reply.get("ok").and_then(Value::as_bool) == Some(true) {
        return if error_code.is_none() && exit_code == 0 { ApiOutcome::Accepted } else { ApiOutcome::Unclear("inconsistent-reply") };
    }
    let documented = error_code.is_some_and(|code| matches!(code, "bad_request" | "unknown_command" | "unsupported_version" | "not_allowed" | "not_found"));
    if documented && exit_code == 1 { ApiOutcome::Fallback }
    else if error_code.is_some() { ApiOutcome::Unclear("unrecognized-error") }
    else { ApiOutcome::Unclear("unrecognized-reply") }
}
fn kill_wait(child: &mut Child) {
    let _ = child.kill();
    let _ = child.wait();
}
fn kill_with(child: &mut Child, outcome: ApiOutcome) -> ApiOutcome {
    kill_wait(child);
    outcome
}
fn run_api(executable: &Path, request: &Value, timeout: Duration) -> ApiOutcome {
    let mut command = Command::new(executable);
    command.args(["--api", "-"]).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null());
    if let Some(temp) = std::env::var_os("TEMP").filter(|value| !value.is_empty()) { command.current_dir(temp); }
    let mut child = match command.spawn() {
        Ok(child) => child,
        Err(_) => return ApiOutcome::Fallback,
    };
    let Some(stdout) = child.stdout.take() else { return kill_with(&mut child, ApiOutcome::Fallback) };
    let (sender, receiver) = mpsc::channel();
    let reader = thread::Builder::new().spawn(move || {
        let mut bytes = Vec::new();
        let result = stdout.take((MAX_OUTPUT_BYTES + 1) as u64).read_to_end(&mut bytes).map(|_| bytes);
        let _ = sender.send(result);
    });
    if reader.is_err() { return kill_with(&mut child, ApiOutcome::Fallback) }
    let mut payload = match serde_json::to_vec(request) {
        Ok(payload) => payload,
        Err(_) => return kill_with(&mut child, ApiOutcome::Unclear("request-serialization")),
    };
    payload.push(b'\n');
    let Some(mut stdin) = child.stdin.take() else { return kill_with(&mut child, ApiOutcome::Fallback) };
    if stdin.write_all(&payload).is_err() { return kill_with(&mut child, ApiOutcome::Unclear("write-failed")) }
    drop(stdin);
    let deadline = Instant::now() + timeout;
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                return match receiver.recv_timeout(DRAIN_TIMEOUT) {
                    Ok(Ok(bytes)) if bytes.len() <= MAX_OUTPUT_BYTES => evaluate_reply(&bytes, status.code().unwrap_or(-1)),
                    Ok(Ok(_)) => ApiOutcome::Unclear("output-truncated"),
                    _ => ApiOutcome::Unclear("output-missing"),
                };
            }
            Ok(None) if Instant::now() < deadline => thread::sleep(Duration::from_millis(10)),
            Ok(None) => return kill_with(&mut child, ApiOutcome::Unclear("timeout")),
            Err(_) => return kill_with(&mut child, ApiOutcome::Unclear("process-error")),
        }
    }
}
fn queue_windows_fallback(path: PathBuf, hwnd: HWND) {
    lock(&PENDING_FALLBACKS).push(path);
    unsafe { let _ = PostMessageW(Some(hwnd), WM_APP_REVEAL_FALLBACK, WPARAM(0), LPARAM(0)); }
}
pub fn take_windows_fallback() -> Option<PathBuf> {
    let mut pending = lock(&PENDING_FALLBACKS);
    (!pending.is_empty()).then(|| pending.remove(0))
}
// True means a worker owns the reveal. False means the caller keeps Explorer.
pub fn reveal_preferred(path: &Path, hwnd: HWND) -> bool {
    let (preferred, configured) = load_shell_settings();
    if !preferred { return false }
    let Some(executable) = resolve_executable(configured.as_deref(), &fixed_candidates(), |path| path.is_file()) else { return false };
    let Some(request) = reveal_request(path) else { return false };
    let file = path.to_path_buf();
    let hwnd_value = hwnd.0 as isize;
    thread::Builder::new().name("arke-reveal".into()).spawn(move || {
        match run_api(&executable, &request, API_TIMEOUT) {
            ApiOutcome::Accepted => {}
            ApiOutcome::Fallback => queue_windows_fallback(file, HWND(hwnd_value as *mut _)),
            ApiOutcome::Unclear(reason) => eprintln!("CAELESTIA_ARKE_UNCLEAR {reason}"),
        }
    }).is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::OnceLock;
    #[test]
    fn settings_and_executable_resolution_use_the_fixed_opt_in_contract() {
        let enabled = settings_from_json(br#"{"windows":{"fileManager":{"preferred":"arke","arkePath":"C:\\Tools\\Arke\\arke.exe"}}}"#);
        assert_eq!(enabled, (true, Some("C:\\Tools\\Arke\\arke.exe".into())));
        assert_eq!(settings_from_json(b"\xef\xbb\xbf{\"windows\":{\"fileManager\":{\"preferred\":\"windows\"}}}"), (false, None));
        assert_eq!(settings_from_json(b"not json"), (false, None));
        let candidates = vec![PathBuf::from(r"C:\Users\Ermin\AppData\Local\Programs\Arke\arke.exe"),
            PathBuf::from(r"C:\Users\Ermin\scoop\apps\arke\current\arke.exe")];
        for configured in [r"C:\Tools\Arke\arke.exe", r#""C:\Tools\Arke\arke.exe""#] {
            assert_eq!(resolve_executable(Some(configured), &candidates, |_| true), Some(PathBuf::from(r"C:\Tools\Arke\arke.exe")));
        }
        for invalid in ["arke.exe", r"C:\Tools\Arke\ARKE.EXE", r"C:\Tools\Arke\missing.exe", r"\\server\share\arke.exe"] {
            assert_eq!(resolve_executable(Some(invalid), &candidates, |_| true), None, "{invalid}");
        }
        assert_eq!(
            resolve_executable(None, &candidates, |path| path.ends_with(r"scoop\apps\arke\current\arke.exe")),
            Some(PathBuf::from(r"C:\Users\Ermin\scoop\apps\arke\current\arke.exe"))
        );
    }
    #[test]
    fn reveal_requests_select_exact_names_in_full_folders() {
        assert_eq!(
            reveal_request(Path::new("D:\\Work Dir\\snowman ☃ \"quoted\".txt")),
            Some(json!({"v": 1, "cmd": "open", "path": "D:\\Work Dir", "select": ["snowman ☃ \"quoted\".txt"]}))
        );
        assert_eq!(
            reveal_request(Path::new(r"\\server\share\Dir With Spaces\snowman ☃.txt")),
            Some(json!({"v": 1, "cmd": "open", "path": r"\\server\share\Dir With Spaces", "select": ["snowman ☃.txt"]}))
        );
        for invalid in ["relative\\file.txt", r"\\server\share", r"\\?\C:\file.txt", r"\\.\PIPE\file.txt", "D:\\folder\\"] {
            assert_eq!(reveal_request(Path::new(invalid)), None, "{invalid}");
        }
    }
    #[test]
    fn replies_have_exactly_three_outcomes() {
        assert_eq!(evaluate_reply(br#"{"v":1,"ok":true}"#, 0), ApiOutcome::Accepted);
        for code in ["bad_request", "unknown_command", "unsupported_version", "not_allowed", "not_found"] {
            let reply = format!(r#"{{"v":1,"ok":false,"error":{{"code":"{code}","message":"x"}}}}"#);
            assert_eq!(evaluate_reply(reply.as_bytes(), 1), ApiOutcome::Fallback);
        }
        for (stdout, exit_code) in [
            (&b""[..], 1),
            (&b"not json"[..], 0),
            (&br#"{"v":2,"ok":true}"#[..], 0),
            (&br#"{"v":1,"ok":true}"#[..], 1),
            (&br#"{"v":1,"ok":true,"error":{"code":"not_found","message":"x"}}"#[..], 1),
            (&br#"{"v":1,"error":{"code":"unavailable","message":"x"}}"#[..], 1),
        ] {
            assert!(matches!(evaluate_reply(stdout, exit_code), ApiOutcome::Unclear(_)));
        }
    }
    fn compile_fake_arke() -> &'static PathBuf {
        static FAKE: OnceLock<PathBuf> = OnceLock::new();
        FAKE.get_or_init(|| {
            let root = std::env::temp_dir().join(format!("caelestia fake arke ünicode {}", std::process::id()));
            fs::create_dir_all(&root).unwrap();
            let source_path = root.join("fake-arke.rs");
            let exe_path = root.join("arke.exe");
            let log_literal = serde_json::to_string(&root.join("requests.jsonl").to_string_lossy()).unwrap();
            let source = format!(r##"use std::io::{{Read, Write}};
fn main() {{
    let mut input = String::new();
    std::io::stdin().read_to_string(&mut input).unwrap();
    let mut log = std::fs::OpenOptions::new().create(true).append(true).open({log_literal}).unwrap();
    writeln!(log, "{{}}", input.trim_end()).unwrap();
    if input.contains("hang-marker") {{ loop {{ std::thread::sleep(std::time::Duration::from_secs(60)); }} }}
    if input.contains("malformed-marker") {{ println!("not json"); return; }}
    if input.contains("api-error-marker") {{
        println!("{{}}", r#"{{"v":1,"ok":false,"error":{{"code":"not_found","message":"missing"}}}}"#);
        std::process::exit(1);
    }}
    println!("{{}}", r#"{{"v":1,"ok":true}}"#);
}}
"##);
            fs::write(&source_path, source).unwrap();
            let output = Command::new(std::env::var("RUSTC").unwrap_or_else(|_| "rustc".into())).arg(&source_path).arg("-O").arg("-o").arg(&exe_path).output().unwrap();
            assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
            exe_path
        })
    }
    fn fake_request(marker: &str) -> Value {
        reveal_request(Path::new(&format!(r"D:\Work Dir\{marker} snowman ☃.txt"))).unwrap()
    }
    #[test]
    #[ignore = "process integration: compiles and launches a temporary fake Arke client"]
    fn fake_arke_round_trips_json_and_bound_failures() {
        assert_eq!(run_api(compile_fake_arke(), &fake_request("ok-marker"), Duration::from_secs(5)), ApiOutcome::Accepted);
        let log = fs::read_to_string(compile_fake_arke().parent().unwrap().join("requests.jsonl")).unwrap();
        let line = log.lines().find(|line| line.contains("ok-marker")).unwrap();
        let logged: Value = serde_json::from_str(line).unwrap();
        assert_eq!(logged["path"], "D:\\Work Dir");
        assert_eq!(logged["select"][0], "ok-marker snowman ☃.txt");
        assert_eq!(run_api(compile_fake_arke(), &fake_request("api-error-marker"), Duration::from_secs(5)), ApiOutcome::Fallback);
        assert!(matches!(
            run_api(compile_fake_arke(), &fake_request("malformed-marker"), Duration::from_secs(5)),
            ApiOutcome::Unclear("malformed-reply")
        ));
        assert_eq!(
            run_api(Path::new(r"C:\definitely-missing\arke.exe"), &fake_request("ok-marker"), Duration::from_secs(1)),
            ApiOutcome::Fallback
        );
        let started = Instant::now();
        assert!(matches!(
            run_api(compile_fake_arke(), &fake_request("hang-marker"), Duration::from_millis(100)),
            ApiOutcome::Unclear("timeout")
        ));
        assert!(started.elapsed() < Duration::from_secs(3));
    }
}
