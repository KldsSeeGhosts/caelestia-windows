#pragma once

#include <qobject.h>
#include <qqmlintegration.h>
#include <qstring.h>

#include "focusfollowsmouse.hpp"

namespace caelestia::shell::windows {

// The shipped boundary: every read and write uses SystemParametersInfoW.
// Writes pass no SPIF_UPDATEINIFILE, so only this session's live values
// change and the user's stored X-Mouse preference is untouched.
class SystemParametersFocusFollowsMouse final: public FocusFollowsMouseSystem {
public:
    bool read(FocusFollowsMouseValues& values) override;
    bool setTracking(bool tracking) override;
    bool setDelayMs(int delayMs) override;
    bool setRaise(bool raise) override;
};

// Legacy X-Mouse controller. Leave the QML name registered for a clear error
// if an old shell tries to instantiate it alongside managed hover focus.
class WindowsFocusFollowsMouse: public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("Use Quickshell.Windows.InputSettings for managed hover focus")

    Q_PROPERTY(bool applied READ applied NOTIFY stateChanged)
    Q_PROPERTY(QString status READ status NOTIFY stateChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY stateChanged)
    Q_PROPERTY(QString recoveryDirectory READ recoveryDirectory WRITE setRecoveryDirectory)

public:
    explicit WindowsFocusFollowsMouse(QObject* parent = nullptr);
    ~WindowsFocusFollowsMouse() override;

    [[nodiscard]] bool applied() const { return m_controller.active(); }
    [[nodiscard]] QString status() const { return m_status; }
    [[nodiscard]] QString lastError() const { return m_lastError; }
    [[nodiscard]] QString recoveryDirectory() const { return m_recoveryDirectory; }
    void setRecoveryDirectory(const QString& directory) { m_recoveryDirectory = directory; }

    Q_INVOKABLE bool apply(bool enabled, int delayMs, bool raise);
    Q_INVOKABLE void restore();

signals:
    void stateChanged();

private:
    void setState(const QString& status, const QString& error);

    SystemParametersFocusFollowsMouse m_system;
    FocusFollowsMouseController m_controller {m_system};
    QString m_status = QStringLiteral("idle");
    QString m_lastError;
    QString m_recoveryDirectory;
};

} // namespace caelestia::shell::windows
