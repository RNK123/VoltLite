#include "ui/VoltDialogs.h"
#include "protocol/DeviceManager.h"
#include "protocol/PhoneSyncClient.h"
#include "ui/UiHelpers.h"

#include <QApplication>
#include <QCheckBox>
#include <QClipboard>
#include <QDialog>
#include <QFile>
#include <QFileDialog>
#include <QHBoxLayout>
#include <QLabel>
#include <QLineEdit>
#include <QPointer>
#include <QPushButton>
#include <QSet>
#include <QSignalBlocker>
#include <QTimer>
#include <QVBoxLayout>
#include <memory>

namespace VoltDialogs {

namespace {

constexpr int kPrivacyDialogWidth = 420;
constexpr int kPrivacyDialogHeight = 320;
constexpr int kSyncDialogWidth = 460;
constexpr int kSyncDialogHeight = 420;
constexpr int kDialogSpacing = 12;
constexpr int kAutoRescanIntervalMs = 3000;

void startPhoneImport(DeviceManager* manager,
                      QDialog* dlg,
                      QLabel* statusLbl,
                      QPushButton* triggerBtn,
                      const QString& hostPort,
                      const QString& pendingText) {
    QPointer<QDialog> safeDlg(dlg);
    QPointer<QLabel> safeStatus(statusLbl);
    QPointer<QPushButton> safeBtn(triggerBtn);
    if (!safeDlg) return;

    if (safeBtn) safeBtn->setEnabled(false);
    if (safeStatus && !pendingText.isEmpty()) safeStatus->setText(pendingText);

    PhoneSyncClient::fetchDevicesFromPhone(
        safeDlg,
        hostPort,
        [manager, safeDlg, safeStatus, safeBtn](bool ok, const QList<DeviceConfig>& devices, const QString& err) {
            if (safeBtn) safeBtn->setEnabled(true);
            if (ok) {
                manager->importSyncedDevices(devices);
                if (safeDlg) safeDlg->accept();
            } else if (safeStatus) {
                safeStatus->setText(QStringLiteral("Erreur : ") + err);
            }
        });
}

void tryImportJsonPayload(DeviceManager* manager,
                          QDialog* dlg,
                          QLabel* statusLbl,
                          const QByteArray& bytes,
                          const QString& errorMessage) {
    QList<DeviceConfig> parsed;
    if (PhoneSyncClient::parseSyncPayload(bytes, parsed)) {
        manager->importSyncedDevices(parsed);
        dlg->accept();
    } else {
        statusLbl->setText(errorMessage);
    }
}

} // namespace

void showPrivacyDialog(QWidget* parent,
                       DeviceManager* manager,
                       bool keepAlive,
                       const std::function<void(bool)>& onKeepAliveToggled,
                       const std::function<void()>& onLocalModeChanged) {
    QDialog dlg(parent);
    dlg.setWindowTitle(QStringLiteral("Confidentialité & Réseau"));
    dlg.resize(kPrivacyDialogWidth, kPrivacyDialogHeight);
    auto* lay = new QVBoxLayout(&dlg);
    lay->setSpacing(kDialogSpacing);

    auto* chkLocal = new QCheckBox(QStringLiteral("Mode 100 % Local (recommandé)"));
    chkLocal->setChecked(manager->localOnlyMode());
    QObject::connect(chkLocal, &QCheckBox::toggled, &dlg, [manager, onLocalModeChanged](bool on) {
        manager->setLocalOnlyMode(on);
        if (onLocalModeChanged) onLocalModeChanged();
    });
    lay->addWidget(chkLocal);
    lay->addWidget(VoltUi::makeLabel(
        QStringLiteral("Aucune donnée ni requête n'est envoyée vers le cloud Tuya lorsque le Mode 100 % Local est activé."),
        QStringLiteral("Muted"), Qt::AlignLeft | Qt::AlignVCenter, true));

    auto* chkKeepAlive = new QCheckBox(QStringLiteral("Réactivité max (keep-alive)"));
    chkKeepAlive->setChecked(keepAlive);
    QObject::connect(chkKeepAlive, &QCheckBox::toggled, &dlg, [onKeepAliveToggled](bool on) {
        if (onKeepAliveToggled) onKeepAliveToggled(on);
    });
    QObject::connect(manager, &DeviceManager::keepAliveChanged, &dlg, [chkKeepAlive](bool on) {
        if (chkKeepAlive->isChecked() != on) {
            const QSignalBlocker blocker(chkKeepAlive);
            chkKeepAlive->setChecked(on);
        }
    });
    lay->addWidget(chkKeepAlive);
    lay->addWidget(VoltUi::makeLabel(
        QStringLiteral("Maintient vos appareils prêts pour une réponse quasi instantanée tant que la fenêtre VoltLite "
                       "est active. Les connexions sont libérées immédiatement dès que la fenêtre perd le focus ou "
                       "passe dans la barre des tâches."),
        QStringLiteral("Muted"), Qt::AlignLeft | Qt::AlignVCenter, true));

    auto* rescanBtn = new QPushButton(QStringLiteral("Rescanner le réseau local"));
    rescanBtn->setObjectName(QStringLiteral("PrimaryCyan"));
    QObject::connect(rescanBtn, &QPushButton::clicked, &dlg, [manager, &dlg]() {
        manager->rescanAndHealAll();
        dlg.accept();
    });
    lay->addWidget(rescanBtn);

    if (manager->hasCloudToken()) {
        auto* clearBtn = new QPushButton(QStringLiteral("Effacer la session Cloud Smart Life"));
        clearBtn->setObjectName(QStringLiteral("DangerBtn"));
        QObject::connect(clearBtn, &QPushButton::clicked, &dlg, [manager, &dlg]() {
            manager->clearCloudToken();
            dlg.accept();
        });
        lay->addWidget(clearBtn);
    }

    lay->addStretch();
    dlg.exec();
}

void showSyncDialog(QWidget* parent, DeviceManager* manager) {
    QDialog dlg(parent);
    dlg.setWindowTitle(QStringLiteral("Synchro VoltLite Mobile (Wi-Fi)"));
    dlg.resize(kSyncDialogWidth, kSyncDialogHeight);
    auto* lay = new QVBoxLayout(&dlg);
    lay->setSpacing(kDialogSpacing);

    lay->addWidget(VoltUi::makeLabel(
        QStringLiteral("Ouvrez VoltLite sur votre téléphone et appuyez sur l'icône Synchro (en haut à droite). "
                       "La détection sur le réseau Wi-Fi est automatique :"),
        QStringLiteral("Muted"), Qt::AlignLeft | Qt::AlignVCenter, true));

    auto* statusLbl = VoltUi::makeLabel(
        QStringLiteral("Recherche de votre téléphone sur le Wi-Fi…"),
        QStringLiteral("Muted"), Qt::AlignLeft | Qt::AlignVCenter, true);
    lay->addWidget(statusLbl);

    auto* foundContainer = new QWidget;
    auto* foundLay = new QVBoxLayout(foundContainer);
    foundLay->setContentsMargins(0, 0, 0, 0);
    foundLay->setSpacing(8);
    lay->addWidget(foundContainer);

    auto scanning = std::make_shared<bool>(false);
    auto scanGen = std::make_shared<int>(0);
    auto runDiscovery = [manager, &dlg, foundLay, statusLbl, scanning, scanGen]() {
        *scanning = true;
        const int myGen = ++(*scanGen);
        auto seenIps = std::make_shared<QSet<QString>>();
        VoltUi::clearLayout(foundLay);
        statusLbl->setText(QStringLiteral("Recherche de votre téléphone sur le Wi-Fi…"));

        PhoneSyncClient::discoverPhonesIncremental(
            &dlg,
            [manager, &dlg, foundLay, statusLbl, seenIps, scanGen, myGen](const DiscoveredSyncPhone& phone) {
                if (*scanGen != myGen || seenIps->contains(phone.ip)) return;
                seenIps->insert(phone.ip);
                statusLbl->setText(QStringLiteral("%1 téléphone(s) détecté(s) :").arg(seenIps->size()));

                const QString label = QStringLiteral("Importer depuis %1 (%2 appareil%3)")
                    .arg(phone.ip)
                    .arg(phone.deviceCount)
                    .arg(phone.deviceCount > 1 ? QStringLiteral("s") : QString());
                auto* btn = new QPushButton(label);
                btn->setObjectName(QStringLiteral("PrimaryAmber"));
                const QString hostPort = QStringLiteral("%1:%2").arg(phone.ip).arg(phone.port);
                QObject::connect(btn, &QPushButton::clicked, &dlg, [manager, &dlg, statusLbl, btn, hostPort]() {
                    startPhoneImport(manager, &dlg, statusLbl, btn, hostPort, QStringLiteral("Importation en cours…"));
                });
                foundLay->addWidget(btn);
            },
            [statusLbl, seenIps, scanning, scanGen, myGen]() {
                if (*scanGen != myGen) return;
                *scanning = false;
                if (seenIps->isEmpty()) {
                    statusLbl->setText(QStringLiteral(
                        "Aucun téléphone détecté. Vérifiez que la fenêtre Synchro est ouverte sur VoltLite Mobile."));
                }
            });
    };

    auto* rescanBtn = new QPushButton(QStringLiteral("Relancer la détection Wi-Fi"));
    QObject::connect(rescanBtn, &QPushButton::clicked, &dlg, runDiscovery);
    lay->addWidget(rescanBtn);

    auto* autoTimer = new QTimer(&dlg);
    autoTimer->setInterval(kAutoRescanIntervalMs);
    QObject::connect(autoTimer, &QTimer::timeout, &dlg, [foundLay, runDiscovery, scanning]() {
        if (!*scanning && foundLay->count() == 0) {
            runDiscovery();
        }
    });
    autoTimer->start();
    runDiscovery();

    auto* manualRow = new QHBoxLayout;
    auto* hostEdit = new QLineEdit;
    hostEdit->setPlaceholderText(QStringLiteral("IP manuelle (ex: 192.168.1.25:47832)"));
    auto* manualBtn = new QPushButton(QStringLiteral("Importer"));
    QObject::connect(manualBtn, &QPushButton::clicked, &dlg, [manager, &dlg, hostEdit, statusLbl, manualBtn]() {
        const QString host = hostEdit->text().trimmed();
        if (host.isEmpty()) return;
        startPhoneImport(manager, &dlg, statusLbl, manualBtn, host, QString());
    });
    manualRow->addWidget(hostEdit, 1);
    manualRow->addWidget(manualBtn);
    lay->addLayout(manualRow);

    auto* clipBtn = new QPushButton(QStringLiteral("Importer depuis le presse-papiers (JSON)"));
    QObject::connect(clipBtn, &QPushButton::clicked, &dlg, [manager, &dlg, statusLbl]() {
        tryImportJsonPayload(
            manager, &dlg, statusLbl,
            QApplication::clipboard()->text().toUtf8(),
            QStringLiteral("Le presse-papiers ne contient pas de config VoltLite valide."));
    });
    lay->addWidget(clipBtn);

    auto* fileRow = new QHBoxLayout;
    auto* impFileBtn = new QPushButton(QStringLiteral("Importer fichier JSON"));
    QObject::connect(impFileBtn, &QPushButton::clicked, &dlg, [manager, &dlg, statusLbl]() {
        const QString path = QFileDialog::getOpenFileName(
            &dlg, QStringLiteral("Importer config VoltLite"), {}, QStringLiteral("JSON (*.json)"));
        if (path.isEmpty()) return;
        QFile f(path);
        if (f.open(QIODevice::ReadOnly)) {
            tryImportJsonPayload(manager, &dlg, statusLbl, f.readAll(), QStringLiteral("Fichier JSON invalide."));
        }
    });
    auto* expFileBtn = new QPushButton(QStringLiteral("Exporter JSON"));
    QObject::connect(expFileBtn, &QPushButton::clicked, &dlg, [manager, &dlg]() {
        const QString path = QFileDialog::getSaveFileName(
            &dlg, QStringLiteral("Exporter config VoltLite"),
            QStringLiteral("voltlite-devices.json"), QStringLiteral("JSON (*.json)"));
        if (path.isEmpty()) return;
        QFile f(path);
        if (f.open(QIODevice::WriteOnly)) {
            f.write(manager->exportDevicesJson());
        }
    });
    fileRow->addWidget(impFileBtn);
    fileRow->addWidget(expFileBtn);
    lay->addLayout(fileRow);
    lay->addStretch();

    dlg.exec();
}

} // namespace VoltDialogs
