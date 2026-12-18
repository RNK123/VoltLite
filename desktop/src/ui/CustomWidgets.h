#pragma once

#include "model/DeviceModels.h"
#include <QFrame>
#include <QList>
#include <QPainterPath>
#include <QPushButton>
#include <QSlider>
#include <QWidget>

class QEnterEvent;
class QHideEvent;
class QMouseEvent;
class QPaintEvent;
class QResizeEvent;
class QTimer;

class ClickableCardFrame : public QFrame {
    Q_OBJECT
public:
    explicit ClickableCardFrame(QWidget* parent = nullptr);

signals:
    void clicked();
    void hovered();
    void pressed();

protected:
    void enterEvent(QEnterEvent* event) override;
    void mousePressEvent(QMouseEvent* event) override;
    void mouseReleaseEvent(QMouseEvent* event) override;

private:
    bool m_pressedInside = false;
};

class FastActionButton : public QPushButton {
    Q_OBJECT
public:
    using QPushButton::QPushButton;

    void flashFeedback(int durationMs = 170);

signals:
    void hovered();

protected:
    void enterEvent(QEnterEvent* event) override;
    void hideEvent(QHideEvent* event) override;

private:
    void setFlashState(bool enabled);

    QTimer* m_flashTimer = nullptr;
};

class PreWarmSlider : public QSlider {
    Q_OBJECT
public:
    using QSlider::QSlider;

signals:
    void hovered();

protected:
    void enterEvent(QEnterEvent* event) override;
};

class DeviceIconWidget : public QWidget {
public:
    explicit DeviceIconWidget(DeviceType type, bool active = false, QWidget* parent = nullptr);

    void setActive(bool active);

protected:
    void paintEvent(QPaintEvent* event) override;

private:
    DeviceType m_type;
    bool m_active;
};

class ShutterCanvasWidget : public QWidget {
public:
    explicit ShutterCanvasWidget(int initialPercent = 50, QWidget* parent = nullptr);

    void setOpenPercent(int percent, bool animate = true);

protected:
    void hideEvent(QHideEvent* event) override;
    void paintEvent(QPaintEvent* event) override;

private:
    double m_currentPercent = 50.0;
    int m_targetPercent = 50;
    QTimer* m_animTimer = nullptr;
};

class WattageSparklineWidget : public QWidget {
public:
    explicit WattageSparklineWidget(QWidget* parent = nullptr);

    void setPoints(const QList<double>& pts);

protected:
    void resizeEvent(QResizeEvent* event) override;
    void paintEvent(QPaintEvent* event) override;

private:
    void rebuildPaths();

    QList<double> m_points;
    QPainterPath m_linePath;
    QPainterPath m_fillPath;
    bool m_pathDirty = true;
};
