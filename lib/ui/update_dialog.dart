import 'package:flutter/material.dart';

import '../update/app_update_manager.dart';
import '../viewmodel/main_viewmodel.dart';
import 'theme/volt_theme.dart';

Future<void> showUpdateDialog({
  required BuildContext context,
  required MainViewModel viewModel,
}) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => _UpdateDialog(viewModel: viewModel),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.viewModel});
  final MainViewModel viewModel;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  final _tokenCtrl = TextEditingController();

  @override
  void dispose() {
    _tokenCtrl.dispose();
    super.dispose();
  }

  void _handleClose(UpdateState state, {bool cancelActive = false}) {
    if (state is UpdateInstalling) return;
    if (cancelActive || !state.hasActionableUpdate) {
      widget.viewModel.dismissUpdate();
    }
    Navigator.of(context).pop();
  }

  static String _formatMb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} Mo';

  @override
  Widget build(BuildContext context) {
    final vm = widget.viewModel;
    return ValueListenableBuilder<UpdateState>(
      valueListenable: vm.updateState,
      builder: (ctx, state, _) {
        final AppReleaseInfo? release = switch (state) {
          UpdateAvailable(:final release) => release,
          UpdateDownloading(:final release) => release,
          UpdateVerifying(:final release) => release,
          UpdateReadyToInstall(:final release) => release,
          UpdateInstalling(:final release) => release,
          UpdateError(:final release) => release,
          _ => null,
        };
        final title = switch (state) {
          UpdateChecking() => 'Recherche de mise à jour',
          UpdateUpToDate() => 'VoltLite est à jour',
          UpdateAvailable() => 'Mise à jour disponible',
          UpdateDownloading() => 'Téléchargement…',
          UpdateVerifying() => 'Vérification…',
          UpdateReadyToInstall() => 'Prêt à installer',
          UpdateInstalling() => 'Installation…',
          UpdateInstalled() => 'Mise à jour',
          UpdateError() => 'Erreur de mise à jour',
          UpdateIdle() => 'Mise à jour',
        };

        return PopScope(
          canPop: state is! UpdateInstalling,
          child: Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: VoltColors.textPrimary,
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (release != null) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: VoltColors.amber14,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'v${vm.appVersion} → v${release.version}',
                              style: const TextStyle(
                                color: VoltColors.accentAmber,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (release.asset != null &&
                              release.asset!.sizeBytes > 0) ...[
                            const SizedBox(width: 8),
                            Text(
                              _formatMb(release.asset!.sizeBytes),
                              style: const TextStyle(
                                color: VoltColors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                    const SizedBox(height: 14),
                    const Divider(height: 1),
                    const SizedBox(height: 14),
                    _buildBody(vm, state),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(MainViewModel vm, UpdateState state) {
    switch (state) {
      case UpdateChecking():
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: VoltColors.accentAmber,
                    ),
                  ),
                  SizedBox(width: 12),
                  Text(
                    'Recherche de mise à jour…',
                    style: TextStyle(color: VoltColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _handleClose(state),
                child: const Text('Annuler'),
              ),
            ),
          ],
        );

      case UpdateUpToDate():
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _UpdateBanner(
              text:
                  'Vous utilisez déjà la dernière version disponible (v${vm.appVersion}).',
              bg: VoltColors.emerald14,
              fg: VoltColors.accentEmerald,
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: () => _handleClose(state),
                child: const Text('Fermer'),
              ),
            ),
          ],
        );

      case UpdateAvailable(:final release):
        final notes = release.releaseNotes.trim().isEmpty
            ? 'Aucune note de version fournie.'
            : release.releaseNotes.trim();
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: VoltColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    notes,
                    style: const TextStyle(
                      color: VoltColors.textSecondary,
                      fontSize: 13,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ),
            if (release.asset == null) ...[
              const SizedBox(height: 12),
              const _UpdateBanner(
                text: 'Aucun fichier compatible trouvé pour cette plateforme.',
                bg: VoltColors.amber14,
                fg: VoltColors.accentAmber,
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: () {
                    vm.skipUpdateVersion(release.version);
                    Navigator.of(context).pop();
                  },
                  child: const Text('Ignorer cette version'),
                ),
                TextButton(
                  onPressed: () => _handleClose(state),
                  child: const Text('Plus tard'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => vm.openUpdateReleasePage(release),
                    child: const Text('Ouvrir sur GitHub'),
                  ),
                ),
                if (release.asset != null) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => vm.downloadUpdate(release),
                      child: const Text('Télécharger'),
                    ),
                  ),
                ],
              ],
            ),
          ],
        );

      case UpdateDownloading(
          :final progress,
          :final downloadedBytes,
          :final totalBytes
        ):
        final clamped = progress.clamp(0.0, 1.0);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: clamped,
                minHeight: 8,
                backgroundColor: VoltColors.surfaceElevated,
                color: VoltColors.accentAmber,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${(clamped * 100).round()} %',
                  style: const TextStyle(
                    color: VoltColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  totalBytes > 0
                      ? '${_formatMb(downloadedBytes)} / ${_formatMb(totalBytes)}'
                      : _formatMb(downloadedBytes),
                  style: const TextStyle(color: VoltColors.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => _handleClose(state),
                  child: const Text('En arrière-plan'),
                ),
                const SizedBox(width: 6),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: VoltColors.accentCoral,
                  ),
                  onPressed: () => _handleClose(state, cancelActive: true),
                  child: const Text('Annuler'),
                ),
              ],
            ),
          ],
        );

      case UpdateVerifying():
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: const LinearProgressIndicator(
                minHeight: 8,
                backgroundColor: VoltColors.surfaceElevated,
                color: VoltColors.accentCyan,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Vérification de l\'intégrité SHA-256…',
              style: TextStyle(color: VoltColors.textSecondary, fontSize: 13),
            ),
          ],
        );

      case UpdateReadyToInstall(:final release, :final statusNote):
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _UpdateBanner(
              text:
                  'Téléchargement vérifié. Prêt pour l\'installation de VoltLite v${release.version}.',
              bg: VoltColors.emerald14,
              fg: VoltColors.accentEmerald,
            ),
            if (statusNote != null && statusNote.isNotEmpty) ...[
              const SizedBox(height: 10),
              _UpdateBanner(
                text: statusNote,
                bg: VoltColors.amber14,
                fg: VoltColors.accentAmber,
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _handleClose(state),
                    child: const Text('Plus tard'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: VoltColors.accentEmerald,
                      foregroundColor: VoltColors.background,
                    ),
                    onPressed: vm.installReadyUpdate,
                    child: const Text('Installer'),
                  ),
                ),
              ],
            ),
          ],
        );

      case UpdateInstalling(:final release):
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: const LinearProgressIndicator(
                minHeight: 8,
                backgroundColor: VoltColors.surfaceElevated,
                color: VoltColors.accentEmerald,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Extraction et installation de VoltLite v${release.version}…',
              style: const TextStyle(
                color: VoltColors.textSecondary,
                fontSize: 13,
              ),
            ),
          ],
        );

      case UpdateInstalled(:final message):
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _UpdateBanner(
              text: message,
              bg: VoltColors.emerald14,
              fg: VoltColors.accentEmerald,
              selectable: true,
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: () => _handleClose(state),
                child: const Text('Fermer'),
              ),
            ),
          ],
        );

      case UpdateError(:final message, :final release, :final requiresAuth):
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _UpdateBanner(
              text: message,
              bg: VoltColors.coral14,
              fg: VoltColors.accentCoral,
            ),
            if (requiresAuth) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _tokenCtrl,
                obscureText: true,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Jeton GitHub (ghp_… ou github_pat_…)',
                ),
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton(
                  onPressed: () => _handleClose(state),
                  child: const Text('Fermer'),
                ),
                if (release != null)
                  OutlinedButton(
                    onPressed: () => vm.openUpdateReleasePage(release),
                    child: const Text('Ouvrir sur GitHub'),
                  ),
                FilledButton(
                  onPressed: () {
                    if (requiresAuth && _tokenCtrl.text.trim().isNotEmpty) {
                      vm.saveUpdateGitHubToken(_tokenCtrl.text);
                    } else if (release != null && !requiresAuth) {
                      vm.downloadUpdate(release);
                    } else {
                      vm.checkForUpdatesManual();
                    }
                  },
                  child: Text(
                    requiresAuth && _tokenCtrl.text.trim().isNotEmpty
                        ? 'Valider'
                        : 'Réessayer',
                  ),
                ),
              ],
            ),
          ],
        );

      case UpdateIdle():
        return const SizedBox.shrink();
    }
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({
    required this.text,
    required this.bg,
    required this.fg,
    this.selectable = false,
  });

  final String text;
  final Color bg;
  final Color fg;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: fg, fontSize: 13, height: 1.45);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: selectable
          ? SelectableText(text, style: style)
          : Text(text, style: style),
    );
  }
}
