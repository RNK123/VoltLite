import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voltlite/data/device_repository.dart';
import 'package:voltlite/model/device_models.dart';
import 'package:voltlite/platform/volt_platform.dart';
import 'package:voltlite/update/app_update_manager.dart';
import 'package:voltlite/util/diagnostic_log.dart';
import 'package:voltlite/viewmodel/lan_ip_resolver.dart';
import 'package:voltlite/viewmodel/phone_sync_controller.dart';

void main() {
  group('AppUpdateManager', () {
    test('compareVersions handles semver and prereleases', () {
      expect(AppUpdateManager.compareVersions('1.4.1', '2.0.0'), lessThan(0));
      expect(AppUpdateManager.compareVersions('v2.0.0', '2.0.0'), 0);
      expect(
        AppUpdateManager.compareVersions('2.0.0-beta.1', '2.0.0'),
        lessThan(0),
      );
      expect(
        AppUpdateManager.compareVersions('2.0.0-beta.2', '2.0.0-beta.1'),
        greaterThan(0),
      );
      expect(
        AppUpdateManager.compareVersions('2.1.0', '2.0.9'),
        greaterThan(0),
      );
      expect(AppUpdateManager.compareVersions('2.0.0+1', '2.0.0+2'), 0);
      expect(AppUpdateManager.compareVersions('v2.0.0+42', '2.0.0'), 0);
      expect(
        AppUpdateManager.compareVersions('2.0.0-beta.1+5', '2.0.0-beta.1+9'),
        0,
      );
      expect(
        AppUpdateManager.compareVersions('2.0.0-beta.1+5', '2.0.0+1'),
        lessThan(0),
      );
    });

    test('parseReleaseJson selects Linux tar.gz or Android apk', () {
      final raw = jsonEncode({
        'tag_name': 'v2.0.0',
        'name': 'VoltLite v2.0.0',
        'body': 'Native Flutter',
        'html_url': 'https://github.com/RNK123/VoltLite/releases/tag/v2.0.0',
        'published_at': '2026-12-18T00:00:00Z',
        'assets': [
          {
            'name': 'VoltLite-2.0.0-linux-x86_64.tar.gz',
            'browser_download_url':
                'https://github.com/RNK123/VoltLite/releases/download/v2.0.0/VoltLite-2.0.0-linux-x86_64.tar.gz',
            'url': 'https://api.github.com/repos/RNK123/VoltLite/releases/assets/1',
            'size': 12345678,
          },
          {
            'name': 'VoltLite-2.0.0-android.apk',
            'browser_download_url':
                'https://github.com/RNK123/VoltLite/releases/download/v2.0.0/VoltLite-2.0.0-android.apk',
            'url': 'https://api.github.com/repos/RNK123/VoltLite/releases/assets/2',
            'size': 8765432,
          },
          {
            'name': 'SHA256SUMS.txt',
            'browser_download_url':
                'https://github.com/RNK123/VoltLite/releases/download/v2.0.0/SHA256SUMS.txt',
            'url': 'https://api.github.com/repos/RNK123/VoltLite/releases/assets/3',
            'size': 256,
          },
        ],
      });

      final desktop = AppUpdateManager.parseReleaseJson(raw, isDesktop: true);
      expect(desktop.version, '2.0.0');
      expect(desktop.asset?.name, 'VoltLite-2.0.0-linux-x86_64.tar.gz');
      expect(desktop.checksumAsset?.name, 'SHA256SUMS.txt');

      final android = AppUpdateManager.parseReleaseJson(raw, isDesktop: false);
      expect(android.asset?.name, 'VoltLite-2.0.0-android.apk');
    });

    test('parseReleaseJson prefers matching Android ABI and falls back to universal',
        () {
      final raw = jsonEncode({
        'tag_name': 'v2.4.0',
        'name': 'VoltLite v2.4.0',
        'body': 'Split ABI APKs',
        'html_url': 'https://github.com/RNK123/VoltLite/releases/tag/v2.4.0',
        'published_at': '2026-12-22T00:00:00Z',
        'assets': [
          {
            'name': 'VoltLite-2.4.0-android.apk',
            'browser_download_url':
                'https://github.com/RNK123/VoltLite/releases/download/v2.4.0/VoltLite-2.4.0-android.apk',
            'url': 'https://api.github.com/repos/RNK123/VoltLite/releases/assets/1',
            'size': 14000000,
          },
          {
            'name': 'VoltLite-2.4.0-android-arm64-v8a.apk',
            'browser_download_url':
                'https://github.com/RNK123/VoltLite/releases/download/v2.4.0/VoltLite-2.4.0-android-arm64-v8a.apk',
            'url': 'https://api.github.com/repos/RNK123/VoltLite/releases/assets/2',
            'size': 7400000,
          },
          {
            'name': 'VoltLite-2.4.0-android-armeabi-v7a.apk',
            'browser_download_url':
                'https://github.com/RNK123/VoltLite/releases/download/v2.4.0/VoltLite-2.4.0-android-armeabi-v7a.apk',
            'url': 'https://api.github.com/repos/RNK123/VoltLite/releases/assets/3',
            'size': 6900000,
          },
          {
            'name': 'SHA256SUMS.txt',
            'browser_download_url':
                'https://github.com/RNK123/VoltLite/releases/download/v2.4.0/SHA256SUMS.txt',
            'url': 'https://api.github.com/repos/RNK123/VoltLite/releases/assets/4',
            'size': 256,
          },
        ],
      });

      final arm64 = AppUpdateManager.parseReleaseJson(
        raw,
        isDesktop: false,
        androidAbi: 'arm64-v8a',
      );
      expect(arm64.asset?.name, 'VoltLite-2.4.0-android-arm64-v8a.apk');

      // Cached JSON round-trip preserves the ABI-specific asset.
      final cached = AppUpdateManager.encodeReleaseCacheJson(arm64);
      final reparsed = AppUpdateManager.parseReleaseJson(
        cached,
        isDesktop: false,
        androidAbi: 'arm64-v8a',
      );
      expect(reparsed.asset?.name, 'VoltLite-2.4.0-android-arm64-v8a.apk');

      final arm32 = AppUpdateManager.parseReleaseJson(
        raw,
        isDesktop: false,
        androidAbi: 'armeabi-v7a',
      );
      expect(arm32.asset?.name, 'VoltLite-2.4.0-android-armeabi-v7a.apk');

      final x64Fallback = AppUpdateManager.parseReleaseJson(
        raw,
        isDesktop: false,
        androidAbi: 'x86_64',
      );
      expect(x64Fallback.asset?.name, 'VoltLite-2.4.0-android.apk');

      final noAbiFallback = AppUpdateManager.parseReleaseJson(
        raw,
        isDesktop: false,
      );
      expect(noAbiFallback.asset?.name, 'VoltLite-2.4.0-android.apk');
    });

    test('SHA256SUMS parsing, URL allowlist, and sanitizeCacheFile', () {
      const sums = '''
# comment
abcdef0123456789  *dist/VoltLite-2.0.0-linux-x86_64.tar.gz
9876543210fedcba  VoltLite-2.0.0-android.apk
''';
      expect(
        AppUpdateManager.parseSha256Sums(
          sums,
          'VoltLite-2.0.0-linux-x86_64.tar.gz',
        ),
        'abcdef0123456789',
      );
      expect(
        AppUpdateManager.isAllowedDownloadUrl('https://github.com/foo/bar'),
        isTrue,
      );
      expect(
        AppUpdateManager.isAllowedDownloadUrl(
          'https://objects.githubusercontent.com/file',
        ),
        isTrue,
      );
      expect(
        AppUpdateManager.isAllowedDownloadUrl('http://github.com/foo'),
        isFalse,
      );
      expect(
        AppUpdateManager.isAllowedDownloadUrl('https://evil.example/file'),
        isFalse,
      );
      expect(
        AppUpdateManager.isGitHubApiHost('https://api.github.com/repos/a/b'),
        isTrue,
      );

      final tmp = Directory.systemTemp.createTempSync('vl_upd_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      expect(
        () => AppUpdateManager.sanitizeCacheFile(tmp, '../evil.apk'),
        throwsArgumentError,
      );
      expect(
        AppUpdateManager.sanitizeCacheFile(tmp, 'VoltLite-2.0.0-android.apk')
            .path,
        endsWith('VoltLite-2.0.0-android.apk'),
      );
    });

    test('extractLinuxBundleFromTarGz extracts bundle and ignores traversal',
        () async {
      final tmp = Directory.systemTemp.createTempSync('vl_tar_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final archive = Archive()
        ..addFile(
          ArchiveFile(
            'VoltLite-2.0.0-linux-x86_64/usr/lib/voltlite/voltlite',
            4,
            utf8.encode('ELF!'),
          ),
        )
        ..addFile(
          ArchiveFile(
            'VoltLite-2.0.0-linux-x86_64/usr/lib/voltlite/lib/libapp.so',
            3,
            utf8.encode('AOT'),
          ),
        )
        ..addFile(
          ArchiveFile('../escape.txt', 4, utf8.encode('NOPE')),
        );
      final tarBytes = TarEncoder().encode(archive);
      final gzBytes = GZipEncoder().encode(tarBytes);
      final tarGzFile = File('${tmp.path}/release.tar.gz')
        ..writeAsBytesSync(gzBytes);

      final outDir = Directory('${tmp.path}/out');
      final bundleRoot = await AppUpdateManager.extractLinuxBundleFromTarGz(
        tarGzFile,
        outDir,
      );
      expect(bundleRoot, isNotNull);
      expect(File('${bundleRoot!.path}/voltlite').existsSync(), isTrue);
      expect(File('${bundleRoot.path}/lib/libapp.so').existsSync(), isTrue);
      expect(File('${tmp.path}/escape.txt').existsSync(), isFalse);
    });

    test('checkForUpdate tries unauthenticated first and reuses ETag 304 cache',
        () async {
      var resolveTokenCalls = 0;
      var requestCount = 0;
      String? lastAuthHeader;
      String? lastIfNoneMatch;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final payload = jsonEncode({
        'tag_name': 'v2.4.0',
        'name': 'VoltLite v2.4.0',
        'body': 'Fast update check',
        'html_url': 'https://github.com/RNK123/VoltLite/releases/tag/v2.4.0',
        'published_at': '2026-12-18T00:00:00Z',
        'assets': [
          {
            'name': 'VoltLite-2.4.0-linux-x86_64.tar.gz',
            'browser_download_url':
                'https://github.com/RNK123/VoltLite/releases/download/v2.4.0/VoltLite-2.4.0-linux-x86_64.tar.gz',
            'url': 'https://api.github.com/repos/RNK123/VoltLite/releases/assets/10',
            'size': 123456,
          },
          {
            'name': 'SHA256SUMS.txt',
            'browser_download_url':
                'https://github.com/RNK123/VoltLite/releases/download/v2.4.0/SHA256SUMS.txt',
            'url': 'https://api.github.com/repos/RNK123/VoltLite/releases/assets/11',
            'size': 128,
          },
        ],
      });

      server.listen((req) {
        requestCount++;
        lastAuthHeader = req.headers.value(HttpHeaders.authorizationHeader);
        lastIfNoneMatch = req.headers.value(HttpHeaders.ifNoneMatchHeader);
        if (lastIfNoneMatch == '"etag-v240"') {
          req.response.statusCode = HttpStatus.notModified;
          req.response.close();
          return;
        }
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.set(HttpHeaders.etagHeader, '"etag-v240"')
          ..write(payload)
          ..close();
      });

      final platform = _FakeUpdatePlatform(
        version: '2.3.1',
        onResolveToken: () async {
          resolveTokenCalls++;
          return 'ghp_should_not_be_called';
        },
      );
      final manager = AppUpdateManager(
        platform: platform,
        apiUrl: 'http://${server.address.address}:${server.port}/releases/latest',
      );
      addTearDown(manager.close);

      await manager.checkForUpdate(force: true);
      expect(resolveTokenCalls, 0);
      expect(lastAuthHeader, isNull);
      expect(manager.state.value, isA<UpdateAvailable>());
      expect((manager.state.value as UpdateAvailable).release.version, '2.4.0');

      await manager.checkForUpdate(force: true);
      expect(requestCount, 2);
      expect(lastIfNoneMatch, '"etag-v240"');
      expect(resolveTokenCalls, 0);
      expect(manager.state.value, isA<UpdateAvailable>());
      expect((manager.state.value as UpdateAvailable).release.asset?.name,
          'VoltLite-2.4.0-linux-x86_64.tar.gz');
    });

    test('checkForUpdate falls back to resolveGitHubToken on 404', () async {
      var resolveTokenCalls = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) {
        final auth = req.headers.value(HttpHeaders.authorizationHeader);
        if (auth != 'Bearer ghp_fallback_token') {
          req.response
            ..statusCode = HttpStatus.notFound
            ..close();
          return;
        }
        req.response
          ..statusCode = HttpStatus.ok
          ..write(jsonEncode({
            'tag_name': 'v2.3.1',
            'name': 'VoltLite v2.3.1',
            'body': '',
            'html_url': 'https://github.com/RNK123/VoltLite/releases/tag/v2.3.1',
            'published_at': '2026-12-18T00:00:00Z',
            'assets': const <Object>[],
          }))
          ..close();
      });

      final platform = _FakeUpdatePlatform(
        version: '2.3.1',
        onResolveToken: () async {
          resolveTokenCalls++;
          return 'ghp_fallback_token';
        },
      );
      final manager = AppUpdateManager(
        platform: platform,
        apiUrl: 'http://${server.address.address}:${server.port}/releases/latest',
      );
      addTearDown(manager.close);

      await manager.checkForUpdate(force: true);
      expect(resolveTokenCalls, 1);
      expect(manager.state.value, isA<UpdateUpToDate>());
    });
  });

  group('DeviceModels, DeviceRepository & DiagnosticLog', () {
    test('parses existing Kotlin prefs.json payload seamlessly', () {
      const legacyJson = '''
[{"id":"58063204bcddc281aabc","name":"Wi-Fi Curtian Switch","room":"Chambre","type":"ROLLER_SHUTTER","ip":"192.168.1.12","deviceId":"58063204bcddc281aabc","localKey":"|GSw)qKIEvDCY6mf","protocolVersion":"V3_1","channels":[],"shutterControlDp":1,"shutterPositionDp":2,"shutterCurrentPosDp":3,"shutterUseOnOff":false,"shutterOpenValue":"1","shutterCloseValue":"2","shutterStopValue":"3","shutterSupportsPosition":false,"strategySynced":true,"powerDp":19,"voltageDp":20,"currentDp":18,"countdownDp":9}]
''';
      final store = MemoryKeyValueStore()
        ..putString('devices_json_v1', legacyJson);
      final repo = DeviceRepository(store);
      final loaded = repo.loadDevices();
      expect(loaded.length, 1);
      final dev = loaded.first;
      expect(dev.name, 'Wi-Fi Curtian Switch');
      expect(dev.type, DeviceType.rollerShutter);
      expect(dev.protocolVersion, TuyaProtocolVersion.v31);
      expect(dev.shutterOpenValue, '1');
      expect(dev.shutterCloseValue, '2');
      expect(dev.shutterStopValue, '3');
      expect(dev.resolveShutterDirection('1', ShutterDirection.idle),
          ShutterDirection.opening);
      expect(repo.loadLocalOnlyMode(), isTrue);
    });

    test('DeviceRepository strips demo-* devices and exports JSON', () {
      final store = MemoryKeyValueStore();
      final repo = DeviceRepository(store);
      const demo = DeviceConfig(
        id: 'demo-1',
        name: 'Demo',
        room: 'Test',
        type: DeviceType.smartPlug,
      );
      const real = DeviceConfig(
        id: 'real-1',
        name: 'Lampe',
        room: 'Salon',
        type: DeviceType.smartPlug,
      );
      store.putString(
        'devices_json_v1',
        jsonEncode([demo.toJson(), real.toJson()]),
      );
      final loaded = repo.loadDevices();
      expect(loaded.map((d) => d.id).toList(), ['real-1']);
      expect(repo.exportDevicesJson(loaded), contains('"devices":['));
    });

    test('DiagnosticLog writes, reads recent lines, and rotates', () {
      final tmp = Directory.systemTemp.createTempSync('vl_log_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final logFile = File('${tmp.path}/diagnostics.log');
      DiagnosticLog.installToFile(logFile, maxSizeBytes: 300);

      for (var i = 0; i < 15; i++) {
        DiagnosticLog.record('INFO', 'test', 'message number $i payload');
      }
      final recent = DiagnosticLog.readRecent(maxLines: 5, fileOverride: logFile);
      expect(recent.isNotEmpty, isTrue);
      expect(File('${logFile.path}.1').existsSync(), isTrue);
    });

    test('DeviceRuntimeState hashCode is invariant to map key insertion order',
        () {
      const a = DeviceRuntimeState(
        connectionState: ConnectionState.connected,
        dps: {1: true, 19: 120},
        channelStates: {1: true, 2: false},
        countdownSeconds: {1: 10, 2: 20},
      );
      const b = DeviceRuntimeState(
        connectionState: ConnectionState.connected,
        dps: {19: 120, 1: true},
        channelStates: {2: false, 1: true},
        countdownSeconds: {2: 20, 1: 10},
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('DeviceRepository backs up corrupted devices_json_v1', () {
      const corrupt = '{not valid json';
      final store = MemoryKeyValueStore()
        ..putString('devices_json_v1', corrupt);
      final repo = DeviceRepository(store);
      final loaded = repo.loadDevices();
      expect(loaded, isEmpty);
      expect(store.getString('devices_json_v1_corrupt_backup'), corrupt);
    });

    test('AppUpdateManager.close is idempotent and guards state updates',
        () async {
      final platform = _FakeUpdatePlatform(version: '2.0.0');
      final manager = AppUpdateManager(
        platform: platform,
        apiUrl: 'http://127.0.0.1:1/unreachable',
      );
      manager.close();
      manager.close();
      // Subsequent operations are safely ignored after close.
      await manager.checkForUpdate(force: true);
      manager.dismiss();
      manager.skipVersion('2.1.0');
      expect(platform.store.getString(AppUpdateManager.keySkippedVersion),
          isNull);
    });

    test('LanIpResolver and PhoneSyncController dispose cleanly', () async {
      final resolver = LanIpResolver(
        acquireMulticastLock: () async => () {},
        allDevices: () => const [],
        findDevice: (_) => null,
        onDeviceResolved: (_) {},
      );
      resolver.dispose();
      resolver.dispose();
      await resolver.resolveMissingIps();
      await resolver.healAll();

      final sync = PhoneSyncController(
        acquireMulticastLock: () async => () {},
      );
      sync.dispose();
      sync.dispose();
      await sync.start(
        infoProvider: () => (0, const []),
        jsonProvider: () => '{"devices":[]}',
      );
    });
  });
}

class _FakeUpdatePlatform extends VoltPlatform {
  _FakeUpdatePlatform({
    required this.version,
    this.onResolveToken,
  });

  final String version;
  final Future<String?> Function()? onResolveToken;
  final MemoryKeyValueStore _store = MemoryKeyValueStore();

  @override
  bool get isDesktop => true;

  @override
  String get appVersion => version;

  @override
  Directory get logDir => Directory.systemTemp;

  @override
  Directory get updateCacheDir => Directory.systemTemp;

  @override
  KeyValueStore get store => _store;

  @override
  Future<String> installDownloadedUpdate(File file, String releaseTag) async =>
      'ok';

  @override
  Future<bool> openUrl(String url) async => true;

  @override
  Future<bool> saveQrAndOpenCompanionApp(
    String content,
    CompanionApp app,
  ) async =>
      true;

  @override
  Future<String?> resolveGitHubToken() async =>
      onResolveToken != null ? onResolveToken!() : null;
}
