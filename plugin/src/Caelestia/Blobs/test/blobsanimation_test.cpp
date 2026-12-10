#include "blobgroup.hpp"
#include "blobinvertedrect.hpp"
#include "blobrect.hpp"

#include <qcoreapplication.h>
#include <qfile.h>
#include <qquickrendercontrol.h>
#include <qquickwindow.h>
#include <qtest.h>

#include <cmath>

using namespace caelestia::shell::blobs;

namespace {
// Drive the scheduler without wall-clock-dependent spring integration.
class Shape : public BlobRect {
public:
    int physicsPasses = 0;
    int polishPasses = 0;
    bool settleOnNextPhysicsPass = false;
    const BlobShape* excludedShape = nullptr;

    void request() {
        m_physicsActive = true;
        group()->requestAnimationTurn();
    }
    void settle() { m_physicsActive = false; }
    void updatePhysics() override {
        ++physicsPasses;
        if (settleOnNextPhysicsPass) {
            settleOnNextPhysicsPass = false;
            setDeformMatrixForTest(QMatrix4x4());
            settle();
        }
    }

    void polishNow() { updatePolish(); }
    void setDeformMatrixForTest(const QMatrix4x4& matrix) {
        m_deformMatrix = matrix;
        updateCenteredDeformMatrix();
    }
    [[nodiscard]] const QVector<BlobRectData>& cachedRectData() const { return m_cachedRects; }
    [[nodiscard]] int cachedOwnerIndex() const { return m_cachedMyIndex; }
    [[nodiscard]] QRectF cachedLocalPaddedRect() const { return m_localPaddedRect; }

protected:
    void updatePolish() override {
        ++polishPasses;
        BlobRect::updatePolish();
    }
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

class Frame : public BlobInvertedRect {
public:
    void polishNow() { updatePolish(); }
    [[nodiscard]] const QVector<BlobRectData>& cachedRectData() const { return m_cachedRects; }
};

qsizetype localIndexForOwner(const QVector<BlobRectData>& rects, int owner) {
    for (qsizetype i = 0; i < rects.size(); ++i) {
        if (rects[i].ownershipIndex == owner)
            return i;
    }
    return -1;
}

bool waitForPolishPasses(const Shape& shape, int passes) {
    return QTest::qWaitFor([&] { return shape.polishPasses >= passes; }, 3000);
}

void prepareWindowShape(Shape& shape, QQuickWindow& window, qreal x) {
    shape.setParentItem(window.contentItem());
    shape.setX(x);
    shape.setY(10);
    shape.setWidth(80);
    shape.setHeight(80);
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

    void jumpIntoOverlapInvalidatesNeighbour() {
        QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
        QQuickWindow window;
        window.resize(480, 160);

        BlobGroup group;
        group.setSmoothing(4.0);
        Shape mover, stationary;
        prepareWindowShape(stationary, window, 20);
        prepareWindowShape(mover, window, 320);
        mover.setGroup(&group);
        stationary.setGroup(&group);

        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        QVERIFY(waitForPolishPasses(mover, 1));
        QVERIFY(waitForPolishPasses(stationary, 1));
        const int stationaryBaseline = stationary.polishPasses;

        mover.setX(60);

        QVERIFY2(waitForPolishPasses(stationary, stationaryBaseline + 1),
            "the stationary neighbour was not polished after the jump into overlap");
        QCOMPARE(stationary.cachedRectData().size(), qsizetype(2));
        QVERIFY(localIndexForOwner(stationary.cachedRectData(), group.indexOfShape(&mover)) >= 0);
        QVERIFY(localIndexForOwner(stationary.cachedRectData(), group.indexOfShape(&stationary)) >= 0);
    }

    void visibilityAndOpacityTogglesInvalidateNeighbour() {
        QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
        QQuickWindow window;
        window.resize(240, 160);

        BlobGroup group;
        group.setSmoothing(4.0);
        Shape shown, toggled;
        prepareWindowShape(shown, window, 20);
        prepareWindowShape(toggled, window, 60);
        shown.setGroup(&group);
        toggled.setGroup(&group);

        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        QVERIFY(waitForPolishPasses(shown, 1));
        QVERIFY(waitForPolishPasses(toggled, 1));

        int baseline = shown.polishPasses;
        toggled.setVisible(false);
        QVERIFY2(waitForPolishPasses(shown, baseline + 1), "hiding did not polish the overlapping neighbour");
        QCOMPARE(shown.cachedRectData().size(), qsizetype(1));
        QCOMPARE(shown.cachedRectData().constFirst().ownershipIndex, group.indexOfShape(&shown));

        baseline = shown.polishPasses;
        toggled.setVisible(true);
        QVERIFY2(waitForPolishPasses(shown, baseline + 1), "showing did not polish the overlapping neighbour");
        QCOMPARE(shown.cachedRectData().size(), qsizetype(2));

        baseline = shown.polishPasses;
        toggled.setOpacity(0.0);
        QVERIFY2(waitForPolishPasses(shown, baseline + 1), "zero opacity did not polish the overlapping neighbour");
        QCOMPARE(shown.cachedRectData().size(), qsizetype(1));
        QCOMPARE(shown.cachedRectData().constFirst().ownershipIndex, group.indexOfShape(&shown));
    }

    void ownershipGeometryFlipInvalidatesNeighbourBelowThreshold() {
        QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
        QQuickWindow window;
        window.resize(240, 160);

        BlobGroup group;
        group.setSmoothing(4.0);
        Shape shown, tiny;
        prepareWindowShape(shown, window, 20);
        prepareWindowShape(tiny, window, 60);
        tiny.setWidth(0.4);
        shown.setGroup(&group);
        tiny.setGroup(&group);

        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        QVERIFY(waitForPolishPasses(shown, 1));
        QVERIFY(waitForPolishPasses(tiny, 1));
        QCOMPARE(shown.cachedRectData().size(), qsizetype(2));

        const int baseline = shown.polishPasses;
        tiny.setWidth(0);

        QVERIFY2(waitForPolishPasses(shown, baseline + 1),
            "zero-width ownership loss did not polish the overlapping neighbour");
        QCOMPARE(shown.cachedRectData().size(), qsizetype(1));
        QCOMPARE(shown.cachedRectData().constFirst().ownershipIndex, group.indexOfShape(&shown));
    }

    void distantDrawerRefreshKeepsFrameAndDashboardInAgreement() {
        BlobGroup group;
        group.setSmoothing(20);
        Frame frame;
        frame.setPosition({ -50, -50 });
        frame.setSize({ 2660, 1540 });
        frame.setBorderTop(60);
        frame.setGroup(&group);

        Shape dashboard, quota;
        // The closed dashboard still has the Loader's height. Its bottom edge
        // reaches into the top border, where either mesh can own a pixel.
        dashboard.setPosition({ 878, -425 });
        dashboard.setSize({ 854, 430 });
        dashboard.setGroup(&group);
        quota.setPosition({ 2166, -195 });
        quota.setSize({ 384, 200 });
        quota.setGroup(&group);

        // Inject the last compressed sample from the fake physics solver.
        // All renderers must read it unchanged until the next physics update.
        QMatrix4x4 compressed;
        compressed.scale(1.0f, 0.998f, 1.0f);
        dashboard.setDeformMatrixForTest(compressed);
        dashboard.request();
        frame.polishNow();
        dashboard.polishNow();

        // Quota is too far away to invalidate the dashboard mesh, but its
        // movement always repolishes the frame.
        quota.setY(10);
        frame.polishNow();

        const auto frameIndex = localIndexForOwner(frame.cachedRectData(), group.indexOfShape(&dashboard));
        QVERIFY(frameIndex >= 0);
        QCOMPARE(dashboard.cachedRectData().size(), qsizetype(1));
        QCOMPARE(frame.cachedRectData().at(frameIndex).screenHalfY,
            dashboard.cachedRectData().constFirst().screenHalfY);
    }

    void crossShapeSettleRefreshesDashboardAndItsNeighbours() {
        QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
        QQuickRenderControl control;
        QQuickWindow window(&control);
        window.resize(2560, 1440);

        Group group;
        group.setSmoothing(20);
        Frame frame;
        frame.setParentItem(window.contentItem());
        frame.setPosition({ -50, -50 });
        frame.setSize({ 2660, 1540 });
        frame.setBorderTop(60);
        frame.setGroup(&group);

        Shape dashboard, neighbour, quota;
        prepareWindowShape(dashboard, window, 878);
        dashboard.setY(-425);
        dashboard.setSize({ 854, 430 });
        QMatrix4x4 compressed;
        compressed.scale(1.0f, 0.998f, 1.0f);
        dashboard.setDeformMatrixForTest(compressed);
        dashboard.setGroup(&group);
        prepareWindowShape(neighbour, window, 835);
        neighbour.setGroup(&group);
        prepareWindowShape(quota, window, 2166);
        quota.setGroup(&group);
        control.polishItems();
        const int dashboardBaseline = dashboard.polishPasses;
        const int neighbourBaseline = neighbour.polishPasses;
        const int physicsBaseline = dashboard.physicsPasses;
        QVERIFY(dashboardBaseline > 0);

        // Let quota flush the frame's polish before the dashboard's queued
        // animation turn runs. The group still steps the dashboard's spring.
        dashboard.request();
        dashboard.settleOnNextPhysicsPass = true;
        quota.setY(20);
        control.polishItems();
        QCOMPARE(group.deliveries, 0);
        QVERIFY(dashboard.rawDeformMatrix().isIdentity());
        const int dashboardOwner = group.indexOfShape(&dashboard);
        const auto frameIndex = localIndexForOwner(frame.cachedRectData(), dashboardOwner);
        QVERIFY(frameIndex >= 0);
        QCOMPARE(frame.cachedRectData().at(frameIndex).screenHalfY, 215.0f);

        QCOMPARE(dashboard.polishPasses, dashboardBaseline + 1);
        QCOMPARE(neighbour.polishPasses, neighbourBaseline + 1);
        const auto dashboardIndex = localIndexForOwner(dashboard.cachedRectData(), dashboardOwner);
        const auto neighbourIndex = localIndexForOwner(neighbour.cachedRectData(), dashboardOwner);
        QVERIFY(dashboardIndex >= 0);
        QVERIFY(neighbourIndex >= 0);
        QCOMPARE(dashboard.cachedRectData().at(dashboardIndex).screenHalfY, 215.0f);
        QCOMPARE(neighbour.cachedRectData().at(neighbourIndex).screenHalfY, 215.0f);
        QCOMPARE(dashboard.physicsPasses, physicsBaseline + 1);

        group.flush();
        QCOMPARE(group.deliveries, 1);
        control.polishItems();
        QCOMPARE(dashboard.polishPasses, dashboardBaseline + 1);
        QCOMPARE(dashboard.physicsPasses, physicsBaseline + 1);
    }

    void hiddenShapesAreNotOwnershipCandidates() {
        BlobGroup group;
        group.setSmoothing(4.0);
        Shape shown, hidden;
        for (auto* shape : { &shown, &hidden }) {
            shape->setY(0);
            shape->setWidth(80);
            shape->setHeight(80);
        }
        shown.setX(0);
        hidden.setX(40);
        shown.setGroup(&group);
        hidden.setGroup(&group);

        shown.polishNow();
        QCOMPARE(shown.cachedRectData().size(), qsizetype(2));

        hidden.setVisible(false);
        shown.polishNow();
        QCOMPARE(shown.cachedRectData().size(), qsizetype(1));
        QCOMPARE(shown.cachedRectData().constFirst().ownershipIndex, group.indexOfShape(&shown));

        hidden.setVisible(true);
        hidden.setOpacity(0.0);
        shown.polishNow();
        QCOMPARE(shown.cachedRectData().size(), qsizetype(1));
        QCOMPARE(shown.cachedRectData().constFirst().ownershipIndex, group.indexOfShape(&shown));

        hidden.setOpacity(1.0);
        hidden.setWidth(0);
        shown.polishNow();
        QCOMPARE(shown.cachedRectData().size(), qsizetype(1));
        QCOMPARE(shown.cachedRectData().constFirst().ownershipIndex, group.indexOfShape(&shown));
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

QTEST_MAIN(BlobsAnimationTest)
#include "blobsanimation_test.moc"
