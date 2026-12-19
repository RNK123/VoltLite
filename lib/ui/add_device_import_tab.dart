import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../platform/volt_platform.dart';
import '../protocol/smart_life_importer.dart';
import '../protocol/tuya_cloud_importer.dart';
import '../viewmodel/main_viewmodel.dart';
import 'theme/volt_theme.dart';

class AddDeviceImportTab extends StatefulWidget {
  const AddDeviceImportTab({
    super.key,
    required this.viewModel,
    required this.onDone,
  });

  final MainViewModel viewModel;
  final VoidCallback onDone;

  @override
  State<AddDeviceImportTab> createState() => _AddDeviceImportTabState();
}

class _AddDeviceImportTabState extends State<AddDeviceImportTab> {
  int _subTab = 0; // 0 = Smart Life QR, 1 = Tuya IoT API

  // Smart Life QR state
  CompanionApp _companionApp = CompanionApp.smartLife;
  final _userCodeCtrl = TextEditingController();
  String? _qrToken;
  String? _statusMsg;
  String? _errorMsg;
  bool _loading = false;
  bool _pollInFlight = false;
  Timer? _pollTimer;

  // Tuya IoT API state
  TuyaCloudRegion _region = TuyaCloudRegion.eu;
  final _accessIdCtrl = TextEditingController();
  final _accessSecretCtrl = TextEditingController();
  final _deviceIdCtrl = TextEditingController();
  bool _cloudLoading = false;
  String? _cloudError;

  @override
  void initState() {
    super.initState();
    widget.viewModel.platform.detectPreferredCompanionApp().then((app) {
      if (mounted) setState(() => _companionApp = app);
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _userCodeCtrl.dispose();
    _accessIdCtrl.dispose();
    _accessSecretCtrl.dispose();
    _deviceIdCtrl.dispose();
    super.dispose();
  }

  Future<void> _generateQr() async {
    final code = _userCodeCtrl.text.trim();
    if (code.isEmpty) {
      setState(() => _errorMsg = 'Veuillez saisir votre Code utilisateur.');
      return;
    }
    _pollTimer?.cancel();
    _pollInFlight = false;
    setState(() {
      _loading = true;
      _errorMsg = null;
      _statusMsg = null;
      _qrToken = null;
    });
    try {
      final token = await SmartLifeImporter.requestQrToken(code);
      if (!mounted) return;
      setState(() {
        _qrToken = token;
        _loading = false;
        _statusMsg = 'En attente de validation dans ${_companionApp.displayName}…';
      });
      _startPolling(token, code);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMsg = '$e';
      });
    }
  }

  void _startPolling(String qrcode, String userCode) {
    _pollTimer?.cancel();
    _pollInFlight = false;
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (timer) async {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_pollInFlight) return;
      _pollInFlight = true;
      var postLogin = false;
      try {
        final tokenInfo =
            await SmartLifeImporter.pollLoginResult(qrcode, userCode);
        if (tokenInfo == null) return;
        timer.cancel();
        if (!mounted) return;
        postLogin = true;
        setState(() {
          _statusMsg = 'Connexion réussie ! Importation de vos appareils…';
          _loading = true;
        });
        final devices = await SmartLifeImporter.fetchAllDevices(tokenInfo);
        if (!mounted) return;
        if (devices.isEmpty) {
          setState(() {
            _loading = false;
            _errorMsg = 'Aucun appareil trouvé sur ce compte Smart Life.';
          });
          return;
        }
        await widget.viewModel.importDevicesFromSmartLife(tokenInfo, devices);
        if (mounted) widget.onDone();
      } catch (e) {
        if (postLogin) {
          timer.cancel();
        }
        if (!mounted) return;
        setState(() {
          if (postLogin) _loading = false;
          _errorMsg = '$e';
        });
      } finally {
        _pollInFlight = false;
      }
    });
  }

  Future<void> _importTuyaCloud() async {
    setState(() {
      _cloudLoading = true;
      _cloudError = null;
    });
    try {
      final info = await TuyaCloudImporter.fetchDeviceInfo(
        region: _region,
        accessId: _accessIdCtrl.text.trim(),
        accessSecret: _accessSecretCtrl.text.trim(),
        deviceId: _deviceIdCtrl.text.trim(),
      );
      widget.viewModel.importDeviceFromTuyaCloud(info);
      if (mounted) widget.onDone();
    } catch (e) {
      if (mounted) {
        setState(() {
          _cloudLoading = false;
          _cloudError = 'Erreur : $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appName = _companionApp.displayName;
    final qrContent = _qrToken != null ? 'tuyaSmart--qrLogin?token=$_qrToken' : null;
    final isDesktop = widget.viewModel.platform.isDesktop;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('QR Code (App)')),
                  ButtonSegment(value: 1, label: Text('Tuya IoT (API)')),
                ],
                selected: {_subTab},
                onSelectionChanged: (s) => setState(() => _subTab = s.first),
              ),
              const SizedBox(height: 16),
              if (_subTab == 0) ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: VoltColors.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: VoltColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Importer depuis $appName',
                        style: const TextStyle(
                          color: VoltColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '1. Ouvrez $appName → Moi → ⚙ Paramètres → Compte et sécurité → Code utilisateur.\n'
                        '2. Collez votre Code utilisateur ci-dessous et générez le QR Code.',
                        style: const TextStyle(
                          color: VoltColors.textSecondary,
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _userCodeCtrl,
                        decoration: InputDecoration(
                          labelText: 'Code utilisateur $appName',
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _loading ? null : _generateQr,
                        icon: _loading
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.qr_code_rounded, size: 18),
                        label: Text(
                          _loading
                              ? 'Importation en cours…'
                              : 'Générer le QR Code',
                        ),
                      ),
                      if (qrContent != null) ...[
                        const SizedBox(height: 18),
                        Center(
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: QrImageView(
                              data: qrContent,
                              size: 210,
                              backgroundColor: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          isDesktop
                              ? 'Dans $appName sur votre téléphone : appuyez sur « + » → « Scanner » et pointez vers ce QR Code.'
                              : 'Dans $appName : appuyez sur « + » → « Scanner » → icône Galerie → sélectionnez le QR.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: VoltColors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final ok = await widget.viewModel.platform
                                .saveQrAndOpenCompanionApp(
                              qrContent,
                              _companionApp,
                            );
                            if (!mounted) return;
                            setState(() {
                              _statusMsg = isDesktop
                                  ? (ok
                                      ? 'QR enregistré dans ~/Pictures/VoltLite.'
                                      : 'Impossible d\'enregistrer le QR.')
                                  : (ok
                                      ? 'En attente de validation dans $appName…'
                                      : 'QR enregistré. L\'application $appName n\'est pas détectée.');
                            });
                          },
                          icon: const Icon(Icons.save_alt_rounded, size: 18),
                          label: Text(
                            isDesktop
                                ? 'Enregistrer le QR (PNG)'
                                : 'Enregistrer le QR et ouvrir $appName',
                          ),
                        ),
                      ],
                      if (_statusMsg != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _statusMsg!,
                          style: const TextStyle(
                            color: VoltColors.accentCyan,
                            fontSize: 13,
                          ),
                        ),
                      ],
                      if (_errorMsg != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _errorMsg!,
                          style: const TextStyle(
                            color: VoltColors.accentCoral,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: VoltColors.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: VoltColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Importer via Tuya IoT Platform',
                        style: TextStyle(
                          color: VoltColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Récupère le nom, la catégorie et la Local Key depuis iot.tuya.com.',
                        style: TextStyle(
                          color: VoltColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 14),
                      DropdownButtonFormField<TuyaCloudRegion>(
                        initialValue: _region,
                        isExpanded: true,
                        dropdownColor: VoltColors.surfaceElevated,
                        iconEnabledColor: VoltColors.textSecondary,
                        style: const TextStyle(
                          color: VoltColors.textPrimary,
                          fontSize: 13.5,
                        ),
                        decoration: const InputDecoration(labelText: 'Région'),
                        items: [
                          for (final r in TuyaCloudRegion.values)
                            DropdownMenuItem(
                              value: r,
                              child: Text(
                                r.label,
                                style: const TextStyle(
                                  color: VoltColors.textPrimary,
                                ),
                              ),
                            ),
                        ],
                        onChanged: (r) {
                          if (r != null) setState(() => _region = r);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _accessIdCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Access ID (Client ID)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _accessSecretCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Access Secret',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _deviceIdCtrl,
                        decoration: const InputDecoration(labelText: 'Device ID'),
                      ),
                      const SizedBox(height: 14),
                      FilledButton(
                        onPressed: _cloudLoading ? null : _importTuyaCloud,
                        child: Text(
                          _cloudLoading
                              ? 'Importation en cours…'
                              : 'Importer depuis Tuya IoT',
                        ),
                      ),
                      if (_cloudError != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _cloudError!,
                          style: const TextStyle(
                            color: VoltColors.accentCoral,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
