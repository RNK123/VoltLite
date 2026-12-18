#include "ui/CustomWidgets.h"

#include <QColor>
#include <QEnterEvent>
#include <QHideEvent>
#include <QLinearGradient>
#include <QMouseEvent>
#include <QPainter>
#include <QPen>
#include <QResizeEvent>
#include <QStyle>
#include <QTimer>
#include <algorithm>
#include <cmath>

namespace {

constexpr int kIconWidgetPx = 36;
constexpr int kIconCornerRadius = 10;
constexpr double kIconStrokeWidth = 1.8;

constexpr int kCanvasMinWidth = 170;
constexpr int kCanvasMinHeight = 150;
constexpr double kShutterFrameWidth = 150.0;
constexpr double kShutterFrameMarginY = 6.0;
constexpr double kShutterFrameRadius = 14.0;
constexpr double kShutterInnerInset = 8.0;
constexpr double kShutterInnerRadius = 8.0;
constexpr int kShutterSlatCount = 8;
constexpr double kShutterSlatGap = 3.0;
constexpr int kAnimIntervalMs = 16;
constexpr double kAnimEpsilon = 0.5;
constexpr double kAnimEasing = 0.22;

constexpr int kSparklineMinHeight = 76;
constexpr double kSparklinePadY = 4.0;
constexpr double kSparklineLineWidth = 2.5;
constexpr double kSparklineMinScale = 0.9;
constexpr double kSparklineMaxScale = 1.1;

} // namespace

// --- ClickableCardFrame ---

ClickableCardFrame::ClickableCardFrame(QWidget* parent) : QFrame(parent) {
    setCursor(Qt::PointingHandCursor);
}

void ClickableCardFrame::enterEvent(QEnterEvent* event) {
    emit hovered();
    QFrame::enterEvent(event);
}

void ClickableCardFrame::mousePressEvent(QMouseEvent* event) {
    if (event->button() == Qt::LeftButton) {
        m_pressedInside = true;
        emit pressed();
    }
    QFrame::mousePressEvent(event);
}

void ClickableCardFrame::mouseReleaseEvent(QMouseEvent* event) {
    if (event->button() == Qt::LeftButton) {
        const bool fire = m_pressedInside && rect().contains(event->pos());
        m_pressedInside = false;
        if (fire) {
            emit clicked();
        }
    }
    QFrame::mouseReleaseEvent(event);
}

// --- FastActionButton ---

void FastActionButton::flashFeedback(int durationMs) {
    if (!isVisible()) return;
    setFlashState(true);
    if (!m_flashTimer) {
        m_flashTimer = new QTimer(this);
        m_flashTimer->setSingleShot(true);
        connect(m_flashTimer, &QTimer::timeout, this, [this]() { setFlashState(false); });
    }
    m_flashTimer->start(durationMs);
}

void FastActionButton::enterEvent(QEnterEvent* event) {
    emit hovered();
    QPushButton::enterEvent(event);
}

void FastActionButton::hideEvent(QHideEvent* event) {
    if (m_flashTimer && m_flashTimer->isActive()) {
        m_flashTimer->stop();
    }
    setFlashState(false);
    QPushButton::hideEvent(event);
}

void FastActionButton::setFlashState(bool enabled) {
    if (property("flash").toBool() == enabled) return;
    setProperty("flash", enabled);
    style()->unpolish(this);
    style()->polish(this);
}

// --- PreWarmSlider ---

void PreWarmSlider::enterEvent(QEnterEvent* event) {
    emit hovered();
    QSlider::enterEvent(event);
}

// --- DeviceIconWidget ---

DeviceIconWidget::DeviceIconWidget(DeviceType type, bool active, QWidget* parent)
    : QWidget(parent), m_type(type), m_active(active) {
    setFixedSize(kIconWidgetPx, kIconWidgetPx);
    setAttribute(Qt::WA_TransparentForMouseEvents, true);
}

void DeviceIconWidget::setActive(bool active) {
    if (m_active == active) return;
    m_active = active;
    update();
}

void DeviceIconWidget::paintEvent(QPaintEvent*) {
    static const QColor kBgActive(0xFF, 0xB0, 0x20, 38);
    static const QColor kBgIdle(0x94, 0xA3, 0xB8, 24);
    static const QColor kFgActive(0xFF, 0xB0, 0x20);
    static const QColor kFgIdle(0x94, 0xA3, 0xB8);
    static const QPen kPenActive(kFgActive, kIconStrokeWidth, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin);
    static const QPen kPenIdle(kFgIdle, kIconStrokeWidth, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin);
    static const QPainterPath kBoltPath = []() {
        QPainterPath bolt;
        bolt.moveTo(19, 9);
        bolt.lineTo(12, 19);
        bolt.lineTo(17, 19);
        bolt.lineTo(15, 27);
        bolt.lineTo(24, 16);
        bolt.lineTo(19, 16);
        bolt.closeSubpath();
        return bolt;
    }();

    QPainter p(this);
    p.setRenderHint(QPainter::Antialiasing, true);

    p.setPen(Qt::NoPen);
    p.setBrush(m_active ? kBgActive : kBgIdle);
    p.drawRoundedRect(rect().adjusted(1, 1, -1, -1), kIconCornerRadius, kIconCornerRadius);

    p.setPen(m_active ? kPenActive : kPenIdle);
    p.setBrush(Qt::NoBrush);

    switch (m_type) {
        case DeviceType::RollerShutter:
            p.drawRoundedRect(10, 10, 16, 16, 2, 2);
            p.drawLine(12, 14, 24, 14);
            p.drawLine(12, 18, 24, 18);
            p.drawLine(12, 22, 24, 22);
            break;
        case DeviceType::PowerStrip:
            p.drawRoundedRect(9, 13, 18, 10, 3, 3);
            p.drawPoint(13, 18);
            p.drawPoint(18, 18);
            p.drawPoint(23, 18);
            break;
        default:
            p.setBrush(m_active ? kFgActive : kFgIdle);
            p.drawPath(kBoltPath);
            break;
    }
}

// --- ShutterCanvasWidget ---

ShutterCanvasWidget::ShutterCanvasWidget(int initialPercent, QWidget* parent)
    : QWidget(parent),
      m_currentPercent(static_cast<double>(std::clamp(initialPercent, 0, 100))),
      m_targetPercent(std::clamp(initialPercent, 0, 100)) {
    setMinimumSize(kCanvasMinWidth, kCanvasMinHeight);
}

void ShutterCanvasWidget::setOpenPercent(int percent, bool animate) {
    const int clamped = std::clamp(percent, 0, 100);
    if (clamped == m_targetPercent && std::abs(m_targetPercent - m_currentPercent) < kAnimEpsilon) {
        return;
    }
    m_targetPercent = clamped;

    if (!animate || !isVisible()) {
        m_currentPercent = static_cast<double>(m_targetPercent);
        if (m_animTimer && m_animTimer->isActive()) {
            m_animTimer->stop();
        }
        if (isVisible()) update();
        return;
    }

    if (std::abs(m_targetPercent - m_currentPercent) >= kAnimEpsilon) {
        if (!m_animTimer) {
            m_animTimer = new QTimer(this);
            m_animTimer->setInterval(kAnimIntervalMs);
            connect(m_animTimer, &QTimer::timeout, this, [this]() {
                const double diff = m_targetPercent - m_currentPercent;
                if (std::abs(diff) < kAnimEpsilon) {
                    m_currentPercent = static_cast<double>(m_targetPercent);
                    m_animTimer->stop();
                } else {
                    m_currentPercent += diff * kAnimEasing;
                }
                update();
            });
        }
        if (!m_animTimer->isActive()) {
            m_animTimer->start();
        }
    }
    update();
}

void ShutterCanvasWidget::hideEvent(QHideEvent* event) {
    if (m_animTimer && m_animTimer->isActive()) {
        m_animTimer->stop();
    }
    m_currentPercent = static_cast<double>(m_targetPercent);
    QWidget::hideEvent(event);
}

void ShutterCanvasWidget::paintEvent(QPaintEvent*) {
    static const QColor kFrameBg(0x1E, 0x29, 0x3B);
    static const QColor kSkyTop(0x0E, 0xA5, 0xE9, 95);
    static const QColor kSlatBg(0x47, 0x55, 0x69);

    QPainter p(this);
    p.setRenderHint(QPainter::Antialiasing, true);

    const QRectF frame(
        (width() - kShutterFrameWidth) / 2.0,
        kShutterFrameMarginY,
        kShutterFrameWidth,
        height() - 2.0 * kShutterFrameMarginY);
    p.setPen(Qt::NoPen);
    p.setBrush(kFrameBg);
    p.drawRoundedRect(frame, kShutterFrameRadius, kShutterFrameRadius);

    const QRectF inner = frame.adjusted(kShutterInnerInset, kShutterInnerInset,
                                        -kShutterInnerInset, -kShutterInnerInset);
    QLinearGradient sky(inner.topLeft(), inner.bottomLeft());
    sky.setColorAt(0.0, kSkyTop);
    sky.setColorAt(1.0, kFrameBg);
    p.setBrush(sky);
    p.drawRoundedRect(inner, kShutterInnerRadius, kShutterInnerRadius);

    const double closedHeight = inner.height() * (1.0 - m_currentPercent / 100.0);
    const double slatStep = inner.height() / kShutterSlatCount;
    p.setBrush(kSlatBg);
    for (int i = 0; i < kShutterSlatCount; ++i) {
        const double top = inner.top() + i * slatStep;
        if (top >= inner.top() + closedHeight) break;
        const double h = std::min(slatStep - kShutterSlatGap, inner.top() + closedHeight - top);
        if (h > 0.0) {
            p.drawRoundedRect(QRectF(inner.left() + 2.0, top, inner.width() - 4.0, h), 3.0, 3.0);
        }
    }
}

// --- WattageSparklineWidget ---

WattageSparklineWidget::WattageSparklineWidget(QWidget* parent) : QWidget(parent) {
    setMinimumHeight(kSparklineMinHeight);
}

void WattageSparklineWidget::setPoints(const QList<double>& pts) {
    if (m_points == pts) return;
    m_points = pts;
    m_pathDirty = true;
    if (isVisible()) update();
}

void WattageSparklineWidget::resizeEvent(QResizeEvent* event) {
    m_pathDirty = true;
    QWidget::resizeEvent(event);
}

void WattageSparklineWidget::paintEvent(QPaintEvent*) {
    if (m_points.size() < 2) return;
    static const QColor kGradTop(0xFF, 0xB0, 0x20, 80);
    static const QColor kGradBottom(0xFF, 0xB0, 0x20, 0);
    static const QPen kLinePen(QColor(0xFF, 0xB0, 0x20), kSparklineLineWidth,
                               Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin);

    if (m_pathDirty) {
        rebuildPaths();
    }

    QPainter p(this);
    p.setRenderHint(QPainter::Antialiasing, true);

    QLinearGradient grad(0, 0, 0, height());
    grad.setColorAt(0.0, kGradTop);
    grad.setColorAt(1.0, kGradBottom);
    p.fillPath(m_fillPath, grad);
    p.setPen(kLinePen);
    p.drawPath(m_linePath);
}

void WattageSparklineWidget::rebuildPaths() {
    m_pathDirty = false;
    m_linePath = QPainterPath();
    m_fillPath = QPainterPath();
    if (m_points.size() < 2) return;

    const auto [minIt, maxIt] = std::minmax_element(m_points.constBegin(), m_points.constEnd());
    const double minV = (*minIt) * kSparklineMinScale;
    const double maxV = std::max((*maxIt) * kSparklineMaxScale, minV + 1.0);
    const double w = static_cast<double>(width());
    const double h = static_cast<double>(height());
    const double stepX = w / static_cast<double>(m_points.size() - 1);

    for (qsizetype i = 0; i < m_points.size(); ++i) {
        const double x = static_cast<double>(i) * stepX;
        const double norm = (m_points[i] - minV) / (maxV - minV);
        const double y = h - norm * (h - 2.0 * kSparklinePadY) - kSparklinePadY;
        if (i == 0) {
            m_linePath.moveTo(x, y);
            m_fillPath.moveTo(x, h);
            m_fillPath.lineTo(x, y);
        } else {
            m_linePath.lineTo(x, y);
            m_fillPath.lineTo(x, y);
        }
    }
    m_fillPath.lineTo(w, h);
    m_fillPath.closeSubpath();
}
