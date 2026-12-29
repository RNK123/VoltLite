import 'package:flutter/material.dart';

import '../model/device_models.dart';
import '../protocol/phone_sync_client.dart';
import '../protocol/phone_sync_server.dart';
import '../viewmodel/main_viewmodel.dart';
import 'theme/volt_theme.dart';

Future<void> showRenameChannelDialog({
  required BuildContext context,
  required ChannelConfig channel,
  required void Function(String newName) onSave,
}) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => _RenameChannelDialog(
      channel: channel,
      onSave: onSave,
    ),
  );
}

class _RenameChannelDialog extends StatefulWidget {
  const _RenameChannelDialog({
    required this.channel,
    required this.onSave,
  });

  final ChannelConfig channel;
  final void Function(String newName) onSave;

  @override
  State<_RenameChannelDialog> createState() => _RenameChannelDialogState();
}

class _RenameChannelDialogState extends State<_RenameChannelDialog> {
  static const _suggestions = [
    'TV',
    'PC',
    'Lampe',
    'Chargeur',
    'Box',
    'Écran',
    'Console',
    'Audio',
  ];

  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.channel.name);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = _controller.text.trim();
    final valid = trimmed.isNotEmpty;

    void submit() {
      if (!valid) return;
      widget.onSave(trimmed);
      Navigator.of(context).pop();
    }

    return AlertDialog(
      title: const Text(
        'Renommer la prise',
        style: TextStyle(color: VoltColors.textPrimary),
      ),
      content: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Canal DP ${widget.channel.dpId}',
                style: const TextStyle(
                  color: VoltColors.textSecondary,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                autofocus: true,
                maxLength: MainViewModel.maxChannelNameLength,
                style: const TextStyle(color: VoltColors.textPrimary),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(
                  labelText: 'Nom de la prise',
                  hintText: 'Ex : TV, Lampe, PC…',
                  errorText: valid ? null : 'Nom requis',
                  helperText: 'Appuyez sur Entrée pour valider',
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Suggestions rapides',
                style: TextStyle(
                  color: VoltColors.textSecondary,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final s in _suggestions)
                    ActionChip(
                      label: Text(
                        s,
                        style: const TextStyle(
                          color: VoltColors.textPrimary,
                          fontSize: 12,
                        ),
                      ),
                      backgroundColor: VoltColors.surfaceElevated,
                      side: const BorderSide(color: VoltColors.border),
                      onPressed: () {
                        _controller.text = s;
                        setState(() {});
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: valid ? submit : null,
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

Future<void> showPrivacyDialog({
  required BuildContext context,
  required MainViewModel viewModel,
}) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => ListenableBuilder(
      listenable: viewModel,
      builder: (ctx, _) => AlertDialog(
        title: const Text(
          'Confidentialité & Mode Local',
          style: TextStyle(color: VoltColors.textPrimary),
        ),
        content: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: viewModel.localOnlyMode,
                  onChanged: viewModel.setLocalOnlyMode,
                  activeThumbColor: VoltColors.accentEmerald,
                  activeTrackColor: VoltColors.emerald28,
                  title: const Text(
                    'Mode 100 % Local (Zéro Cloud)',
                    style: TextStyle(
                      color: VoltColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 14.5,
                    ),
                  ),
                  subtitle: const Text(
                    'Coupe tout appel aux serveurs Tuya / Smart Life. Contrôle uniquement sur votre Wi-Fi local (TCP 6668).',
                    style: TextStyle(
                      color: VoltColors.textSecondary,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: viewModel.hasCloudToken
                            ? viewModel.clearCloudToken
                            : null,
                        icon: const Icon(Icons.key_off_rounded, size: 17),
                        label: Text(
                          viewModel.hasCloudToken
                              ? 'Supprimer le jeton Cloud'
                              : 'Aucun jeton Cloud enregistré',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (viewModel.hasVeSyncToken) ...[
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: viewModel.clearVeSyncToken,
                          icon: const Icon(Icons.air_rounded, size: 17),
                          label: Text(
                            'Déconnecter VeSync (${viewModel.vesyncToken?.email.isNotEmpty == true ? viewModel.vesyncToken!.email : 'connecté'})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          viewModel.rescanAndHealAllLanIps();
                          Navigator.of(ctx).pop();
                        },
                        icon: const Icon(Icons.radar_rounded, size: 17),
                        label: const Text(
                          'Vérifier les IP locales (LAN)',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Fermer'),
          ),
        ],
      ),
    ),
  );
}

Future<void> showSyncDialog({
  required BuildContext context,
  required MainViewModel viewModel,
}) async {
  if (viewModel.platform.isDesktop) {
    viewModel.discoverPhoneSyncPeers();
    await showDialog<void>(
      context: context,
      builder: (ctx) => _DesktopSyncDialog(viewModel: viewModel),
    );
    viewModel.resetPhoneSyncClient();
  } else {
    viewModel.startPhoneSyncServer();
    await showDialog<void>(
      context: context,
      builder: (ctx) => _MobileSyncDialog(viewModel: viewModel),
    );
    viewModel.stopPhoneSyncServer();
  }
}

class _MobileSyncDialog extends StatefulWidget {
  const _MobileSyncDialog({required this.viewModel});
  final MainViewModel viewModel;

  @override
  State<_MobileSyncDialog> createState() => _MobileSyncDialogState();
}

class _MobileSyncDialogState extends State<_MobileSyncDialog> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    final vm = widget.viewModel;
    return AlertDialog(
      title: const Text(
        'Synchro VoltLite PC',
        style: TextStyle(color: VoltColors.textPrimary),
      ),
      content: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: vm.devices.isEmpty
              ? const Text(
                  'Ajoutez d\'abord au moins un appareil sur votre téléphone avant de synchroniser.',
                  style: TextStyle(color: VoltColors.textSecondary),
                )
              : ValueListenableBuilder<PhoneSyncSession?>(
                  valueListenable: vm.syncSession,
                  builder: (_, session, __) => ValueListenableBuilder<String?>(
                    valueListenable: vm.syncError,
                    builder: (_, err, __) {
                      if (session != null && session.synced) {
                        return const _InfoBox(
                          color: VoltColors.emerald14,
                          textColor: VoltColors.accentEmerald,
                          text: 'Synchronisé avec VoltLite PC !',
                        );
                      }
                      if (session != null) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _InfoBox(
                              color: VoltColors.cyan14,
                              textColor: VoltColors.accentCyan,
                              text:
                                  'Prêt pour VoltLite PC\nWi-Fi local : ${session.ip}:${session.port}',
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'Ouvrez VoltLite sur votre PC puis Menu ⋮ → « Synchro Téléphone » : la détection est automatique (aucun code à taper).',
                              style: TextStyle(
                                color: VoltColors.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        );
                      }
                      if (err != null) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _InfoBox(
                              color: VoltColors.coral14,
                              textColor: VoltColors.accentCoral,
                              text: err,
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: vm.startPhoneSyncServer,
                              icon: const Icon(Icons.refresh_rounded, size: 17),
                              label: const Text('Réessayer'),
                            ),
                          ],
                        );
                      }
                      return const Row(
                        children: [
                          SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          ),
                          SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Démarrage du serveur Wi-Fi local…',
                              style: TextStyle(color: VoltColors.textSecondary),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
        ),
      ),
      actions: [
        if (vm.devices.isNotEmpty)
          TextButton(
            onPressed: () async {
              await vm.platform.copyToClipboard(
                'VoltLite JSON',
                vm.exportDevicesJson(),
              );
              if (mounted) setState(() => _copied = true);
            },
            child: Text(
              _copied ? 'Config JSON copiée !' : 'Copier la config (JSON)',
            ),
          ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}

class _DesktopSyncDialog extends StatefulWidget {
  const _DesktopSyncDialog({required this.viewModel});
  final MainViewModel viewModel;

  @override
  State<_DesktopSyncDialog> createState() => _DesktopSyncDialogState();
}

class _DesktopSyncDialogState extends State<_DesktopSyncDialog> {
  final _addrCtrl = TextEditingController();
  final _jsonCtrl = TextEditingController();
  bool _showJsonManual = false;
  bool _copied = false;

  @override
  void dispose() {
    _addrCtrl.dispose();
    _jsonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.viewModel;
    return AlertDialog(
      title: const Text(
        'Synchro Téléphone',
        style: TextStyle(color: VoltColors.textPrimary),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: SingleChildScrollView(
          child: ValueListenableBuilder<PhoneSyncClientState>(
            valueListenable: vm.phoneSyncClientState,
            builder: (_, state, __) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Sur votre téléphone, ouvrez VoltLite → Menu ⋮ → Synchro Téléphone (même réseau Wi-Fi, sans VPN bloquant le LAN).',
                  style: TextStyle(
                    color: VoltColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 14),
                switch (state) {
                  PhoneSyncSearching() => const Row(
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        ),
                        SizedBox(width: 12),
                        Text('Recherche du téléphone sur le Wi-Fi local…'),
                      ],
                    ),
                  PhoneSyncFound(:final peers) => Column(
                      children: [
                        for (final p in peers)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: VoltColors.surfaceElevated,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: VoltColors.emerald40),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.smartphone_rounded,
                                  color: VoltColors.accentEmerald,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Téléphone détecté (${p.ip}:${p.port})',
                                        style: const TextStyle(
                                          color: VoltColors.textPrimary,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                      Text(
                                        '${p.deviceCount} appareil(s)',
                                        style: const TextStyle(
                                          color: VoltColors.textSecondary,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                FilledButton(
                                  onPressed: () => vm.syncDevicesFromPhone(p),
                                  child: Text('Importer (${p.deviceCount})'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  PhoneSyncSyncing(:final peer) => Row(
                      children: [
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        ),
                        const SizedBox(width: 12),
                        Text('Importation depuis ${peer.ip}…'),
                      ],
                    ),
                  PhoneSyncSynced(:final importedCount) => _InfoBox(
                      color: VoltColors.emerald14,
                      textColor: VoltColors.accentEmerald,
                      text:
                          '$importedCount appareil${importedCount > 1 ? 's' : ''} synchronisé${importedCount > 1 ? 's' : ''} avec succès !',
                    ),
                  PhoneSyncError(:final message) => _InfoBox(
                      color: VoltColors.coral14,
                      textColor: VoltColors.accentCoral,
                      text: message,
                    ),
                  PhoneSyncNotFound() || PhoneSyncIdle() => _InfoBox(
                      color: VoltColors.amber14,
                      textColor: VoltColors.accentAmber,
                      text:
                          'Aucun téléphone détecté automatiquement.\nVérifiez que la fenêtre Synchro est ouverte sur le téléphone, ou saisissez son IP:port ci-dessous.',
                    ),
                },
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _addrCtrl,
                        decoration: const InputDecoration(
                          labelText: 'IP:port du téléphone',
                          hintText: '192.168.1.42:47832',
                        ),
                        onSubmitted: (v) {
                          if (v.trim().isNotEmpty) vm.probePhoneSyncPeer(v);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        if (_addrCtrl.text.trim().isNotEmpty) {
                          vm.probePhoneSyncPeer(_addrCtrl.text);
                        }
                      },
                      child: const Text('OK'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      onPressed: vm.discoverPhoneSyncPeers,
                      icon: const Icon(Icons.wifi_find_rounded, size: 17),
                      label: const Text('Relancer la recherche Wi-Fi'),
                    ),
                    TextButton(
                      onPressed: () =>
                          setState(() => _showJsonManual = !_showJsonManual),
                      child: Text(
                        _showJsonManual
                            ? 'Masquer l\'import JSON manuel'
                            : 'Ou coller la config JSON…',
                      ),
                    ),
                  ],
                ),
                if (_showJsonManual) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _jsonCtrl,
                    minLines: 3,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'JSON copié depuis le téléphone',
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: () => vm.importDevicesFromJson(_jsonCtrl.text),
                    child: const Text('Importer le JSON'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        if (vm.devices.isNotEmpty)
          TextButton(
            onPressed: () async {
              await vm.platform.copyToClipboard(
                'VoltLite JSON',
                vm.exportDevicesJson(),
              );
              if (mounted) setState(() => _copied = true);
            },
            child: Text(
              _copied
                  ? 'Config JSON copiée !'
                  : 'Copier la config PC (JSON)',
            ),
          ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}

class _InfoBox extends StatelessWidget {
  const _InfoBox({
    required this.color,
    required this.textColor,
    required this.text,
  });

  final Color color;
  final Color textColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(color: textColor, fontSize: 13, height: 1.4),
      ),
    );
  }
}
