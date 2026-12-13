pragma Singleton

import QtQuick
import Quickshell
import Caelestia.Config
import Caelestia.Windows

// Production boundary for the opt-in in-session lock. All native effects are
// confined here and in WindowsSessionLock: crash-marker preparation, low-level
// input capture, password verification, fail-closed probes, session-unlock
// observation and the LockWorkStation fallback. LockScreenService remains a
// pure state machine.
Singleton {
    id: root

    readonly property string runtimeDir: String(Quickshell.env("CAELESTIA_RUNTIME_DIR") ?? "")
    readonly property string recoveryPath: runtimeDir
        ? runtimeDir.replace(/[\\/]+$/, "") + "/caelestia-lock-recovery.json" : ""
    readonly property var lockScreenConfig: GlobalConfig.windows?.lockScreen ?? ({})

    readonly property bool settingEnabled: lockScreenConfig.caelestiaLock === true
    readonly property int idleSeconds: Math.max(0, Number(lockScreenConfig.idleSeconds ?? 0) || 0)
    readonly property bool locked: service.locked
    readonly property bool available: service.available
    readonly property bool localAccount: WindowsSessionLock.localAccount
    readonly property string userName: WindowsSessionLock.userName
    readonly property string displayName: WindowsSessionLock.displayName
    readonly property bool verificationRunning: service.verificationRunning
    readonly property bool inputBusy: service.inputBusy
    readonly property int failedAttempts: service.failedAttempts
    readonly property string statusMessage: service.statusMessage
    readonly property string unlockSource: service.unlockSource

    // True means the overlay accepted the request. False means the caller
    // must use Windows' real lock; SessionService's normal backend does that.
    function requestOverlay(): bool {
        return service.requestLock();
    }

    // Direct keybind/IPC trigger. Unsupported and failed overlay starts fail
    // closed into the real Windows lock.
    function lock(): bool {
        return service.requestLock() || WindowsSessionLock.lockWorkstation();
    }

    function submitPassword(password): bool {
        return service.submitPassword(password);
    }

    function setEnabled(enabled: bool): void {
        const windows = JSON.parse(JSON.stringify(GlobalConfig.windows ?? {}));
        windows.lockScreen = Object.assign({}, windows.lockScreen, { caelestiaLock: enabled === true });
        GlobalConfig.windows = windows;
    }

    readonly property LockScreenService service: LockScreenService {
        id: service

        settingEnabled: root.settingEnabled
        accountLocal: WindowsSessionLock.localAccount
        idleSeconds: root.idleSeconds
        backend: nativeBackend
    }

    readonly property QtObject nativeBackend: QtObject {
        function beginLock(): bool {
            return WindowsSessionLock.beginLock(root.recoveryPath);
        }

        function endLock(): bool {
            return WindowsSessionLock.endLock();
        }

        function removeRecoveryMarker(): bool {
            return WindowsSessionLock.removeRecoveryMarker(root.recoveryPath);
        }

        function verifyPassword(password): bool {
            return WindowsSessionLock.verifyPassword(password);
        }

        function lockWorkstation(): bool {
            return WindowsSessionLock.lockWorkstation();
        }

        function taskManagerRunning(): bool {
            return WindowsSessionLock.taskManagerRunning();
        }

        function foregroundOwned(): bool {
            return WindowsSessionLock.foregroundOwned();
        }
    }

    readonly property Connections nativeEvents: Connections {
        target: WindowsSessionLock

        function onVerificationFinished(success, errorCode): void {
            service.completeVerification(success, errorCode);
        }

        function onSessionUnlocked(): void {
            if (service.locked)
                service.sessionUnlock();
        }
    }
}
