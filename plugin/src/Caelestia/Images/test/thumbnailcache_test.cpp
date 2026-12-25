#include "thumbnailcache.hpp"

#include <qbuffer.h>
#include <qcolorspace.h>
#include <qdatetime.h>
#include <qdir.h>
#include <qfile.h>
#include <qimagereader.h>
#include <qregularexpression.h>
#include <qtemporarydir.h>
#include <qtest.h>

#ifdef Q_OS_WIN
#include <qt_windows.h>
#endif

using caelestia::shell::images::ThumbnailCache;

namespace {

constexpr QSize kTile(400, 225);

QImage picture(const QSize& size, QImage::Format format = QImage::Format_RGB32, int seed = 0) {
    QImage image(size, QImage::Format_ARGB32);
    for (int y = 0; y < size.height(); ++y) {
        auto* line = reinterpret_cast<QRgb*>(image.scanLine(y));
        for (int x = 0; x < size.width(); ++x)
            line[x] = qRgba(x * 255 / size.width(), y * 255 / size.height(), (x / 64 + y / 64 + seed) % 2 * 200,
                format == QImage::Format_ARGB32 ? x * 255 / size.width() : 255);
    }
    return image.convertToFormat(format);
}

// What a plain Image with PreserveAspectCrop decodes.
QImage plain(const QString& path) {
    QImageReader reader(path);
    const auto size = reader.size();
    const auto ratio = qMax(qreal(kTile.width()) / size.width(), qreal(kTile.height()) / size.height());
    reader.setScaledSize({ qRound(size.width() * ratio), qRound(size.height() * ratio) });
    return reader.read();
}

int largestDifference(const QImage& a, const QImage& b) {
    const auto left = a.convertToFormat(QImage::Format_ARGB32_Premultiplied);
    const auto right = b.convertToFormat(QImage::Format_ARGB32_Premultiplied);
    if (left.size() != right.size())
        return 256;
    int largest = 0;
    for (int y = 0; y < left.height(); ++y) {
        const auto* l = left.constScanLine(y);
        const auto* r = right.constScanLine(y);
        for (qsizetype x = 0; x < left.width() * 4; ++x)
            largest = qMax(largest, qAbs(l[x] - r[x]));
    }
    return largest;
}

} // namespace

class ThumbnailCacheTest : public QObject {
    Q_OBJECT

    std::unique_ptr<QTemporaryDir> m_dir;

    QString file(const QString& name) const { return m_dir->filePath(name); }

    QString cacheDir() const { return m_dir->filePath(QStringLiteral("cache/thumbs")); }

    QStringList copies() const { return QDir(cacheDir()).entryList(QDir::Files, QDir::Name); }

    QString onlyCopy() const { return cacheDir() + u'/' + copies().value(0); }

private slots:
    void init() { m_dir = std::make_unique<QTemporaryDir>(); }

    void cleanup() { m_dir.reset(); }

    void aSecondCacheReadsTheCopyInsteadOfTheOriginal() {
        const auto path = file(QStringLiteral("wall.png"));
        QVERIFY(picture({ 1200, 900 }).save(path));
        QSize original;
        {
            ThumbnailCache cache;
            cache.setDirectory(cacheDir());
            QCOMPARE(cache.load(path, kTile, &original), plain(path));
            QCOMPARE(original, QSize(1200, 900));
            cache.waitForWrites();
            QCOMPARE(cache.decodes(), 1);
            QCOMPARE(cache.writes(), 1);
        }
        ThumbnailCache cache;
        cache.setDirectory(cacheDir());
        original = {};
        const auto image = cache.load(path, kTile, &original);
        QCOMPARE(cache.decodes(), 0);
        QCOMPARE(original, QSize(1200, 900));
        QCOMPARE(image.size(), plain(path).size());
        // Another tile size is another copy.
        QVERIFY(!cache.load(path, { 200, 112 }).isNull());
        QCOMPARE(cache.decodes(), 1);
    }

    void copiesKeepTransparencyDepthAndColour_data() {
        QTest::addColumn<QImage>("source");
        QTest::addColumn<QString>("name");
        QTest::addColumn<int>("tolerance");
        auto wide = picture({ 1200, 900 }, QImage::Format_RGB32);
        wide.setColorSpace(QColorSpace(QColorSpace::DisplayP3));
        QTest::newRow("transparent") << picture({ 1200, 900 }, QImage::Format_ARGB32) << "a.png" << 0;
        QTest::newRow("16-bit") << picture({ 1200, 900 }, QImage::Format_RGBX64) << "b.png" << 0;
        QTest::newRow("grey 16-bit") << picture({ 1200, 900 }, QImage::Format_Grayscale16) << "c.png" << 0;
        QTest::newRow("grey") << picture({ 1200, 900 }, QImage::Format_Grayscale8) << "d.png" << 6;
        QTest::newRow("wide gamut") << wide << "e.png" << 60;
        QTest::newRow("portrait") << picture({ 900, 1200 }) << "f.png" << 60;
    }

    void copiesKeepTransparencyDepthAndColour() {
        QFETCH(QImage, source);
        QFETCH(QString, name);
        QFETCH(int, tolerance);
        const auto path = file(name);
        QVERIFY(source.save(path));
        ThumbnailCache cache;
        cache.setDirectory(cacheDir());
        const auto first = cache.load(path, kTile);
        cache.waitForWrites();
        const auto second = cache.load(path, kTile);
        QCOMPARE(cache.decodes(), 1);
        QCOMPARE(first, plain(path));
        const auto difference = largestDifference(first, second);
        QVERIFY2(difference <= tolerance, qPrintable(QString::number(difference)));
    }

    void copiesHoldPixelsOnly_data() {
        QTest::addColumn<QImage::Format>("format");
        QTest::newRow("jpeg") << QImage::Format_RGB32;
        QTest::newRow("png") << QImage::Format_ARGB32;
    }

    void copiesHoldPixelsOnly() {
        QFETCH(QImage::Format, format);
        const auto path = file(QStringLiteral("private-name.png"));
        auto source = picture({ 1200, 900 }, format);
        source.setText(QStringLiteral("Author"), QStringLiteral("private-author"));
        source.setColorSpace(QColorSpace(QColorSpace::DisplayP3));
        QVERIFY(source.save(path));
        ThumbnailCache cache;
        cache.setDirectory(cacheDir());
        QCOMPARE(cache.load(path, kTile).text(QStringLiteral("Author")), QStringLiteral("private-author"));
        cache.waitForWrites();
        const auto copy = cache.load(path, kTile);
        QCOMPARE(cache.decodes(), 1);
        QVERIFY(copy.textKeys().isEmpty());
        QVERIFY(!copy.colorSpace().isValid());
        QVERIFY(!onlyCopy().contains(QStringLiteral("private")));
        QFile bytes(onlyCopy());
        QVERIFY(bytes.open(QIODevice::ReadOnly));
        QVERIFY(!bytes.readAll().contains("private"));
    }

    // Image ignores EXIF rotation unless autoTransform is set. No tile sets it.
    void rotationIsIgnoredAsByAPlainImage() {
        const auto path = file(QStringLiteral("rotated.jpg"));
        QByteArray jpeg;
        QBuffer buffer(&jpeg);
        QVERIFY(picture({ 1200, 900 }).save(&buffer, "JPG"));
        // An EXIF block whose only entry is Orientation = 6, after the SOI marker.
        jpeg.insert(2, QByteArray::fromHex("ffe100224578696600004d4d002a00000008000101120003000000010006000000000000"));
        QFile out(path);
        QVERIFY(out.open(QIODevice::WriteOnly));
        out.write(jpeg);
        out.close();
        QCOMPARE(QImageReader(path).transformation(), QImageIOHandler::TransformationRotate90);
        ThumbnailCache cache;
        cache.setDirectory(cacheDir());
        QCOMPARE(cache.load(path, kTile), plain(path));
        cache.waitForWrites();
        QCOMPARE(cache.load(path, kTile).size(), plain(path).size());
        QCOMPARE(cache.decodes(), 1);
    }

    void damagedAndLockedCopiesFallBackToTheOriginal() {
        const auto path = file(QStringLiteral("wall.png"));
        QVERIFY(picture({ 1200, 900 }).save(path));
        ThumbnailCache cache;
        cache.setDirectory(cacheDir());
        const auto expected = cache.load(path, kTile);
        cache.waitForWrites();
        QCOMPARE(copies().size(), 1);

        QFile copy(onlyCopy());
        QVERIFY(copy.open(QIODevice::ReadOnly));
        const auto whole = copy.readAll();
        copy.close();
        auto flipped = whole;
        flipped[flipped.size() / 2] = char(flipped[flipped.size() / 2] ^ 0x40);
        int decodes = 1;
        for (const auto& damaged :
            { QByteArray(), whole.first(10), whole.first(20), whole.first(whole.size() - 1), flipped }) {
            QVERIFY(copy.open(QIODevice::WriteOnly));
            copy.write(damaged);
            copy.close();
            QCOMPARE(cache.load(path, kTile), expected);
            cache.waitForWrites();
            QCOMPARE(cache.decodes(), ++decodes);
            // The good copy is back.
            QVERIFY(copy.open(QIODevice::ReadOnly));
            QCOMPARE(copy.readAll(), whole);
            copy.close();
        }

#ifdef Q_OS_WIN
        const auto locked = CreateFileW(reinterpret_cast<const wchar_t*>(onlyCopy().utf16()), GENERIC_READ, 0, nullptr,
            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        QVERIFY(locked != INVALID_HANDLE_VALUE);
        const auto image = cache.load(path, kTile);
        cache.waitForWrites();
        CloseHandle(locked);
        QCOMPARE(image, expected);
        QCOMPARE(cache.decodes(), decodes + 1);
        QCOMPARE(copies().size(), 1);
#endif
    }

    void aFileReplacedInPlaceIsDecodedAgain() {
        const auto path = file(QStringLiteral("wall.png"));
        QVERIFY(picture({ 1200, 900 }).save(path));
        ThumbnailCache cache;
        cache.setDirectory(cacheDir());
        const auto before = cache.load(path, kTile);
        cache.waitForWrites();

        QVERIFY(picture({ 1200, 900 }, QImage::Format_RGB32, 1).save(path));
        // Only the time differs, whatever the encoder made of the size.
        QFile touched(path);
        QVERIFY(touched.open(QIODevice::ReadWrite));
        QVERIFY(touched.setFileTime(QDateTime::currentDateTime().addSecs(5), QFileDevice::FileModificationTime));
        touched.close();
        const auto after = cache.load(path, kTile);
        QCOMPARE(cache.decodes(), 2);
        QCOMPARE(after, plain(path));
        QVERIFY(after != before);
    }

    void aCloudPlaceholderIsNeverOpened() {
#ifdef Q_OS_WIN
        const auto path = file(QStringLiteral("cloud.png"));
        QVERIFY(picture({ 1200, 900 }).save(path));
        const auto* native = reinterpret_cast<const wchar_t*>(path.utf16());
        QVERIFY(SetFileAttributesW(native, FILE_ATTRIBUTE_OFFLINE));
        QVERIFY(GetFileAttributesW(native) & FILE_ATTRIBUTE_OFFLINE);
        ThumbnailCache cache;
        cache.setDirectory(cacheDir());
        QVERIFY(cache.load(path, kTile).isNull());
        cache.waitForWrites();
        QCOMPARE(cache.decodes(), 0);
        QVERIFY(copies().isEmpty());

        QVERIFY(SetFileAttributesW(native, FILE_ATTRIBUTE_NORMAL));
        QVERIFY(!cache.load(path, kTile).isNull());
#else
        QSKIP("Windows attributes");
#endif
    }

    void anUnwritableFolderStillShowsImages() {
        const auto path = file(QStringLiteral("wall.png"));
        QVERIFY(picture({ 1200, 900 }).save(path));
        // A file where the folder should be: every write fails.
        QFile blocker(file(QStringLiteral("cache")));
        QVERIFY(blocker.open(QIODevice::WriteOnly));
        blocker.close();
        QTest::ignoreMessage(QtWarningMsg, QRegularExpression(QStringLiteral("^Could not save a thumbnail")));
        ThumbnailCache cache;
        cache.setDirectory(cacheDir());
        for (int i = 0; i < 5; ++i) {
            QCOMPARE(cache.load(path, kTile), plain(path));
            cache.waitForWrites();
        }
        // One warning, not five: writing pauses after a failure.
        QCOMPARE(cache.writes(), 0);
        QCOMPARE(cache.decodes(), 5);
    }

    void theFolderStaysUnderItsLimitAndDropsTheOldestCopies() {
        ThumbnailCache measure;
        measure.setDirectory(cacheDir());
        const auto path = file(QStringLiteral("wall.png"));
        QVERIFY(picture({ 1200, 900 }).save(path));
        QVERIFY(!measure.load(path, kTile).isNull());
        measure.waitForWrites();
        const auto size = QFileInfo(onlyCopy()).size();
        QFile old(onlyCopy());
        QVERIFY(old.open(QIODevice::ReadWrite));
        QVERIFY(old.setFileTime(QDateTime::currentDateTime().addDays(-9), QFileDevice::FileModificationTime));
        old.close();
        const auto oldest = onlyCopy();
        QFile stranger(cacheDir() + QStringLiteral("/notes.txt"));
        QVERIFY(stranger.open(QIODevice::WriteOnly));
        stranger.write(QByteArray(int(size * 20), 'x'));
        stranger.close();

        const auto limit = size * 5;
        ThumbnailCache cache(limit);
        cache.setDirectory(cacheDir());
        for (int i = 0; i < 12; ++i) {
            QVERIFY(!cache.load(path, kTile + QSize(i + 1, 0)).isNull());
            cache.waitForWrites();
            qint64 total = 0;
            for (const auto& name : copies()) {
                if (name.endsWith(QStringLiteral(".thumb")))
                    total += QFileInfo(cacheDir() + u'/' + name).size();
            }
            QVERIFY(total <= limit);
        }
        QCOMPARE(cache.writes(), 12);
        QVERIFY(!QFile::exists(oldest));
        QVERIFY(stranger.exists());
    }

    void usingAnOldCopyMarksItAsRecent() {
        const auto path = file(QStringLiteral("wall.png"));
        QVERIFY(picture({ 1200, 900 }).save(path));
        ThumbnailCache cache;
        cache.setDirectory(cacheDir());
        QVERIFY(!cache.load(path, kTile).isNull());
        cache.waitForWrites();
        QFile copy(onlyCopy());
        QVERIFY(copy.open(QIODevice::ReadWrite));
        QVERIFY(copy.setFileTime(QDateTime::currentDateTime().addDays(-9), QFileDevice::FileModificationTime));
        copy.close();
        QVERIFY(!cache.load(path, kTile).isNull());
        QCOMPARE(cache.decodes(), 1);
        QVERIFY(QFileInfo(onlyCopy()).lastModified() > QDateTime::currentDateTime().addSecs(-60));
    }

    void smallOriginalsAreNotCopied() {
        const auto path = file(QStringLiteral("small.png"));
        QVERIFY(picture({ 640, 360 }).save(path));
        ThumbnailCache cache;
        cache.setDirectory(cacheDir());
        QCOMPARE(cache.load(path, kTile), plain(path));
        cache.waitForWrites();
        QVERIFY(copies().isEmpty());
    }
};

QTEST_GUILESS_MAIN(ThumbnailCacheTest)
#include "thumbnailcache_test.moc"
