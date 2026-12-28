#include "launcherfiles.hpp"

#include <windows.h>

#include <qclipboard.h>
#include <qdatetime.h>
#include <qdeadlinetimer.h>
#include <qdir.h>
#include <qfile.h>
#include <qfileinfo.h>
#include <qguiapplication.h>
#include <qhash.h>
#include <qmetaobject.h>
#include <qmimedata.h>
#include <qprocess.h>
#include <qset.h>
#include <qstringconverter.h>
#include <qurl.h>

#include "arkereply.hpp"

namespace caelestia::shell::windows {

namespace {

constexpr int SEARCH_TIMEOUT_MS = 3000;
constexpr int POLL_MS = 15;
// Reading dates must not hold the results back on a slow disk.
constexpr int DATES_BUDGET_MS = 60;
constexpr qsizetype MAX_REPLY_BYTES = 4 * 1024 * 1024;
constexpr qint64 EXCERPT_BYTES = 6 * 1024;

QString nativePath(const QString& path) {
    return QDir::toNativeSeparators(path);
}

// Only fixed local drives. A disconnected share or an empty card reader can
// block for many seconds.
bool onFixedDrive(const QString& path) {
    if (path.size() < 3 || path.at(1) != QLatin1Char(':'))
        return false;
    const wchar_t root[] = { static_cast<wchar_t>(path.at(0).unicode()), L':', L'\\', L'\0' };
    return GetDriveTypeW(root) == DRIVE_FIXED;
}

bool readAttributes(const QString& path, WIN32_FILE_ATTRIBUTE_DATA& data) {
    const auto native = nativePath(path);
    return GetFileAttributesExW(reinterpret_cast<LPCWSTR>(native.utf16()), GetFileExInfoStandard, &data) != FALSE;
}

double toEpochMs(const FILETIME& time) {
    ULARGE_INTEGER value;
    value.LowPart = time.dwLowDateTime;
    value.HighPart = time.dwHighDateTime;
    if (value.QuadPart == 0)
        return 0;
    // 100 ns ticks since 1601.
    return static_cast<double>(value.QuadPart / 10000ULL) - 11644473600000.0;
}

// Opening a cloud placeholder downloads it, which a preview must never do.
bool isPlaceholder(DWORD attributes) {
    return (attributes
               & (FILE_ATTRIBUTE_OFFLINE | FILE_ATTRIBUTE_RECALL_ON_OPEN | FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS))
        != 0;
}

bool isTextFile(const QString& path) {
    static const QSet<QString> suffixes = {
        QStringLiteral("txt"), QStringLiteral("md"), QStringLiteral("markdown"), QStringLiteral("log"),
        QStringLiteral("csv"), QStringLiteral("tsv"), QStringLiteral("json"), QStringLiteral("jsonl"),
        QStringLiteral("jsonc"), QStringLiteral("yaml"), QStringLiteral("yml"), QStringLiteral("toml"),
        QStringLiteral("ini"), QStringLiteral("cfg"), QStringLiteral("conf"), QStringLiteral("xml"),
        QStringLiteral("html"), QStringLiteral("htm"), QStringLiteral("css"), QStringLiteral("scss"),
        QStringLiteral("js"), QStringLiteral("mjs"), QStringLiteral("cjs"), QStringLiteral("jsx"),
        QStringLiteral("ts"), QStringLiteral("tsx"), QStringLiteral("vue"), QStringLiteral("svelte"),
        QStringLiteral("qml"), QStringLiteral("py"), QStringLiteral("rs"), QStringLiteral("go"),
        QStringLiteral("c"), QStringLiteral("cc"), QStringLiteral("cpp"), QStringLiteral("cxx"),
        QStringLiteral("h"), QStringLiteral("hh"), QStringLiteral("hpp"), QStringLiteral("cs"),
        QStringLiteral("java"), QStringLiteral("kt"), QStringLiteral("swift"), QStringLiteral("rb"),
        QStringLiteral("php"), QStringLiteral("lua"), QStringLiteral("gd"), QStringLiteral("glsl"),
        QStringLiteral("hlsl"), QStringLiteral("frag"), QStringLiteral("vert"), QStringLiteral("sql"),
        QStringLiteral("sh"), QStringLiteral("bash"), QStringLiteral("zsh"), QStringLiteral("fish"),
        QStringLiteral("ps1"), QStringLiteral("psm1"), QStringLiteral("bat"), QStringLiteral("cmd"),
        QStringLiteral("cmake"), QStringLiteral("srt"), QStringLiteral("tex"), QStringLiteral("diff"),
        QStringLiteral("patch"),
    };
    return suffixes.contains(QFileInfo(path).suffix().toLower());
}

QString excerpt(const QString& path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    const auto bytes = file.read(EXCERPT_BYTES);
    const auto encoding = QStringConverter::encodingForData(bytes).value_or(QStringConverter::Utf8);
    if (encoding == QStringConverter::Utf8 && bytes.contains('\0'))
        return {};
    QStringDecoder decoder(encoding);
    QString text = decoder(bytes);
    text.remove(QLatin1Char('\r'));
    // The read can end inside a character.
    while (text.endsWith(QChar::ReplacementCharacter))
        text.chop(1);
    return text;
}

struct SearchResult {
    QString status;
    QVariantList hits;
    double total = -1;
    bool more = false;
};

} // namespace

LauncherFiles::LauncherFiles(QObject* parent)
    : QObject(parent) {
    m_searchPool.setMaxThreadCount(1);
    m_inspectPool.setMaxThreadCount(1);
}

LauncherFiles::~LauncherFiles() {
    // Workers post to this object, so none may outlive it. Both stop at their
    // next poll once their id is no longer the newest.
    m_pending.reset();
    ++m_latest;
    ++m_latestInspect;
    m_searchPool.waitForDone();
    m_inspectPool.waitForDone();
}

int LauncherFiles::search(const QString& executable, const QString& query, int limit, const QString& kind) {
    const Request request{ ++m_latest, executable, query, limit, kind };
    if (m_running)
        m_pending = request;
    else
        start(request);
    return request.id;
}

void LauncherFiles::cancel() {
    ++m_latest;
    m_pending.reset();
}

void LauncherFiles::start(const Request& request) {
    m_running = true;
    m_searchPool.start([this, request]() {
        const auto abandoned = [this, &request]() { return m_latest.load() != request.id; };

        SearchResult result;
        QProcess process;
        process.setProgram(request.executable);
        process.setArguments({ QStringLiteral("--api"), QStringLiteral("-") });
        process.setWorkingDirectory(QDir::tempPath());
        process.setStandardErrorFile(QProcess::nullDevice());
        process.setCreateProcessArgumentsModifier(
            [](QProcess::CreateProcessArguments* arguments) { arguments->flags |= CREATE_NO_WINDOW; });
        process.start();

        if (!process.waitForStarted(SEARCH_TIMEOUT_MS)) {
            result.status = QStringLiteral("start-failed");
        } else {
            process.write(arke::searchRequest(request.query, request.limit, request.kind));
            process.closeWriteChannel();

            const QDeadlineTimer deadline(SEARCH_TIMEOUT_MS);
            QByteArray output;
            bool finished = false;
            while (!finished && !deadline.hasExpired() && !abandoned() && output.size() <= MAX_REPLY_BYTES) {
                finished = process.waitForFinished(POLL_MS) || process.state() == QProcess::NotRunning;
                output += process.readAllStandardOutput();
            }
            if (!finished) {
                process.kill();
                process.waitForFinished(500);
                result.status = QStringLiteral("timeout");
            } else {
                const auto reply = arke::parseSearchReply(output);
                result.status = reply.status;
                result.total = static_cast<double>(reply.total);
                result.more = reply.more;
                result.hits.reserve(reply.hits.size());

                const QDeadlineTimer datesDeadline(DATES_BUDGET_MS);
                QHash<QChar, bool> fixedDrives;
                for (const auto& hit : reply.hits) {
                    double modified = 0;
                    if (!abandoned() && !datesDeadline.hasExpired()) {
                        const auto drive = hit.path.at(0);
                        if (!fixedDrives.contains(drive))
                            fixedDrives.insert(drive, onFixedDrive(hit.path));
                        WIN32_FILE_ATTRIBUTE_DATA data;
                        if (fixedDrives.value(drive) && readAttributes(hit.path, data))
                            modified = toEpochMs(data.ftLastWriteTime);
                    }
                    result.hits.append(QVariantMap{
                        { QStringLiteral("path"), hit.path },
                        { QStringLiteral("isDir"), hit.isDir },
                        { QStringLiteral("size"), static_cast<double>(hit.size) },
                        { QStringLiteral("modified"), modified },
                    });
                }
            }
        }

        QMetaObject::invokeMethod(
            this,
            [this, id = request.id, result]() {
                m_running = false;
                if (m_pending) {
                    const auto next = *m_pending;
                    m_pending.reset();
                    start(next);
                }
                if (m_latest.load() == id)
                    emit searchFinished(id, result.status, result.hits, result.total, result.more);
            },
            Qt::QueuedConnection);
    });
}

void LauncherFiles::inspect(const QString& path) {
    const int id = ++m_latestInspect;
    m_inspectPool.start([this, id, path]() {
        // Holding an arrow key asks for every row on the way.
        if (m_latestInspect.load() != id)
            return;

        QVariantMap details;
        WIN32_FILE_ATTRIBUTE_DATA data;
        if (onFixedDrive(path) && readAttributes(path, data)) {
            const bool isDir = (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
            const bool placeholder = isPlaceholder(data.dwFileAttributes);
            ULARGE_INTEGER size;
            size.LowPart = data.nFileSizeLow;
            size.HighPart = data.nFileSizeHigh;
            details.insert(QStringLiteral("exists"), true);
            details.insert(QStringLiteral("isDir"), isDir);
            details.insert(QStringLiteral("size"), isDir ? -1.0 : static_cast<double>(size.QuadPart));
            details.insert(QStringLiteral("modified"), toEpochMs(data.ftLastWriteTime));
            details.insert(QStringLiteral("created"), toEpochMs(data.ftCreationTime));
            // Whether the content can be read without downloading it.
            details.insert(QStringLiteral("local"), !placeholder);
            if (!isDir && !placeholder && isTextFile(path))
                details.insert(QStringLiteral("text"), excerpt(path));
        }

        QMetaObject::invokeMethod(
            this,
            [this, id, path, details]() {
                if (m_latestInspect.load() == id)
                    emit inspected(path, details);
            },
            Qt::QueuedConnection);
    });
}

bool LauncherFiles::copyFile(const QString& path) const {
    auto* clipboard = QGuiApplication::clipboard();
    if (clipboard == nullptr || path.isEmpty())
        return false;
    auto* data = new QMimeData;
    data->setUrls({ QUrl::fromLocalFile(path) });
    clipboard->setMimeData(data);
    return true;
}

} // namespace caelestia::shell::windows
