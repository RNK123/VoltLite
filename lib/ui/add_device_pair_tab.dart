import 'dart:async';

import 'package:flutter/material.dart';

import '../model/device_models.dart';
import '../protocol/tuya_wifi_provisioner.dart';
import '../viewmodel/main_viewmodel.dart';
import 'theme/volt_theme.dart';
import 'volt_components.dart';

class AddDevicePairTab extends StatefulWidget {
  const AddDevicePairTab({
    super.key,
    required this.viewModel,
    required this.onNeedSmartLifeLogin,
    required this.onDone,
  });

  final MainViewModel viewModel;
  final VoidCallback onNeedSmartLifeLogin;
  final VoidCallback onDone;

  @override
  State<AddDevicePairTab> createState() => _AddDevicePairTabState();
}

class _AddDevicePairTabState extends State<AddDevicePairTab> {
  PairingMode _mode = PairingMode.ap;
  final _ssidCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _manualTokenCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _roomCtrl = TextEditingController(text: 'Maison');
  DeviceType _selectedType = DeviceType.smartPlug;

  PairingState _state = const PairingState();
  StreamSubscription<PairingState>? _sub;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    TuyaWifiProvisioner.detectCurrentSsidHint().then((ssid) {
      if (mounted && ssid != null && _ssidCtrl.text.isEmpty) {
        _ssidCtrl.text = ssid;
      }
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _ssidCtrl.dispose();
    _passCtrl.dispose();
    _manualTokenCtrl.dispose();
    _nameCtrl.dispose();
    _roomCtrl.dispose();
    super.dispose();
  }

  void _startPairing() {
    unawaited(_sub?.cancel());
    final existingIds = widget.viewModel.devices
        .map((d) => d.deviceId)
        .where((id) => id.isNotEmpty)
        .toSet();
    final req = ProvisioningRequest(
      mode: _mode,
      ssid: _ssidCtrl.text.trim(),
      password: _passCtrl.text,
      smartLifeToken: widget.viewModel.smartLifeToken,
      manualToken: _manualTokenCtrl.text.trim().isEmpty
          ? null
          : _manualTokenCtrl.text.trim(),
      existingDeviceIds: existingIds,
    );
    _sub = TuyaWifiProvisioner.provision(
      req,
      acquireMulticastLock: widget.viewModel.platform.acquireMulticastLock,
    ).listen((next) {
      if (!mounted) return;
      setState(() {
        _state = next;
        final res = next.result;
        if (next.phase == PairingPhase.success && res != null) {
          _nameCtrl.text = res.displayName;
          _roomCtrl.text = res.suggestedRoom;
          _selectedType = res.suggestedType;
        }
      });
    });
  }

  void _cancelPairing() {
    unawaited(_sub?.cancel());
    _sub = null;
    setState(() => _state = PairingState(mode: _mode));
  }

  Future<void> _savePairedDevice() async {
    final res = _state.result;
    if (res == null) return;
    setState(() => _saving = true);
    try {
      if (res.smartLifeDevice != null &&
          widget.viewModel.smartLifeToken != null) {
        await widget.viewModel.importPairedSmartLifeDevice(
          tokenInfo: widget.viewModel.smartLifeToken!,
          imported: res.smartLifeDevice!,
          customName: _nameCtrl.text,
          customRoom: _roomCtrl.text,
          customType: _selectedType,
          customChannels: res.channels,
        );
      } else if (res.discoveredDevice != null) {
        widget.viewModel.addPairedLocalDevice(
          discovered: res.discoveredDevice!,
          customName: _nameCtrl.text,
          customRoom: _roomCtrl.text,
          type: _selectedType,
          channels: res.channels,
        );
      }
      if (mounted) widget.onDone();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasSlToken = widget.viewModel.smartLifeToken != null;
    final busy = _state.phase == PairingPhase.preparingToken ||
        _state.phase == PairingPhase.waitingForHotspot ||
        _state.phase == PairingPhase.sendingWifi ||
        _state.phase == PairingPhase.waitingForActivation;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<PairingMode>(
                segments: const [
                  ButtonSegment(
                    value: PairingMode.ap,
                    label: Text('Mode AP (Recommandé)'),
                  ),
                  ButtonSegment(
                    value: PairingMode.ez,
                    label: Text('Mode EZ (Rapide)'),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: busy
                    ? null
                    : (s) => setState(() => _mode = s.first),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: hasSlToken ? VoltColors.emerald12 : VoltColors.amber14,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color:
                        hasSlToken ? VoltColors.emerald40 : VoltColors.amber35,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      hasSlToken
                          ? Icons.verified_user_rounded
                          : Icons.info_outline_rounded,
                      color: hasSlToken
                          ? VoltColors.accentEmerald
                          : VoltColors.accentAmber,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        hasSlToken
                            ? 'Compte Smart Life connecté — la Local Key sera récupérée automatiquement.'
                            : 'Connectez Smart Life (onglet Importer) pour récupérer la Local Key automatiquement, ou utilisez un jeton manuel.',
                        style: const TextStyle(
                          color: VoltColors.textPrimary,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                    if (!hasSlToken)
                      TextButton(
                        onPressed: widget.onNeedSmartLifeLogin,
                        child: const Text('Connecter'),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (_state.phase == PairingPhase.success &&
                  _state.result != null) ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: VoltColors.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: VoltColors.emerald40),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Appareil appairé !',
                        style: TextStyle(
                          color: VoltColors.accentEmerald,
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(labelText: 'Nom'),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _roomCtrl,
                        decoration: const InputDecoration(labelText: 'Pièce'),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<DeviceType>(
                        initialValue: _selectedType,
                        isExpanded: true,
                        dropdownColor: VoltColors.surfaceElevated,
                        iconEnabledColor: VoltColors.textSecondary,
                        style: const TextStyle(
                          color: VoltColors.textPrimary,
                          fontSize: 13.5,
                        ),
                        decoration: const InputDecoration(labelText: 'Type'),
                        items: [
                          for (final t in DeviceType.values)
                            DropdownMenuItem(
                              value: t,
                              child: Text(
                                deviceTypeLabel(t),
                                style: const TextStyle(
                                  color: VoltColors.textPrimary,
                                ),
                              ),
                            ),
                        ],
                        onChanged: (t) {
                          if (t != null) setState(() => _selectedType = t);
                        },
                      ),
                      const SizedBox(height: 14),
                      FilledButton(
                        onPressed: _saving ? null : _savePairedDevice,
                        child: Text(
                          _saving
                              ? 'Enregistrement…'
                              : 'Ajouter à VoltLite',
                        ),
                      ),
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
                      Text(
                        _mode == PairingMode.ap
                            ? '1. Mettez l\'appareil en clignotement lent (mode AP).\n'
                                '2. Connectez-vous au Wi-Fi « SmartLife-XXXX » puis lancez l\'envoi.'
                            : 'Mettez l\'appareil en clignotement rapide (mode EZ) sur votre réseau Wi-Fi 2,4 GHz.',
                        style: const TextStyle(
                          color: VoltColors.textSecondary,
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _ssidCtrl,
                        enabled: !busy,
                        decoration: const InputDecoration(
                          labelText: 'Réseau Wi-Fi 2,4 GHz (SSID)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _passCtrl,
                        enabled: !busy,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Mot de passe Wi-Fi',
                        ),
                      ),
                      if (!hasSlToken) ...[
                        const SizedBox(height: 10),
                        TextField(
                          controller: _manualTokenCtrl,
                          enabled: !busy,
                          decoration: const InputDecoration(
                            labelText: 'Jeton d\'appairage manuel (optionnel)',
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      if (busy) ...[
                        Row(
                          children: [
                            const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2.2),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _state.statusMessage,
                                style: const TextStyle(
                                  color: VoltColors.accentCyan,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: _cancelPairing,
                          child: const Text('Annuler'),
                        ),
                      ] else
                        FilledButton.icon(
                          onPressed: _startPairing,
                          icon: const Icon(Icons.wifi_tethering_rounded),
                          label: const Text('Lancer l\'appairage'),
                        ),
                      if (_state.errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _state.errorMessage!,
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
