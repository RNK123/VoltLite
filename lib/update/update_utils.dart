import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' as crypto;

import 'update_models.dart';

String encodeReleaseCacheJson(AppReleaseInfo release) {
  final assets = <Map<String, dynamic>>[
    if (release.asset != null)
      {
        'name': release.asset!.name,
        'browser_download_url': release.asset!.downloadUrl,
        'url': release.asset!.apiUrl,
        'size': release.asset!.sizeBytes,
      },
    if (release.checksumAsset != null)
      {
        'name': release.checksumAsset!.name,
        'browser_download_url': release.checksumAsset!.downloadUrl,
        'url': release.checksumAsset!.apiUrl,
        'size': release.checksumAsset!.sizeBytes,
      },
  ];
  return jsonEncode({
    'tag_name': release.tagName,
    'name': release.title,
    'body': release.releaseNotes,
    'html_url': release.htmlUrl,
    'published_at': release.publishedAt,
    'assets': assets,
  });
}

bool isGitHubApiHost(String urlString) {
  final parsed = Uri.tryParse(urlString);
  return parsed != null &&
      parsed.scheme.toLowerCase() == 'https' &&
      parsed.host.toLowerCase() == 'api.github.com';
}

String selectDownloadUrl(ReleaseAsset asset, String? authToken) =>
    (authToken != null && authToken.trim().isNotEmpty && asset.apiUrl.isNotEmpty)
        ? asset.apiUrl
        : asset.downloadUrl;

bool isAllowedDownloadUrl(String urlString) {
  final parsed = Uri.tryParse(urlString);
  if (parsed == null || parsed.scheme.toLowerCase() != 'https') return false;
  final host = parsed.host.toLowerCase();
  return host == 'github.com' ||
      host == 'api.github.com' ||
      host.endsWith('.githubusercontent.com');
}

File sanitizeCacheFile(Directory cacheDir, String rawName) {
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

String stripVersionPrefix(String version) {
  var s = version.trim();
  if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
  return s;
}

int compareVersions(String a, String b) {
  final cleanA = stripVersionPrefix(a).split('+').first;
  final cleanB = stripVersionPrefix(b).split('+').first;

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
  final preA = (dashA >= 0 && dashA + 1 < cleanA.length)
      ? cleanA.substring(dashA + 1)
      : null;
  final preB = (dashB >= 0 && dashB + 1 < cleanB.length)
      ? cleanB.substring(dashB + 1)
      : null;

  if (preA == null && preB == null) return 0;
  if (preA == null) return 1;
  if (preB == null) return -1;

  final partsA = preA.split('.');
  final partsB = preB.split('.');
  final maxPre = partsA.length > partsB.length ? partsA.length : partsB.length;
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

AppReleaseInfo parseReleaseJson(
  String jsonText, {
  required bool isDesktop,
  String? androidAbi,
}) {
  final obj = jsonDecode(jsonText) as Map<String, dynamic>;
  final tagName = obj['tag_name']?.toString() ?? '';
  final version = stripVersionPrefix(tagName);
  final rawTitle = obj['name']?.toString().trim() ?? '';
  final title = rawTitle.isNotEmpty ? rawTitle : tagName;
  final releaseNotes = obj['body']?.toString() ?? '';
  final htmlUrl = obj['html_url']?.toString() ?? '';
  final publishedAt = obj['published_at']?.toString() ?? '';

  final normalizedAbi = androidAbi?.trim().toLowerCase();
  final abiSuffix = (normalizedAbi != null && normalizedAbi.isNotEmpty)
      ? '-android-$normalizedAbi.apk'
      : null;

  ReleaseAsset? matchedAsset;
  ReleaseAsset? fallbackAndroidAsset;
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
      } else if (!isDesktop && abiSuffix != null && lower.endsWith(abiSuffix)) {
        matchedAsset = ReleaseAsset(
          name: name,
          downloadUrl: downloadUrl,
          sizeBytes: size,
          apiUrl: apiUrl,
        );
      } else if (!isDesktop && lower.endsWith('-android.apk')) {
        fallbackAndroidAsset = ReleaseAsset(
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
    asset: matchedAsset ?? fallbackAndroidAsset,
    checksumAsset: checksumAsset,
  );
}

String? parseSha256Sums(String content, String fileName) {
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

Future<String> computeSha256(File file) async {
  final digest = await crypto.sha256.bind(file.openRead()).first;
  return digest.toString().toLowerCase();
}

/// Extracts a Linux `tar.gz` release archive safely inside a background isolate
/// using streaming file I/O (blocking path traversal and confining relative
/// symlinks within [outputDir]) and returns the directory containing the native
/// `voltlite` binary + `lib/` + `data/`.
Future<Directory?> extractLinuxBundleFromTarGz(
  File tarGzFile,
  Directory outputDir,
) async {
  final tarGzPath = tarGzFile.path;
  final outPath = outputDir.path;
  final bundlePath = await Isolate.run(
    () => _extractLinuxBundleSync(tarGzPath, outPath),
  );
  return bundlePath == null ? null : Directory(bundlePath);
}

String? _extractLinuxBundleSync(String tarGzPath, String outputPath) {
  final outputDir = Directory(outputPath)..createSync(recursive: true);
  final normRoot = _normalizePosixPath(outputDir.path);
  final tempTar = File('${outputDir.path}/.voltlite_extract_$pid.tar');

  try {
    final gzIn = InputFileStream(tarGzPath);
    final tarOut = OutputFileStream(tempTar.path);
    try {
      GZipDecoder().decodeStream(gzIn, tarOut);
    } finally {
      tarOut.closeSync();
      gzIn.closeSync();
    }

    String? foundBundleRoot;
    final tarIn = InputFileStream(tempTar.path);
    try {
      TarDecoder().decodeStream(
        tarIn,
        keepEntries: false,
        callback: (entry) {
          final cleanPath = entry.name
              .replaceAll('\\', '/')
              .replaceFirst(RegExp(r'^\.?/+'), '');
          if (cleanPath.isEmpty ||
              cleanPath.split('/').any((seg) => seg == '..' || seg.isEmpty)) {
            return;
          }
          final destPath = '$normRoot/$cleanPath';
          if (!_isWithinRoot(destPath, normRoot)) return;

          final linkTarget = entry.symbolicLink;
          if (linkTarget != null && linkTarget.isNotEmpty) {
            if (linkTarget.startsWith('/') || linkTarget.startsWith('\\')) {
              return;
            }
            final normalizedLinkTarget = linkTarget.replaceAll('\\', '/');
            final parentPath = _normalizePosixPath(File(destPath).parent.path);
            final resolvedTarget =
                _normalizePosixPath('$parentPath/$normalizedLinkTarget');
            if (!_isWithinRoot(resolvedTarget, normRoot)) return;
            File(destPath).parent.createSync(recursive: true);
            final link = Link(destPath);
            if (link.existsSync()) link.deleteSync();
            link.createSync(normalizedLinkTarget);
          } else if (entry.isFile) {
            final outFile = File(destPath);
            outFile.parent.createSync(recursive: true);
            final fileOut = OutputFileStream(outFile.path);
            try {
              entry.writeContent(fileOut);
            } finally {
              fileOut.closeSync();
            }
            if (cleanPath.endsWith('/usr/lib/voltlite/voltlite') ||
                cleanPath == 'usr/lib/voltlite/voltlite') {
              foundBundleRoot = outFile.parent.path;
            }
          } else {
            Directory(destPath).createSync(recursive: true);
          }
        },
      );
    } finally {
      tarIn.closeSync();
    }

    return foundBundleRoot;
  } finally {
    if (tempTar.existsSync()) {
      try {
        tempTar.deleteSync();
      } catch (_) {}
    }
  }
}

bool _isWithinRoot(String candidate, String normRoot) {
  final normCandidate = _normalizePosixPath(candidate);
  return normCandidate == normRoot || normCandidate.startsWith('$normRoot/');
}

String _normalizePosixPath(String raw) {
  final isAbs = raw.startsWith('/');
  final parts = <String>[];
  for (final seg in raw.replaceAll('\\', '/').split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) {
        parts.removeLast();
      } else if (!isAbs) {
        parts.add('..');
      }
      continue;
    }
    parts.add(seg);
  }
  return isAbs ? '/${parts.join('/')}' : parts.join('/');
}
