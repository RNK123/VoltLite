import 'dart:math';

import 'package:flutter/material.dart';

import '../model/device_models.dart';
import '../viewmodel/main_viewmodel.dart';
import 'add_device_import_tab.dart';
import 'add_device_pair_tab.dart';
import 'theme/volt_theme.dart';
import 'volt_components.dart';

Future<void> showAddEditDeviceDialog({
  required BuildContext context,
  required MainViewModel viewModel,
  String? existingDeviceId,
}) async {
  await showDialog<void>(
    context: context,
    barrierColor: const Color(0x99000000),
    builder: (ctx) => Dialog(
      backgroundColor: VoltColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: VoltColors.borderStrong),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 680,
          maxHeight: 640,
        ),
        child: AddDeviceScreen(
          viewModel: viewModel,
          existingDeviceId: existingDeviceId,
          dialogMode: true,
          onBack: () => Navigator.of(ctx).pop(),
        ),
      ),
    ),
  );
}

class AddDeviceScreen extends StatefulWidget {
  const AddDeviceScreen({
    super.key,
    required this.viewModel,
    this.existingDeviceId,
    required this.onBack,
    this.dialogMode = false,
  });

  final MainViewModel viewModel;
  final String? existingDeviceId;
  final VoidCallback onBack;
  final bool dialogMode;

  @override
  State<AddDeviceScreen> createState() => _AddDeviceScreenState();
}

class _AddDeviceScreenState extends State<AddDeviceScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final DeviceConfig? _existing;

  final _nameCtrl = TextEditingController();
  final _roomCtrl = TextEditingController();
  final _ipCtrl = TextEditingController();
  final _devIdCtrl = TextEditingController();
  final _localKeyCtrl = TextEditingController();
  DeviceType _type = DeviceType.smartPlug;
  TuyaProtocolVersion _version = TuyaProtocolVersion.v33;
  bool _shutterSupportsPosition = true;
  bool _shutterUseOnOff = false;
  int _activeTabIndex = 0;
  bool _openedImportFromPair = false;
  late List<ChannelConfig> _channels;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _existing = widget.existingDeviceId != null
        ? widget.viewModel.findDevice(widget.existingDeviceId!)
        : null;
    final isEdit = _existing != null;
    _tabController = TabController(
      length: isEdit ? 1 : 4,
      initialIndex: 0,
      vsync: this,
    );
    _tabController.addListener(_onTabChanged);

    final e = _existing;
    _nameCtrl.text = e?.name ?? '';
    _roomCtrl.text = e?.room ?? 'Maison';
    _ipCtrl.text = e?.ip ?? '';
    _devIdCtrl.text = e?.deviceId ?? '';
    _localKeyCtrl.text = e?.localKey ?? '';
    _type = e?.type ?? DeviceType.smartPlug;
    _version = e?.protocolVersion ?? TuyaProtocolVersion.v33;
    _shutterSupportsPosition = e?.shutterSupportsPosition ?? true;
    _shutterUseOnOff = e?.shutterUseOnOff ?? false;
    _channels = e != null
        ? List<ChannelConfig>.of(e.channels)
        : [const ChannelConfig(dpId: 1, name: 'Principal')];
  }

  void _onTabChanged() {
    if (_existing != null || _tabController.indexIsChanging) return;
    final nextIndex = _tabController.index;
    if ((_activeTabIndex != nextIndex ||
            (nextIndex != 1 && _openedImportFromPair)) &&
        mounted) {
      setState(() {
        _activeTabIndex = nextIndex;
        if (nextIndex != 1) _openedImportFromPair = false;
      });
    }
    if (nextIndex == 2) {
      widget.viewModel.startLanScan();
    } else {
      widget.viewModel.stopLanScan();
    }
  }

  @override
  void dispose() {
    widget.viewModel.stopLanScan();
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _nameCtrl.dispose();
    _roomCtrl.dispose();
    _ipCtrl.dispose();
    _devIdCtrl.dispose();
    _localKeyCtrl.dispose();
    super.dispose();
  }

  void _applyDiscovered(DiscoveredTuyaDevice d) {
    setState(() {
      _ipCtrl.text = d.ip;
      _devIdCtrl.text = d.gwId;
      _version = TuyaProtocolVersion.fromCode(d.version);
      if (_nameCtrl.text.trim().isEmpty) {
        final tail =
            d.gwId.length >= 4 ? d.gwId.substring(d.gwId.length - 4) : d.gwId;
        _nameCtrl.text = 'Appareil $tail';
      }
    });
    _tabController.animateTo(3);
  }

  void _saveManual() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _formError = 'Veuillez saisir un nom d\'appareil.');
      return;
    }
    final devId = _devIdCtrl.text.trim();
    final id = _existing?.id ??
        (devId.isNotEmpty
            ? devId
            : 'dev-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}');
    final saved = (_existing ??
            DeviceConfig(
              id: id,
              name: name,
              room: 'Maison',
              type: _type,
            ))
        .copyWith(
      id: id,
      name: name,
      room: _roomCtrl.text.trim().isEmpty ? 'Maison' : _roomCtrl.text.trim(),
      type: _type,
      ip: _ipCtrl.text.trim(),
      deviceId: devId,
      localKey: _localKeyCtrl.text.trim(),
      protocolVersion: _version,
      channels: _type == DeviceType.rollerShutter ? const [] : _channels,
      shutterSupportsPosition: _shutterSupportsPosition,
      shutterUseOnOff: _shutterUseOnOff,
    );
    widget.viewModel.addOrUpdateDevice(saved);
    widget.onBack();
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = _existing != null;
    final content = Column(
      children: [
        Padding(
          padding: widget.dialogMode
              ? const EdgeInsets.fromLTRB(20, 14, 12, 10)
              : const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              if (!widget.dialogMode) ...[
                IconButton(
                  tooltip: 'Retour',
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                const SizedBox(width: 6),
              ] else ...[
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: VoltColors.amber14,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: VoltColors.amber35),
                  ),
                  child: Icon(
                    isEdit ? Icons.edit_outlined : Icons.add_rounded,
                    size: 17,
                    color: VoltColors.accentAmber,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  isEdit ? 'Modifier l\'appareil' : 'Ajouter un appareil',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (widget.dialogMode)
                IconButton(
                  tooltip: 'Fermer (Échap)',
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.close_rounded, size: 19),
                ),
            ],
          ),
        ),
        if (widget.dialogMode)
          const Divider(height: 1, color: VoltColors.borderSubtle),
        if (!isEdit)
          widget.dialogMode
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: VoltColors.surfaceMuted,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: VoltColors.border),
                    ),
                    child: TabBar(
                      controller: _tabController,
                      dividerColor: Colors.transparent,
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicator: BoxDecoration(
                        color: VoltColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: VoltColors.amber35),
                      ),
                      labelColor: VoltColors.accentAmber,
                      unselectedLabelColor: VoltColors.textSecondary,
                      labelStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                      tabs: const [
                        Tab(height: 34, text: 'Appairer'),
                        Tab(height: 34, text: 'Importer'),
                        Tab(height: 34, text: 'Scan LAN'),
                        Tab(height: 34, text: 'Manuel'),
                      ],
                    ),
                  ),
                )
              : TabBar(
                  controller: _tabController,
                  indicatorColor: VoltColors.accentAmber,
                  labelColor: VoltColors.accentAmber,
                  unselectedLabelColor: VoltColors.textSecondary,
                  tabs: const [
                    Tab(text: 'Appairer'),
                    Tab(text: 'Importer'),
                    Tab(text: 'Scan LAN'),
                    Tab(text: 'Manuel'),
                  ],
                ),
        Expanded(
          child: isEdit
              ? _buildManualForm()
              : TabBarView(
                  controller: _tabController,
                  children: [
                    AddDevicePairTab(
                      viewModel: widget.viewModel,
                      onNeedSmartLifeLogin: () {
                        setState(() => _openedImportFromPair = true);
                        _tabController.animateTo(1);
                      },
                      onDone: widget.onBack,
                    ),
                    AddDeviceImportTab(
                      viewModel: widget.viewModel,
                      onDone: widget.onBack,
                      isActive: _activeTabIndex == 1,
                      openedFromPairTab: _openedImportFromPair,
                      onConnectedForPairing: () {
                        if (!mounted) return;
                        setState(() => _openedImportFromPair = false);
                        _tabController.animateTo(0);
                      },
                    ),
                    _buildLanScanTab(),
                    _buildManualForm(),
                  ],
                ),
        ),
      ],
    );

    if (widget.dialogMode) {
      return Material(
        color: VoltColors.background,
        child: content,
      );
    }

    return Scaffold(
      backgroundColor: VoltColors.background,
      body: SafeArea(child: content),
    );
  }

  Widget _buildLanScanTab() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: widget.viewModel.isScanning,
                builder: (_, scanning, __) => Row(
                  children: [
                    if (scanning)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      )
                    else
                      const Icon(Icons.radar_rounded, size: 19),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        scanning
                            ? 'Écoute des diffusions Tuya LAN (UDP 6666/6667)…'
                            : 'Scan LAN arrêté',
                        style: const TextStyle(color: VoltColors.textSecondary),
                      ),
                    ),
                    OutlinedButton(
                      onPressed: scanning
                          ? widget.viewModel.stopLanScan
                          : widget.viewModel.startLanScan,
                      child: Text(scanning ? 'Arrêter' : 'Relancer'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: ValueListenableBuilder<List<DiscoveredTuyaDevice>>(
                  valueListenable: widget.viewModel.discoveredDevices,
                  builder: (_, found, __) {
                    if (found.isEmpty) {
                      return const Center(
                        child: Text(
                          'Aucun appareil détecté pour le moment…',
                          style: TextStyle(color: VoltColors.textSecondary),
                        ),
                      );
                    }
                    return ListView.separated(
                      itemCount: found.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, idx) {
                        final d = found[idx];
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: VoltColors.surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: VoltColors.border),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.router_rounded,
                                color: VoltColors.accentCyan,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      d.gwId,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: VoltColors.textPrimary,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${d.ip} • Protocole ${d.version}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: VoltColors.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                flex: 0,
                                child: FilledButton(
                                  onPressed: () => _applyDiscovered(d),
                                  style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                  ),
                                  child: const Text('Choisir'),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildManualForm() {
    final isVeSyncEdit = _existing?.isVeSync ?? false;
    final manualTypes = DeviceType.values
        .where((t) => t != DeviceType.airPurifier || isVeSyncEdit)
        .toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: VoltColors.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: VoltColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(labelText: 'Nom'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _roomCtrl,
                  decoration: const InputDecoration(labelText: 'Pièce'),
                ),
                if (!isVeSyncEdit) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<DeviceType>(
                    initialValue: _type,
                    isExpanded: true,
                    dropdownColor: VoltColors.surfaceElevated,
                    iconEnabledColor: VoltColors.textSecondary,
                    style: const TextStyle(
                      color: VoltColors.textPrimary,
                      fontSize: 13.5,
                    ),
                    decoration: const InputDecoration(labelText: 'Type'),
                    items: [
                      for (final t in manualTypes)
                        DropdownMenuItem(
                          value: t,
                          child: Text(
                            deviceTypeLabel(t),
                            style:
                                const TextStyle(color: VoltColors.textPrimary),
                          ),
                        ),
                    ],
                    onChanged: (t) {
                      if (t == null) return;
                      setState(() {
                        _type = t;
                        if (t == DeviceType.powerStrip &&
                            _channels.length < 3) {
                          _channels = [
                            for (var i = 1; i <= 4; i++)
                              ChannelConfig(
                                dpId: i,
                                name: 'Prise $i',
                                commandCode: 'switch_$i',
                              ),
                          ];
                        } else if (_channels.isEmpty &&
                            t != DeviceType.rollerShutter) {
                          _channels = [
                            const ChannelConfig(dpId: 1, name: 'Principal'),
                          ];
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _ipCtrl,
                          decoration:
                              const InputDecoration(labelText: 'IP locale'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<TuyaProtocolVersion>(
                          initialValue: _version,
                          isExpanded: true,
                          dropdownColor: VoltColors.surfaceElevated,
                          iconEnabledColor: VoltColors.textSecondary,
                          style: const TextStyle(
                            color: VoltColors.textPrimary,
                            fontSize: 13.5,
                          ),
                          decoration:
                              const InputDecoration(labelText: 'Protocole'),
                          items: [
                            for (final v in TuyaProtocolVersion.values)
                              DropdownMenuItem(
                                value: v,
                                child: Text(
                                  v.code,
                                  style: const TextStyle(
                                    color: VoltColors.textPrimary,
                                  ),
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _version = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _devIdCtrl,
                    decoration: const InputDecoration(labelText: 'Device ID'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _localKeyCtrl,
                    decoration: const InputDecoration(labelText: 'Local Key'),
                  ),
                ],
                if (_type == DeviceType.rollerShutter) ...[
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _shutterSupportsPosition,
                    onChanged: (v) =>
                        setState(() => _shutterSupportsPosition = v),
                    title: const Text(
                      'Supporte le pourcentage (%)',
                      style: TextStyle(
                        color: VoltColors.textPrimary,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _shutterUseOnOff,
                    onChanged: (v) => setState(() => _shutterUseOnOff = v),
                    title: const Text(
                      'Commandes on / off au lieu de open / close',
                      style: TextStyle(
                        color: VoltColors.textPrimary,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                ],
                if (_formError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _formError!,
                    style: const TextStyle(
                      color: VoltColors.accentCoral,
                      fontSize: 13,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _saveManual,
                  child: const Text('Enregistrer'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
