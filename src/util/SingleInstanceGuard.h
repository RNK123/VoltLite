#pragma once

#include <QLocalServer>
#include <QObject>
#include <QString>

class SingleInstanceGuard : public QObject {
    Q_OBJECT
public:
    explicit SingleInstanceGuard(QString key = defaultKey(), QObject* parent = nullptr);
    ~SingleInstanceGuard() override;

    static QString defaultKey();

    bool tryActivateExisting(int timeoutMs = 250);
    bool listen();

signals:
    void activateRequested();

private:
    QString m_key;
    QLocalServer m_server;
};
