#include "blobgroup.hpp"

#include "blobinvertedrect.hpp"
#include "blobshape.hpp"

#include <cmath>

namespace caelestia::shell::blobs {

BlobGroup::BlobGroup(QObject* parent)
    : QObject(parent) {}

BlobGroup::~BlobGroup() {
    for (auto* shape : std::as_const(m_shapes))
        shape->m_group = nullptr;
    if (m_invertedRect)
        static_cast<BlobShape*>(m_invertedRect)->m_group = nullptr;
}

qreal BlobGroup::smoothing() const {
    return m_smoothing;
}

void BlobGroup::setSmoothing(qreal s) {
    if (qFuzzyCompare(m_smoothing, s))
        return;
    m_smoothing = s;
    emit smoothingChanged();
    markDirty();
}

QColor BlobGroup::color() const {
    return m_color;
}

void BlobGroup::setColor(const QColor& c) {
    if (m_color == c)
        return;
    m_color = c;
    emit colorChanged();
    markDirty();
}

bool BlobGroup::cornerFill() const {
    return m_cornerFill;
}

void BlobGroup::setCornerFill(bool e) {
    if (m_cornerFill == e)
        return;
    m_cornerFill = e;
    emit cornerFillChanged();
    markDirty();
}

bool BlobGroup::shadowEnabled() const {
    return m_shadowEnabled;
}

void BlobGroup::setShadowEnabled(bool enabled) {
    if (m_shadowEnabled == enabled)
        return;
    m_shadowEnabled = enabled;
    emit shadowEnabledChanged();
    markDirty();
}

QColor BlobGroup::shadowColor() const {
    return m_shadowColor;
}

void BlobGroup::setShadowColor(const QColor& color) {
    if (m_shadowColor == color)
        return;
    m_shadowColor = color;
    emit shadowColorChanged();
    markDirty();
}

qreal BlobGroup::shadowOpacity() const {
    return m_shadowOpacity;
}

void BlobGroup::setShadowOpacity(qreal opacity) {
    if (qFuzzyCompare(m_shadowOpacity, opacity))
        return;
    m_shadowOpacity = opacity;
    emit shadowOpacityChanged();
    markDirty();
}

qreal BlobGroup::shadowRadius() const {
    return m_shadowRadius;
}

void BlobGroup::setShadowRadius(qreal radius) {
    radius = qMax(0.0, radius);
    if (qFuzzyCompare(m_shadowRadius, radius))
        return;
    m_shadowRadius = radius;
    emit shadowRadiusChanged();
    markDirty();
}

float BlobGroup::shadowPadding() const {
    if (!m_shadowEnabled || m_shadowRadius <= 0.0 || m_shadowOpacity <= 0.0 || m_shadowColor.alpha() == 0)
        return 0.0f;
    return std::ceil(static_cast<float>(m_shadowRadius)) + 1.0f;
}

void BlobGroup::addShape(BlobShape* shape) {
    if (!shape || m_shapes.contains(shape))
        return;
    m_shapes.append(shape);
    markDirty();
}

void BlobGroup::removeShape(BlobShape* shape) {
    m_shapes.removeOne(shape);
    markDirty();
}

void BlobGroup::setInvertedRect(BlobInvertedRect* rect) {
    if (m_invertedRect == rect)
        return;
    m_invertedRect = rect;
    markDirty();
}

void BlobGroup::clearInvertedRect(BlobInvertedRect* rect) {
    if (m_invertedRect != rect)
        return;
    m_invertedRect = nullptr;
    markDirty();
}

const QList<BlobShape*>& BlobGroup::shapes() const {
    return m_shapes;
}

int BlobGroup::indexOfShape(const BlobShape* shape) const {
    for (qsizetype i = 0; i < m_shapes.size(); ++i) {
        if (m_shapes[i] == shape)
            return static_cast<int>(i);
    }
    return -2;
}

BlobInvertedRect* BlobGroup::invertedRect() const {
    return m_invertedRect;
}

void BlobGroup::markDirty() {
    invalidatePhysics();
    for (auto* shape : std::as_const(m_shapes)) {
        shape->polish();
        shape->update();
    }
    if (m_invertedRect) {
        static_cast<BlobShape*>(m_invertedRect)->polish();
        static_cast<BlobShape*>(m_invertedRect)->update();
    }
}

void BlobGroup::markShapeDirty(BlobShape* source) {
    invalidatePhysics();
    scheduleShapePolish(source, nullptr);
}

void BlobGroup::invalidatePhysics() {
    // A deformation notification can change bound geometry during the pass.
    // Repaint that geometry without stepping the spring again during polish.
    if (m_physicsState != PhysicsState::Updating)
        m_physicsState = PhysicsState::Dirty;
}

void BlobGroup::scheduleShapePolish(BlobShape* source, const BlobShape* polishing) {
    const auto schedule = [polishing](BlobShape* shape) {
        if (shape != polishing)
            shape->polish();
        shape->update();
    };
    schedule(source);

    // Use cached padded rects to find spatial neighbors. The cache still holds
    // the mover's previous bounds, so compare the current bounds separately: a
    // jump into overlap must repaint the shape it jumped over.
    const float pad = static_cast<float>(m_smoothing) * 2.0f;
    const QRectF oldRect(static_cast<double>(source->m_cachedPaddedX), static_cast<double>(source->m_cachedPaddedY),
        static_cast<double>(source->m_cachedPaddedW), static_cast<double>(source->m_cachedPaddedH));
    const QRectF newRect = source->currentPaddedSceneRect();
    const QRectF oldSearch = oldRect.adjusted(-pad, -pad, pad, pad);
    const QRectF newSearch = newRect.adjusted(-pad, -pad, pad, pad);

    for (auto* shape : std::as_const(m_shapes)) {
        if (shape == source)
            continue;
        const QRectF otherRect(static_cast<double>(shape->m_cachedPaddedX), static_cast<double>(shape->m_cachedPaddedY),
            static_cast<double>(shape->m_cachedPaddedW), static_cast<double>(shape->m_cachedPaddedH));
        if (oldSearch.intersects(otherRect) || newSearch.intersects(otherRect))
            schedule(shape);
    }

    if (m_invertedRect && m_invertedRect != source)
        schedule(m_invertedRect);
}

void BlobGroup::ensurePhysicsUpdated(const BlobShape* polishing) {
    if (m_physicsState != PhysicsState::Dirty)
        return;
    m_physicsState = PhysicsState::Updating;
    for (auto* shape : std::as_const(m_shapes)) {
        const auto previousDeform = shape->m_deformMatrix;
        const bool wasActive = shape->m_physicsActive;
        shape->updatePhysics();
        // A different shape can trigger this pass. Repaint the shapes whose
        // data changed even if they just settled and won't request a turn.
        if (previousDeform != shape->m_deformMatrix || (wasActive && !shape->m_physicsActive))
            scheduleShapePolish(shape, polishing);
    }
    m_physicsState = PhysicsState::Current;
}

void BlobGroup::requestAnimationTurn() {
    if (m_animationTurnPending)
        return;
    m_animationTurnPending = true;
    QMetaObject::invokeMethod(this, &BlobGroup::deliverAnimationTurn, Qt::QueuedConnection);
}

void BlobGroup::deliverAnimationTurn() {
    m_animationTurnPending = false;
    // A requester can settle, move to another group or be destroyed before
    // delivery. Only the animating shapes and their smoothing neighbours need
    // repainting; a single panel's spring must not dirty every shape.
    for (auto* shape : std::as_const(m_shapes)) {
        if (shape->m_physicsActive) {
            markShapeDirty(shape);
        }
    }
}

} // namespace caelestia::shell::blobs
