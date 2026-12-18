import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voltlite/model/device_models.dart';
import 'package:voltlite/platform/volt_platform.dart';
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
  });
}
