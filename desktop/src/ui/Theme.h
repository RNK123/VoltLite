#pragma once

#include <QString>

namespace VoltTheme {

// Obsidian Glass dark theme.
// IMPORTANT: Never set background / background-color on bare `QWidget { ... }`
// (causes opaque box artifacts in Qt Widgets); target object names + QPalette instead.
inline const QString& styleSheet() {
    static const QString qss = QString::fromLatin1(R"(
        QWidget {
            color: #F8FAFC;
            font-family: "Inter", "Noto Sans", sans-serif;
            font-size: 13px;
        }
        QMainWindow, QDialog {
            background-color: #090C12;
        }
        QWidget#CentralRoot, QWidget#ScrollContent, QStackedWidget, QScrollArea {
            background-color: #090C12;
            border: none;
        }
        QLabel {
            background: transparent;
            border: none;
        }
        QToolTip {
            background-color: #151C2C;
            color: #F8FAFC;
            border: 1px solid rgba(255, 255, 255, 0.14);
            border-radius: 8px;
            padding: 6px 10px;
        }
        QMenu {
            background-color: #101622;
            color: #F8FAFC;
            border: 1px solid rgba(255, 255, 255, 0.12);
            border-radius: 10px;
            padding: 5px;
        }
        QMenu::item {
            padding: 7px 14px;
            border-radius: 7px;
            color: #F8FAFC;
        }
        QMenu::item:selected {
            background-color: rgba(255, 176, 32, 0.18);
            color: #FFB020;
        }
        QMenu::separator {
            height: 1px;
            background: rgba(255, 255, 255, 0.08);
            margin: 4px 8px;
        }
        QCheckBox {
            spacing: 8px;
            color: #F8FAFC;
        }
        QCheckBox::indicator {
            width: 18px;
            height: 18px;
            border-radius: 6px;
            border: 1px solid #263044;
            background-color: #101622;
        }
        QCheckBox::indicator:checked {
            background-color: #FFB020;
            border-color: #FFB020;
        }
        QFrame#BentoCard, QFrame#TelemetryCard {
            background-color: qlineargradient(x1:0, y1:0, x2:1, y2:1, stop:0 #151C2C, stop:1 #101622);
            border: 1px solid rgba(255, 255, 255, 0.08);
            border-radius: 20px;
        }
        QFrame#TelemetryCard {
            border-radius: 14px;
        }
        QFrame#BentoCard:hover {
            border: 1px solid rgba(255, 176, 32, 0.42);
            background-color: qlineargradient(x1:0, y1:0, x2:1, y2:1, stop:0 #1A2336, stop:1 #131B2A);
        }
        QFrame#BentoCard[active="true"] {
            background-color: qlineargradient(x1:0, y1:0, x2:1, y2:1, stop:0 #1D2536, stop:1 #141B28);
            border: 1px solid rgba(255, 176, 32, 0.62);
        }
        QLabel#TitleLarge { font-size: 20px; font-weight: 700; color: #F8FAFC; }
        QLabel#CardTitle { font-size: 16px; font-weight: 600; color: #F8FAFC; }
        QLabel#Muted { font-size: 12px; color: #8B9BB4; }
        QLabel#FormError { font-size: 12px; color: #F43F5E; }
        QLabel#ShutterStatus { font-size: 18px; font-weight: 700; color: #38BDF8; }
        QLabel#Chevron { font-size: 18px; font-weight: 600; color: #64748B; padding-left: 4px; }
        QLabel#Subtitle { font-size: 12px; font-weight: 500; color: #94A3B8; }
        QLabel#Subtitle[tone="lan"] { color: #22C55E; }
        QLabel#Subtitle[tone="cloud"] { color: #38BDF8; }
        QLabel#Subtitle[tone="offline"] { color: #F43F5E; }
        QLabel#Subtitle[tone="connecting"] { color: #FFB020; }
        QLabel#PillLan, QLabel#PillCloud, QLabel#PillConnecting, QLabel#PillOffline {
            border-radius: 11px;
            padding: 4px 11px;
            font-size: 11px;
            font-weight: 600;
        }
        QLabel#PillLan {
            background-color: rgba(34, 197, 94, 0.16);
            color: #22C55E;
            border: 1px solid rgba(34, 197, 94, 0.35);
        }
        QLabel#PillCloud {
            background-color: rgba(56, 189, 248, 0.16);
            color: #38BDF8;
            border: 1px solid rgba(56, 189, 248, 0.35);
        }
        QLabel#PillConnecting {
            background-color: rgba(255, 176, 32, 0.16);
            color: #FFB020;
            border: 1px solid rgba(255, 176, 32, 0.35);
        }
        QLabel#PillOffline {
            background-color: rgba(244, 63, 94, 0.16);
            color: #F43F5E;
            border: 1px solid rgba(244, 63, 94, 0.35);
        }
        QPushButton {
            background-color: rgba(255, 255, 255, 0.05);
            color: #F8FAFC;
            border: 1px solid rgba(255, 255, 255, 0.10);
            border-radius: 12px;
            padding: 8px 13px;
            font-weight: 600;
        }
        QPushButton:hover {
            background-color: rgba(255, 255, 255, 0.09);
            border-color: rgba(56, 189, 248, 0.55);
        }
        QPushButton:pressed, QPushButton[flash="true"] {
            background-color: rgba(56, 189, 248, 0.16);
            border-color: rgba(56, 189, 248, 0.80);
        }
        QPushButton#KeepAliveBtn {
            background-color: rgba(255, 255, 255, 0.04);
            color: #94A3B8;
            border: 1px solid rgba(255, 255, 255, 0.09);
            border-radius: 12px;
            padding: 8px 11px;
            font-size: 12px;
            font-weight: 600;
        }
        QPushButton#KeepAliveBtn:hover {
            background-color: rgba(255, 176, 32, 0.10);
            border-color: rgba(255, 176, 32, 0.40);
            color: #F8FAFC;
        }
        QPushButton#KeepAliveBtn:checked {
            background-color: rgba(255, 176, 32, 0.18);
            color: #FFB020;
            border: 1px solid rgba(255, 176, 32, 0.62);
        }
        QPushButton#KeepAliveBtn:pressed {
            background-color: rgba(255, 176, 32, 0.28);
            border-color: #FFB020;
        }
        QPushButton#ShutterBtn, QPushButton#ShutterActive {
            min-height: 36px;
            font-size: 13px;
        }
        QPushButton#ShutterBtn:pressed, QPushButton#ShutterBtn[flash="true"] {
            background-color: rgba(56, 189, 248, 0.24);
            color: #E0F2FE;
            border: 1px solid #38BDF8;
        }
        QPushButton#ShutterActive {
            background-color: rgba(56, 189, 248, 0.20);
            color: #38BDF8;
            border: 1px solid #38BDF8;
        }
        QPushButton#ShutterActive:pressed, QPushButton#ShutterActive[flash="true"] {
            background-color: rgba(56, 189, 248, 0.34);
            color: #FFFFFF;
            border: 1px solid #7DD3FC;
        }
        QPushButton#RoomChip {
            background-color: rgba(255, 255, 255, 0.04);
            border: 1px solid rgba(255, 255, 255, 0.08);
            border-radius: 14px;
            padding: 6px 14px;
        }
        QPushButton#RoomChip[selected="true"] {
            background-color: rgba(255, 176, 32, 0.16);
            color: #FFB020;
            border: 1px solid rgba(255, 176, 32, 0.45);
        }
        QPushButton#RoomChip:pressed {
            background-color: rgba(255, 176, 32, 0.26);
        }
        QPushButton#PrimaryAmber {
            background-color: #FFB020;
            color: #090C12;
            border: none;
            font-weight: 700;
        }
        QPushButton#PrimaryAmber:hover { background-color: #FFC04D; }
        QPushButton#PrimaryAmber:pressed, QPushButton#PrimaryAmber[flash="true"] { background-color: #E09412; }
        QPushButton#PrimaryCyan {
            background-color: #38BDF8;
            color: #090C12;
            border: none;
            font-weight: 700;
        }
        QPushButton#PrimaryCyan:hover { background-color: #7DD3FC; }
        QPushButton#PrimaryCyan:pressed { background-color: #0EA5E9; }
        QPushButton#DangerBtn {
            background-color: rgba(244, 63, 94, 0.16);
            color: #F43F5E;
            border: 1px solid rgba(244, 63, 94, 0.40);
        }
        QPushButton#DangerBtn:hover {
            background-color: rgba(244, 63, 94, 0.24);
            border-color: rgba(244, 63, 94, 0.65);
        }
        QPushButton#DangerBtn:pressed {
            background-color: rgba(244, 63, 94, 0.34);
            border-color: #F43F5E;
        }
        QPushButton#PowerCircle {
            border-radius: 64px;
            font-size: 15px;
            font-weight: 700;
        }
        QPushButton#PowerCircle[on="true"] {
            background-color: rgba(255, 176, 32, 0.18);
            color: #FFB020;
            border: 2px solid #FFB020;
        }
        QPushButton#PowerCircle[on="true"]:pressed, QPushButton#PowerCircle[on="true"][flash="true"] {
            background-color: rgba(255, 176, 32, 0.32);
        }
        QPushButton#PowerCircle[on="false"] {
            background-color: #121722;
            color: #94A3B8;
            border: 2px solid #263044;
        }
        QPushButton#PowerCircle[on="false"]:pressed, QPushButton#PowerCircle[on="false"][flash="true"] {
            background-color: #1A2336;
            border-color: #FFB020;
            color: #F8FAFC;
        }
        QListWidget#ScanList {
            background-color: #121722;
            border: 1px solid #263044;
            border-radius: 12px;
            padding: 6px;
        }
        QListWidget#ScanList::item { padding: 8px 10px; border-radius: 8px; }
        QListWidget#ScanList::item:hover { background-color: rgba(255, 255, 255, 0.06); }
        QListWidget#ScanList::item:selected { background-color: rgba(56, 189, 248, 0.18); color: #38BDF8; }
        QLineEdit, QComboBox {
            background-color: #121722;
            color: #F8FAFC;
            border: 1px solid #263044;
            border-radius: 10px;
            padding: 8px 12px;
        }
        QLineEdit:focus, QComboBox:focus { border-color: #FFB020; }
        QTabWidget::pane {
            border: 1px solid #263044;
            border-radius: 14px;
            background-color: #0E131D;
            padding: 8px;
        }
        QTabBar::tab {
            background-color: #121722;
            color: #94A3B8;
            border: 1px solid #263044;
            border-radius: 10px;
            padding: 8px 16px;
            margin-right: 6px;
            font-weight: 600;
        }
        QTabBar::tab:selected {
            background-color: rgba(255, 176, 32, 0.18);
            color: #FFB020;
            border-color: #FFB020;
        }
        QSlider::groove:horizontal { height: 6px; background: #1A2130; border-radius: 3px; }
        QSlider::handle:horizontal {
            background: #38BDF8;
            width: 18px;
            height: 18px;
            margin: -6px 0;
            border-radius: 9px;
        }
        QSlider::sub-page:horizontal { background: #38BDF8; border-radius: 3px; }
        QScrollBar:vertical { background: transparent; width: 8px; }
        QScrollBar::handle:vertical { background: #263044; border-radius: 4px; min-height: 24px; }
    )");
    return qss;
}

} // namespace VoltTheme
