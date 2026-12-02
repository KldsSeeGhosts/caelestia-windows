#include "blobgroup.hpp"
#include "blobrect.hpp"

#include <qcoreapplication.h>
#include <qfile.h>
#include <qtest.h>

#include <cmath>

using namespace caelestia::shell::blobs;

namespace {
// Drive the scheduler without wall-clock-dependent spring integration.
class Shape : public BlobRect {
public:
    int physicsPasses = 0;
    const BlobShape* excludedShape = nullptr;

    void request() {
        m_physicsActive = true;
        group()->requestAnimationTurn();
    }
    void settle() { m_physicsActive = false; }
    void updatePhysics() override { ++physicsPasses; }

    void polishNow() { updatePolish(); }
    void setDeformMatrixForTest(const QMatrix4x4& matrix) {
        m_deformMatrix = matrix;
        updateCenteredDeformMatrix();
    }
    [[nodiscard]] const QVector<BlobRectData>& cachedRectData() const { return m_cachedRects; }
    [[nodiscard]] int cachedOwnerIndex() const { return m_cachedMyIndex; }
    [[nodiscard]] QRectF cachedLocalPaddedRect() const { return m_localPaddedRect; }

protected:
    [[nodiscard]] bool isExcluded(const BlobShape* other) const override { return other == excludedShape; }
};

class Group : public BlobGroup {
public:
    int deliveries = 0;
    void flush() {
        QCoreApplication::sendPostedEvents(this, QEvent::MetaCall);
        ensurePhysicsUpdated();
    }
    bool event(QEvent* event) override {
        if (event->type() == QEvent::MetaCall)
            ++deliveries;
        return BlobGroup::event(event);
    }
};

qsizetype localIndexForOwner(const QVector<BlobRectData>& rects, int owner) {
    for (qsizetype i = 0; i < rects.size(); ++i) {
        if (rects[i].ownershipIndex == owner)
            return i;
    }
    return -1;
}
}

class BlobsAnimationTest : public QObject {
    Q_OBJECT
private slots:
    void coalescesAndRearms() {
        Group group;
        Shape a, b;
        a.setGroup(&group);
        b.setGroup(&group);
        group.flush();
        for (int turn = 1; turn <= 2; ++turn) {
            a.request();
            b.request();
            a.request();
            group.flush();
            QCOMPARE(group.deliveries, turn);
            QCOMPARE(a.physicsPasses, turn + 1);
            QCOMPARE(b.physicsPasses, turn + 1);
        }
        a.request();
        a.settle();
        b.settle();
        group.flush();
        QCOMPARE(a.physicsPasses, 3); // Resting group did not restart.
    }

    void membershipAtDelivery() {
        Group first, second;
        Shape peer, moving;
        peer.setGroup(&first);
        moving.setGroup(&first);
        moving.request();
        moving.setGroup(&second);
        {
            Shape closed;
            closed.setGroup(&first);
            closed.request();
        }
        first.ensurePhysicsUpdated(); // Membership changes already dirtied the group.
        const int previous = peer.physicsPasses;
        first.flush();
        QCOMPARE(peer.physicsPasses, previous);
        second.flush();
        QCOMPARE(moving.physicsPasses, 1);
        moving.request();
        second.flush();
        QCOMPARE(moving.physicsPasses, 2);
    }

    void destroyedGroupCancelsQueuedTurn() {
        Shape survivor;
        {
            Group group;
            survivor.setGroup(&group);
            survivor.request();
        }
        QCoreApplication::sendPostedEvents(nullptr, QEvent::MetaCall);
        QVERIFY(!survivor.group());
    }

    void shadowPaddingFollowsControls() {
        BlobGroup group;
        QCOMPARE(group.shadowPadding(), 0.0f);

        group.setShadowRadius(15.0);
        group.setShadowOpacity(0.7);
        group.setShadowColor(QColor(12, 34, 56));
        group.setShadowEnabled(true);
        QCOMPARE(group.shadowPadding(), 16.0f);

        group.setShadowRadius(15.1);
        QCOMPARE(group.shadowPadding(), 17.0f);
        group.setShadowOpacity(0.0);
        QCOMPARE(group.shadowPadding(), 0.0f);
        group.setShadowOpacity(1.0);
        group.setShadowColor(QColor(12, 34, 56, 0));
        QCOMPARE(group.shadowPadding(), 0.0f);
        group.setShadowColor(QColor(12, 34, 56));
        group.setShadowRadius(-4.0);
        QCOMPARE(group.shadowRadius(), 0.0);
        QCOMPARE(group.shadowPadding(), 0.0f);
    }

    void ownershipIgnoresBlendExclusions() {
        BlobGroup group;
        group.setSmoothing(8.0);

        Shape a, middle, b;
        for (auto* shape : { &a, &middle, &b }) {
            shape->setY(0);
            shape->setWidth(100);
            shape->setHeight(100);
        }
        a.setX(0);
        b.setX(50);
        middle.setX(300);
        // Membership order is a, middle, b. The middle rect is outside both
        // overlapping paddings, so b's local rect position differs from its
        // stable ownership index. Ownership must not use that local position.
        a.setGroup(&group);
        middle.setGroup(&group);
        b.setGroup(&group);
        a.excludedShape = &b;

        a.polishNow();
        b.polishNow();

        QCOMPARE(group.indexOfShape(&a), 0);
        QCOMPARE(group.indexOfShape(&middle), 1);
        QCOMPARE(group.indexOfShape(&b), 2);
        QCOMPARE(a.cachedOwnerIndex(), 0);
        QCOMPARE(b.cachedOwnerIndex(), 2);

        const auto& aRects = a.cachedRectData();
        const qsizetype aLocal = localIndexForOwner(aRects, 0);
        const qsizetype bInA = localIndexForOwner(aRects, 2);
        QVERIFY(aLocal >= 0);
        QVERIFY(bInA >= 0);
        QVERIFY((aRects[aLocal].excludeMask & (1u << static_cast<quint32>(bInA))) != 0);
        QVERIFY((aRects[bInA].excludeMask & (1u << static_cast<quint32>(aLocal))) != 0);

        const auto& bRects = b.cachedRectData();
        const qsizetype aInB = localIndexForOwner(bRects, 0);
        const qsizetype bLocal = localIndexForOwner(bRects, 2);
        QVERIFY(aInB >= 0);
        QVERIFY(bLocal >= 0);
        QVERIFY((bRects[aInB].excludeMask & (1u << static_cast<quint32>(bLocal))) != 0);
        QVERIFY((bRects[bLocal].excludeMask & (1u << static_cast<quint32>(aInB))) != 0);
    }

    void deformationExpandsShadowPadding() {
        BlobGroup group;
        group.setSmoothing(2.0);
        group.setShadowRadius(10.0);
        group.setShadowOpacity(1.0);
        group.setShadowColor(QColor(0, 0, 0));
        group.setShadowEnabled(true);

        Shape shape;
        shape.setWidth(100);
        shape.setHeight(100);
        shape.setGroup(&group);
        shape.setDeformMatrixForTest(QMatrix4x4(1.35f, 0.0f, 0.0f, 0.0f,
            0.0f, 0.75f, 0.0f, 0.0f,
            0.0f, 0.0f, 1.0f, 0.0f,
            0.0f, 0.0f, 0.0f, 1.0f));
        shape.polishNow();

        QCOMPARE(shape.cachedRectData().size(), qsizetype(1));
        const float scale = shape.cachedRectData().constFirst().shadowScale;
        QVERIFY(std::abs(scale - 1.8f) < 0.001f);

        // Padding is smoothing + radius shadow padding * deformation scale +
        // the deformed edge's outward movement: 2 + 11 * 1.8 + 17.5.
        const QRectF padded = shape.cachedLocalPaddedRect();
        QVERIFY(std::abs(static_cast<float>(-padded.x()) - 39.3f) < 0.01f);
    }

    void fragmentShaderOwnershipContract() {
        QFile file(QStringLiteral(CAELESTIA_BLOB_FRAGMENT_SHADER));
        QVERIFY(file.open(QFile::ReadOnly));
        QByteArray shader = file.readAll();
        shader.replace("\r\n", "\n");

        QVERIFY(shader.contains("int shapeOwner = int(sh.z + 0.5);"));
        QVERIFY(shader.contains("shapeOwner < owner"));
        QVERIFY(shader.contains("if (owner != myIndex)\n        discard;"));
        QVERIFY(!shader.contains("owner != myIndex && mergedSdf > smoothFactor"));
        QVERIFY(shader.contains("shadowReach * max(sh.w, 1.0)"));
        QVERIFY(shader.contains("if (owner == myIndex && shadowReach > 0.0)"));
        QVERIFY(!shader.contains("mergedSdf > 0.0"));
    }
};

QTEST_GUILESS_MAIN(BlobsAnimationTest)
#include "blobsanimation_test.moc"
