#include "windowslock.hpp"

#include "lockinput.hpp"

#include <array>
#include <string>
#include <thread>
#include <vector>

#include <qbytearray.h>
#include <qdir.h>
#include <qfile.h>
#include <qfileinfo.h>
#include <qjsondocument.h>
#include <qjsonobject.h>
#include <qlogging.h>
#include <qpointer.h>

#include <lm.h>
#define SECURITY_WIN32
#include <security.h>
#include <wtsapi32.h>

namespace caelestia::shell::windows {
namespace {

constexpr wchar_t kPolicySubkey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Policies\\System";
constexpr wchar_t kPolicyValue[] = L"DisableTaskMgr";
constexpr wchar_t kSessionWindowClass[] = L"CaelestiaWindowsSessionLockListener";

std::atomic<bool> g_lockInputCapture {false};

struct AccountInfo {
	bool local = false;
	QString userName;
	QString displayName;
};

struct RecordedPolicyValue {
	bool present = false;
	DWORD type = REG_DWORD;
	std::vector<BYTE> data;
};

QString hexEncode(const std::vector<BYTE>& bytes) {
	static constexpr char digits[] = "0123456789abcdef";
	QString result;
	result.reserve(static_cast<qsizetype>(bytes.size() * 2));
	for (const BYTE byte : bytes) {
		result.append(QLatin1Char(digits[(byte >> 4) & 0xf]));
		result.append(QLatin1Char(digits[byte & 0xf]));
	}
	return result;
}

bool hexDecode(const QString& hex, std::vector<BYTE>* out) {
	if ((hex.size() % 2) != 0) return false;
	auto value = [](QChar c) -> int {
		if (c >= QLatin1Char('0') && c <= QLatin1Char('9')) return c.unicode() - u'0';
		if (c >= QLatin1Char('a') && c <= QLatin1Char('f')) return c.unicode() - u'a' + 10;
		if (c >= QLatin1Char('A') && c <= QLatin1Char('F')) return c.unicode() - u'A' + 10;
		return -1;
	};
	out->clear();
	out->reserve(static_cast<size_t>(hex.size() / 2));
	for (qsizetype index = 0; index < hex.size(); index += 2) {
		const int high = value(hex[index]);
		const int low = value(hex[index + 1]);
		if (high < 0 || low < 0) return false;
		out->push_back(static_cast<BYTE>((high << 4) | low));
	}
	return true;
}

AccountInfo queryCurrentAccount() {
	AccountInfo result;
	std::array<wchar_t, 256> user {};
	DWORD userSize = static_cast<DWORD>(user.size());
	if (!GetUserNameW(user.data(), &userSize)) return result;
	result.userName = QString::fromWCharArray(user.data());
	result.displayName = result.userName;

	// A local SAM account is identified both by its machine account domain and
	// by USER_INFO_24 not marking it as an Internet (Microsoft account) identity.
	std::array<wchar_t, 512> samName {};
	DWORD samSize = static_cast<DWORD>(samName.size());
	bool machineDomain = false;
	if (GetUserNameExW(NameSamCompatible, samName.data(), &samSize)) {
		const QString sam = QString::fromWCharArray(samName.data());
		const qsizetype slash = sam.indexOf(QLatin1Char('\\'));
		if (slash > 0) {
			std::array<wchar_t, MAX_COMPUTERNAME_LENGTH + 1> computer {};
			DWORD computerSize = static_cast<DWORD>(computer.size());
			if (GetComputerNameW(computer.data(), &computerSize)) {
				machineDomain = sam.left(slash).compare(QString::fromWCharArray(computer.data()), Qt::CaseInsensitive) == 0;
			}
		}
	}

	bool internetIdentity = false;
	bool identityKnown = false;
	LPBYTE info24Buffer = nullptr;
	if (NetUserGetInfo(nullptr, user.data(), 24, &info24Buffer) == NERR_Success) {
		const auto* info24 = reinterpret_cast<USER_INFO_24*>(info24Buffer);
		internetIdentity = info24->usri24_internet_identity != FALSE;
		identityKnown = true;
	}
	if (info24Buffer != nullptr) NetApiBufferFree(info24Buffer);

	LPBYTE info2Buffer = nullptr;
	if (NetUserGetInfo(nullptr, user.data(), 2, &info2Buffer) == NERR_Success) {
		const auto* info2 = reinterpret_cast<USER_INFO_2*>(info2Buffer);
		const QString fullName = QString::fromWCharArray(info2->usri2_full_name).trimmed();
		if (!fullName.isEmpty()) result.displayName = fullName;
	}
	if (info2Buffer != nullptr) NetApiBufferFree(info2Buffer);

	result.local = machineDomain && identityKnown && !internetIdentity;
	return result;
}

bool readRecordedPolicyValue(RecordedPolicyValue* recorded) {
	HKEY key = nullptr;
	LSTATUS status = RegOpenKeyExW(HKEY_CURRENT_USER, kPolicySubkey, 0, KEY_QUERY_VALUE, &key);
	if (status == ERROR_FILE_NOT_FOUND) {
		recorded->present = false;
		return true;
	}
	if (status != ERROR_SUCCESS) {
		qWarning() << "WindowsSessionLock: unable to open the Task Manager policy key for reading" << status;
		return false;
	}

	DWORD type = 0;
	DWORD size = 0;
	status = RegQueryValueExW(key, kPolicyValue, nullptr, &type, nullptr, &size);
	if (status == ERROR_FILE_NOT_FOUND) {
		recorded->present = false;
		RegCloseKey(key);
		return true;
	}
	if (status != ERROR_SUCCESS && status != ERROR_MORE_DATA) {
		qWarning() << "WindowsSessionLock: unable to query the Task Manager policy" << status;
		RegCloseKey(key);
		return false;
	}

	recorded->present = true;
	recorded->type = type;
	recorded->data.resize(size);
	if (size != 0) {
		DWORD actualType = type;
		DWORD actualSize = size;
		status = RegQueryValueExW(key, kPolicyValue, nullptr, &actualType, recorded->data.data(), &actualSize);
		if (status != ERROR_SUCCESS || actualType != type) {
			qWarning() << "WindowsSessionLock: unable to read the Task Manager policy bytes" << status;
			RegCloseKey(key);
			return false;
		}
		recorded->data.resize(actualSize);
	}
	RegCloseKey(key);
	return true;
}

QByteArray recoveryJson(const RecordedPolicyValue& recorded) {
	QJsonObject policy;
	policy.insert(QStringLiteral("present"), recorded.present);
	policy.insert(QStringLiteral("type"), static_cast<int>(recorded.type));
	policy.insert(QStringLiteral("data"), hexEncode(recorded.data));

	QJsonObject root;
	root.insert(QStringLiteral("version"), 1);
	root.insert(QStringLiteral("locked"), true);
	root.insert(QStringLiteral("taskManager"), policy);
	return QJsonDocument(root).toJson(QJsonDocument::Compact);
}

bool writeAtomicFile(const QString& path, const QByteArray& bytes) {
	if (path.isEmpty()) return false;
	const QFileInfo info(path);
	if (!info.dir().mkpath(QStringLiteral("."))) {
		qWarning() << "WindowsSessionLock: unable to create the lock recovery directory" << info.dir().path();
		return false;
	}

	const QString tempPath = path + QStringLiteral(".tmp");
	{
		QFile file(tempPath);
		if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
			qWarning() << "WindowsSessionLock: unable to open the lock recovery file" << file.errorString();
			return false;
		}
		qint64 written = 0;
		while (written < bytes.size()) {
			const qint64 chunk = file.write(bytes.constData() + written, bytes.size() - written);
			if (chunk <= 0) {
				qWarning() << "WindowsSessionLock: unable to write the lock recovery file" << file.errorString();
				return false;
			}
			written += chunk;
		}
		file.flush();
	}

	const std::wstring source = QDir::toNativeSeparators(tempPath).toStdWString();
	const std::wstring target = QDir::toNativeSeparators(path).toStdWString();
	if (!MoveFileExW(source.c_str(), target.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
		qWarning() << "WindowsSessionLock: unable to publish the lock recovery file" << GetLastError();
		QFile::remove(tempPath);
		return false;
	}
	return true;
}

bool parseRecoveryJson(const QByteArray& bytes, RecordedPolicyValue* recorded) {
	QJsonParseError parseError {};
	const QJsonDocument document = QJsonDocument::fromJson(bytes, &parseError);
	if (parseError.error != QJsonParseError::NoError || !document.isObject()) return false;
	const QJsonObject root = document.object();
	if (root.value(QStringLiteral("version")).toInt() != 1) return false;
	const QJsonObject policy = root.value(QStringLiteral("taskManager")).toObject();
	if (!policy.contains(QStringLiteral("present")) || !policy.contains(QStringLiteral("type"))
	    || !policy.contains(QStringLiteral("data"))) {
		return false;
	}

	recorded->present = policy.value(QStringLiteral("present")).toBool(false);
	const int type = policy.value(QStringLiteral("type")).toInt(-1);
	if (type < 0) return false;
	recorded->type = static_cast<DWORD>(type);
	return hexDecode(policy.value(QStringLiteral("data")).toString(), &recorded->data);
}

bool readRecoveryFile(const QString& path, RecordedPolicyValue* recorded, bool* exists) {
	*exists = false;
	QFile file(path);
	if (!file.exists()) return true;
	*exists = true;
	if (!file.open(QIODevice::ReadOnly)) {
		qWarning() << "WindowsSessionLock: unable to read the lock recovery file" << file.errorString();
		return false;
	}
	if (!parseRecoveryJson(file.readAll(), recorded)) {
		qWarning() << "WindowsSessionLock: the lock recovery file is malformed";
		return false;
	}
	return true;
}

bool restoreRecordedPolicyValue(const RecordedPolicyValue& recorded) {
	if (!recorded.present) {
		HKEY key = nullptr;
		LSTATUS status = RegOpenKeyExW(HKEY_CURRENT_USER, kPolicySubkey, 0, KEY_SET_VALUE, &key);
		if (status == ERROR_FILE_NOT_FOUND) return true;
		if (status != ERROR_SUCCESS) {
			qWarning() << "WindowsSessionLock: unable to open the Task Manager policy key for deletion" << status;
			return false;
		}
		status = RegDeleteValueW(key, kPolicyValue);
		RegCloseKey(key);
		if (status != ERROR_SUCCESS && status != ERROR_FILE_NOT_FOUND) {
			qWarning() << "WindowsSessionLock: unable to delete the Task Manager policy" << status;
			return false;
		}
		return true;
	}

	HKEY key = nullptr;
	LSTATUS status = RegOpenKeyExW(HKEY_CURRENT_USER, kPolicySubkey, 0, KEY_SET_VALUE, &key);
	if (status == ERROR_FILE_NOT_FOUND) {
		status = RegCreateKeyExW(HKEY_CURRENT_USER, kPolicySubkey, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr);
	}
	if (status != ERROR_SUCCESS) {
		qWarning() << "WindowsSessionLock: unable to open the Task Manager policy key for restore" << status;
		return false;
	}
	status = RegSetValueExW(key, kPolicyValue, 0, recorded.type,
	    recorded.data.empty() ? nullptr : recorded.data.data(), static_cast<DWORD>(recorded.data.size()));
	RegCloseKey(key);
	if (status != ERROR_SUCCESS) {
		qWarning() << "WindowsSessionLock: unable to restore the Task Manager policy" << status;
		return false;
	}
	return true;
}

bool disableTaskManager() {
	HKEY key = nullptr;
	LSTATUS status = RegCreateKeyExW(HKEY_CURRENT_USER, kPolicySubkey, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr);
	if (status != ERROR_SUCCESS) {
		qWarning() << "WindowsSessionLock: unable to open the Task Manager policy key" << status;
		return false;
	}
	const DWORD disabled = 1;
	status = RegSetValueExW(key, kPolicyValue, 0, REG_DWORD, reinterpret_cast<const BYTE*>(&disabled), sizeof(disabled));
	RegCloseKey(key);
	if (status != ERROR_SUCCESS) {
		qWarning() << "WindowsSessionLock: unable to set the Task Manager policy" << status;
		return false;
	}
	return true;
}

bool restorePolicyFromFile(const QString& path) {
	RecordedPolicyValue recorded;
	bool exists = false;
	if (!readRecoveryFile(path, &recorded, &exists)) return false;
	if (!exists) return true;
	return restoreRecordedPolicyValue(recorded);
}

void removeRecoveryFile(const QString& path) {
	if (!path.isEmpty() && !QFile::remove(path) && QFile::exists(path)) {
		qWarning() << "WindowsSessionLock: unable to remove the lock recovery file";
	}
}

LRESULT CALLBACK lockKeyboardProc(int code, WPARAM wParam, LPARAM lParam) {
	if (code == HC_ACTION && g_lockInputCapture.load(std::memory_order_acquire)) {
		const auto* key = reinterpret_cast<KBDLLHOOKSTRUCT*>(lParam);
		const bool ctrl = (GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
		const bool alt = (GetAsyncKeyState(VK_MENU) & 0x8000) != 0;
		if (lockInputShouldSwallow(static_cast<int>(key->vkCode), ctrl, alt)) return 1;
	}
	return CallNextHookEx(nullptr, code, wParam, lParam);
}

} // namespace

WindowsSessionLock::WindowsSessionLock(QObject* parent)
    : QObject(parent) {
	const AccountInfo info = queryCurrentAccount();
	m_localAccount = info.local;
	m_userName = info.userName;
	m_displayName = info.displayName;
}

WindowsSessionLock::~WindowsSessionLock() {
	setInputCapture(false);
	destroySessionListener();
}

bool WindowsSessionLock::lockWorkstation() {
	return ::LockWorkStation() != FALSE;
}

bool WindowsSessionLock::beginLock(const QString& recoveryPath) {
	if (recoveryPath.isEmpty()) {
		qWarning() << "WindowsSessionLock: the lock recovery path is empty";
		return false;
	}

	RecordedPolicyValue recorded;
	if (!readRecordedPolicyValue(&recorded)) return false;
	if (!writeAtomicFile(recoveryPath, recoveryJson(recorded))) return false;
	if (!disableTaskManager()) {
		removeRecoveryFile(recoveryPath);
		return false;
	}

	if (!ensureSessionListener() || !setInputCapture(true)) {
		if (restorePolicyFromFile(recoveryPath)) removeRecoveryFile(recoveryPath);
		setInputCapture(false);
		destroySessionListener();
		return false;
	}
	return true;
}

bool WindowsSessionLock::endLock(const QString& recoveryPath) {
	// Keep input capture until the policy restore succeeds. A restore failure
	// leaves the lock contract intact instead of producing a half-released
	// overlay that still reports itself as locked.
	if (!restorePolicyFromFile(recoveryPath)) return false;
	setInputCapture(false);
	destroySessionListener();
	removeRecoveryFile(recoveryPath);
	return true;
}

bool WindowsSessionLock::verifyPassword(const QString& password) {
	bool expected = false;
	if (!m_verificationRunning.compare_exchange_strong(expected, true, std::memory_order_acq_rel)) return false;

	const quint32 generation = m_verificationGeneration.fetch_add(1, std::memory_order_acq_rel) + 1;
	const QString userName = m_userName;
	const QPointer<WindowsSessionLock> guard(this);

	// Move one native wide-character copy into the worker. No password is put
	// on a command line or in the environment, and this native buffer is erased
	// immediately after LogonUserW returns. Qt's immutable QString storage is
	// owned by QML and cannot safely be zeroed here.
	std::vector<wchar_t> secret(static_cast<size_t>(password.size()) + 1, L'\0');
	for (qsizetype index = 0; index < password.size(); ++index)
		secret[static_cast<size_t>(index)] = static_cast<wchar_t>(password[index].unicode());

	std::thread([guard, userName, secret = std::move(secret), generation]() mutable {
		HANDLE token = nullptr;
		const BOOL accepted = LogonUserW(reinterpret_cast<const wchar_t*>(userName.utf16()), L".", secret.data(),
		    LOGON32_LOGON_INTERACTIVE, LOGON32_PROVIDER_DEFAULT, &token);
		const DWORD error = accepted != FALSE ? 0 : GetLastError();
		SecureZeroMemory(secret.data(), secret.size() * sizeof(wchar_t));
		if (token != nullptr) CloseHandle(token);

		if (!guard.isNull()) {
			QMetaObject::invokeMethod(guard.data(), [guard, generation, accepted, error] {
				if (!guard.isNull()) {
					guard->finishVerification(generation, accepted != FALSE, static_cast<int>(error));
				}
			}, Qt::QueuedConnection);
		}
	}).detach();
	return true;
}

bool WindowsSessionLock::setInputCapture(bool enabled) {
	if (enabled) {
		if (m_keyboardHook != nullptr) return true;
		g_lockInputCapture.store(true, std::memory_order_release);

		HMODULE module = nullptr;
		if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
		        reinterpret_cast<LPCWSTR>(&lockKeyboardProc), &module)) {
			module = nullptr;
		}
		m_keyboardHook = SetWindowsHookExW(WH_KEYBOARD_LL, lockKeyboardProc, module, 0);
		if (m_keyboardHook == nullptr) {
			g_lockInputCapture.store(false, std::memory_order_release);
			qWarning() << "WindowsSessionLock: unable to install the lock keyboard hook" << GetLastError();
			return false;
		}
		emit inputCaptureActiveChanged();
		return true;
	}

	g_lockInputCapture.store(false, std::memory_order_release);
	if (m_keyboardHook != nullptr) {
		UnhookWindowsHookEx(m_keyboardHook);
		m_keyboardHook = nullptr;
		emit inputCaptureActiveChanged();
	}
	return true;
}

bool WindowsSessionLock::ensureSessionListener() {
	if (m_sessionWindow != nullptr) return true;

	WNDCLASSW windowClass {};
	windowClass.lpfnWndProc = &WindowsSessionLock::sessionWindowProc;
	windowClass.hInstance = GetModuleHandleW(nullptr);
	windowClass.lpszClassName = kSessionWindowClass;
	if (RegisterClassW(&windowClass) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
		qWarning() << "WindowsSessionLock: unable to register the session listener class" << GetLastError();
		return false;
	}

	m_sessionWindow = CreateWindowExW(0, kSessionWindowClass, L"", WS_POPUP, 0, 0, 0, 0,
	    HWND_MESSAGE, nullptr, windowClass.hInstance, this);
	if (m_sessionWindow == nullptr) {
		qWarning() << "WindowsSessionLock: unable to create the session listener" << GetLastError();
		return false;
	}
	if (!WTSRegisterSessionNotification(m_sessionWindow, NOTIFY_FOR_THIS_SESSION)) {
		qWarning() << "WindowsSessionLock: unable to register for session notifications" << GetLastError();
		destroySessionListener();
		return false;
	}
	return true;
}

void WindowsSessionLock::destroySessionListener() {
	if (m_sessionWindow == nullptr) return;
	WTSUnRegisterSessionNotification(m_sessionWindow);
	DestroyWindow(m_sessionWindow);
	m_sessionWindow = nullptr;
}

void WindowsSessionLock::finishVerification(quint32 generation, bool success, int errorCode) {
	if (generation != m_verificationGeneration.load(std::memory_order_acquire)) return;
	m_verificationRunning.store(false, std::memory_order_release);
	emit verificationFinished(success, errorCode);
}

LRESULT CALLBACK WindowsSessionLock::sessionWindowProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
	if (message == WM_NCCREATE) {
		const auto* create = reinterpret_cast<CREATESTRUCTW*>(lParam);
		SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(create->lpCreateParams));
	}
	auto* self = reinterpret_cast<WindowsSessionLock*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
	if (self != nullptr && message == WM_WTSSESSION_CHANGE && wParam == WTS_SESSION_UNLOCK) {
		const QPointer<WindowsSessionLock> guard(self);
		QMetaObject::invokeMethod(self, [guard] {
			if (!guard.isNull()) emit guard->sessionUnlocked();
		}, Qt::QueuedConnection);
		return 0;
	}
	return DefWindowProcW(hwnd, message, wParam, lParam);
}

} // namespace caelestia::shell::windows
