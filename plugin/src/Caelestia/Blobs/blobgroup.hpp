#pragma once

#include <qcolor.h>
#include <qlist.h>
#include <qobject.h>
#include <qqmlengine.h>

namespace caelestia::shell::blobs {

class BlobShape;
class BlobInvertedRect;

class BlobGroup : public QObject {
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(qreal smoothing READ smoothing WRITE setSmoothing NOTIFY smoothingChanged)
    Q_PROPERTY(QColor color READ color WRITE setColor NOTIFY colorChanged)
    Q_PROPERTY(bool cornerFill READ cornerFill WRITE setCornerFill NOTIFY cornerFillChanged)
    Q_PROPERTY(bool shadowEnabled READ shadowEnabled WRITE setShadowEnabled NOTIFY shadowEnabledChanged)
    Q_PROPERTY(QColor shadowColor READ shadowColor WRITE setShadowColor NOTIFY shadowColorChanged)
    Q_PROPERTY(qreal shadowOpacity READ shadowOpacity WRITE setShadowOpacity NOTIFY shadowOpacityChanged)
    Q_PROPERTY(qreal shadowRadius READ shadowRadius WRITE setShadowRadius NOTIFY shadowRadiusChanged)

public:
    explicit BlobGroup(QObject* parent = nullptr);
    ~BlobGroup() override;

    [[nodiscard]] qreal smoothing() const;
    void setSmoothing(qreal s);

    [[nodiscard]] QColor color() const;
    void setColor(const QColor& c);

    [[nodiscard]] bool cornerFill() const;
    void setCornerFill(bool e);

    [[nodiscard]] bool shadowEnabled() const;
    void setShadowEnabled(bool enabled);

    [[nodiscard]] QColor shadowColor() const;
    void setShadowColor(const QColor& color);

    [[nodiscard]] qreal shadowOpacity() const;
    void setShadowOpacity(qreal opacity);

    [[nodiscard]] qreal shadowRadius() const;
    void setShadowRadius(qreal radius);

    // Geometry padding beyond the SDF smoothing radius needed to contain the shadow.
    [[nodiscard]] float shadowPadding() const;

    void addShape(BlobShape* shape);
    void removeShape(BlobShape* shape);

    void setInvertedRect(BlobInvertedRect* rect);
    void clearInvertedRect(BlobInvertedRect* rect);

    [[nodiscard]] const QList<BlobShape*>& shapes() const;
    [[nodiscard]] int indexOfShape(const BlobShape* shape) const;
    [[nodiscard]] BlobInvertedRect* invertedRect() const;

    void markDirty();
    void markShapeDirty(BlobShape* source);
    void ensurePhysicsUpdated(const BlobShape* polishing = nullptr);
    void requestAnimationTurn();

signals:
    void smoothingChanged();
    void colorChanged();
    void cornerFillChanged();
    void shadowEnabledChanged();
    void shadowColorChanged();
    void shadowOpacityChanged();
    void shadowRadiusChanged();

private:
    enum class PhysicsState { Dirty, Updating, Current };

    void invalidatePhysics();
    void scheduleShapePolish(BlobShape* source, const BlobShape* polishing);
    void deliverAnimationTurn();

    qreal m_smoothing = 32.0;
    QColor m_color{ 0x44, 0x88, 0xff };
    bool m_cornerFill = true;
    bool m_shadowEnabled = false;
    QColor m_shadowColor{ 0, 0, 0 };
    qreal m_shadowOpacity = 1.0;
    qreal m_shadowRadius = 15.0;
    QList<BlobShape*> m_shapes;
    BlobInvertedRect* m_invertedRect = nullptr;
    PhysicsState m_physicsState = PhysicsState::Dirty;
    bool m_animationTurnPending = false;
};

} // namespace caelestia::shell::blobs
