#pragma once

#include <qbytearray.h>
#include <qimage.h>
#include <qmutex.h>
#include <qset.h>
#include <qsize.h>
#include <qstring.h>
#include <qthreadpool.h>

#include <atomic>

namespace caelestia::shell::images {

// Scaled copies of large images, kept on disk so a tile does not decode the
// original again. load() is called on Qt Quick's image reader thread, which
// decodes one image at a time and drops tiles that are gone before their turn.
// Saving happens on one idle-priority thread with a bounded queue.
//
// A copy is only ever a shortcut: anything wrong with it, or with the folder,
// means the original is decoded as if there were no cache.
class ThumbnailCache {
public:
    static constexpr qint64 kDefaultMaxBytes = 256ll * 1024 * 1024;

    explicit ThumbnailCache(qint64 maxBytes = kDefaultMaxBytes);
    ~ThumbnailCache();

    ThumbnailCache(const ThumbnailCache&) = delete;
    ThumbnailCache& operator=(const ThumbnailCache&) = delete;

    // Empty turns saving and reading copies off.
    void setDirectory(const QString& directory);

    // The image as Qt Quick decodes it for `requested` with
    // Image.PreserveAspectCrop: scaled to cover, not cut, EXIF rotation not
    // applied. Null for a cloud placeholder, which is never opened.
    [[nodiscard]] QImage load(const QString& path, const QSize& requested, QSize* originalSize = nullptr);

    // Counts for tests: originals decoded, and copies written.
    [[nodiscard]] int decodes() const { return m_decodes; }

    [[nodiscard]] int writes() const { return m_writes; }

    void waitForWrites() { m_writer.waitForDone(); }

private:
    [[nodiscard]] static QImage read(const QString& file, QSize* originalSize);
    void save(const QString& directory, const QString& name, QImage image, const QSize& originalSize);
    void write(const QString& directory, const QString& name, const QImage& image, const QSize& originalSize);
    void evict(const QString& directory);

    const qint64 m_maxBytes;
    std::atomic_int m_decodes = 0;
    std::atomic_int m_writes = 0;

    QMutex m_mutex;
    QString m_directory;
    QSet<QString> m_pending;
    qint64 m_pausedUntil = 0;

    // Writer thread only. The size is unknown until the folder has been read.
    QString m_measuredDirectory;
    qint64 m_totalBytes = 0;

    QThreadPool m_writer;
};

} // namespace caelestia::shell::images
