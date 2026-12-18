#pragma once

#include "model/DeviceModels.h"
#include <QDialog>
#include <optional>

class DeviceManager;
class QCheckBox;
class QComboBox;
class QLabel;
class QLineEdit;
class QListWidget;
class QPushButton;
class QTabWidget;
class QTimer;

class AddDeviceDialog : public QDialog {
    Q_OBJECT
public:
    explicit AddDeviceDialog(DeviceManager* manager,
                             const std::optional<DeviceConfig>& existing = std::nullopt,
                             QWidget* parent = nullptr);
    ~AddDeviceDialog() override;

private:
    void setupImportTab(QTabWidget* tabs);
    void setupScanTab(QTabWidget* tabs);
    void setupManualTab(QTabWidget* tabs, const std::optional<DeviceConfig>& existing);
    void updateShutterFieldsVisibility();
    void stopScanIfRunning();
    void onSaveClicked();
    void renderQrCode(const QString& data);
    void pollQrStatus();

    DeviceManager* m_manager = nullptr;
    std::optional<DeviceConfig> m_existing;

    // QR import
    QLineEdit* m_userCodeEdit = nullptr;
    QLabel* m_qrImageLabel = nullptr;
    QLabel* m_qrStatusLabel = nullptr;
    QPushButton* m_genQrBtn = nullptr;
    QTimer* m_pollTimer = nullptr;
    QString m_qrToken;
    QString m_lastQrData;
    bool m_qrPollInFlight = false;

    // Tuya IoT
    QComboBox* m_regionCombo = nullptr;
    QLineEdit* m_accessIdEdit = nullptr;
    QLineEdit* m_accessSecretEdit = nullptr;
    QLineEdit* m_tuyaDevIdEdit = nullptr;
    QLabel* m_tuyaStatusLabel = nullptr;

    // LAN scan
    QListWidget* m_scanList = nullptr;
    QPushButton* m_scanBtn = nullptr;
    bool m_scanning = false;

    // Manual form
    QTabWidget* m_tabs = nullptr;
    QLineEdit* m_nameEdit = nullptr;
    QLineEdit* m_roomEdit = nullptr;
    QComboBox* m_typeCombo = nullptr;
    QLineEdit* m_ipEdit = nullptr;
    QLineEdit* m_devIdEdit = nullptr;
    QLineEdit* m_localKeyEdit = nullptr;
    QComboBox* m_protoCombo = nullptr;
    QComboBox* m_shutterPresetCombo = nullptr;
    QCheckBox* m_shutterPosCheck = nullptr;
    QLabel* m_formErrorLabel = nullptr;
};
