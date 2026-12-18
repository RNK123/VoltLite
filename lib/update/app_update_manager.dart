import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';

import '../platform/volt_platform.dart';

@immutable
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    this.apiUrl = '',
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;
  final String apiUrl;
}

@immutable
class AppReleaseInfo {
  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.title,
    required this.releaseNotes,
    required this.htmlUrl,
    required this.publishedAt,
    this.asset,
    this.checksumAsset,
  });

  final String tagName;
  final String version;
  final String title;
  final String releaseNotes;
  final String htmlUrl;
  final String publishedAt;
  final ReleaseAsset? asset;
  final ReleaseAsset? checksumAsset;
}

sealed class UpdateState {
  const UpdateState();
}

class UpdateIdle extends UpdateState {
  const UpdateIdle();
}

class UpdateChecking extends UpdateState {
  const UpdateChecking();
}

class UpdateUpToDate extends UpdateState {
  const UpdateUpToDate();
}

class UpdateAvailable extends UpdateState {
  const UpdateAvailable(this.release);
  final AppReleaseInfo release;
}

class UpdateDownloading extends UpdateState {
  const UpdateDownloading({
    required this.release,
    required this.progress,
    required this.downloadedBytes,
    required this.totalBytes,
  });

  final AppReleaseInfo release;
  final double progress;
  final int downloadedBytes;
  final int totalBytes;
}

class UpdateVerifying extends UpdateState {
  const UpdateVerifying(this.release);
  final AppReleaseInfo release;
}

class UpdateReadyToInstall extends UpdateState {
  const UpdateReadyToInstall({
    required this.release,
    required this.file,
    this.statusNote,
  });

  final AppReleaseInfo release;
  final File file;
  final String? statusNote;
}

class UpdateInstalled extends UpdateState {
  const UpdateInstalled(this.message);
  final String message;
}

class UpdateError extends UpdateState {
  const UpdateError({
    required this.message,
    this.release,
    this.requiresAuth = false,
  });

  final String message;
  final AppReleaseInfo? release;
  final bool requiresAuth;
}

class InstallPermissionRequiredException implements Exception {
  InstallPermissionRequiredException(this.message);
  final String message;
  @override
  String toString() => message;
}

class GitHubAuthRequiredException implements Exception {
  GitHubAuthRequiredException(this.message);
  final String message;
  @override
  String toString() => message;
}

class AppUpdateManager {
  AppUpdateManager({
    required this.platform,
    int Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  static const String githubApiUrl =
      'https://api.github.com/repos/RNK123/VoltLite/releases/latest';
  static const String keySkippedVersion = 'skipped_update_version';
  static const String keyLastCheckMs = 'last_update_check_ms';
  static const String keyGithubToken = 'github_update_token';
  static const int autoCheckIntervalMs = 6 * 60 * 60 * 1000;
  static const int maxAssetDownloadBytes = 256 * 1024 * 1024;
  static const int maxChecksumDownloadBytes = 1024 * 1024;
  static const String _octetStreamMime = 'application/octet-stream';
  static const int _maxRedirects = 5;
  static const int _httpTimeoutMs = 10000;
  static const int _downloadReadTimeoutMs = 30000;
  static const int _progressThrottleMs = 100;

  final VoltPlatform platform;
  final int Function() _clock;
  final ValueNotifier<UpdateState> _state = ValueNotifier(const UpdateIdle());

  ValueListenable<UpdateState> get state => _state;
  String get currentVersion => platform.appVersion;

  int _jobGen = 0;

  Future<void> checkForUpdate({bool force = false}) async {
    final gen = ++_jobGen;
    try {
      if (!force) {
        final lastCheck =
            int.tryParse(platform.store.getString(keyLastCheckMs) ?? '') ?? 0;
        if (_clock() - lastCheck < autoCheckIntervalMs) return;
      }

      _state.value = const UpdateChecking();
      final release = await _fetchLatestRelease();
      if (gen != _jobGen) return;
      platform.store.putString(keyLastCheckMs, _clock().toString());

      if (!force) {
        final skipped = platform.store.getString(keySkippedVersion);
        if (skipped != null && compareVersions(skipped, release.version) == 0) {
          _state.value = const UpdateIdle();
          return;
        }
      }

      if (compareVersions(platform.appVersion, release.version) >= 0) {
        _state.value = const UpdateUpToDate();
      } else {
        _state.value = UpdateAvailable(release);
      }
    } on GitHubAuthRequiredException catch (e) {
      if (gen != _jobGen) return;
      _state.value = force
          ? UpdateError(message: e.message, requiresAuth: true)
          : const UpdateIdle();
    } catch (e) {
      if (gen != _jobGen) return;
      _state.value = force
          ? UpdateError(message: '$e')
          : const UpdateIdle();
    }
  }

  Future<void> downloadUpdate(AppReleaseInfo release) async {
    final gen = ++_jobGen;
    final asset = release.asset;
    if (asset == null) {
      _state.value = UpdateError(
        message: 'Aucun fichier compatible trouvé pour cette plateforme.',
        release: release,
      );
      return;
    }
    final checksumAsset = release.checksumAsset;
    if (checksumAsset == null) {
      _state.value = UpdateError(
        message:
            'Fichier SHA256SUMS.txt manquant pour cette version. Installation bloquée par sécurité.',
        release: release,
      );
      return;
    }

    final cacheDir = platform.updateCacheDir..createSync(recursive: true);
    File targetFile;
    try {
      targetFile = sanitizeCacheFile(cacheDir, asset.name);
    } catch (e) {
      _state.value = UpdateError(message: '$e', release: release);
      return;
    }

    final authToken = await _resolveAuthToken();
    if (gen != _jobGen) return;
    final assetUrl = selectDownloadUrl(asset, authToken);
    final checksumUrl = selectDownloadUrl(checksumAsset, authToken);
    final useApiOctet = authToken != null;

    try {
      _state.value = UpdateDownloading(
        release: release,
        progress: 0.0,
        downloadedBytes: 0,
        totalBytes: asset.sizeBytes,
      );
      await _downloadToFile(
        urlString: assetUrl,
        dest: targetFile,
        expectedSize: asset.sizeBytes,
        maxBytes: maxAssetDownloadBytes,
        authToken: authToken,
        acceptHeader:
            useApiOctet && asset.apiUrl.isNotEmpty ? _octetStreamMime : null,
        isCancelled: () => gen != _jobGen,
        onProgress: (progress, downloaded, total) {
          if (gen != _jobGen) return;
          _state.value = UpdateDownloading(
            release: release,
            progress: progress,
            downloadedBytes: downloaded,
            totalBytes: total,
          );
        },
      );
      if (gen != _jobGen) {
        if (targetFile.existsSync()) targetFile.deleteSync();
        return;
      }

      _state.value = UpdateVerifying(release);
      final checksumFile = sanitizeCacheFile(cacheDir, checksumAsset.name);
      await _downloadToFile(
        urlString: checksumUrl,
        dest: checksumFile,
        expectedSize: checksumAsset.sizeBytes,
        maxBytes: maxChecksumDownloadBytes,
        authToken: authToken,
        acceptHeader: useApiOctet && checksumAsset.apiUrl.isNotEmpty
            ? _octetStreamMime
            : null,
        isCancelled: () => gen != _jobGen,
        onProgress: (_, __, ___) {},
      );
      if (gen != _jobGen) {
        if (checksumFile.existsSync()) checksumFile.deleteSync();
        if (targetFile.existsSync()) targetFile.deleteSync();
        return;
      }
      final checksumText = await checksumFile.readAsString();
      if (checksumFile.existsSync()) checksumFile.deleteSync();
      if (gen != _jobGen) {
        if (targetFile.existsSync()) targetFile.deleteSync();
        return;
      }

      final expected = parseSha256Sums(checksumText, asset.name);
      if (expected == null) {
        if (targetFile.existsSync()) targetFile.deleteSync();
        _state.value = UpdateError(
          message: 'Somme de contrôle introuvable pour ${asset.name}.',
          release: release,
        );
        return;
      }
      final actual = await computeSha256(targetFile);
      if (gen != _jobGen) {
        if (targetFile.existsSync()) targetFile.deleteSync();
        return;
      }
      if (actual.toLowerCase() != expected.toLowerCase()) {
        if (targetFile.existsSync()) targetFile.deleteSync();
        _state.value = UpdateError(
          message:
              'Échec de la vérification SHA-256. Le fichier téléchargé est corrompu.',
          release: release,
        );
        return;
      }

      _state.value = UpdateReadyToInstall(release: release, file: targetFile);
    } catch (e) {
      if (targetFile.existsSync()) {
        try {
          targetFile.deleteSync();
        } catch (_) {}
      }
      if (gen != _jobGen) return;
      _state.value = UpdateError(message: '$e', release: release);
    }
  }

  Future<void> installReadyUpdate() async {
    final current = _state.value;
    if (current is! UpdateReadyToInstall) return;
    final gen = ++_jobGen;
    try {
      final msg = await platform.installDownloadedUpdate(
        current.file,
        current.release.tagName,
      );
      if (gen != _jobGen) return;
      _state.value = UpdateInstalled(msg);
    } on InstallPermissionRequiredException catch (e) {
      if (gen != _jobGen) return;
      _state.value = UpdateReadyToInstall(
        release: current.release,
        file: current.file,
        statusNote: e.message,
      );
    } catch (e) {
      if (gen != _jobGen) return;
      _state.value = UpdateError(
        message: '$e',
        release: current.release,
      );
    }
  }

  void skipVersion(String version) {
    platform.store.putString(keySkippedVersion, stripVersionPrefix(version));
    _state.value = const UpdateIdle();
  }

  Future<void> saveGitHubTokenAndRecheck(String rawToken) async {
    final cleaned = rawToken.trim();
    if (cleaned.isEmpty) {
      platform.store.remove(keyGithubToken);
    } else {
      platform.store.putString(keyGithubToken, cleaned);
    }
    await checkForUpdate(force: true);
  }

  void dismiss() {
    _jobGen++;
    _state.value = const UpdateIdle();
  }

  Future<bool> openReleasePage(AppReleaseInfo release) =>
      platform.openUrl(release.htmlUrl);

  void close() {
    _jobGen++;
  }

  Future<String?> _resolveAuthToken() async {
    final stored = platform.store.getString(keyGithubToken)?.trim();
    if (stored != null && stored.isNotEmpty) return stored;
    final resolved = (await platform.resolveGitHubToken())?.trim();
    return (resolved != null && resolved.isNotEmpty) ? resolved : null;
  }

  Future<AppReleaseInfo> _fetchLatestRelease() async {
    final token = await _resolveAuthToken();
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: _httpTimeoutMs);
    try {
      final req = await client
          .getUrl(Uri.parse(githubApiUrl))
          .timeout(const Duration(milliseconds: _httpTimeoutMs));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'VoltLite/${platform.appVersion}',
      );
      if (token != null) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final resp = await req
          .close()
          .timeout(const Duration(milliseconds: _httpTimeoutMs));
      final body = await resp.transform(utf8.decoder).join();
      final code = resp.statusCode;
      if (code == HttpStatus.unauthorized ||
          code == HttpStatus.forbidden ||
          code == HttpStatus.notFound) {
        final hint = token == null
            ? 'Le dépôt GitHub VoltLite est privé ou inaccessible sans authentification (HTTP $code). '
                'Renseignez un jeton GitHub (lecture seule) ci-dessous, ou passez le dépôt en public.'
            : 'Accès GitHub refusé (HTTP $code). Vérifiez que votre jeton GitHub dispose de l\'accès en lecture au dépôt.';
        throw GitHubAuthRequiredException(hint);
      }
      if (code != HttpStatus.ok) {
        throw StateError(
          'Erreur GitHub (HTTP $code) lors de la vérification des mises à jour.',
        );
      }
      return parseReleaseJson(body, isDesktop: platform.isDesktop);
    } finally {
      client.close(force: true);
    }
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
      client.close(force: true);
    }
  }

  static bool isGitHubApiHost(String urlString) {
    final parsed = Uri.tryParse(urlString);
    return parsed != null &&
        parsed.scheme.toLowerCase() == 'https' &&
        parsed.host.toLowerCase() == 'api.github.com';
  }

  static String selectDownloadUrl(ReleaseAsset asset, String? authToken) =>
      (authToken != null && authToken.trim().isNotEmpty && asset.apiUrl.isNotEmpty)
          ? asset.apiUrl
          : asset.downloadUrl;

  static bool isAllowedDownloadUrl(String urlString) {
    final parsed = Uri.tryParse(urlString);
    if (parsed == null || parsed.scheme.toLowerCase() != 'https') return false;
    final host = parsed.host.toLowerCase();
    return host == 'github.com' ||
        host == 'api.github.com' ||
        host.endsWith('.githubusercontent.com');
  }

  static File sanitizeCacheFile(Directory cacheDir, String rawName) {
    if (rawName.contains('/') ||
        rawName.contains(r'\') ||
        rawName.contains('..')) {
      throw ArgumentError('Nom de fichier non sécurisé : $rawName');
    }
    final safeName = rawName.trim();
    if (safeName.isEmpty || safeName == '.' || safeName == '..') {
      throw ArgumentError('Nom de fichier invalide.');
    }
    return File('${cacheDir.path}${Platform.pathSeparator}$safeName');
  }

  static String stripVersionPrefix(String version) {
    var s = version.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    return s;
  }

  static int compareVersions(String a, String b) {
    final cleanA = stripVersionPrefix(a);
    final cleanB = stripVersionPrefix(b);

    final mainA = cleanA
        .split('-')
        .first
        .split('.')
        .map((p) => int.tryParse(p) ?? 0)
        .toList();
    final mainB = cleanB
        .split('-')
        .first
        .split('.')
        .map((p) => int.tryParse(p) ?? 0)
        .toList();

    final maxMain = mainA.length > mainB.length ? mainA.length : mainB.length;
    for (var i = 0; i < maxMain; i++) {
      final na = i < mainA.length ? mainA[i] : 0;
      final nb = i < mainB.length ? mainB[i] : 0;
      if (na != nb) return na.compareTo(nb);
    }

    final dashA = cleanA.indexOf('-');
    final dashB = cleanB.indexOf('-');
    final preA =
        (dashA >= 0 && dashA + 1 < cleanA.length) ? cleanA.substring(dashA + 1) : null;
    final preB =
        (dashB >= 0 && dashB + 1 < cleanB.length) ? cleanB.substring(dashB + 1) : null;

    if (preA == null && preB == null) return 0;
    if (preA == null) return 1;
    if (preB == null) return -1;

    final partsA = preA.split('.');
    final partsB = preB.split('.');
    final maxPre =
        partsA.length > partsB.length ? partsA.length : partsB.length;
    for (var i = 0; i < maxPre; i++) {
      if (i >= partsA.length) return -1;
      if (i >= partsB.length) return 1;
      final pa = partsA[i];
      final pb = partsB[i];
      final ia = int.tryParse(pa);
      final ib = int.tryParse(pb);
      int cmp;
      if (ia != null && ib != null) {
        cmp = ia.compareTo(ib);
      } else if (ia != null) {
        cmp = -1;
      } else if (ib != null) {
        cmp = 1;
      } else {
        cmp = pa.compareTo(pb);
      }
      if (cmp != 0) return cmp;
    }
    return 0;
  }

  static AppReleaseInfo parseReleaseJson(
    String jsonText, {
    required bool isDesktop,
  }) {
    final obj = jsonDecode(jsonText) as Map<String, dynamic>;
    final tagName = obj['tag_name']?.toString() ?? '';
    final version = stripVersionPrefix(tagName);
    final rawTitle = obj['name']?.toString().trim() ?? '';
    final title = rawTitle.isNotEmpty ? rawTitle : tagName;
    final releaseNotes = obj['body']?.toString() ?? '';
    final htmlUrl = obj['html_url']?.toString() ?? '';
    final publishedAt = obj['published_at']?.toString() ?? '';

    ReleaseAsset? matchedAsset;
    ReleaseAsset? checksumAsset;

    final assets = obj['assets'];
    if (assets is List) {
      for (final elem in assets) {
        if (elem is! Map) continue;
        final name = elem['name']?.toString() ?? '';
        final downloadUrl = elem['browser_download_url']?.toString() ?? '';
        final apiUrl = elem['url']?.toString() ?? '';
        final size = (elem['size'] as num?)?.toInt() ?? 0;
        final lower = name.toLowerCase();
        if (lower == 'sha256sums.txt') {
          checksumAsset = ReleaseAsset(
            name: name,
            downloadUrl: downloadUrl,
            sizeBytes: size,
            apiUrl: apiUrl,
          );
        } else if (isDesktop && lower.endsWith('-linux-x86_64.tar.gz')) {
          matchedAsset = ReleaseAsset(
            name: name,
            downloadUrl: downloadUrl,
            sizeBytes: size,
            apiUrl: apiUrl,
          );
        } else if (!isDesktop && lower.endsWith('-android.apk')) {
          matchedAsset = ReleaseAsset(
            name: name,
            downloadUrl: downloadUrl,
            sizeBytes: size,
            apiUrl: apiUrl,
          );
        }
      }
    }

    return AppReleaseInfo(
      tagName: tagName,
      version: version,
      title: title,
      releaseNotes: releaseNotes,
      htmlUrl: htmlUrl,
      publishedAt: publishedAt,
      asset: matchedAsset,
      checksumAsset: checksumAsset,
    );
  }

  static String? parseSha256Sums(String content, String fileName) {
    final target = fileName.trim().toLowerCase();
    for (final line in const LineSplitter().convert(content)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final firstSpace = trimmed.indexOf(RegExp(r'\s'));
      if (firstSpace <= 0) continue;
      final hash = trimmed.substring(0, firstSpace).trim();
      var rest = trimmed.substring(firstSpace).trim();
      if (rest.startsWith('*')) rest = rest.substring(1);
      final baseName = rest.contains('/') ? rest.split('/').last : rest;
      if (rest.toLowerCase() == target || baseName.toLowerCase() == target) {
        return hash.toLowerCase();
      }
    }
    return null;
  }

  static Future<String> computeSha256(File file) async {
    final digest = await crypto.sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  /// Extracts a Linux `tar.gz` release archive safely (blocking path traversal)
  /// and returns the directory containing the native `voltlite` binary + `lib/` + `data/`.
  static Future<Directory?> extractLinuxBundleFromTarGz(
    File tarGzFile,
    Directory outputDir,
  ) async {
    final bytes = await tarGzFile.readAsBytes();
    final tarBytes = GZipDecoder().decodeBytes(bytes);
    final archive = TarDecoder().decodeBytes(tarBytes);

    Directory? foundBundleRoot;
    for (final entry in archive) {
      final cleanPath = entry.name.replaceAll('\\', '/').replaceFirst(RegExp(r'^\.?/+'), '');
      if (cleanPath.isEmpty ||
          cleanPath.split('/').any((seg) => seg == '..' || seg.isEmpty)) {
        continue;
      }
      final destPath = '${outputDir.path}/$cleanPath';
      if (entry.isFile) {
        final outFile = File(destPath);
        outFile.parent.createSync(recursive: true);
        final content = entry.content as List<int>;
        await outFile.writeAsBytes(content, flush: true);
        if (cleanPath.endsWith('/usr/lib/voltlite/voltlite') ||
            cleanPath == 'usr/lib/voltlite/voltlite') {
          foundBundleRoot = outFile.parent;
        }
      } else {
        Directory(destPath).createSync(recursive: true);
      }
    }
    return foundBundleRoot;
  }
}
