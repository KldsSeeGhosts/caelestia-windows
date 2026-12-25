#include "thumbnailcache.hpp"

#include <qbuffer.h>
#include <qcryptographichash.h>
#include <qdatastream.h>
#include <qdatetime.h>
#include <qdir.h>
#include <qfile.h>
#include <qfileinfo.h>
#include <qimagereader.h>
#include <qimagewriter.h>
#include <qloggingcategory.h>
#include <qregularexpression.h>
#include <qsavefile.h>

#include <algorithm>
#include <optional>
#include <utility>

#ifdef Q_OS_WIN
#include <qt_windows.h>
#endif

namespace {

// Never log a path or a file name from here: they name the user's pictures.
Q_LOGGING_CATEGORY(lcThumbnails, "caelestia.thumbnails", QtInfoMsg)

// Bump when the file layout or the way images are scaled changes.
constexpr quint32 kFormat = 0x43544801; // "CTH", 1
constexpr qsizetype kDigestBytes = 20;
// Smaller originals decode about as fast as their copy.
constexpr qint64 kMinOriginalPixels = 1024 * 1024;
// A strip-shaped original can cover a tile only with a very large image.
constexpr qint64 kMaxImageBytes = 16ll * 1024 * 1024;
constexpr int kMaxPending = 64;
constexpr qint64 kPauseMs = 60'000;
constexpr qint64 kTouchAfterSecs = 24 * 60 * 60;

struct Original {
    qint64 bytes = 0;
    qint64 modified = 0;
    bool onDisk = true;

    bool operator==(const Original&) const = default;
};

// Reads the directory entry only. Opening a cloud placeholder could download it.
std::optional<Original> inspect(const QString& path) {
#ifdef Q_OS_WIN
    WIN32_FILE_ATTRIBUTE_DATA data;
    auto native = QDir::toNativeSeparators(path);
    if (native.size() >= MAX_PATH && !native.startsWith(QStringLiteral("\\\\?\\")))
        native = native.startsWith(QStringLiteral("\\\\")) ? QStringLiteral("\\\\?\\UNC\\") + native.sliced(2)
                                                       : QStringLiteral("\\\\?\\") + native;
    if (!GetFileAttributesExW(reinterpret_cast<const wchar_t*>(native.utf16()), GetFileExInfoStandard, &data)
        || (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0)
        return std::nullopt;
    constexpr DWORD remote =
        FILE_ATTRIBUTE_OFFLINE | FILE_ATTRIBUTE_RECALL_ON_OPEN | FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS;
    return Original{ (qint64(data.nFileSizeHigh) << 32) | data.nFileSizeLow,
        (qint64(data.ftLastWriteTime.dwHighDateTime) << 32) | data.ftLastWriteTime.dwLowDateTime,
        (data.dwFileAttributes & remote) == 0 };
#else
    const QFileInfo info(path);
    if (!info.isFile())
        return std::nullopt;
    return Original{ info.size(), info.lastModified().toMSecsSinceEpoch(), true };
#endif
}

QString cacheName(const QString& path, const Original& original, const QSize& requested) {
    QByteArray key;
    QDataStream(&key, QIODevice::WriteOnly) << kFormat << path << original.bytes << original.modified << requested;
    return QString::fromLatin1(QCryptographicHash::hash(key, QCryptographicHash::Sha256).toHex())
        + QStringLiteral(".thumb");
}

// Qt Quick's own size rule for Image.PreserveAspectCrop.
QSize coverSize(const QSize& original, const QSize& requested) {
    if (original.isEmpty() || (requested.width() <= 0 && requested.height() <= 0))
        return {};
    const qreal ratio =
        qMax(qreal(requested.width()) / original.width(), qreal(requested.height()) / original.height());
    return { qRound(original.width() * ratio), qRound(original.height() * ratio) };
}

bool isOpaque(const QImage& image) {
    if (!image.hasAlphaChannel())
        return true;
    const auto pixels = image.convertToFormat(QImage::Format_ARGB32);
    for (int y = 0; y < pixels.height(); ++y) {
        const auto* line = reinterpret_cast<const QRgb*>(pixels.constScanLine(y));
        if (!std::all_of(line, line + pixels.width(), [](QRgb pixel) {
                return qAlpha(pixel) == 255;
            }))
            return false;
    }
    return true;
}

// JPEG for ordinary opaque pictures. PNG keeps transparency and 16-bit
// channels. Neither keeps floating-point (HDR) or CMYK pixels as they are, so
// those are not saved.
QByteArray encode(const QImage& source) {
    // Pixels only. An image also carries the original's text (author, title,
    // comments) and colour profile, which the writer would save. Qt Quick shows
    // the pixels without either.
    QImage image(source.constBits(), source.width(), source.height(), source.bytesPerLine(), source.format());
    image.setColorTable(source.colorTable());

    const auto format = image.pixelFormat();
    if (format.typeInterpretation() == QPixelFormat::FloatingPoint || format.colorModel() == QPixelFormat::CMYK)
        return {};
    const bool deep = image.depth() > 32 || format.redSize() > 8 || image.format() == QImage::Format_Grayscale16;
    const bool jpeg = !deep && isOpaque(image);

    QByteArray bytes;
    QBuffer buffer(&bytes);
    QImageWriter writer(&buffer, jpeg ? "jpeg" : "png");
    if (jpeg)
        writer.setQuality(95);
    return writer.write(jpeg ? image.convertToFormat(QImage::Format_RGB32) : image) ? bytes : QByteArray();
}

} // namespace

namespace caelestia::shell::images {

ThumbnailCache::ThumbnailCache(qint64 maxBytes)
    : m_maxBytes(maxBytes) {
    m_writer.setMaxThreadCount(1);
    // Below Qt Quick's image reader, which runs at the lowest priority, so
    // saving copies never delays the tiles still waiting to be decoded.
    m_writer.setThreadPriority(QThread::IdlePriority);
}

ThumbnailCache::~ThumbnailCache() {
    m_writer.clear();
    m_writer.waitForDone();
}

void ThumbnailCache::setDirectory(const QString& directory) {
    const QMutexLocker lock(&m_mutex);
    m_directory = directory;
}

QImage ThumbnailCache::load(const QString& path, const QSize& requested, QSize* originalSize) {
    const auto before = inspect(path);
    if (!before || !before->onDisk)
        return {};

    QString directory;
    {
        const QMutexLocker lock(&m_mutex);
        directory = m_directory;
    }
    const bool cacheable = !directory.isEmpty() && !requested.isEmpty();
    const auto name = cacheable ? cacheName(path, *before, requested) : QString();
    if (cacheable) {
        if (auto image = read(directory + u'/' + name, originalSize); !image.isNull())
            return image;
    }

    ++m_decodes;
    QImage image;
    QSize size;
    {
        QImageReader reader(path);
        size = reader.size();
        if (const auto scaled = coverSize(size, requested); scaled.isValid())
            reader.setScaledSize(scaled);
        image = reader.read();
    }
    if (image.isNull())
        return {};
    if (!size.isValid())
        size = image.size();
    if (originalSize)
        *originalSize = size;

    // A file replaced during the decode must not be saved under the old key.
    if (cacheable && qint64(size.width()) * size.height() >= kMinOriginalPixels && image.sizeInBytes() <= kMaxImageBytes
        && inspect(path) == before)
        save(directory, name, image, size);
    return image;
}

QImage ThumbnailCache::read(const QString& path, QSize* originalSize) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    const auto bytes = file.readAll();
    file.close();

    // A copy cut short by a crash or a bad disk can still decode as a partly
    // grey picture, so only the digest proves it is whole.
    const auto payload = QByteArrayView(bytes).sliced(qMin(bytes.size(), kDigestBytes));
    if (payload.isEmpty()
        || QCryptographicHash::hash(payload, QCryptographicHash::Sha1) != QByteArrayView(bytes).first(kDigestBytes))
        return {};

    quint32 format = 0;
    QSize size;
    QByteArray encoded;
    QDataStream stream(payload.toByteArray());
    stream >> format >> size >> encoded;
    if (stream.status() != QDataStream::Ok || format != kFormat)
        return {};
    auto image = QImage::fromData(encoded);
    if (image.isNull())
        return {};

    // Eviction removes the copies that have gone unused longest.
    const auto now = QDateTime::currentDateTimeUtc();
    if (QFileInfo(path).lastModified().secsTo(now) > kTouchAfterSecs
        && file.open(QIODevice::ReadWrite | QIODevice::ExistingOnly))
        file.setFileTime(now, QFileDevice::FileModificationTime);

    if (originalSize)
        *originalSize = size;
    return image;
}

void ThumbnailCache::save(const QString& directory, const QString& name, QImage image, const QSize& originalSize) {
    const QMutexLocker lock(&m_mutex);
    if (m_pending.size() >= kMaxPending || m_pending.contains(name)
        || QDateTime::currentMSecsSinceEpoch() < m_pausedUntil)
        return;
    m_pending.insert(name);
    m_writer.start([this, directory, name, image = std::move(image), originalSize] {
        write(directory, name, image, originalSize);
        const QMutexLocker done(&m_mutex);
        m_pending.remove(name);
    });
}

void ThumbnailCache::write(
    const QString& directory, const QString& name, const QImage& image, const QSize& originalSize) {
    {
        const QMutexLocker lock(&m_mutex);
        if (QDateTime::currentMSecsSinceEpoch() < m_pausedUntil)
            return;
    }
    const auto encoded = encode(image);
    if (encoded.isEmpty())
        return;

    QByteArray payload;
    QDataStream(&payload, QIODevice::WriteOnly) << kFormat << originalSize << encoded;

    // QSaveFile renames a finished temporary file over the name, and removes
    // the temporary file when anything fails.
    QSaveFile file(directory + u'/' + name);
    if (!QDir().mkpath(directory) || !file.open(QIODevice::WriteOnly)
        || file.write(QCryptographicHash::hash(payload, QCryptographicHash::Sha1)) != kDigestBytes
        || file.write(payload) != payload.size() || !file.commit()) {
        // A full or read-only disk. Do not encode every tile for nothing.
        qCWarning(lcThumbnails) << "Could not save a thumbnail; trying again in a minute:" << file.error();
        const QMutexLocker lock(&m_mutex);
        m_pausedUntil = QDateTime::currentMSecsSinceEpoch() + kPauseMs;
        return;
    }
    ++m_writes;

    m_totalBytes += payload.size() + kDigestBytes;
    if (m_measuredDirectory != directory || m_totalBytes > m_maxBytes)
        evict(directory);
}

void ThumbnailCache::evict(const QString& directory) {
    // Only files this class names, so nothing else in the folder is touched.
    // The pattern also covers a temporary file left by a crash.
    static const QRegularExpression ours(QStringLiteral("^[0-9a-f]{64}\\.thumb(\\.[A-Za-z0-9]+)?$"));

    auto files = QDir(directory).entryInfoList(QDir::Files | QDir::Hidden | QDir::NoSymLinks, QDir::Time | QDir::Reversed);
    files.removeIf([](const QFileInfo& file) {
        return !ours.match(file.fileName()).hasMatch();
    });
    qint64 total = 0;
    for (const auto& file : std::as_const(files))
        total += file.size();

    if (total > m_maxBytes) {
        // Leave room, so the folder is not read again after every new copy.
        const auto target = m_maxBytes / 10 * 9;
        for (const auto& file : std::as_const(files)) {
            if (total <= target)
                break;
            if (QFile::remove(file.filePath()))
                total -= file.size();
        }
    }
    m_measuredDirectory = directory;
    m_totalBytes = total;
}

} // namespace caelestia::shell::images
