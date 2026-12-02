#pragma once

#include <qhash.h>
#include <qimage.h>
#include <qmutex.h>
#include <qstringlist.h>
#include <qurl.h>

namespace caelestia::shell {

class CapturePreviews {
public:
    static constexpr qint64 kDefaultMaxBytes = 32ll * 1024 * 1024;

    explicit CapturePreviews(qint64 maxBytes = kDefaultMaxBytes);

    [[nodiscard]] QImage image(const QString& id);
    [[nodiscard]] QUrl add(QImage image);
    void release(const QUrl& url);

    [[nodiscard]] qint64 totalBytes() const;
    [[nodiscard]] qsizetype count() const;

private:
    struct Entry {
        QImage image;
        qint64 bytes = 0;
    };

    void removeLocked(const QString& id);

    mutable QMutex mutex;
    QHash<QString, Entry> images;
    QStringList insertionOrder;
    qint64 totalBytesValue = 0;
    qint64 maxBytes;
};

} // namespace caelestia::shell
