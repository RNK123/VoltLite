#include "util/SingleInstanceGuard.h"

#include <QLocalSocket>
#include <QTimer>

#ifdef Q_OS_UNIX
#include <unistd.h>
#endif

namespace {
constexpr int kIdleClientTimeoutMs = 1000;
constexpr qint64 kMaxCommandBytes = 64;
} // namespace

SingleInstanceGuard::SingleInstanceGuard(QString key, QObject* parent)
    : QObject(parent), m_key(std::move(key)) {}

SingleInstanceGuard::~SingleInstanceGuard() {
    if (m_server.isListening()) {
        m_server.close();
    }
}

QString SingleInstanceGuard::defaultKey() {
#ifdef Q_OS_UNIX
    return QStringLiteral("voltlite-desktop-%1").arg(static_cast<qulonglong>(::getuid()));
#else
    return QStringLiteral("voltlite-desktop");
#endif
}

bool SingleInstanceGuard::tryActivateExisting(int timeoutMs) {
    QLocalSocket sock;
    sock.connectToServer(m_key, QIODevice::WriteOnly);
    if (sock.state() == QLocalSocket::UnconnectedState &&
        sock.error() != QLocalSocket::UnknownSocketError) {
        return false;
    }
    if (sock.state() != QLocalSocket::ConnectedState && !sock.waitForConnected(timeoutMs)) {
        return false;
    }
    sock.write("SHOW\n", 5);
    sock.flush();
    sock.waitForBytesWritten(timeoutMs);
    sock.disconnectFromServer();
    return true;
}

bool SingleInstanceGuard::listen() {
    if (m_server.isListening()) {
        return true;
    }
    if (!m_server.listen(m_key)) {
        QLocalServer::removeServer(m_key);
        if (!m_server.listen(m_key)) {
            return false;
        }
    }
    m_server.disconnect(this);
    connect(&m_server, &QLocalServer::newConnection, this, [this]() {
        while (QLocalSocket* client = m_server.nextPendingConnection()) {
            QTimer::singleShot(kIdleClientTimeoutMs, client, &QLocalSocket::abort);
            connect(client, &QLocalSocket::readyRead, this, [this, client]() {
                const QByteArray data = client->read(kMaxCommandBytes);
                if (data.contains("SHOW")) {
                    emit activateRequested();
                }
                client->disconnectFromServer();
            });
            connect(client, &QLocalSocket::disconnected, client, &QLocalSocket::deleteLater);
        }
    });
    return true;
}
