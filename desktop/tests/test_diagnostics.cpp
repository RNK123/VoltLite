#include "util/DiagnosticLogger.h"

#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QtDebug>

#include <cstdio>
#include <cstdlib>

#define CHECK(cond)                                                                      \
    do {                                                                                 \
        if (!(cond)) {                                                                   \
            std::fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);        \
            std::exit(1);                                                                \
        }                                                                                \
    } while (0)

int main() {
    QTemporaryDir tmp;
    CHECK(tmp.isValid());
    const QString logFile = QDir(tmp.path()).filePath(QStringLiteral("diagnostics.log"));

    DiagnosticLogger::install(logFile, 512);
    DiagnosticLogger::record(QStringLiteral("ERROR"), QStringLiteral("protocol"), QStringLiteral("line1\nline2"));
    qWarning() << "qt_warning_captured";

    const QStringList lines = DiagnosticLogger::readRecent(10, logFile);
    CHECK(lines.size() == 2);
    CHECK(lines[0].contains(QStringLiteral("ERROR [protocol] line1 line2")));
    CHECK(lines[1].contains(QStringLiteral("WARN")));
    CHECK(lines[1].contains(QStringLiteral("qt_warning_captured")));

    // Verify bounded rotation past maxBytes (512 bytes)
    DiagnosticLogger::record(QStringLiteral("ERROR"), QStringLiteral("rot"), QString(600, QLatin1Char('A')));
    DiagnosticLogger::record(QStringLiteral("ERROR"), QStringLiteral("post"), QStringLiteral("after_rotate"));
    CHECK(QFile::exists(logFile + QStringLiteral(".1")));
    const QStringList afterRot = DiagnosticLogger::readRecent(10, logFile);
    CHECK(afterRot.size() == 1);
    CHECK(afterRot[0].contains(QStringLiteral("after_rotate")));

    DiagnosticLogger::uninstall();
    std::printf("DiagnosticLogger tests passed!\n");
    return 0;
}
