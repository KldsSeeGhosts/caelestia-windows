#include "capturepreviews.hpp"

#include <quuid.h>

namespace caelestia::shell {

CapturePreviews::CapturePreviews(qint64 maxBytes)
    : maxBytes(qMax(0ll, maxBytes)) {}

QImage CapturePreviews::image(const QString& id) {
    const QMutexLocker lock(&mutex);
    return images.value(id).image;
}

QUrl CapturePreviews::add(QImage image) {
    const auto id = QUuid::createUuid().toString(QUuid::Id128);
    const qint64 bytes = image.sizeInBytes();
    const QMutexLocker lock(&mutex);
    images.insert(id, { std::move(image), bytes });
    insertionOrder.append(id);
    totalBytesValue += bytes;

    // Evict by insertion age, never the entry being returned. That entry is
    // about to be handed to QML, so evicting it here would publish a dead URL.
    while (totalBytesValue > maxBytes && !insertionOrder.isEmpty() && insertionOrder.constFirst() != id)
        removeLocked(insertionOrder.constFirst());

    return QUrl(QStringLiteral("image://caelestia-capture-preview/") + id);
}

void CapturePreviews::release(const QUrl& url) {
    if (url.scheme() != QStringLiteral("image") || url.host() != QStringLiteral("caelestia-capture-preview"))
        return;
    const QMutexLocker lock(&mutex);
    removeLocked(url.path().mid(1));
}

qint64 CapturePreviews::totalBytes() const {
    const QMutexLocker lock(&mutex);
    return totalBytesValue;
}

qsizetype CapturePreviews::count() const {
    const QMutexLocker lock(&mutex);
    return images.size();
}

void CapturePreviews::removeLocked(const QString& id) {
    const auto it = images.find(id);
    if (it == images.end())
        return;
    totalBytesValue -= it->bytes;
    images.erase(it);
    insertionOrder.removeOne(id);
}

} // namespace caelestia::shell
