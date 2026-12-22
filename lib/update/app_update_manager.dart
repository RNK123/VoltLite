import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform/volt_platform.dart';
import 'update_models.dart';
import 'update_utils.dart' as utils;

export 'update_models.dart';
export 'update_utils.dart';

class AppUpdateManager {
  AppUpdateManager({
    required this.platform,
    int Function()? clock,
    String? apiUrl,
  })  : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        _apiUrl = apiUrl ?? githubApiUrl;

  static const String githubApiUrl =
      'https://api.github.com/repos/RNK123/VoltLite/releases/latest';
  static const String keySkippedVersion = 'skipped_update_version';
  static const String keyLastCheckMs = 'last_update_check_ms';
  static const String keyGithubToken = 'github_update_token';
  static const String keyLastEtag = 'last_update_etag';
  static const String keyCachedRelease = 'last_update_release_cache';
  static const int autoCheckIntervalMs = 6 * 60 * 60 * 1000;
  static const int maxAssetDownloadBytes = 256 * 1024 * 1024;
  static const int maxChecksumDownloadBytes = 1024 * 1024;
  static const String _octetStreamMime = 'application/octet-stream';
  static const int _maxRedirects = 5;
  static const int _httpTimeoutMs = 5000;
  static const int _checkTotalTimeoutMs = 8000;
  static const int _downloadReadTimeoutMs = 30000;
  static const int _progressThrottleMs = 100;

  final VoltPlatform platform;
  final int Function() _clock;
  final String _apiUrl;
  final ValueNotifier<UpdateState> _state = ValueNotifier(const UpdateIdle());

  ValueListenable<UpdateState> get state => _state;
  String get currentVersion => platform.appVersion;

  int _jobGen = 0;
  bool _closed = false;
  HttpClient? _httpClient;
  HttpClient? _activeDownloadClient;
  bool _lastReleaseUsedAuth = false;

  void _setState(UpdateState next) {
    if (_closed) return;
    _state.value = next;
  }

  HttpClient _getClient() {
    return _httpClient ??= (HttpClient()
      ..connectionTimeout = const Duration(milliseconds: _httpTimeoutMs)
      ..idleTimeout = const Duration(seconds: 15));
  }

  void _abortActiveDownload() {
    final client = _activeDownloadClient;
    _activeDownloadClient = null;
    client?.close(force: true);
  }

  Future<void> checkForUpdate({bool force = false}) async {
    if (_closed) return;
    final gen = ++_jobGen;
    try {
      if (!force) {
        final lastCheck =
            int.tryParse(platform.store.getString(keyLastCheckMs) ?? '') ?? 0;
        if (_clock() - lastCheck < autoCheckIntervalMs) return;
      }

      _setState(const UpdateChecking());
      final release = await _fetchLatestRelease();
      if (_closed || gen != _jobGen) return;
      platform.store.putString(keyLastCheckMs, _clock().toString());

      if (!force) {
        final skipped = platform.store.getString(keySkippedVersion);
        if (skipped != null && compareVersions(skipped, release.version) == 0) {
          _setState(const UpdateIdle());
          return;
        }
      }

      if (compareVersions(platform.appVersion, release.version) >= 0) {
        _setState(const UpdateUpToDate());
      } else {
        _setState(UpdateAvailable(release));
      }
    } on GitHubAuthRequiredException catch (e) {
      if (_closed || gen != _jobGen) return;
      _setState(
        force
            ? UpdateError(message: e.message, requiresAuth: true)
            : const UpdateIdle(),
      );
    } catch (e) {
      if (_closed || gen != _jobGen) return;
      _setState(force ? UpdateError(message: '$e') : const UpdateIdle());
    }
  }

  Future<void> downloadUpdate(AppReleaseInfo release) async {
    if (_closed) return;
    final gen = ++_jobGen;
    _abortActiveDownload();

    final asset = release.asset;
    if (asset == null) {
      _setState(
        UpdateError(
          message: 'Aucun fichier compatible trouvé pour cette plateforme.',
          release: release,
        ),
      );
      return;
    }
    final checksumAsset = release.checksumAsset;
    if (checksumAsset == null) {
      _setState(
        UpdateError(
          message:
              'Fichier SHA256SUMS.txt manquant pour cette version. Installation bloquée par sécurité.',
          release: release,
        ),
      );
      return;
    }

    final cacheDir = platform.updateCacheDir..createSync(recursive: true);
    File targetFile;
    try {
      targetFile = sanitizeCacheFile(cacheDir, asset.name);
    } catch (e) {
      _setState(UpdateError(message: '$e', release: release));
      return;
    }

    final authToken =
        _lastReleaseUsedAuth ? await _resolveAuthToken() : _storedAuthToken();
    if (_closed || gen != _jobGen) return;
    final assetUrl = selectDownloadUrl(asset, authToken);
    final checksumUrl = selectDownloadUrl(checksumAsset, authToken);
    final useApiOctet = authToken != null;

    File? checksumFile;
    try {
      _setState(
        UpdateDownloading(
          release: release,
          progress: 0.0,
          downloadedBytes: 0,
          totalBytes: asset.sizeBytes,
        ),
      );
      await _downloadToFile(
        urlString: assetUrl,
        dest: targetFile,
        expectedSize: asset.sizeBytes,
        maxBytes: maxAssetDownloadBytes,
        authToken: authToken,
        acceptHeader:
            useApiOctet && asset.apiUrl.isNotEmpty ? _octetStreamMime : null,
        isCancelled: () => _closed || gen != _jobGen,
        onProgress: (progress, downloaded, total) {
          if (_closed || gen != _jobGen) return;
          _setState(
            UpdateDownloading(
              release: release,
              progress: progress,
              downloadedBytes: downloaded,
              totalBytes: total,
            ),
          );
        },
      );
      if (_closed || gen != _jobGen) {
        _safeDelete(targetFile);
        return;
      }

      _setState(UpdateVerifying(release));
      checksumFile = sanitizeCacheFile(cacheDir, checksumAsset.name);
      await _downloadToFile(
        urlString: checksumUrl,
        dest: checksumFile,
        expectedSize: checksumAsset.sizeBytes,
        maxBytes: maxChecksumDownloadBytes,
        authToken: authToken,
        acceptHeader: useApiOctet && checksumAsset.apiUrl.isNotEmpty
            ? _octetStreamMime
            : null,
        isCancelled: () => _closed || gen != _jobGen,
        onProgress: (_, __, ___) {},
      );
      if (_closed || gen != _jobGen) {
        _safeDelete(targetFile);
        return;
      }
      final checksumText = await checksumFile.readAsString();
      _safeDelete(checksumFile);
      checksumFile = null;
      if (_closed || gen != _jobGen) {
        _safeDelete(targetFile);
        return;
      }

      final expected = parseSha256Sums(checksumText, asset.name);
      if (expected == null) {
        _safeDelete(targetFile);
        _setState(
          UpdateError(
            message: 'Somme de contrôle introuvable pour ${asset.name}.',
            release: release,
          ),
        );
        return;
      }
      final actual = await computeSha256(targetFile);
      if (_closed || gen != _jobGen) {
        _safeDelete(targetFile);
        return;
      }
      if (actual.toLowerCase() != expected.toLowerCase()) {
        _safeDelete(targetFile);
        _setState(
          UpdateError(
            message:
                'Échec de la vérification SHA-256. Le fichier téléchargé est corrompu.',
            release: release,
          ),
        );
        return;
      }

      _setState(UpdateReadyToInstall(release: release, file: targetFile));
    } catch (e) {
      _safeDelete(targetFile);
      if (_closed || gen != _jobGen) return;
      _setState(UpdateError(message: '$e', release: release));
    } finally {
      if (checksumFile != null) _safeDelete(checksumFile);
    }
  }

  void _safeDelete(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  Future<void> installReadyUpdate() async {
    if (_closed) return;
    final current = _state.value;
    if (current is! UpdateReadyToInstall) return;
    final gen = ++_jobGen;
    _setState(UpdateInstalling(current.release));
    try {
      final msg = await platform.installDownloadedUpdate(
        current.file,
        current.release.tagName,
      );
      if (_closed || gen != _jobGen) return;
      _setState(UpdateInstalled(msg));
    } on InstallPermissionRequiredException catch (e) {
      if (_closed || gen != _jobGen) return;
      _setState(
        UpdateReadyToInstall(
          release: current.release,
          file: current.file,
          statusNote: e.message,
        ),
      );
    } catch (e) {
      if (_closed || gen != _jobGen) return;
      _setState(UpdateError(message: '$e', release: current.release));
    }
  }

  void skipVersion(String version) {
    if (_closed) return;
    platform.store.putString(keySkippedVersion, stripVersionPrefix(version));
    _setState(const UpdateIdle());
  }

  Future<void> saveGitHubTokenAndRecheck(String rawToken) async {
    if (_closed) return;
    final cleaned = rawToken.trim();
    if (cleaned.isEmpty) {
      platform.store.remove(keyGithubToken);
    } else {
      platform.store.putString(keyGithubToken, cleaned);
    }
    platform.store.remove(keyLastEtag);
    platform.store.remove(keyCachedRelease);
    await checkForUpdate(force: true);
  }

  void dismiss() {
    if (_closed) return;
    _jobGen++;
    _abortActiveDownload();
    _setState(const UpdateIdle());
  }

  Future<bool> openReleasePage(AppReleaseInfo release) =>
      platform.openUrl(release.htmlUrl);

  void close() {
    if (_closed) return;
    _closed = true;
    _jobGen++;
    _abortActiveDownload();
    _httpClient?.close(force: true);
    _httpClient = null;
    _state.dispose();
  }

  String? _storedAuthToken() {
    final stored = platform.store.getString(keyGithubToken)?.trim();
    return (stored != null && stored.isNotEmpty) ? stored : null;
  }

  Future<String?> _resolveAuthToken() async {
    final stored = _storedAuthToken();
    if (stored != null) return stored;
    final resolved = (await platform.resolveGitHubToken())?.trim();
    return (resolved != null && resolved.isNotEmpty) ? resolved : null;
  }

  Future<AppReleaseInfo> _fetchLatestRelease() async {
    final storedToken = _storedAuthToken();
    final cachedEtag = platform.store.getString(keyLastEtag)?.trim();
    final cachedJson = platform.store.getString(keyCachedRelease);
    final canUseEtag = cachedEtag != null &&
        cachedEtag.isNotEmpty &&
        cachedJson != null &&
        cachedJson.isNotEmpty;

    var token = storedToken;
    var result = await _requestLatestRelease(
      token: token,
      etag: canUseEtag ? cachedEtag : null,
    );

    if ((result.statusCode == HttpStatus.unauthorized ||
            result.statusCode == HttpStatus.forbidden ||
            result.statusCode == HttpStatus.notFound) &&
        token == null) {
      final fallback = (await platform.resolveGitHubToken())?.trim();
      if (fallback != null && fallback.isNotEmpty) {
        token = fallback;
        result = await _requestLatestRelease(token: token, etag: null);
      }
    }

    final code = result.statusCode;
    if (code == HttpStatus.notModified && canUseEtag) {
      try {
        _lastReleaseUsedAuth = token != null;
        return parseReleaseJson(
          cachedJson,
          isDesktop: platform.isDesktop,
          androidAbi: platform.androidAbi,
        );
      } catch (_) {
        platform.store.remove(keyLastEtag);
        platform.store.remove(keyCachedRelease);
        result = await _requestLatestRelease(token: token, etag: null);
      }
    }

    final finalCode = result.statusCode;
    if (finalCode == HttpStatus.unauthorized ||
        finalCode == HttpStatus.forbidden ||
        finalCode == HttpStatus.notFound) {
      final hint = token == null
          ? 'Le dépôt GitHub VoltLite est privé ou inaccessible sans authentification (HTTP $finalCode). '
              'Renseignez un jeton GitHub (lecture seule) ci-dessous, ou passez le dépôt en public.'
          : 'Accès GitHub refusé (HTTP $finalCode). Vérifiez que votre jeton GitHub dispose de l\'accès en lecture au dépôt.';
      throw GitHubAuthRequiredException(hint);
    }
    if (finalCode != HttpStatus.ok) {
      throw StateError(
        'Erreur GitHub (HTTP $finalCode) lors de la vérification des mises à jour.',
      );
    }

    final release = parseReleaseJson(
      result.body,
      isDesktop: platform.isDesktop,
      androidAbi: platform.androidAbi,
    );
    _lastReleaseUsedAuth = token != null;
    final newEtag = result.etag?.trim();
    if (newEtag != null && newEtag.isNotEmpty) {
      platform.store.putString(keyLastEtag, newEtag);
      platform.store.putString(keyCachedRelease, encodeReleaseCacheJson(release));
    }
    return release;
  }

  Future<({int statusCode, String body, String? etag})> _requestLatestRelease({
    required String? token,
    required String? etag,
  }) async {
    final client = _getClient();
    return () async {
      final req = await client.getUrl(Uri.parse(_apiUrl));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'VoltLite/${platform.appVersion}',
      );
      if (token != null) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (etag != null && etag.isNotEmpty) {
        req.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
      }
      final resp = await req.close();
      final code = resp.statusCode;
      final respEtag = resp.headers.value(HttpHeaders.etagHeader);
      if (code == HttpStatus.notModified) {
        await resp.drain<void>();
        return (statusCode: code, body: '', etag: respEtag);
      }
      final body = await resp.transform(utf8.decoder).join();
      return (statusCode: code, body: body, etag: respEtag);
    }().timeout(
      const Duration(milliseconds: _checkTotalTimeoutMs),
      onTimeout: () => throw TimeoutException(
        'Délai dépassé lors de la recherche de mise à jour.',
      ),
    );
  }

  Future<void> _downloadToFile({
    required String urlString,
    required File dest,
    required int expectedSize,
    required int maxBytes,
    String? authToken,
    String? acceptHeader,
    required bool Function() isCancelled,
    required void Function(double progress, int downloaded, int total) onProgress,
  }) async {
    var currentUrl = urlString;
    var redirects = 0;
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: _httpTimeoutMs);
    _activeDownloadClient = client;

    try {
      while (true) {
        if (isCancelled()) throw StateError('Téléchargement annulé.');
        if (!isAllowedDownloadUrl(currentUrl)) {
          throw StateError(
            'URL de téléchargement non autorisée (HTTPS GitHub requis).',
          );
        }
        final isApiHost = isGitHubApiHost(currentUrl);
        final uri = Uri.parse(currentUrl);
        final req = await client
            .getUrl(uri)
            .timeout(const Duration(milliseconds: _httpTimeoutMs));
        req.followRedirects = false;
        req.headers.set(
          HttpHeaders.userAgentHeader,
          'VoltLite/${platform.appVersion}',
        );
        // Never forward Bearer tokens to CDN redirects.
        if (isApiHost && authToken != null) {
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $authToken');
        }
        if (isApiHost && acceptHeader != null) {
          req.headers.set(HttpHeaders.acceptHeader, acceptHeader);
        }

        final resp = await req
            .close()
            .timeout(const Duration(milliseconds: _downloadReadTimeoutMs));
        final code = resp.statusCode;
        if (code == 301 ||
            code == 302 ||
            code == 303 ||
            code == 307 ||
            code == 308) {
          final location = resp.headers.value(HttpHeaders.locationHeader);
          await resp.drain<void>();
          if (location == null || location.isEmpty) {
            throw StateError('Redirection HTTP invalide lors du téléchargement.');
          }
          if (++redirects > _maxRedirects) {
            throw StateError('Trop de redirections HTTP lors du téléchargement.');
          }
          currentUrl = uri.resolve(location).toString();
          continue;
        }
        if (code != HttpStatus.ok) {
          await resp.drain<void>();
          throw StateError('Échec du téléchargement (HTTP $code).');
        }
        final contentLength = resp.contentLength;
        if (contentLength > maxBytes) {
          await resp.drain<void>();
          throw StateError('Le fichier dépasse la taille maximale autorisée.');
        }
        final totalBytes = contentLength > 0 ? contentLength : expectedSize;
        dest.parent.createSync(recursive: true);
        final sink = dest.openWrite();
        var downloaded = 0;
        var lastReportMs = 0;
        try {
          await for (final chunk in resp.timeout(
            const Duration(milliseconds: _downloadReadTimeoutMs),
          )) {
            if (isCancelled()) throw StateError('Téléchargement annulé.');
            downloaded += chunk.length;
            if (downloaded > maxBytes) {
              throw StateError(
                'Le téléchargement dépasse la taille maximale autorisée.',
              );
            }
            sink.add(chunk);
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastReportMs >= _progressThrottleMs ||
                (totalBytes > 0 && downloaded >= totalBytes)) {
              lastReportMs = now;
              final progress = totalBytes > 0
                  ? (downloaded / totalBytes).clamp(0.0, 1.0)
                  : 0.0;
              onProgress(progress, downloaded, totalBytes);
            }
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
        break;
      }
    } finally {
      if (identical(_activeDownloadClient, client)) {
        _activeDownloadClient = null;
      }
      client.close(force: true);
    }
  }

  static String encodeReleaseCacheJson(AppReleaseInfo release) =>
      utils.encodeReleaseCacheJson(release);
  static bool isGitHubApiHost(String urlString) =>
      utils.isGitHubApiHost(urlString);
  static String selectDownloadUrl(ReleaseAsset asset, String? authToken) =>
      utils.selectDownloadUrl(asset, authToken);
  static bool isAllowedDownloadUrl(String urlString) =>
      utils.isAllowedDownloadUrl(urlString);
  static File sanitizeCacheFile(Directory cacheDir, String rawName) =>
      utils.sanitizeCacheFile(cacheDir, rawName);
  static String stripVersionPrefix(String version) =>
      utils.stripVersionPrefix(version);
  static int compareVersions(String a, String b) => utils.compareVersions(a, b);
  static AppReleaseInfo parseReleaseJson(
    String jsonText, {
    required bool isDesktop,
    String? androidAbi,
  }) =>
      utils.parseReleaseJson(
        jsonText,
        isDesktop: isDesktop,
        androidAbi: androidAbi,
      );
  static String? parseSha256Sums(String content, String fileName) =>
      utils.parseSha256Sums(content, fileName);
  static Future<String> computeSha256(File file) => utils.computeSha256(file);
  static Future<Directory?> extractLinuxBundleFromTarGz(
    File tarGzFile,
    Directory outputDir,
  ) =>
      utils.extractLinuxBundleFromTarGz(tarGzFile, outputDir);
}
