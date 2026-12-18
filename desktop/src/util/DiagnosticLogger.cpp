#include "util/DiagnosticLogger.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QStandardPaths>
#include <QTextStream>
#include <QtGlobal>

#include <cstdio>
#include <cstdlib>
#include <exception>
#include <mutex>

namespace DiagnosticLogger {
namespace {

std::mutex g_mutex;
QString g_logPath;
qint64 g_maxBytes = 128 * 1024;
QtMessageHandler g_prevQtHandler = nullptr;
std::terminate_handler g_prevTerminate = nullptr;
bool g_installed = false;

void writeLineLocked(const QString& path, qint64 maxBytes, const QString& level, const QString& tag, const QString& msg) {
    if (path.isEmpty()) return;
    const QFileInfo fi(path);
    QDir().mkpath(fi.absolutePath());

    if (fi.exists() && fi.size() >= maxBytes) {
        const QString backup = path + QStringLiteral(".1");
        QFile::remove(backup);
        QFile::rename(path, backup);
    }

    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text)) {
        return;
    }
    QString clean = msg;
    clean.replace(QLatin1Char('\r'), QLatin1Char(' '));
    clean.replace(QLatin1Char('\n'), QLatin1Char(' '));
    const QString ts = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
    QTextStream out(&file);
    out << '[' << ts << "] " << level << " [" << tag << "] " << clean << '\n';
    out.flush();
}

void qtMessageHandler(QtMsgType type, const QMessageLogContext& ctx, const QString& msg) {
    if (type == QtWarningMsg || type == QtCriticalMsg || type == QtFatalMsg) {
        const QString level = (type == QtWarningMsg)
            ? QStringLiteral("WARN")
            : (type == QtCriticalMsg ? QStringLiteral("ERROR") : QStringLiteral("FATAL"));
        const QString tag = (ctx.category && ctx.category[0] != '\0')
            ? QString::fromUtf8(ctx.category)
            : QStringLiteral("qt");
        {
            std::lock_guard<std::mutex> lock(g_mutex);
            writeLineLocked(g_logPath, g_maxBytes, level, tag, msg);
        }
    }
    if (g_prevQtHandler) {
        g_prevQtHandler(type, ctx, msg);
    }
}

void terminateHandler() {
    QString detail = QStringLiteral("std::terminate called");
    if (auto eptr = std::current_exception()) {
        try {
            std::rethrow_exception(eptr);
        } catch (const std::exception& ex) {
            detail = QStringLiteral("Uncaught exception: %1").arg(QString::fromUtf8(ex.what()));
        } catch (...) {
            detail = QStringLiteral("Uncaught non-std exception");
        }
    }
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        writeLineLocked(g_logPath, g_maxBytes, QStringLiteral("FATAL"), QStringLiteral("terminate"), detail);
    }
    if (g_prevTerminate) {
        g_prevTerminate();
    }
    std::abort();
}

} // namespace

QString defaultLogPath() {
    QString dir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    if (dir.isEmpty()) {
        dir = QDir::homePath() + QStringLiteral("/.local/share/VoltLite");
    }
    return QDir(dir).filePath(QStringLiteral("diagnostics.log"));
}

void install(const QString& customLogPath, qint64 maxBytes) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_logPath = customLogPath.isEmpty() ? defaultLogPath() : customLogPath;
    g_maxBytes = maxBytes > 256 ? maxBytes : 128 * 1024;
    if (!g_installed) {
        g_prevQtHandler = qInstallMessageHandler(qtMessageHandler);
        g_prevTerminate = std::set_terminate(terminateHandler);
        g_installed = true;
    }
}

void uninstall() {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_installed) {
        qInstallMessageHandler(g_prevQtHandler);
        std::set_terminate(g_prevTerminate);
        g_prevQtHandler = nullptr;
        g_prevTerminate = nullptr;
        g_installed = false;
    }
    g_logPath.clear();
}

void record(const QString& level, const QString& tag, const QString& message) {
    std::lock_guard<std::mutex> lock(g_mutex);
    const QString path = g_logPath.isEmpty() ? defaultLogPath() : g_logPath;
    writeLineLocked(path, g_maxBytes, level, tag, message);
}

QStringList readRecent(int maxLines, const QString& customLogPath) {
    QString path;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        path = !customLogPath.isEmpty() ? customLogPath : (g_logPath.isEmpty() ? defaultLogPath() : g_logPath);
    }
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        return {};
    }
    QStringList lines;
    QTextStream in(&file);
    while (!in.atEnd()) {
        lines.append(in.readLine());
    }
    if (maxLines > 0 && lines.size() > maxLines) {
        return lines.mid(lines.size() - maxLines);
    }
    return lines;
}

} // namespace DiagnosticLogger
