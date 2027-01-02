import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voltlite/data/device_repository.dart';
import 'package:voltlite/model/device_models.dart';
import 'package:voltlite/platform/volt_platform.dart';
import 'package:voltlite/ui/desktop/desktop_shell.dart';
import 'package:voltlite/ui/theme/volt_theme.dart';
import 'package:voltlite/viewmodel/main_viewmodel.dart';

class _TestPlatform extends VoltPlatform {
  _TestPlatform() : _store = MemoryKeyValueStore();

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

MainViewModel _seededVm() {
  final vm = MainViewModel(_TestPlatform(), autoCheckUpdate: false);
  vm.addOrUpdateDevice(
    const DeviceConfig(
      id: 'strip-1',
      name: 'Strippy',
      room: 'Maison',
      type: DeviceType.powerStrip,
      ip: '192.168.1.11',
      deviceId: 'dev-strip-1',
      channels: [
        ChannelConfig(dpId: 1, name: 'PC', commandCode: 'switch_1'),
        ChannelConfig(dpId: 2, name: 'Lampe', commandCode: 'switch_2'),
      ],
    ),
  );
  vm.addOrUpdateDevice(
    const DeviceConfig(
      id: 'shutter-1',
      name: 'Volets',
      room: 'Maison',
      type: DeviceType.rollerShutter,
      ip: '192.168.1.13',
      deviceId: 'dev-shutter-1',
      channels: [],
    ),
  );
  return vm;
}

void main() {
  group('Lock protection & persistence', () {
    test('persists device lock, channel lock, and allOffLocked default true',
        () {
      final store = MemoryKeyValueStore();
      final repo = DeviceRepository(store);
      expect(repo.loadAllOffLocked(), isTrue);
      repo.saveAllOffLocked(false);
      expect(repo.loadAllOffLocked(), isFalse);

      const cfg = DeviceConfig(
        id: 'dev-1',
        name: 'Strippy',
        room: 'Maison',
        type: DeviceType.powerStrip,
        locked: true,
        channels: [
          ChannelConfig(dpId: 1, name: 'PC', locked: true),
          ChannelConfig(dpId: 2, name: 'Lampe'),
        ],
      );
      repo.saveDevices([cfg]);
      final reloaded = DeviceRepository(store).loadDevices();
      expect(reloaded, hasLength(1));
      expect(reloaded.first.locked, isTrue);
      expect(reloaded.first.channels[0].locked, isTrue);
      expect(reloaded.first.channels[1].locked, isFalse);
    });

    test('blocks turning off locked channels, devices, shutters, and Tout couper',
        () {
      final vm = _seededVm();
      addTearDown(vm.dispose);

      // Turn both channels ON first
      vm.toggleChannel('strip-1', 1);
      vm.toggleChannel('strip-1', 2);
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[1], isTrue);
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[2], isTrue);

      // Lock channel 1 (PC): cannot turn it OFF individually or via toggleAllChannels(false)
      vm.setChannelLocked('strip-1', 1, true);
      vm.toggleChannel('strip-1', 1);
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[1], isTrue);
      expect(vm.lockNotice.value, isNotNull);

      vm.toggleAllChannels('strip-1', false);
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[1], isTrue);
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[2], isFalse);

      // Turn channel 2 back ON and test locked Tout couper
      vm.toggleChannel('strip-1', 2);
      expect(vm.allOffLocked, isTrue);
      vm.turnAllOff();
      // Blocked while allOffLocked == true
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[1], isTrue);
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[2], isTrue);

      // Unlock Tout couper: cuts unlocked channel 2, protects locked channel 1, and auto-relocks
      vm.setAllOffLocked(false);
      vm.turnAllOff();
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[1], isTrue);
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[2], isFalse);
      expect(vm.allOffLocked, isTrue);

      // Locked shutter refuses movement
      vm.setDeviceLocked('shutter-1', true);
      vm.controlShutter('shutter-1', 'open');
      expect(
        vm.deviceStateNotifier('shutter-1').value.shutterMoving,
        ShutterDirection.idle,
      );
    });

    testWidgets('DesktopShell shows Tout couper lock guard and per-card lock button',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = _seededVm();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: VoltTheme.buildDarkTheme(),
          home: DesktopShell(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      // Turn PC ON -> Tout couper appears in header (locked by default)
      await tester.tap(find.text('PC'));
      await tester.pumpAndSettle();
      expect(find.text('Tout couper'), findsOneWidget);

      // Tapping locked Tout couper keeps PC ON and shows lock notice
      await tester.tap(find.text('Tout couper'));
      await tester.pumpAndSettle();
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[1], isTrue);
      expect(vm.lockNotice.value, isNotNull);

      // Unlock Tout couper then tap it -> PC turns OFF
      await tester.tap(
        find.byTooltip('« Tout couper » verrouillé — cliquer pour déverrouiller'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tout couper'));
      await tester.pumpAndSettle();
      expect(vm.deviceStateNotifier('strip-1').value.channelStates[1], isFalse);
      expect(vm.allOffLocked, isTrue);

      // Let 3.2s lock notice timer finish cleanly before teardown.
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });
  });
}
