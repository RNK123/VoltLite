import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'platform/volt_platform.dart';
import 'ui/add_device_screen.dart';
import 'ui/desktop/desktop_shell.dart';
import 'ui/device_detail_screen.dart';
import 'ui/home_screen.dart';
import 'ui/theme/volt_theme.dart';
import 'util/diagnostic_log.dart';
import 'viewmodel/main_viewmodel.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final platform = VoltPlatform.createDefault();
  await platform.initialize();
  DiagnosticLog.install(platform.logDir);

  FlutterError.onError = (details) {
    DiagnosticLog.recordError(
      'ERROR',
      'flutter',
      details.exception,
      details.stack,
    );
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    DiagnosticLog.recordError('ERROR', 'platform', error, stack);
    return true;
  };

  final viewModel = MainViewModel(platform);
  runApp(VoltLiteRoot(viewModel: viewModel));
}

sealed class VoltScreen {
  const VoltScreen();
}

class HomeVoltScreen extends VoltScreen {
  const HomeVoltScreen();
}

class DetailVoltScreen extends VoltScreen {
  const DetailVoltScreen(this.deviceId);
  final String deviceId;
}

class AddEditVoltScreen extends VoltScreen {
  const AddEditVoltScreen([this.deviceId]);
  final String? deviceId;
}

class VoltLiteRoot extends StatefulWidget {
  const VoltLiteRoot({super.key, required this.viewModel});

  final MainViewModel viewModel;

  @override
  State<VoltLiteRoot> createState() => _VoltLiteRootState();
}

class _VoltLiteRootState extends State<VoltLiteRoot>
    with WidgetsBindingObserver {
  VoltScreen _screen = const HomeVoltScreen();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.viewModel.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        widget.viewModel.setForeground(true);
        widget.viewModel.onAppResumed();
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        widget.viewModel.onAppPaused();
        widget.viewModel.setForeground(false);
      case AppLifecycleState.detached:
        break;
    }
  }

  void _goHome() => setState(() => _screen = const HomeVoltScreen());

  void _openDevice(String id) {
    widget.viewModel.preWarmDevice(id);
    setState(() => _screen = DetailVoltScreen(id));
  }

  void _openAdd() => setState(() => _screen = const AddEditVoltScreen());

  void _openEdit(String id) => setState(() => _screen = AddEditVoltScreen(id));

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VoltLite',
      debugShowCheckedModeBanner: false,
      theme: VoltTheme.buildDarkTheme(),
      home: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 820) {
            return DesktopShell(viewModel: widget.viewModel);
          }
          return CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () {
                if (_screen is! HomeVoltScreen) _goHome();
              },
            },
            child: Focus(
              autofocus: true,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 110),
                child: switch (_screen) {
                  HomeVoltScreen() => HomeScreen(
                      key: const ValueKey('home'),
                      viewModel: widget.viewModel,
                      onOpenDevice: _openDevice,
                      onAddDevice: _openAdd,
                    ),
                  DetailVoltScreen(:final deviceId) => DeviceDetailScreen(
                      key: ValueKey('detail-$deviceId'),
                      viewModel: widget.viewModel,
                      deviceId: deviceId,
                      onBack: _goHome,
                      onEdit: () => _openEdit(deviceId),
                    ),
                  AddEditVoltScreen(:final deviceId) => AddDeviceScreen(
                      key: ValueKey('add-${deviceId ?? 'new'}'),
                      viewModel: widget.viewModel,
                      existingDeviceId: deviceId,
                      onBack: _goHome,
                    ),
                },
              ),
            ),
          );
        },
      ),
    );
  }
}
