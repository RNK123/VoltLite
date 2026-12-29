import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';
import 'package:voltlite/data/device_repository.dart';
import 'package:voltlite/model/device_models.dart';
import 'package:voltlite/platform/volt_platform.dart';
import 'package:voltlite/protocol/phone_sync_client.dart';
import 'package:voltlite/protocol/vesync_client.dart';
import 'package:voltlite/protocol/vesync_purifier_controller.dart';
import 'package:voltlite/protocol/vesync_state_reconciler.dart';
import 'package:voltlite/ui/add_device_import_tab.dart';
import 'package:voltlite/ui/desktop/desktop_shell.dart';
import 'package:voltlite/ui/device_detail_screen.dart';
import 'package:voltlite/ui/home_screen.dart';
import 'package:voltlite/ui/theme/volt_theme.dart';
import 'package:voltlite/viewmodel/main_viewmodel.dart';

class _FakePlatform extends VoltPlatform {
  _FakePlatform({this.desktop = true}) : _store = MemoryKeyValueStore();

  final bool desktop;
  final MemoryKeyValueStore _store;

  @override
  bool get isDesktop => desktop;

  @override
  String get appVersion => '2.3.6';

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

const _sampleToken = VeSyncTokenInfo(
  email: 'user@example.test',
  accountId: 'acc-12345',
  token: 'tok-abcdef',
  countryCode: 'FR',
  region: 'EU',
  terminalId: '20123456789abcdef0123456789abcdef',
  timeZone: 'Europe/Paris',
);

const _samplePurifier = DeviceConfig(
  id: 'vesync-cid-400s',
  name: 'Purificateur Salon',
  room: 'Salon',
  type: DeviceType.airPurifier,
  deviceId: 'cid-400s',
  channels: [ChannelConfig(dpId: 1, name: 'Purificateur')],
  provider: 'vesync',
  vesyncCid: 'cid-400s',
  vesyncConfigModule: 'WiFiBTSmartAirPurifier_Core400S_EU',
  vesyncDeviceType: 'LAP-C401S-WUSR',
  vesyncRegion: 'EU',
);

VeSyncClient _mockPurifierClient({
  List<(String url, Map<String, dynamic> body)>? recorded,
  bool failCommands = false,
}) {
  return VeSyncClient(
    transport: (url, rawBody) async {
      final body = Map<String, dynamic>.from(jsonDecode(rawBody) as Map);
      recorded?.add((url, body));

      if (url.endsWith('/authByPWDOrOTM')) {
        return jsonEncode({
          'code': 0,
          'result': {
            'accountID': 'acc-12345',
            'authorizeCode': 'auth-code-xyz',
          },
        });
      }
      if (url.endsWith('/loginByAuthorizeCode4Vesync')) {
        return jsonEncode({
          'code': 0,
          'result': {
            'accountID': 'acc-12345',
            'token': 'tok-abcdef',
            'countryCode': 'FR',
          },
        });
      }
      if (url.endsWith('/devices')) {
        return jsonEncode({
          'code': 0,
          'result': {
            'list': [
              {
                'cid': 'cid-400s',
                'deviceName': 'Purificateur Salon',
                'deviceType': 'LAP-C401S-WUSR',
                'type': 'wifi-air',
                'configModule': 'WiFiBTSmartAirPurifier_Core400S_EU',
                'deviceRegion': 'EU',
                'roomName': 'Salon',
              },
              {
                'cid': 'plug-ignore',
                'deviceName': 'Smart Plug',
                'deviceType': 'ESO15-TB',
                'type': 'wifi-switch',
              },
            ],
          },
        });
      }
      if (url.endsWith('/bypassV2')) {
        final payload = Map<String, dynamic>.from(body['payload'] as Map);
        final method = payload['method'] as String;
        if (method == 'getPurifierStatus') {
          return jsonEncode({
            'code': 0,
            'result': {
              'code': 0,
              'result': {
                'enabled': true,
                'filter_life': 94,
                'mode': 'manual',
                'level': 2,
                'air_quality': 1,
                'air_quality_value': 7,
                'display': true,
                'child_lock': false,
                'configuration': {
                  'auto_preference': {'type': 'quiet', 'room_size': 600},
                },
              },
            },
          });
        }
        if (method == 'getTimer') {
          return jsonEncode({
            'code': 0,
            'result': {
              'code': 0,
              'result': {
                'timers': [
                  {'id': 't-99', 'remain': 1800, 'total': 3600, 'action': 'off'},
                ],
              },
            },
          });
        }
        if (failCommands) {
          return jsonEncode({
            'code': 0,
            'result': {'code': -11201001, 'msg': 'session expired'},
          });
        }
        if (method == 'addTimer') {
          return jsonEncode({
            'code': 0,
            'result': {
              'code': 0,
              'result': {'id': 'timer-42'},
            },
          });
        }
        return jsonEncode({
          'code': 0,
          'result': {'code': 0, 'result': {}},
        });
      }
      throw StateError('Unexpected URL: $url');
    },
    timeZoneProvider: () => 'Europe/Paris',
    deviceModelProvider: () => 'TestHost',
  );
}

void main() {
  group('VeSyncClient', () {
    test('helpers resolve region, baseUrl, md5Hex, and purifier models', () {
      expect(VeSyncClient.md5Hex('hello'), '5d41402abc4b2a76b9719d911017c592');
      expect(VeSyncClient.resolveRegion('FR'), 'EU');
      expect(VeSyncClient.resolveRegion('US'), 'US');
      expect(
        VeSyncClient.resolveRegion('FR', currentRegion: 'US'),
        'US',
      );
      expect(VeSyncClient.baseUrlFor('FR'), VeSyncClient.baseUrlEu);
      expect(VeSyncClient.baseUrlFor('CA'), VeSyncClient.baseUrlUs);
      expect(VeSyncClient.isPurifierDevice('wifi-air', 'Core400S'), isTrue);
      expect(VeSyncClient.isPurifierDevice('', 'LAP-C401S-WUSR'), isTrue);
      expect(VeSyncClient.isPurifierDevice('', 'Vital 200S'), isTrue);
      expect(VeSyncClient.isPurifierDevice('wifi-switch', 'ESO15-TB'), isFalse);
    });

    test('login handles EU→US cross-region retry automatically', () async {
      final urls = <String>[];
      var step2Calls = 0;
      final client = VeSyncClient(
        transport: (url, rawBody) async {
          urls.add(url);
          final body = Map<String, dynamic>.from(jsonDecode(rawBody) as Map);
          if (url.endsWith('/authByPWDOrOTM')) {
            expect(body['password'], VeSyncClient.md5Hex('s3cr3t'));
            return jsonEncode({
              'code': 0,
              'result': {
                'accountID': 'acc-us',
                'authorizeCode': 'code-1',
              },
            });
          }
          if (url.endsWith('/loginByAuthorizeCode4Vesync')) {
            step2Calls++;
            if (step2Calls == 1) {
              return jsonEncode({
                'code': VeSyncClient.crossRegionCode,
                'result': {
                  'bizToken': 'biz-777',
                  'countryCode': 'US',
                  'currentRegion': 'US',
                },
              });
            }
            expect(body['bizToken'], 'biz-777');
            expect(body['regionChange'], 'lastRegion');
            return jsonEncode({
              'code': 0,
              'result': {
                'accountID': 'acc-us',
                'token': 'tok-us-ok',
                'countryCode': 'US',
              },
            });
          }
          throw StateError('Unexpected $url');
        },
      );

      final tok = await client.login(
        email: 'user@example.test',
        password: 's3cr3t',
        countryCode: 'FR',
      );
      expect(tok.region, 'US');
      expect(tok.countryCode, 'US');
      expect(tok.token, 'tok-us-ok');
      expect(urls.last, startsWith(VeSyncClient.baseUrlUs));
    });

    test('fetchDevices, fetchPurifierStatus, and control commands work',
        () async {
      final recorded = <(String, Map<String, dynamic>)>[];
      final client = _mockPurifierClient(recorded: recorded);

      final devices = await client.fetchDevices(_sampleToken);
      expect(devices.length, 1);
      expect(devices.first.cid, 'cid-400s');
      expect(devices.first.room, 'Salon');

      final snap = await client.fetchPurifierStatus(_sampleToken, _samplePurifier);
      expect(snap.state.enabled, isTrue);
      expect(snap.state.pm25, 7);
      expect(snap.state.filterLife, 94);
      expect(snap.state.mode, 'manual');
      expect(snap.state.fanLevel, 2);
      expect(snap.state.autoPreferenceType, 'quiet');
      expect(snap.state.timerRemainingSec, 1800);
      expect(snap.state.timerId, 't-99');

      await client.setPower(_sampleToken, _samplePurifier, false);
      await client.setMode(_sampleToken, _samplePurifier, 'sleep');
      await client.setFanLevel(_sampleToken, _samplePurifier, 3);
      await client.setDisplay(_sampleToken, _samplePurifier, false);
      await client.setChildLock(_sampleToken, _samplePurifier, true);
      await client.setAutoPreference(_sampleToken, _samplePurifier, 'efficient', 0);
      final timerId = await client.setTimer(_sampleToken, _samplePurifier, 3600);
      expect(timerId, 'timer-42');
      await client.clearTimer(_sampleToken, _samplePurifier);
      await client.resetFilter(_sampleToken, _samplePurifier);

      final bypassMethods = recorded
          .where((e) => e.$1.endsWith('/bypassV2'))
          .map((e) => (e.$2['payload'] as Map)['method'])
          .toList();
      expect(
        bypassMethods,
        containsAll([
          'getPurifierStatus',
          'getTimer',
          'setSwitch',
          'setPurifierMode',
          'setLevel',
          'setDisplay',
          'setChildLock',
          'setAutoPreference',
          'addTimer',
          'delTimer',
          'resetFilter',
        ]),
      );
    });
  });

  group('VeSyncStateReconciler', () {
    test('holds optimistic state against stale cloud polls until confirmed', () {
      const initial = AirPurifierState(enabled: false, mode: 'auto', fanLevel: 1);
      var rec = VeSyncStateReconciler.recordFanLevel(
        const VeSyncReconcilerState(lastCloud: initial),
        3,
        initial,
        1000,
      );
      final optimistic = initial.copyWith(enabled: true, mode: 'manual', fanLevel: 3);

      // Stale cloud poll 5 seconds later still reports OFF/auto/1 -> keep optimistic
      final (rec1, merged1) = VeSyncStateReconciler.reconcileCloud(
        rec,
        optimistic,
        initial.copyWith(pm25: 12),
        6000,
      );
      expect(merged1.enabled, isTrue);
      expect(merged1.mode, 'manual');
      expect(merged1.fanLevel, 3);
      expect(merged1.pm25, 12);

      // Cloud catches up -> override clears
      final (rec2, merged2) = VeSyncStateReconciler.reconcileCloud(
        rec1,
        merged1,
        const AirPurifierState(enabled: true, mode: 'manual', fanLevel: 3, pm25: 9),
        12000,
      );
      expect(rec2.enabled, isNull);
      expect(rec2.mode, isNull);
      expect(rec2.fanLevel, isNull);
      expect(merged2.pm25, 9);
    });
  });

  group('VeSyncPurifierController', () {
    test('updates optimistically and rolls back cleanly on command error',
        () async {
      final ctrl = VeSyncPurifierController(
        config: _samplePurifier,
        tokenProvider: () => _sampleToken,
        client: _mockPurifierClient(failCommands: true),
      );
      addTearDown(ctrl.dispose);

      await ctrl.refresh();
      expect(ctrl.state.value.connectionState, ConnectionState.cloud);
      expect(ctrl.state.value.purifier.enabled, isTrue);
      expect(ctrl.state.value.purifier.pm25, 7);

      // Failing power command rolls back to enabled=true with French error message
      await ctrl.setPurifierPower(false);
      expect(ctrl.state.value.purifier.enabled, isTrue);
      expect(ctrl.state.value.errorMessage, contains('Session VeSync expirée'));
    });
  });

  group('Repository, PhoneSync & ViewModel VeSync + channel sync', () {
    test('exports and imports devices + vesyncToken and preserves custom channel names',
        () async {
      final platform = _FakePlatform();
      final vm = MainViewModel(
        platform,
        autoCheckUpdate: false,
        vesyncClient: _mockPurifierClient(),
      );
      addTearDown(vm.dispose);

      final count = await vm.loginAndImportVeSync('user@example.test', 'secret');
      expect(count, 1);
      expect(vm.hasVeSyncToken, isTrue);
      expect(vm.devices.single.type, DeviceType.airPurifier);
      expect(vm.devices.single.isVeSync, isTrue);

      vm.addOrUpdateDevice(
        const DeviceConfig(
          id: 'strip-1',
          name: 'Multiprise Bureau',
          room: 'Bureau',
          type: DeviceType.powerStrip,
          deviceId: 'strip-1',
          channels: [
            ChannelConfig(dpId: 1, name: 'PC', commandCode: 'switch_1'),
            ChannelConfig(dpId: 2, name: 'Écran', commandCode: 'switch_2'),
          ],
        ),
      );

      final exported = vm.exportDevicesJson();
      final parsed = PhoneSyncClient.parseExportPayload(exported);
      expect(parsed.devices.length, 2);
      expect(parsed.vesyncToken, isNotNull);
      expect(parsed.vesyncToken!.email, 'user@example.test');

      // Importing into a fresh VM restores both devices and VeSync token
      final platform2 = _FakePlatform();
      final vm2 = MainViewModel(
        platform2,
        autoCheckUpdate: false,
        vesyncClient: _mockPurifierClient(),
      );
      addTearDown(vm2.dispose);
      vm2.importDevicesFromJson(exported);
      expect(vm2.devices.length, 2);
      expect(vm2.hasVeSyncToken, isTrue);
      expect(vm2.findDevice('strip-1')!.channels[0].name, 'PC');

      // Re-importing generic names from another peer keeps existing custom names
      vm2.importDevicesFromJson(
        jsonEncode({
          'devices': [
            const DeviceConfig(
              id: 'strip-1',
              name: 'Multiprise Bureau',
              room: 'Bureau',
              type: DeviceType.powerStrip,
              deviceId: 'strip-1',
              channels: [
                ChannelConfig(dpId: 1, name: 'Principal', commandCode: 'switch_1'),
                ChannelConfig(dpId: 2, name: 'Canal 2', commandCode: 'switch_2'),
              ],
            ).toJson(),
          ],
        }),
      );
      expect(vm2.findDevice('strip-1')!.channels[0].name, 'PC');
      expect(vm2.findDevice('strip-1')!.channels[1].name, 'Écran');

      // DeviceRepository roundtrip persists vesyncToken cleanly
      final repo = DeviceRepository(platform2.store);
      expect(repo.loadVeSyncToken()?.accountId, 'acc-12345');
    });
  });

  group('Purifier & Power Toggle UI widgets', () {
    testWidgets('DesktopShell renders purifier card with power button & VeSync inspector',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = MainViewModel(
        _FakePlatform(desktop: true),
        autoCheckUpdate: false,
        vesyncClient: _mockPurifierClient(),
      );
      addTearDown(vm.dispose);

      await vm.loginAndImportVeSync('user@example.test', 'secret');

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DesktopShell(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Purificateur Salon'), findsOneWidget);
      expect(find.text('PM2.5 7 µg/m³'), findsOneWidget);
      expect(find.text('Très bonne'), findsOneWidget);
      expect(find.text('Filtre 94%'), findsOneWidget);
      // Unified circular Power button (no ON/OFF text button)
      expect(find.byIcon(Icons.power_settings_new_rounded), findsOneWidget);

      // Clicking card opens VeSync inspector panel
      await tester.tap(find.text('Purificateur Salon'));
      await tester.pumpAndSettle();
      expect(find.text('QUALITÉ DE L\'AIR'), findsOneWidget);
      expect(find.text('PRÉFÉRENCE AUTO'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('DIAGNOSTIC VESYNC'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('DIAGNOSTIC VESYNC'), findsOneWidget);
      expect(find.text('LAP-C401S-WUSR'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Mobile HomeScreen & DeviceDetailScreen render purifier and unified multiprise power button',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = MainViewModel(
        _FakePlatform(desktop: false),
        autoCheckUpdate: false,
        vesyncClient: _mockPurifierClient(),
      );
      addTearDown(vm.dispose);

      await vm.loginAndImportVeSync('user@example.test', 'secret');
      vm.addOrUpdateDevice(
        const DeviceConfig(
          id: 'strip-1',
          name: 'Multiprise Salon',
          room: 'Salon',
          type: DeviceType.powerStrip,
          deviceId: 'strip-1',
          channels: [
            ChannelConfig(dpId: 1, name: 'TV', commandCode: 'switch_1'),
            ChannelConfig(dpId: 2, name: 'Console', commandCode: 'switch_2'),
          ],
        ),
      );

      // 1. Mobile HomeScreen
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
      expect(find.text('Purificateur Salon'), findsOneWidget);
      expect(find.text('PM2.5 7 µg/m³'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Mobile DeviceDetailScreen for PowerStrip uses unified Power button
      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DeviceDetailScreen(
            viewModel: vm,
            deviceId: 'strip-1',
            onBack: () {},
            onEdit: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Tout allumer'), findsNothing);
      expect(find.text('Tout éteindre'), findsNothing);
      expect(find.byTooltip('Tout allumer'), findsOneWidget);
      await tester.tap(find.byTooltip('Tout allumer'));
      await tester.pumpAndSettle();
      expect(vm.deviceStateNotifier('strip-1').value.isAnyOn, isTrue);
      expect(find.byTooltip('Tout éteindre'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3. Mobile DeviceDetailScreen for AirPurifier
      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DeviceDetailScreen(
            viewModel: vm,
            deviceId: 'vesync-cid-400s',
            onBack: () {},
            onEdit: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mode & Vitesse'), findsOneWidget);
      expect(find.text('Préférence Auto'), findsOneWidget);
      expect(find.text('Écran / LEDs'), findsOneWidget);
      expect(find.text('Verrouillage enfant'), findsOneWidget);
      expect(find.text('Réinitialiser le filtre'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AddDeviceImportTab VeSync segment logs in and imports purifier',
        (tester) async {
      final vm = MainViewModel(
        _FakePlatform(desktop: true),
        autoCheckUpdate: false,
        vesyncClient: _mockPurifierClient(),
      );
      addTearDown(vm.dispose);

      var doneCalled = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: Scaffold(
            body: AddDeviceImportTab(
              viewModel: vm,
              onDone: () => doneCalled = true,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('VeSync'));
      await tester.pumpAndSettle();
      expect(find.text('VeSync / Levoit'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Email VeSync / Levoit'),
        'user@example.test',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Mot de passe VeSync'),
        'secret',
      );
      await tester.tap(find.text('Connecter et importer (VeSync)'));
      await tester.pumpAndSettle();

      expect(doneCalled, isTrue);
      expect(vm.devices.length, 1);
      expect(vm.devices.single.type, DeviceType.airPurifier);
      expect(tester.takeException(), isNull);
    });
  });
}
