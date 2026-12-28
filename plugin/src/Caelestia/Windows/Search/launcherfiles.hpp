#pragma once

#include <qobject.h>
#include <qqmlintegration.h>
#include <qstring.h>
#include <qthreadpool.h>
#include <qvariant.h>

#include <atomic>
#include <optional>

namespace caelestia::shell::windows {

// File search and preview for the launcher.
//
// search() asks a running Arke through its documented `--api -` command. Only
// one request runs at a time: a newer one replaces any request still waiting
// and abandons the one in flight, so typing never builds a queue. Arke does
// not start for a search; without it the reply is "unavailable".
//
// All process, file and drive access happens on worker threads. Queries, paths
// and file contents are never logged.
class LauncherFiles : public QObject {
    Q_OBJECT
    QML_ELEMENT

public:
    explicit LauncherFiles(QObject* parent = nullptr);
    ~LauncherFiles() override;
    Q_DISABLE_COPY_MOVE(LauncherFiles)

    // Returns the request id that searchFinished() reports. `kind` is "file",
    // "folder" or empty for both.
    Q_INVOKABLE int search(const QString& executable, const QString& query, int limit, const QString& kind);
    // Abandons every search; none of them reports a result.
    Q_INVOKABLE void cancel();
    // Reads the details and a short text excerpt for the preview pane.
    Q_INVOKABLE void inspect(const QString& path);
    // Puts the file itself on the clipboard, as Explorer's Copy does.
    Q_INVOKABLE bool copyFile(const QString& path) const;

signals:
    // status is "ok", "start-failed", "timeout", "malformed" or Arke's error
    // code. Each hit has path, isDir, size and modified (ms since the epoch, or
    // 0 when unknown).
    void searchFinished(int id, const QString& status, const QVariantList& hits, double total, bool more);
    void inspected(const QString& path, const QVariantMap& details);

private:
    struct Request {
        int id;
        QString executable;
        QString query;
        int limit;
        QString kind;
    };

    void start(const Request& request);

    QThreadPool m_searchPool;
    QThreadPool m_inspectPool;
    // The newest request id. Workers compare against it to stop early.
    std::atomic<int> m_latest = 0;
    std::atomic<int> m_latestInspect = 0;
    std::optional<Request> m_pending;
    bool m_running = false;
};

} // namespace caelestia::shell::windows
