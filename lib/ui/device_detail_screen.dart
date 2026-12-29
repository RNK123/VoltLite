import 'package:flutter/material.dart';

import '../model/device_models.dart';
import '../viewmodel/main_viewmodel.dart';
import 'home_dialogs.dart';
import 'theme/volt_theme.dart';
import 'volt_components.dart';

part 'device_detail_sections.dart';
part 'air_purifier_detail_section.dart';

class DeviceDetailScreen extends StatelessWidget {
  const DeviceDetailScreen({
    super.key,
    required this.viewModel,
    required this.deviceId,
    required this.onBack,
    required this.onEdit,
  });

  final MainViewModel viewModel;
  final String deviceId;
  final VoidCallback onBack;
  final VoidCallback onEdit;

  Future<void> _confirmDelete(BuildContext context, DeviceConfig config) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Supprimer l\'appareil ?',
          style: TextStyle(color: VoltColors.textPrimary),
        ),
        content: Text(
          '« ${config.name} » sera retiré de VoltLite.',
          style: const TextStyle(color: VoltColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: VoltColors.accentCoral,
              foregroundColor: VoltColors.textPrimary,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    if (confirmed == true) {
      viewModel.deleteDevice(deviceId);
      onBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: VoltColors.background,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: viewModel,
          builder: (context, _) {
            final config = viewModel.findDevice(deviceId);
            if (config == null) {
              WidgetsBinding.instance.addPostFrameCallback((_) => onBack());
              return const SizedBox.shrink();
            }

            return ValueListenableBuilder<DeviceRuntimeState>(
              valueListenable: viewModel.deviceStateNotifier(deviceId),
              builder: (context, state, _) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Retour',
                          onPressed: onBack,
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                config.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      '${config.room} • ${deviceTypeLabel(config.type)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(fontSize: 12.5),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ConnectionBadge(
                                    state: state.connectionState,
                                    latencyMs: state.latencyMs,
                                    cloudLabel:
                                        config.isVeSync ? 'VeSync' : 'Cloud',
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Actualiser',
                          onPressed: () => viewModel.refreshDevice(deviceId),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                        IconButton(
                          tooltip: 'Modifier',
                          onPressed: onEdit,
                          icon: const Icon(Icons.edit_outlined),
                        ),
                        IconButton(
                          tooltip: 'Supprimer',
                          onPressed: () => _confirmDelete(context, config),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: VoltColors.accentCoral,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (state.errorMessage != null &&
                      state.errorMessage!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: VoltColors.coral12,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: VoltColors.coral28),
                        ),
                        child: Text(
                          state.errorMessage!,
                          style: const TextStyle(
                            color: VoltColors.accentCoral,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: switch (config.type) {
                            DeviceType.rollerShutter => _ShutterDetailSection(
                                config: config,
                                state: state,
                                onAction: (act) =>
                                    viewModel.controlShutter(deviceId, act),
                                onSetPosition: (pct) =>
                                    viewModel.setShutterPosition(deviceId, pct),
                              ),
                            DeviceType.airPurifier => _AirPurifierDetailSection(
                                config: config,
                                state: state,
                                onPower: (on) =>
                                    viewModel.setPurifierPower(deviceId, on),
                                onMode: (mode) =>
                                    viewModel.setPurifierMode(deviceId, mode),
                                onFanLevel: (lvl) => viewModel
                                    .setPurifierFanLevel(deviceId, lvl),
                                onDisplay: (on) =>
                                    viewModel.setPurifierDisplay(deviceId, on),
                                onChildLock: (locked) => viewModel
                                    .setPurifierChildLock(deviceId, locked),
                                onAutoPreference: (type, roomSize) =>
                                    viewModel.setPurifierAutoPreference(
                                  deviceId,
                                  type,
                                  roomSize,
                                ),
                                onTimer: (sec) =>
                                    viewModel.setPurifierTimer(deviceId, sec),
                                onClearTimer: () =>
                                    viewModel.clearPurifierTimer(deviceId),
                                onResetFilter: () =>
                                    viewModel.resetPurifierFilter(deviceId),
                              ),
                            final t
                                when t == DeviceType.powerStrip ||
                                    (t == DeviceType.wallSwitch &&
                                        config.channels.length >= 2) =>
                              _MultiChannelDetailSection(
                                config: config,
                                state: state,
                                onToggleChannel: (dp) =>
                                    viewModel.toggleChannel(deviceId, dp),
                                onToggleAll: (on) =>
                                    viewModel.toggleAllChannels(deviceId, on),
                                onRenameChannel: (ch) => showRenameChannelDialog(
                                  context: context,
                                  channel: ch,
                                  onSave: (name) => viewModel.renameChannel(
                                    deviceId,
                                    ch.dpId,
                                    name,
                                  ),
                                ),
                              ),
                            _ => _SmartPlugDetailSection(
                                config: config,
                                state: state,
                                onToggle: () => viewModel.toggleChannel(
                                  deviceId,
                                  config.primaryDpId,
                                ),
                                onSetCountdown: (sec) =>
                                    viewModel.setCountdown(deviceId, sec),
                              ),
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
