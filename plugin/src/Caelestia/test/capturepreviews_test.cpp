#include "capturepreviews.hpp"

#include <qtest.h>

using caelestia::shell::CapturePreviews;

namespace {

QImage imageWithBytes(int width, int height) {
    QImage image(width, height, QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::red);
    return image;
}

QString idFromUrl(const QUrl& url) {
    return url.path().mid(1);
}

} // namespace

class CapturePreviewsTest : public QObject {
    Q_OBJECT

private slots:
    void evictsOldestWhenCapIsExceeded() {
        CapturePreviews previews(120);
        const QUrl first = previews.add(imageWithBytes(5, 5)); // 100 bytes
        const QUrl second = previews.add(imageWithBytes(2, 2)); // 16 bytes
        QCOMPARE(previews.count(), 2);
        QVERIFY(!previews.image(idFromUrl(first)).isNull());

        const QUrl third = previews.add(imageWithBytes(3, 3)); // 36 bytes, 152 total before eviction
        QVERIFY(previews.image(idFromUrl(first)).isNull());
        QVERIFY(!previews.image(idFromUrl(second)).isNull());
        QVERIFY(!previews.image(idFromUrl(third)).isNull());
        QCOMPARE(previews.totalBytes(), 52);
    }

    void keepsNewestEntryForHandoffEvenWhenItExceedsCap() {
        CapturePreviews previews(100);
        const QUrl first = previews.add(imageWithBytes(5, 5)); // 100 bytes
        const QUrl oversized = previews.add(imageWithBytes(6, 6)); // 144 bytes

        QVERIFY(previews.image(idFromUrl(first)).isNull());
        QVERIFY(!previews.image(idFromUrl(oversized)).isNull());
        QCOMPARE(previews.count(), 1);
        QCOMPARE(previews.totalBytes(), 144);
    }

    void releaseRemovesBytesAndIgnoresForeignUrls() {
        CapturePreviews previews(120);
        const QUrl first = previews.add(imageWithBytes(5, 5));
        const QUrl second = previews.add(imageWithBytes(2, 2));
        previews.release(QUrl(QStringLiteral("image://other/") + idFromUrl(first)));
        QCOMPARE(previews.count(), 2);

        previews.release(first);
        QVERIFY(previews.image(idFromUrl(first)).isNull());
        QVERIFY(!previews.image(idFromUrl(second)).isNull());
        QCOMPARE(previews.totalBytes(), 16);
    }
};

QTEST_GUILESS_MAIN(CapturePreviewsTest)
#include "capturepreviews_test.moc"
