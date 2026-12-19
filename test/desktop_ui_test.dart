import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voltlite/model/device_models.dart';
import 'package:voltlite/platform/volt_platform.dart';
import 'package:voltlite/ui/desktop/desktop_shell.dart';
import 'package:voltlite/ui/theme/volt_theme.dart';
import 'package:voltlite/viewmodel/main_viewmodel.dart';

class _FakeDesktopPlatform extends VoltPlatform {
  _FakeDesktopPlatform() : _store = MemoryKeyValueStore();

  final MemoryKeyValueStore _store;

  @override
  bool get isDesktop => true;

  @override
  String get appVersion => '2.0.0';

  @override
  Directory get logDir => Directory.systemTemp;

  @override
  Directory get updateCacheDir => Directory.systemTemp;

  @override
  KeyValueStore get store => _store;

  @override
  Future<String> installDownloadedUpdate(File file, String releaseTag) async =>
      'Installed $releaseTag';

  @override
  Future<bool> openUrl(String url) async => true;

  @override
  Future<bool> saveQrAndOpenCompanionApp(
    String content,
    CompanionApp app,
  ) async =>
      true;
}

MainViewModel _createSeededViewModel() {
  final vm = MainViewModel(_FakeDesktopPlatform(), autoCheckUpdate: false);
  vm.addOrUpdateDevice(
    const DeviceConfig(
      id: 'plug-1',
      name: 'Lampe Bureau',
      room: 'Bureau',
      type: DeviceType.smartPlug,
      ip: '192.168.1.20',
      deviceId: 'dev-plug-1',
    ),
  );
  vm.addOrUpdateDevice(
    const DeviceConfig(
      id: 'strip-1',
      name: 'Multiprise Bureau',
      room: 'Bureau',
      type: DeviceType.powerStrip,
      ip: '192.168.1.21',
      deviceId: 'dev-strip-1',
      channels: [
        ChannelConfig(dpId: 1, name: 'PC', commandCode: 'switch_1'),
        ChannelConfig(dpId: 2, name: 'Écran', commandCode: 'switch_2'),
        ChannelConfig(dpId: 3, name: 'Lampe', commandCode: 'switch_3'),
        ChannelConfig(dpId: 4, name: 'Chargeur', commandCode: 'switch_4'),
      ],
    ),
  );
  vm.addOrUpdateDevice(
    const DeviceConfig(
      id: 'shutter-1',
      name: 'Volet Salon',
      room: 'Salon',
      type: DeviceType.rollerShutter,
      ip: '192.168.1.22',
      deviceId: 'dev-shutter-1',
      channels: [],
    ),
  );
  return vm;
}

void _setSurfaceSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  group('DesktopShell UI', () {
    testWidgets('renders single-page workspace, room chips, and unified grid at 1280x800',
        (tester) async {
      _setSurfaceSize(tester, const Size(1280, 800));
      final vm = _createSeededViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DesktopShell(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('VoltLite'), findsOneWidget);
      // Room filter chips shown when >1 room
      expect(find.text('Tous'), findsOneWidget);
      expect(find.text('Bureau'), findsWidgets);
      expect(find.text('Salon'), findsWidgets);
      // No old 3-category section headers
      expect(find.text('PRISES & INTERRUPTEURS'), findsNothing);
      expect(find.text('MULTIPRISES & CANAUX'), findsNothing);
      expect(find.text('VOLETS ROULANTS'), findsNothing);
      // Unified grid shows all devices
      expect(find.text('Lampe Bureau'), findsOneWidget);
      expect(find.text('Multiprise Bureau'), findsOneWidget);
      expect(find.text('Volet Salon'), findsOneWidget);
      // Circular power button tooltip on power strip
      expect(find.byTooltip('Tout allumer'), findsOneWidget);
    });

    testWidgets('selecting a device opens and closes the right inspector panel',
        (tester) async {
      _setSurfaceSize(tester, const Size(1280, 800));
      final vm = _createSeededViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DesktopShell(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DIAGNOSTIC RÉSEAU'), findsNothing);

      await tester.tap(find.text('Lampe Bureau'));
      await tester.pumpAndSettle();

      expect(find.text('TÉLÉMÉTRIE'), findsOneWidget);
      expect(find.text('DIAGNOSTIC RÉSEAU'), findsOneWidget);
      expect(find.text('192.168.1.20'), findsOneWidget);

      await tester.tap(find.byTooltip('Fermer l\'inspecteur (Échap)'));
      await tester.pumpAndSettle();

      expect(find.text('DIAGNOSTIC RÉSEAU'), findsNothing);
    });

    testWidgets('filters by room chips and by on-demand search in header',
        (tester) async {
      _setSurfaceSize(tester, const Size(1280, 800));
      final vm = _createSeededViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DesktopShell(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Salon').first);
      await tester.pumpAndSettle();

      expect(find.text('Volet Salon'), findsOneWidget);
      expect(find.text('Lampe Bureau'), findsNothing);

      await tester.tap(find.text('Tous').first);
      await tester.pumpAndSettle();
      expect(find.text('Lampe Bureau'), findsOneWidget);

      // Search is on-demand: open via header toggle
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.byTooltip('Rechercher (Ctrl+K)'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Multiprise');
      await tester.pumpAndSettle();

      expect(find.text('Multiprise Bureau'), findsOneWidget);
      expect(find.text('Lampe Bureau'), findsNothing);
      expect(find.text('Volet Salon'), findsNothing);
    });

    testWidgets('quick card controls toggle outlet and move roller shutter',
        (tester) async {
      _setSurfaceSize(tester, const Size(1280, 800));
      final vm = _createSeededViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DesktopShell(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('PC'));
      await tester.pumpAndSettle();
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[1], isTrue);

      // No inline rename button on home screen; long-press opens rename dialog
      expect(find.byIcon(Icons.edit_rounded), findsNothing);
      await tester.longPress(find.text('PC'));
      await tester.pumpAndSettle();
      expect(find.text('Renommer la prise'), findsOneWidget);
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ouvrir'));
      await tester.pumpAndSettle();
      expect(
        vm.deviceStateNotifier('shutter-1').value.shutterMoving,
        ShutterDirection.opening,
      );
    });

    testWidgets('opens desktop Add Device modal from header button',
        (tester) async {
      _setSurfaceSize(tester, const Size(1280, 800));
      final vm = _createSeededViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DesktopShell(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ajouter'));
      await tester.pumpAndSettle();
      // Let detectCurrentSsidHint's 1.5s fake timeout finish cleanly.
      await tester.pump(const Duration(seconds: 2));

      expect(find.text('Ajouter un appareil'), findsOneWidget);
      expect(find.text('Appairer'), findsOneWidget);
      expect(find.text('Importer'), findsOneWidget);
      expect(find.text('Scan LAN'), findsOneWidget);
      expect(find.text('Manuel'), findsOneWidget);
    });

    testWidgets('renders cleanly at compact desktop width 840x600 with inspector',
        (tester) async {
      _setSurfaceSize(tester, const Size(840, 600));
      final vm = _createSeededViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DesktopShell(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Multiprise Bureau'));
      await tester.pumpAndSettle();

      expect(find.text('DIAGNOSTIC RÉSEAU'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('clears stale selection when selected device is removed externally',
        (tester) async {
      _setSurfaceSize(tester, const Size(1280, 800));
      final vm = _createSeededViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DesktopShell(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Lampe Bureau'));
      await tester.pumpAndSettle();
      expect(find.text('DIAGNOSTIC RÉSEAU'), findsOneWidget);

      vm.deleteDevice('plug-1');
      await tester.pumpAndSettle();

      expect(find.text('DIAGNOSTIC RÉSEAU'), findsNothing);
      expect(find.text('Lampe Bureau'), findsNothing);
      expect(find.text('Multiprise Bureau'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('handles device telemetry update without rebuilding unrelated cards',
        (tester) async {
      _setSurfaceSize(tester, const Size(1280, 800));
      final vm = _createSeededViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DesktopShell(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      final initialStripElement = tester.element(find.text('Multiprise Bureau'));
      final initialShutterElement = tester.element(find.text('Volet Salon'));

      // Trigger a single-device runtime state update on plug-1.
      vm.toggleChannel('plug-1', 1);
      await tester.pump();

      expect(vm.deviceStateNotifier('plug-1').value.channelStates[1], isTrue);
      expect(
        identical(
          tester.element(find.text('Multiprise Bureau')),
          initialStripElement,
        ),
        isTrue,
      );
      expect(
        identical(
          tester.element(find.text('Volet Salon')),
          initialShutterElement,
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
