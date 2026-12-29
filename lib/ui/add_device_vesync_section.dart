import 'package:flutter/material.dart';

import '../viewmodel/main_viewmodel.dart';
import 'theme/volt_theme.dart';

class AddDeviceVeSyncSection extends StatefulWidget {
  const AddDeviceVeSyncSection({
    super.key,
    required this.viewModel,
    required this.onDone,
  });

  final MainViewModel viewModel;
  final VoidCallback onDone;

  @override
  State<AddDeviceVeSyncSection> createState() => _AddDeviceVeSyncSectionState();
}

class _AddDeviceVeSyncSectionState extends State<AddDeviceVeSyncSection> {
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _obscurePassword = true;
  bool _loading = false;
  String? _message;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _emailCtrl.text = widget.viewModel.vesyncToken?.email ?? '';
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _loginAndImport() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _message = null;
      _isError = false;
    });
    try {
      final count = await widget.viewModel.loginAndImportVeSync(
        _emailCtrl.text.trim(),
        _passwordCtrl.text,
      );
      if (!mounted) return;
      _passwordCtrl.clear();
      setState(() {
        _loading = false;
        _isError = false;
        _message = count > 0
            ? '$count purificateur${count > 1 ? 's' : ''} importé${count > 1 ? 's' : ''}.'
            : 'Connexion réussie, aucun purificateur VeSync trouvé sur ce compte.';
      });
      if (count > 0) {
        widget.onDone();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _isError = true;
        _message = '$e';
      });
    }
  }

  Future<void> _resync() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _message = null;
      _isError = false;
    });
    try {
      final count = await widget.viewModel.syncVeSyncDevices();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _isError = false;
        _message = count == 0
            ? 'Aucun purificateur VeSync trouvé sur ce compte.'
            : '$count purificateur${count > 1 ? 's' : ''} synchronisé${count > 1 ? 's' : ''}.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _isError = true;
        _message = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        final token = widget.viewModel.vesyncToken;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: VoltColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: VoltColors.cyan14,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: VoltColors.cyan28),
                    ),
                    child: const Icon(
                      Icons.air_rounded,
                      color: VoltColors.accentCyan,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'VeSync / Levoit',
                          style: TextStyle(
                            color: VoltColors.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          'Purificateurs d\'air (Core 200S/300S/400S/600S, Vital, Everest)',
                          style: TextStyle(
                            color: VoltColors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (token != null && token.isValid) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: VoltColors.emerald12,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: VoltColors.emerald40),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.check_circle_rounded,
                            color: VoltColors.accentEmerald,
                            size: 17,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Connecté : ${token.email.isNotEmpty ? token.email : token.accountId}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: VoltColors.accentEmerald,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Région ${token.region} • ${token.countryCode}',
                        style: const TextStyle(
                          color: VoltColors.textSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _loading ? null : _resync,
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('Resynchroniser'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: VoltColors.accentCoral,
                          side: const BorderSide(color: VoltColors.coral28),
                        ),
                        onPressed: _loading
                            ? null
                            : () {
                                widget.viewModel.clearVeSyncToken();
                                _passwordCtrl.clear();
                                setState(() {
                                  _isError = false;
                                  _message = 'Compte VeSync déconnecté.';
                                });
                              },
                        child: const Text('Déconnecter'),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email VeSync / Levoit',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _passwordCtrl,
                obscureText: _obscurePassword,
                onSubmitted: (_) => _loginAndImport(),
                decoration: InputDecoration(
                  labelText: 'Mot de passe VeSync',
                  suffixIcon: IconButton(
                    tooltip: _obscurePassword
                        ? 'Afficher le mot de passe'
                        : 'Masquer le mot de passe',
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                      size: 18,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _loading ? null : _loginAndImport,
                icon: _loading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.air_rounded, size: 18),
                label: Text(
                  _loading
                      ? 'Connexion VeSync…'
                      : 'Connecter et importer (VeSync)',
                ),
              ),
              if (_message != null) ...[
                const SizedBox(height: 10),
                Text(
                  _message!,
                  style: TextStyle(
                    color: _isError
                        ? VoltColors.accentCoral
                        : VoltColors.accentEmerald,
                    fontSize: 13,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
