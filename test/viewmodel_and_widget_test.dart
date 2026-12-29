import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voltlite/model/device_models.dart';
import 'package:voltlite/platform/volt_platform.dart';
import 'package:voltlite/protocol/smart_life_importer.dart';
import 'package:voltlite/protocol/tuya_transport.dart';
import 'package:voltlite/ui/add_device_import_tab.dart';
import 'package:voltlite/ui/add_device_pair_tab.dart';
import 'package:voltlite/ui/home_screen.dart';
import 'package:voltlite/ui/theme/volt_theme.dart';
import 'package:voltlite/viewmodel/main_viewmodel.dart';

class _FakeVoltPlatform extends VoltPlatform {
  _FakeVoltPlatform() : _store = MemoryKeyValueStore();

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

void main() {
  group('MainViewModel', () {
    test('saveSmartLifeToken updates the connected account state', () {
      final platform = _FakeVoltPlatform();
      final vm = MainViewModel(platform, autoCheckUpdate: false);
      addTearDown(vm.dispose);
      const token = SmartLifeTokenInfo(
        endpoint: 'https://example.test',
        uid: 'user-1',
        accessToken: 'access',
        refreshToken: 'refresh',
        expireTimeMs: 123456,
      );

      vm.saveSmartLifeToken(token);

      expect(vm.smartLifeToken, token);
    });

    test('importPairedSmartLifeDevice applies LAN IP and protocol overrides',
        () async {
      final platform = _FakeVoltPlatform();
      final vm = MainViewModel(platform, autoCheckUpdate: false);
      addTearDown(vm.dispose);
      const token = SmartLifeTokenInfo(
        endpoint: 'https://example.test',
        uid: 'user-2',
        accessToken: 'access',
        refreshToken: 'refresh',
        expireTimeMs: 123456,
      );
      const imported = SmartLifeImportedDevice(
        id: 'paired-device',
        name: 'Imported',
        localKey: '0123456789abcdef',
        category: 'cz',
        roomName: 'Maison',
        channels: [ChannelConfig(dpId: 1, name: 'Principal')],
        lanIp: '192.168.1.20',
      );

      await vm.importPairedSmartLifeDevice(
        tokenInfo: token,
        imported: imported,
        customName: 'Lampe appairée',
        customRoom: 'Bureau',
        customType: DeviceType.smartPlug,
        customChannels: const [ChannelConfig(dpId: 1, name: 'Prise')],
        lanIpOverride: '192.168.1.42',
        protocolVersionOverride: TuyaProtocolVersion.v34,
      );

      final saved = vm.findDevice('paired-device')!;
      expect(vm.smartLifeToken, token);
      expect(saved.ip, '192.168.1.42');
      expect(saved.protocolVersion, TuyaProtocolVersion.v34);
      expect(saved.name, 'Lampe appairée');
      expect(saved.room, 'Bureau');
    });

    test('channel toggle, toggleAll, rename, shutter, and mergeImportedDevice',
        () {
      final platform = _FakeVoltPlatform();
      final vm = MainViewModel(platform, autoCheckUpdate: false);
      addTearDown(vm.dispose);

      const strip = DeviceConfig(
        id: 'strip-1',
        name: 'Multiprise Bureau',
        room: 'Bureau',
        type: DeviceType.powerStrip,
        channels: [
          ChannelConfig(dpId: 1, name: 'Principal', commandCode: 'switch_1'),
          ChannelConfig(dpId: 2, name: 'Canal 2', commandCode: 'switch_2'),
        ],
      );
      vm.addOrUpdateDevice(strip);
      expect(vm.devices.length, 1);

      vm.toggleChannel('strip-1', 1);
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[1], isTrue);

      vm.toggleAllChannels('strip-1', true);
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[2], isTrue);

      vm.renameChannel('strip-1', 2, '   Moniteur Ultra Large 1234567890   ');
      final renamed = vm.findDevice('strip-1')!.channels[1].name;
      expect(renamed.length, MainViewModel.maxChannelNameLength);
      expect(renamed, startsWith('Moniteur'));

      // Merging re-imported generic channels preserves custom name
      final merged = MainViewModel.mergeImportedDevice(
        existing: vm.findDevice('strip-1'),
        id: 'strip-1',
        name: 'Multiprise Bureau',
        defaultRoom: 'Maison',
        category: 'pc',
        rawChannels: const [
          ChannelConfig(dpId: 1, name: 'Principal', commandCode: 'switch_1'),
          ChannelConfig(dpId: 2, name: 'Canal 2', commandCode: 'switch_2'),
        ],
        localKey: '0123456789abcdef',
        lanIp: '192.168.1.33',
      );
      expect(merged.channels[1].name, renamed);
      expect(merged.room, 'Bureau');

      // JSON import merges by deviceId
      vm.importDevicesFromJson(
        jsonEncode({
          'devices': [
            const DeviceConfig(
              id: 'shutter-1',
              name: 'Volet Chambre',
              room: 'Chambre',
              type: DeviceType.rollerShutter,
              deviceId: 'shutter-1',
              channels: [],
            ).toJson(),
          ],
        }),
      );
      expect(vm.devices.length, 2);
      vm.controlShutter('shutter-1', 'open');
      expect(
        vm.deviceStateNotifier('shutter-1').value.shutterMoving,
        ShutterDirection.opening,
      );
      vm.setShutterPosition('shutter-1', 65);
      expect(vm.deviceStateNotifier('shutter-1').value.shutterPosition, 65);

      vm.deleteDevice('strip-1');
      expect(vm.devices.map((d) => d.id).toList(), ['shutter-1']);
    });
  });

  group('Add-device widget tests', () {
    testWidgets('pair tab updates Smart Life status and toggles password',
        (tester) async {
      final platform = _FakeVoltPlatform();
      final vm = MainViewModel(platform, autoCheckUpdate: false);
      addTearDown(vm.dispose);

      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: VoltTheme.buildDarkTheme(),
            home: Scaffold(
              body: AddDevicePairTab(
                viewModel: vm,
                onNeedSmartLifeLogin: () {},
                onDone: () {},
              ),
            ),
          ),
        );
        // The tab checks the current SSID via Process.run on desktop.
        await Future<void>.delayed(const Duration(milliseconds: 1600));
      });
      await tester.pump();

      expect(
        find.text(
          'Connectez Smart Life (onglet Importer) pour récupérer la Local Key automatiquement, ou utilisez un jeton manuel.',
        ),
        findsOneWidget,
      );

      const token = SmartLifeTokenInfo(
        endpoint: 'https://example.test',
        uid: 'widget-user',
        accessToken: 'access',
        refreshToken: 'refresh',
        expireTimeMs: 123456,
      );
      vm.saveSmartLifeToken(token);
      await tester.pump();
      expect(
        find.text(
          'Compte Smart Life connecté — la Local Key sera récupérée automatiquement.',
        ),
        findsOneWidget,
      );

      final passwordField =
          find.widgetWithText(TextField, 'Mot de passe Wi-Fi');
      await tester.ensureVisible(passwordField);
      expect(
        tester.widget<TextField>(passwordField).obscureText,
        isTrue,
      );
      await tester.tap(find.byIcon(Icons.visibility_rounded));
      await tester.pump();
      expect(
        tester.widget<TextField>(passwordField).obscureText,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('import tab selects companion app and switches sub-tabs',
        (tester) async {
      final platform = _FakeVoltPlatform();
      final vm = MainViewModel(platform, autoCheckUpdate: false);
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: Scaffold(
            body: AddDeviceImportTab(
              viewModel: vm,
              onDone: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Importer depuis Smart Life'), findsOneWidget);
      final tuyaSmart = find.text('Tuya Smart');
      await tester.ensureVisible(tuyaSmart);
      await tester.tap(tuyaSmart);
      await tester.pump();
      expect(find.text('Importer depuis Tuya Smart'), findsOneWidget);

      final cloudTab = find.text('Tuya IoT (API)');
      await tester.ensureVisible(cloudTab);
      await tester.tap(cloudTab);
      await tester.pump();
      expect(find.text('Importer via Tuya IoT Platform'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('HomeScreen widget', () {
    testWidgets('renders devices without Tout est éteint status pill',
        (tester) async {
      final platform = _FakeVoltPlatform();
      final vm = MainViewModel(platform, autoCheckUpdate: false);
      addTearDown(vm.dispose);

      vm.addOrUpdateDevice(
        const DeviceConfig(
          id: 'plug-1',
          name: 'Lampe Bureau',
          room: 'Bureau',
          type: DeviceType.smartPlug,
        ),
      );
      vm.addOrUpdateDevice(
        const DeviceConfig(
          id: 'shutter-1',
          name: 'Volet Chambre',
          room: 'Chambre',
          type: DeviceType.rollerShutter,
          channels: [],
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: HomeScreen(
            viewModel: vm,
            onOpenDevice: (_) {},
            onAddDevice: () {},
          ),
        ),
      );
      await tester.pump();

      expect(find.text('VoltLite'), findsOneWidget);
      expect(find.text('Lampe Bureau'), findsOneWidget);
      expect(find.text('Volet Chambre'), findsOneWidget);
      expect(find.text('Tout est éteint'), findsNothing);
    });

    testWidgets('3-dots icon opens bottom sheet with zero overflow',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final platform = _FakeVoltPlatform();
      final vm = MainViewModel(platform, autoCheckUpdate: false);
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: HomeScreen(
            viewModel: vm,
            onOpenDevice: (_) {},
            onAddDevice: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();

      expect(find.text('100 % Local'), findsOneWidget);
      expect(find.text('Synchro Téléphone'), findsOneWidget);
      expect(find.text('Mises à jour'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'mobile home hides inline rename icon and renames on long press',
        (tester) async {
      final platform = _FakeVoltPlatform();
      final vm = MainViewModel(platform, autoCheckUpdate: false);
      addTearDown(vm.dispose);

      vm.addOrUpdateDevice(
        const DeviceConfig(
          id: 'strip-home',
          name: 'Multiprise',
          room: 'Bureau',
          type: DeviceType.powerStrip,
          ip: '192.168.1.40',
          deviceId: 'dev-strip-home',
          channels: [
            ChannelConfig(dpId: 1, name: 'PC'),
            ChannelConfig(dpId: 2, name: 'Écran'),
          ],
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: HomeScreen(
            viewModel: vm,
            onOpenDevice: (_) {},
            onAddDevice: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.edit_rounded), findsNothing);
      await tester.longPress(find.text('PC'));
      await tester.pumpAndSettle();
      expect(find.text('Renommer la prise'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'narrow mobile shutter buttons stay single-line and outlets fill 2-col grid',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final platform = _FakeVoltPlatform();
      final vm = MainViewModel(platform, autoCheckUpdate: false);
      addTearDown(vm.dispose);

      vm.addOrUpdateDevice(
        const DeviceConfig(
          id: 'shutter-narrow',
          name: 'Wi-Fi Curtian Switch',
          room: 'Chambre',
          type: DeviceType.rollerShutter,
          ip: '192.168.1.30',
          deviceId: 'dev-shutter',
        ),
      );
      vm.addOrUpdateDevice(
        const DeviceConfig(
          id: 'strip-narrow',
          name: 'Multiprises bureau',
          room: 'Ma "Maison"',
          type: DeviceType.powerStrip,
          ip: '192.168.1.31',
          deviceId: 'dev-strip',
          channels: [
            ChannelConfig(dpId: 1, name: 'Principal'),
            ChannelConfig(dpId: 2, name: 'Canal 2'),
            ChannelConfig(dpId: 3, name: 'Canal 3'),
            ChannelConfig(dpId: 4, name: 'Canal 4'),
          ],
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: HomeScreen(
            viewModel: vm,
            onOpenDevice: (_) {},
            onAddDevice: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Shutter button labels stay single-line with equal heights.
      final ouvrirSize = tester.getSize(find.text('Ouvrir'));
      final stopSize = tester.getSize(find.text('Stop'));
      final fermerSize = tester.getSize(find.text('Fermer'));
      expect(ouvrirSize.height, closeTo(stopSize.height, 1.0));
      expect(fermerSize.height, closeTo(stopSize.height, 1.0));

      // Power strip channels form a balanced 2x2 grid (rows aligned, equal tile widths).
      final c1 = tester.getRect(find
          .ancestor(
            of: find.text('Principal'),
            matching: find.byType(InkWell),
          )
          .first);
      final c2 = tester.getRect(find
          .ancestor(
            of: find.text('Canal 2'),
            matching: find.byType(InkWell),
          )
          .first);
      final c3 = tester.getRect(find
          .ancestor(
            of: find.text('Canal 3'),
            matching: find.byType(InkWell),
          )
          .first);
      final c4 = tester.getRect(find
          .ancestor(
            of: find.text('Canal 4'),
            matching: find.byType(InkWell),
          )
          .first);
      expect(c1.width, closeTo(c2.width, 1.0));
      expect(c3.width, closeTo(c4.width, 1.0));
      expect(c1.top, closeTo(c2.top, 1.0));
      expect(c3.top, closeTo(c4.top, 1.0));
      expect(tester.takeException(), isNull);
    });
  });

  group('VoltTheme & Core regression tests', () {
    test('VoltTheme.buildDarkTheme sets explicit light text colors', () {
      final theme = VoltTheme.buildDarkTheme();
      expect(theme.textTheme.bodyMedium?.color?.computeLuminance(),
          greaterThan(0.3));
      expect(theme.textTheme.bodySmall?.color?.computeLuminance(),
          greaterThan(0.3));
      expect(
        theme.dialogTheme.titleTextStyle?.color,
        VoltColors.textPrimary,
      );
      expect(
        theme.dialogTheme.contentTextStyle?.color,
        VoltColors.textSecondary,
      );
      expect(theme.popupMenuTheme.textStyle?.color, VoltColors.textPrimary);
      expect(theme.listTileTheme.textColor, VoltColors.textPrimary);
      expect(theme.bottomSheetTheme.backgroundColor, VoltColors.surface);
    });

    test(
        'SocketFrameReader.dispose unblocks in-flight readNextFrame immediately',
        () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final client = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      addTearDown(client.destroy);
      final reader = SocketFrameReader(client);

      final sw = Stopwatch()..start();
      final readFuture = reader.readNextFrame(const Duration(seconds: 30));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await reader.dispose();
      final frame = await readFuture;
      sw.stop();

      expect(frame, isNull);
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });

    test('MainViewModel.dispose does not throw while async tasks settle',
        () async {
      final platform = _FakeVoltPlatform();
      final vm = MainViewModel(platform, autoCheckUpdate: false);
      vm.addOrUpdateDevice(
        const DeviceConfig(
          id: 'plug-async',
          name: 'Lampe',
          room: 'Salon',
          type: DeviceType.smartPlug,
          ip: '192.168.1.99',
          deviceId: 'dev-async',
        ),
      );
      // Trigger async work and dispose immediately
      vm.discoverPhoneSyncPeers();
      vm.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
  });
}
