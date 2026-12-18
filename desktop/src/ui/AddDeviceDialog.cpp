#include "ui/AddDeviceDialog.h"
#include "protocol/DeviceManager.h"
#include "ui/UiHelpers.h"

#include <QCheckBox>
#include <QComboBox>
#include <QImage>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QPainter>
#include <QPixmap>
#include <QPointer>
#include <QPushButton>
#include <QTabWidget>
#include <QTimer>
#include <QUuid>
#include <QVBoxLayout>
#include <qrencode.h>
#include <utility>

namespace {

constexpr int kDialogWidth = 500;
constexpr int kDialogHeight = 620;
constexpr int kTabSpacing = 10;
constexpr int kQrPollIntervalMs = 1500;
constexpr int kQrModuleScale = 6;
constexpr int kQrMarginPx = 12;
constexpr int kDefaultProtoIndex = static_cast<int>(TuyaProtocolVersion::V3_3);

enum ScanRole : int {
    RoleGwId = Qt::UserRole,
    RoleIp = Qt::UserRole + 1,
    RoleVersion = Qt::UserRole + 2
};

QString scanButtonIdleText() {
    return QStringLiteral("Scanner le Wi-Fi (UDP 6666/6667)");
}

QLineEdit* makeLineEdit(const QString& placeholder,
                        const QString& text = {},
                        QLineEdit::EchoMode echoMode = QLineEdit::Normal) {
    auto* edit = new QLineEdit(text);
    edit->setPlaceholderText(placeholder);
    if (echoMode != QLineEdit::Normal) edit->setEchoMode(echoMode);
    return edit;
}

void applyShutterPreset(DeviceConfig& cfg, QStringView preset) {
    const bool is123 = (preset == QLatin1StringView("123"));
    const bool isOnOff = (preset == QLatin1StringView("onoff"));
    cfg.shutterUseOnOff = isOnOff;
    cfg.shutterOpenValue = is123 ? QStringLiteral("1") : (isOnOff ? QStringLiteral("on") : QStringLiteral("open"));
    cfg.shutterCloseValue = is123 ? QStringLiteral("2") : (isOnOff ? QStringLiteral("off") : QStringLiteral("close"));
    cfg.shutterStopValue = is123 ? QStringLiteral("3") : QStringLiteral("stop");
}

QList<ChannelConfig> defaultChannelsFor(DeviceType type) {
    const int count = (type == DeviceType::PowerStrip) ? 4 : (type == DeviceType::WallSwitch ? 2 : 1);
    QList<ChannelConfig> out;
    out.reserve(count);
    for (int i = 1; i <= count; ++i) {
        out.append(ChannelConfig{i, QStringLiteral("Canal %1").arg(i), QStringLiteral("switch_%1").arg(i)});
    }
    return out;
}

} // namespace

AddDeviceDialog::AddDeviceDialog(DeviceManager* manager, const std::optional<DeviceConfig>& existing, QWidget* parent)
    : QDialog(parent), m_manager(manager), m_existing(existing) {
    setWindowTitle(existing ? QStringLiteral("Modifier l'appareil") : QStringLiteral("Ajouter un appareil"));
    resize(kDialogWidth, kDialogHeight);

    auto* root = new QVBoxLayout(this);
    root->setContentsMargins(16, 16, 16, 16);
    root->setSpacing(12);

    m_tabs = new QTabWidget(this);
    if (!existing.has_value()) {
        setupImportTab(m_tabs);
        setupScanTab(m_tabs);
    }
    setupManualTab(m_tabs, existing);
    root->addWidget(m_tabs);

    if (!existing.has_value()) {
        connect(m_manager, &DeviceManager::lanDeviceDiscovered, this, [this](const DiscoveredTuyaDevice& dev) {
            if (!m_scanList) return;
            for (int i = 0; i < m_scanList->count(); ++i) {
                if (m_scanList->item(i)->data(RoleGwId).toString() == dev.gwId) return;
            }
            auto* item = new QListWidgetItem(
                QStringLiteral("%1  •  ID: %2  •  v%3").arg(dev.ip, dev.gwId, dev.version));
            item->setData(RoleGwId, dev.gwId);
            item->setData(RoleIp, dev.ip);
            item->setData(RoleVersion, dev.version);
            m_scanList->addItem(item);
        });
    }
}

AddDeviceDialog::~AddDeviceDialog() {
    stopScanIfRunning();
}

void AddDeviceDialog::stopScanIfRunning() {
    if (!m_scanning) return;
    m_scanning = false;
    m_manager->stopLanScan();
    if (m_scanBtn) {
        m_scanBtn->setText(scanButtonIdleText());
    }
}

void AddDeviceDialog::setupImportTab(QTabWidget* tabs) {
    auto* page = new QWidget;
    auto* lay = new QVBoxLayout(page);
    lay->setSpacing(kTabSpacing);

    lay->addWidget(VoltUi::makeLabel(
        QStringLiteral("1. Ouvrez Smart Life / Tuya Smart → Moi → Paramètres → Compte et sécurité → Code utilisateur.\n"
                       "2. Collez votre Code utilisateur ci-dessous et scannez le QR Code affiché à l'écran."),
        QStringLiteral("Muted"), Qt::AlignLeft | Qt::AlignVCenter, true));

    m_userCodeEdit = makeLineEdit(QStringLiteral("Code utilisateur Smart Life"));
    lay->addWidget(m_userCodeEdit);

    m_genQrBtn = new QPushButton(QStringLiteral("Générer le QR Code"));
    m_genQrBtn->setObjectName(QStringLiteral("PrimaryAmber"));
    lay->addWidget(m_genQrBtn);

    m_qrImageLabel = new QLabel;
    m_qrImageLabel->setAlignment(Qt::AlignCenter);
    m_qrImageLabel->hide();
    lay->addWidget(m_qrImageLabel);

    m_qrStatusLabel = VoltUi::makeLabel(QString(), QStringLiteral("Muted"), Qt::AlignLeft | Qt::AlignVCenter, true);
    lay->addWidget(m_qrStatusLabel);

    connect(m_genQrBtn, &QPushButton::clicked, this, [this]() {
        const QString code = m_userCodeEdit->text().trimmed();
        if (code.isEmpty()) return;
        m_genQrBtn->setEnabled(false);
        m_qrStatusLabel->setText(QStringLiteral("Génération du QR Code…"));
        QPointer<AddDeviceDialog> guard(this);
        m_manager->importer()->requestQrToken(code, [this, guard](bool ok, const QString& res) {
            if (!guard) return;
            m_genQrBtn->setEnabled(true);
            if (!ok) {
                m_qrStatusLabel->setText(QStringLiteral("Erreur : ") + res);
                return;
            }
            m_qrToken = res;
            renderQrCode(QStringLiteral("tuyaSmart--qrLogin?token=") + res);
            m_qrStatusLabel->setText(QStringLiteral("Scannez ce QR Code avec Smart Life sur votre téléphone…"));
            if (!m_pollTimer) {
                m_pollTimer = new QTimer(this);
                m_pollTimer->setInterval(kQrPollIntervalMs);
                connect(m_pollTimer, &QTimer::timeout, this, &AddDeviceDialog::pollQrStatus);
            }
            m_qrPollInFlight = false;
            m_pollTimer->start();
        });
    });

    lay->addWidget(VoltUi::makeLabel(QStringLiteral("Ou via Tuya IoT OpenAPI (optionnel) :"), QStringLiteral("Muted")));

    m_regionCombo = new QComboBox;
    static constexpr std::pair<const char*, const char*> kRegions[] = {
        {"Europe (EU)", "https://openapi.tuyaeu.com"},
        {"Amériques (US)", "https://openapi.tuyaus.com"},
        {"Chine (CN)", "https://openapi.tuyacn.com"},
        {"Inde (IN)", "https://openapi.tuyain.com"}
    };
    for (const auto& [label, url] : kRegions) {
        m_regionCombo->addItem(QString::fromUtf8(label), QString::fromLatin1(url));
    }
    lay->addWidget(m_regionCombo);

    m_accessIdEdit = makeLineEdit(QStringLiteral("Access ID (Client ID)"));
    m_accessSecretEdit = makeLineEdit(QStringLiteral("Access Secret"), {}, QLineEdit::Password);
    m_tuyaDevIdEdit = makeLineEdit(QStringLiteral("Device ID"));
    lay->addWidget(m_accessIdEdit);
    lay->addWidget(m_accessSecretEdit);
    lay->addWidget(m_tuyaDevIdEdit);

    auto* apiBtn = new QPushButton(QStringLiteral("Importer via Tuya IoT"));
    lay->addWidget(apiBtn);
    m_tuyaStatusLabel = VoltUi::makeLabel(QString(), QStringLiteral("Muted"));
    lay->addWidget(m_tuyaStatusLabel);

    connect(apiBtn, &QPushButton::clicked, this, [this, apiBtn]() {
        apiBtn->setEnabled(false);
        m_tuyaStatusLabel->setText(QStringLiteral("Récupération…"));
        QPointer<AddDeviceDialog> guard(this);
        m_manager->importer()->fetchTuyaCloudDevice(
            m_regionCombo->currentData().toString(),
            m_accessIdEdit->text().trimmed(),
            m_accessSecretEdit->text().trimmed(),
            m_tuyaDevIdEdit->text().trimmed(),
            [this, guard, apiBtn](bool ok, const ImportedTuyaDeviceInfo& devInfo, const QString& err) {
                if (!guard) return;
                apiBtn->setEnabled(true);
                if (!ok) {
                    m_tuyaStatusLabel->setText(QStringLiteral("Erreur : ") + err);
                    return;
                }
                m_manager->importTuyaCloudDevice(devInfo);
                accept();
            });
    });

    lay->addStretch();
    tabs->addTab(page, QStringLiteral("Import"));
}

void AddDeviceDialog::renderQrCode(const QString& qrData) {
    if (qrData == m_lastQrData && !m_qrImageLabel->pixmap().isNull()) {
        m_qrImageLabel->show();
        return;
    }
    const QByteArray utf8 = qrData.toUtf8();
    QRcode* qr = QRcode_encodeString(utf8.constData(), 0, QR_ECLEVEL_M, QR_MODE_8, 1);
    if (!qr) return;

    const int size = qr->width * kQrModuleScale + kQrMarginPx * 2;
    QImage img(size, size, QImage::Format_RGB32);
    img.fill(Qt::white);

    QPainter painter(&img);
    painter.setPen(Qt::NoPen);
    painter.setBrush(Qt::black);
    for (int y = 0; y < qr->width; ++y) {
        const unsigned char* row = qr->data + y * qr->width;
        const int py = kQrMarginPx + y * kQrModuleScale;
        for (int x = 0; x < qr->width; ++x) {
            if (row[x] & 1U) {
                painter.drawRect(kQrMarginPx + x * kQrModuleScale, py, kQrModuleScale, kQrModuleScale);
            }
        }
    }
    painter.end();
    QRcode_free(qr);

    m_lastQrData = qrData;
    m_qrImageLabel->setPixmap(QPixmap::fromImage(img));
    m_qrImageLabel->show();
}

void AddDeviceDialog::pollQrStatus() {
    if (m_qrToken.isEmpty() || m_qrPollInFlight) return;
    m_qrPollInFlight = true;
    QPointer<AddDeviceDialog> guard(this);
    m_manager->importer()->pollLoginResult(
        m_qrToken,
        m_userCodeEdit->text().trimmed(),
        [this, guard](bool ok, std::optional<SmartLifeTokenInfo> tok, const QString&) {
            if (!guard) return;
            m_qrPollInFlight = false;
            if (!ok || !tok.has_value()) return;
            if (m_pollTimer) m_pollTimer->stop();
            m_qrToken.clear();
            m_qrStatusLabel->setText(QStringLiteral("Connexion réussie ! Importation des appareils…"));
            const SmartLifeTokenInfo token = *tok;
            m_manager->importer()->fetchAllDevices(
                token,
                [this, guard, token](bool devOk, const QList<SmartLifeImportedDevice>& list, const QString& err) {
                    if (!guard) return;
                    if (!devOk) {
                        m_qrStatusLabel->setText(QStringLiteral("Erreur : ") + err);
                        return;
                    }
                    if (list.isEmpty()) {
                        m_qrStatusLabel->setText(QStringLiteral("Aucun appareil trouvé."));
                        return;
                    }
                    m_manager->importSmartLifeDevices(token, list);
                    accept();
                });
        });
}

void AddDeviceDialog::setupScanTab(QTabWidget* tabs) {
    auto* page = new QWidget;
    auto* lay = new QVBoxLayout(page);
    lay->setSpacing(kTabSpacing);

    m_scanBtn = new QPushButton(scanButtonIdleText());
    m_scanBtn->setObjectName(QStringLiteral("PrimaryCyan"));
    lay->addWidget(m_scanBtn);

    m_scanList = new QListWidget;
    m_scanList->setObjectName(QStringLiteral("ScanList"));
    lay->addWidget(m_scanList, 1);

    connect(m_scanBtn, &QPushButton::clicked, this, [this]() {
        if (m_scanning) {
            stopScanIfRunning();
        } else {
            m_scanList->clear();
            m_scanning = true;
            m_manager->startLanScan();
            m_scanBtn->setText(QStringLiteral("Arrêter le scan"));
        }
    });

    connect(m_scanList, &QListWidget::itemClicked, this, [this](QListWidgetItem* item) {
        if (!item) return;
        m_devIdEdit->setText(item->data(RoleGwId).toString());
        m_ipEdit->setText(item->data(RoleIp).toString());
        const TuyaProtocolVersion proto = protocolFromCode(item->data(RoleVersion).toString());
        m_protoCombo->setCurrentIndex(static_cast<int>(proto));
        if (m_nameEdit->text().isEmpty()) {
            m_nameEdit->setText(QStringLiteral("Appareil ") + m_ipEdit->text().section(QLatin1Char('.'), -1));
        }
        stopScanIfRunning();
        m_tabs->setCurrentIndex(m_tabs->count() - 1);
    });

    tabs->addTab(page, QStringLiteral("Scan Wi-Fi"));
}

void AddDeviceDialog::updateShutterFieldsVisibility() {
    const bool isShutter = (static_cast<DeviceType>(m_typeCombo->currentData().toInt()) == DeviceType::RollerShutter);
    m_shutterPresetCombo->setVisible(isShutter);
    m_shutterPosCheck->setVisible(isShutter);
}

void AddDeviceDialog::setupManualTab(QTabWidget* tabs, const std::optional<DeviceConfig>& existing) {
    auto* page = new QWidget;
    auto* lay = new QVBoxLayout(page);
    lay->setSpacing(kTabSpacing);

    m_nameEdit = makeLineEdit(QStringLiteral("Nom (ex: Volet Salon)"), existing ? existing->name : QString());
    m_roomEdit = makeLineEdit(QStringLiteral("Pièce (ex: Salon)"),
                              existing ? existing->room : QStringLiteral("Salon"));

    m_typeCombo = new QComboBox;
    m_typeCombo->addItem(QStringLiteral("Prise connectée"), static_cast<int>(DeviceType::SmartPlug));
    m_typeCombo->addItem(QStringLiteral("Multiprise (4)"), static_cast<int>(DeviceType::PowerStrip));
    m_typeCombo->addItem(QStringLiteral("Interrupteur (2)"), static_cast<int>(DeviceType::WallSwitch));
    m_typeCombo->addItem(QStringLiteral("Volet roulant"), static_cast<int>(DeviceType::RollerShutter));
    if (existing) m_typeCombo->setCurrentIndex(static_cast<int>(existing->type));

    m_ipEdit = makeLineEdit(QStringLiteral("Adresse IP locale (optionnel — détection auto)"),
                            existing ? existing->ip : QString());
    m_devIdEdit = makeLineEdit(QStringLiteral("Device ID (gwId)"), existing ? existing->deviceId : QString());
    m_localKeyEdit = makeLineEdit(QStringLiteral("Local Key (optionnel si importé via Smart Life)"),
                                  existing ? existing->localKey : QString());

    m_protoCombo = new QComboBox;
    m_protoCombo->addItem(QStringLiteral("Protocole 3.1"), static_cast<int>(TuyaProtocolVersion::V3_1));
    m_protoCombo->addItem(QStringLiteral("Protocole 3.3"), static_cast<int>(TuyaProtocolVersion::V3_3));
    m_protoCombo->addItem(QStringLiteral("Protocole 3.4"), static_cast<int>(TuyaProtocolVersion::V3_4));
    m_protoCombo->setCurrentIndex(existing ? static_cast<int>(existing->protocolVersion) : kDefaultProtoIndex);

    m_shutterPresetCombo = new QComboBox;
    m_shutterPresetCombo->addItem(QStringLiteral("Volet : open / stop / close"), QStringLiteral("open"));
    m_shutterPresetCombo->addItem(QStringLiteral("Volet : on / stop / off"), QStringLiteral("onoff"));
    m_shutterPresetCombo->addItem(QStringLiteral("Volet : 1 / 3 / 2 (Tuya v3.1)"), QStringLiteral("123"));
    if (existing) {
        if (existing->shutterOpenValue == QLatin1StringView("1")) m_shutterPresetCombo->setCurrentIndex(2);
        else if (existing->shutterUseOnOff) m_shutterPresetCombo->setCurrentIndex(1);
    }

    m_shutterPosCheck = new QCheckBox(QStringLiteral("Volet avec pourcentage (0–100 %)"));
    m_shutterPosCheck->setChecked(existing ? existing->shutterSupportsPosition : false);

    updateShutterFieldsVisibility();
    connect(m_typeCombo, &QComboBox::currentIndexChanged, this, [this](int) {
        updateShutterFieldsVisibility();
    });

    m_formErrorLabel = VoltUi::makeLabel(QString(), QStringLiteral("FormError"));

    auto* saveBtn = new QPushButton(QStringLiteral("Enregistrer"));
    saveBtn->setObjectName(QStringLiteral("PrimaryAmber"));
    connect(saveBtn, &QPushButton::clicked, this, &AddDeviceDialog::onSaveClicked);

    for (QWidget* field : QWidgetList{
             m_nameEdit, m_roomEdit, m_typeCombo, m_ipEdit, m_devIdEdit, m_localKeyEdit,
             m_protoCombo, m_shutterPresetCombo, m_shutterPosCheck, m_formErrorLabel, saveBtn}) {
        lay->addWidget(field);
    }
    lay->addStretch();
    tabs->addTab(page, QStringLiteral("Manuel"));
}

void AddDeviceDialog::onSaveClicked() {
    const QString name = m_nameEdit->text().trimmed();
    if (name.isEmpty()) {
        m_formErrorLabel->setText(QStringLiteral("Veuillez saisir un nom d'appareil."));
        return;
    }
    const QString devId = m_devIdEdit->text().trimmed();
    if (devId.isEmpty()) {
        m_formErrorLabel->setText(QStringLiteral("Le Device ID est requis."));
        return;
    }

    DeviceConfig cfg = m_existing.value_or(DeviceConfig{});
    if (cfg.id.isEmpty()) cfg.id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    cfg.name = name;
    const QString room = m_roomEdit->text().trimmed();
    cfg.room = room.isEmpty() ? QStringLiteral("Maison") : room;
    cfg.type = static_cast<DeviceType>(m_typeCombo->currentData().toInt());
    cfg.ip = m_ipEdit->text().trimmed();
    cfg.deviceId = devId;
    cfg.localKey = m_localKeyEdit->text().trimmed();
    cfg.protocolVersion = static_cast<TuyaProtocolVersion>(m_protoCombo->currentData().toInt());

    applyShutterPreset(cfg, m_shutterPresetCombo->currentData().toString());
    cfg.shutterSupportsPosition = m_shutterPosCheck->isChecked();

    if (cfg.type == DeviceType::RollerShutter) {
        cfg.channels.clear();
    } else if (cfg.channels.isEmpty()) {
        cfg.channels = defaultChannelsFor(cfg.type);
    }

    m_manager->addOrUpdateDevice(cfg);
    accept();
}
