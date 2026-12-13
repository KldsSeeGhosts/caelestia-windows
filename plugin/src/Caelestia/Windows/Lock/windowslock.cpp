#include "windowslock.hpp"

#include "lockinput.hpp"

#include <algorithm>
#include <array>
#include <string>
#include <thread>
#include <vector>

#include <qbytearray.h>
#include <qdir.h>
#include <qfile.h>
#include <qfileinfo.h>
#include <qguiapplication.h>
#include <qjsondocument.h>
#include <qjsonobject.h>
#include <qlogging.h>
#include <qpointer.h>
#include <qquickitem.h>
#include <qquickwindow.h>
#include <qwindow.h>

#include <lm.h>
#define SECURITY_WIN32
#include <security.h>
#include <tlhelp32.h>
#include <wtsapi32.h>

namespace caelestia::shell::windows {
namespace {

constexpr wchar_t kSessionWindowClass[] = L"CaelestiaWindowsSessionLockListener";

std::atomic<bool> g_lockInputCapture {false};
std::array<bool, 256> g_swallowedKeyPresses {};

struct AccountInfo {
	bool local = false;
	QString userName;
	QString displayName;
};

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

QByteArray recoveryJson() {
	QJsonObject root;
	root.insert(QStringLiteral("version"), 2);
	root.insert(QStringLiteral("locked"), true);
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

bool removeRecoveryFile(const QString& path) {
	if (path.isEmpty() || !QFile::exists(path)) return true;
	if (QFile::remove(path)) return true;
	qWarning() << "WindowsSessionLock: unable to remove the lock recovery file";
	return false;
}

bool itemContainsLockSurface(QQuickItem* item) {
	if (item == nullptr) return false;
	if (item->objectName() == QStringLiteral("caelestia-lock-surface")) return true;
	const auto children = item->childItems();
	return std::ranges::any_of(children, [](QQuickItem* child) {
		return itemContainsLockSurface(child);
	});
}

std::vector<HWND> lockWindowHandles() {
	std::vector<HWND> handles;
	const auto windows = QGuiApplication::topLevelWindows();
	for (auto* window: windows) {
		auto* quickWindow = qobject_cast<QQuickWindow*>(window);
		if (quickWindow == nullptr || !itemContainsLockSurface(quickWindow->contentItem())) continue;
		auto* hwnd = reinterpret_cast<HWND>(window->winId());
		if (hwnd != nullptr) handles.push_back(hwnd);
	}
	return handles;
}

LRESULT CALLBACK lockKeyboardProc(int code, WPARAM wParam, LPARAM lParam) {
	if (code == HC_ACTION && g_lockInputCapture.load(std::memory_order_acquire)) {
		const auto* key = reinterpret_cast<KBDLLHOOKSTRUCT*>(lParam);
		const bool ctrl = (GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
		const bool alt = (GetAsyncKeyState(VK_MENU) & 0x8000) != 0;
		const bool keyDown = wParam == WM_KEYDOWN || wParam == WM_SYSKEYDOWN;
		const auto vk = static_cast<int>(key->vkCode);
		const bool trackedKey = vk >= 0 && vk < static_cast<int>(g_swallowedKeyPresses.size());
		if (!keyDown && trackedKey && g_swallowedKeyPresses[static_cast<size_t>(vk)]) {
			g_swallowedKeyPresses[static_cast<size_t>(vk)] = false;
			return 1;
		}
		if (lockInputShouldSwallow(vk, ctrl, alt, keyDown)) {
			if (trackedKey) g_swallowedKeyPresses[static_cast<size_t>(vk)] = true;
			return 1;
		}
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

	if (!writeAtomicFile(recoveryPath, recoveryJson())) return false;
	if (!ensureSessionListener() || !setInputCapture(true)) {
		removeRecoveryFile(recoveryPath);
		setInputCapture(false);
		destroySessionListener();
		return false;
	}
	return true;
}

bool WindowsSessionLock::endLock() {
	setInputCapture(false);
	destroySessionListener();
	return true;
}

bool WindowsSessionLock::removeRecoveryMarker(const QString& recoveryPath) {
	return removeRecoveryFile(recoveryPath);
}

bool WindowsSessionLock::taskManagerRunning() {
	const HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
	if (snapshot == INVALID_HANDLE_VALUE) {
		qWarning() << "WindowsSessionLock: unable to scan processes" << GetLastError();
		return true;
	}

	PROCESSENTRY32W entry {};
	entry.dwSize = sizeof(entry);
	bool found = false;
	if (Process32FirstW(snapshot, &entry)) {
		do {
			if (lstrcmpiW(entry.szExeFile, L"taskmgr.exe") == 0) {
				found = true;
				break;
			}
		} while (Process32NextW(snapshot, &entry));
	}
	CloseHandle(snapshot);
	return found;
}

bool WindowsSessionLock::foregroundOwned() {
	const HWND foreground = GetForegroundWindow();
	if (foreground == nullptr) return false;
	const HWND foregroundRoot = GetAncestor(foreground, GA_ROOT);
	const auto handles = lockWindowHandles();
	return std::ranges::any_of(handles, [foreground, foregroundRoot](HWND handle) {
		return handle == foreground || handle == foregroundRoot;
	});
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
		g_swallowedKeyPresses.fill(false);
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
	g_swallowedKeyPresses.fill(false);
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
