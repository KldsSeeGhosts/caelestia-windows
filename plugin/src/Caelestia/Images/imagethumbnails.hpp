#pragma once

#include <memory>

#include <qobject.h>
#include <qqmlintegration.h>
#include <qstring.h>

class QJSEngine;
class QQmlEngine;

namespace caelestia::shell::images {

class ThumbnailProvider;

// Gives picture tiles a source that is read from ThumbnailCache.
class ImageThumbnails : public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

public:
    static ImageThumbnails* create(QQmlEngine* engine, QJSEngine* scriptEngine);

    // The source for an Image that shows the file at `source` (a file URL)
    // with Image.PreserveAspectCrop. Set `asynchronous`, so the work stays off
    // the GUI thread, and give sourceSize in logical pixels: unlike for a file
    // URL, Qt multiplies it by the display scale. Copies go in a folder of
    // their own under `cacheRoot`. Any other source is returned unchanged.
    Q_INVOKABLE [[nodiscard]] QString url(const QString& source, const QString& cacheRoot);

private:
    struct State;

    explicit ImageThumbnails(std::shared_ptr<State> state);

    friend class ThumbnailProvider;
    std::shared_ptr<State> m_state;
};

} // namespace caelestia::shell::images
