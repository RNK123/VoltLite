import 'dart:io';

import 'package:flutter/foundation.dart';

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

  /// Whether an update workflow is currently active (avoid re-triggering checks).
  bool get isWorkflowActive =>
      this is UpdateChecking ||
      this is UpdateAvailable ||
      this is UpdateDownloading ||
      this is UpdateVerifying ||
      this is UpdateReadyToInstall ||
      this is UpdateInstalling;

  /// Whether a downloadable/installable update badge should be highlighted.
  bool get hasActionableUpdate =>
      this is UpdateAvailable ||
      this is UpdateDownloading ||
      this is UpdateVerifying ||
      this is UpdateReadyToInstall ||
      this is UpdateInstalling;

  /// Short banner label for compact headers/sheets, or null when inactive.
  String? get bannerLabel => switch (this) {
        UpdateAvailable(:final release) => 'Mise à jour v${release.version}',
        UpdateDownloading(:final release) => 'Mise à jour v${release.version}',
        UpdateVerifying(:final release) => 'Mise à jour v${release.version}',
        UpdateReadyToInstall(:final release) => 'Installer v${release.version}',
        UpdateInstalling(:final release) => 'Installation v${release.version}…',
        _ => null,
      };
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

class UpdateInstalling extends UpdateState {
  const UpdateInstalling(this.release);
  final AppReleaseInfo release;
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
