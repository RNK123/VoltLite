#pragma once

#include <QString>
#include <QStringList>

namespace DiagnosticLogger {

QString defaultLogPath();
void install(const QString& customLogPath = QString(), qint64 maxBytes = 128 * 1024);
void uninstall();
void record(const QString& level, const QString& tag, const QString& message);
QStringList readRecent(int maxLines = 50, const QString& customLogPath = QString());

} // namespace DiagnosticLogger
