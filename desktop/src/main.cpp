#include "protocol/DeviceManager.h"
#include "ui/MainWindow.h"
#include "ui/Theme.h"
#include "util/DiagnosticLogger.h"
#include "util/SingleInstanceGuard.h"

#include <QApplication>
#include <QColor>
#include <QPalette>
#include <QStyleFactory>
#include <QSystemTrayIcon>
#include <cstdio>
#include <cstring>

namespace {

constexpr const char* kMinimizedFlag = "--minimized";

bool hasFlag(int argc, char* argv[], const char* flag) {
    for (int i = 1; i < argc; ++i) {
        if (argv[i] && std::strcmp(argv[i], flag) == 0) return true;
    }
    return false;
}

QPalette buildObsidianPalette() {
    QPalette pal;
    pal.setColor(QPalette::Window, QColor(0x09, 0x0C, 0x12));
    pal.setColor(QPalette::WindowText, QColor(0xF8, 0xFA, 0xFC));
    pal.setColor(QPalette::Base, QColor(0x10, 0x16, 0x22));
    pal.setColor(QPalette::AlternateBase, QColor(0x15, 0x1C, 0x2C));
    pal.setColor(QPalette::ToolTipBase, QColor(0x15, 0x1C, 0x2C));
    pal.setColor(QPalette::ToolTipText, QColor(0xF8, 0xFA, 0xFC));
    pal.setColor(QPalette::Text, QColor(0xF8, 0xFA, 0xFC));
    pal.setColor(QPalette::Button, QColor(0x15, 0x1C, 0x2C));
    pal.setColor(QPalette::ButtonText, QColor(0xF8, 0xFA, 0xFC));
    pal.setColor(QPalette::BrightText, QColor(0xFF, 0xFF, 0xFF));
    pal.setColor(QPalette::Highlight, QColor(0xFF, 0xB0, 0x20));
    pal.setColor(QPalette::HighlightedText, QColor(0x09, 0x0C, 0x12));
    pal.setColor(QPalette::PlaceholderText, QColor(0x64, 0x74, 0x8B));
    return pal;
}

} // namespace

int main(int argc, char* argv[]) {
    if (hasFlag(argc, argv, "--logs")) {
        const QStringList lines = DiagnosticLogger::readRecent(50);
        if (lines.isEmpty()) {
            std::printf("Aucun log de diagnostic (%s).\n", DiagnosticLogger::defaultLogPath().toUtf8().constData());
        } else {
            for (const QString& line : lines) {
                std::printf("%s\n", line.toUtf8().constData());
            }
        }
        return 0;
    }

    QApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("VoltLite"));
    app.setApplicationDisplayName(QStringLiteral("VoltLite"));
    app.setDesktopFileName(QStringLiteral("voltlite"));
    DiagnosticLogger::install();

    SingleInstanceGuard instanceGuard;
    if (instanceGuard.tryActivateExisting()) {
        return 0;
    }
    instanceGuard.listen();

    app.setStyle(QStyleFactory::create(QStringLiteral("Fusion")));
    app.setPalette(buildObsidianPalette());

    const bool startMinimized = hasFlag(argc, argv, kMinimizedFlag) && QSystemTrayIcon::isSystemTrayAvailable();
    if (!startMinimized) {
        app.setStyleSheet(VoltTheme::styleSheet());
    }

    DeviceManager manager(nullptr, startMinimized);
    MainWindow win(&manager, startMinimized);
    QObject::connect(&instanceGuard, &SingleInstanceGuard::activateRequested,
                     &win, &MainWindow::bringToFront);

    if (!startMinimized) {
        win.show();
    }
    return app.exec();
}
