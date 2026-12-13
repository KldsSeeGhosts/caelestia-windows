#pragma once

#include <atomic>

#include <qobject.h>
#include <qqmlintegration.h>
#include <qstring.h>
#include <qt_windows.h>

namespace caelestia::shell::windows {

// Native boundary for the opt-in in-session lock. The object verifies the
// current local account without putting the password on a command line,
// owns the lock-time keyboard capture, writes the supervisor crash marker,
// exposes fail-closed process and foreground probes, and forwards Windows
// session-unlock notifications.
class WindowsSessionLock : public QObject {
	Q_OBJECT
	QML_ELEMENT
	QML_SINGLETON

	Q_PROPERTY(bool localAccount READ localAccount CONSTANT)
	Q_PROPERTY(QString userName READ userName CONSTANT)
	Q_PROPERTY(QString displayName READ displayName CONSTANT)
	Q_PROPERTY(bool inputCaptureActive READ inputCaptureActive NOTIFY inputCaptureActiveChanged)

public:
	explicit WindowsSessionLock(QObject* parent = nullptr);
	~WindowsSessionLock() override;

	[[nodiscard]] bool localAccount() const { return m_localAccount; }
	[[nodiscard]] QString userName() const { return m_userName; }
	[[nodiscard]] QString displayName() const { return m_displayName; }
	[[nodiscard]] bool inputCaptureActive() const { return m_keyboardHook != nullptr; }

	// LockWorkStation(), exposed only so an unsupported or failed overlay
	// request can fall back to Windows' real lock.
	Q_INVOKABLE bool lockWorkstation();

	// Writes the supervisor crash marker, then installs session observation
	// and input capture. A partial start is rolled back; the overlay must not
	// start without its fail-closed record.
	Q_INVOKABLE bool beginLock(const QString& recoveryPath);

	// Releases input capture and session observation. The caller dismisses the
	// overlay before retrying marker cleanup through removeRecoveryMarker.
	Q_INVOKABLE bool endLock();

	// Removes the supervisor crash marker after the lock contract has been
	// released. Safe to retry; an already absent marker counts as removed.
	Q_INVOKABLE bool removeRecoveryMarker(const QString& recoveryPath);

	// Process and foreground probes used only while the overlay is active.
	// Process-scan failure is conservative and reports a Task Manager hit.
	Q_INVOKABLE bool taskManagerRunning();
	Q_INVOKABLE bool foregroundOwned();

	// Starts one asynchronous LogonUserW verification. False means another
	// verification is already running; no result is emitted for this call.
	Q_INVOKABLE bool verifyPassword(const QString& password);

	// Normally owned by beginLock/endLock. It is exposed for recovery and for
	// focused native tests.
	Q_INVOKABLE bool setInputCapture(bool enabled);

signals:
	void inputCaptureActiveChanged();
	void verificationFinished(bool success, int errorCode);
	void sessionUnlocked();

private:
	static LRESULT CALLBACK sessionWindowProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam);
	[[nodiscard]] bool ensureSessionListener();
	void destroySessionListener();
	void finishVerification(quint32 generation, bool success, int errorCode);

	bool m_localAccount = false;
	QString m_userName;
	QString m_displayName;
	HHOOK m_keyboardHook = nullptr;
	HWND m_sessionWindow = nullptr;
	std::atomic<bool> m_verificationRunning {false};
	std::atomic<quint32> m_verificationGeneration {0};
};

} // namespace caelestia::shell::windows
