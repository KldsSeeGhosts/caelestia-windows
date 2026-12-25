#include "imagethumbnails.hpp"
#include "thumbnailcache.hpp"

#include <qcryptographichash.h>
#include <qhash.h>
#include <qmutex.h>
#include <qqmlengine.h>
#include <qquickimageprovider.h>
#include <qurl.h>

namespace caelestia::shell::images {

struct ImageThumbnails::State {
    ThumbnailCache cache;
    QMutex mutex;
    QHash<QString, QString> paths;
};

// A plain image provider runs on Qt Quick's image reader thread for an
// asynchronous Image: one at a time, and never for a tile that is gone.
class ThumbnailProvider : public QQuickImageProvider {
public:
    explicit ThumbnailProvider(std::shared_ptr<ImageThumbnails::State> state)
        : QQuickImageProvider(QQuickImageProvider::Image, QQuickImageProvider::ForceAsynchronousImageLoading)
        , m_state(std::move(state)) {}

    QImage requestImage(const QString& id, QSize* size, const QSize& requestedSize) override {
        QString path;
        {
            const QMutexLocker lock(&m_state->mutex);
            path = m_state->paths.value(id);
        }
        return path.isEmpty() ? QImage() : m_state->cache.load(path, requestedSize, size);
    }

private:
    std::shared_ptr<ImageThumbnails::State> m_state;
};

ImageThumbnails::ImageThumbnails(std::shared_ptr<State> state)
    : m_state(std::move(state)) {}

ImageThumbnails* ImageThumbnails::create(QQmlEngine* engine, QJSEngine*) {
    auto state = std::make_shared<State>();
    engine->addImageProvider(QStringLiteral("caelestia-thumbnail"), new ThumbnailProvider(state));
    return new ImageThumbnails(std::move(state));
}

QString ImageThumbnails::url(const QString& source, const QString& cacheRoot) {
    const QUrl file(source);
    if (!file.isLocalFile())
        return source;

    // Qt prints the URL of an image it cannot load, so the URL is a digest.
    const auto path = file.toLocalFile();
    const auto id =
        QString::fromLatin1(QCryptographicHash::hash(path.toUtf8(), QCryptographicHash::Sha256).toHex());
    m_state->cache.setDirectory(cacheRoot.isEmpty() ? QString() : cacheRoot + QStringLiteral("/image-thumbnails"));
    const QMutexLocker lock(&m_state->mutex);
    m_state->paths.insert(id, path);
    return QStringLiteral("image://caelestia-thumbnail/") + id;
}

} // namespace caelestia::shell::images
