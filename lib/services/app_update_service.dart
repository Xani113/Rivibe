import 'dart:convert';
import 'package:http/http.dart' as http;
import 'native_audio_bridge.dart';

class AppReleaseUpdate {
  const AppReleaseUpdate({
    required this.currentVersion,
    required this.currentBuildNumber,
    required this.latestTag,
    required this.releaseName,
    required this.assetName,
    required this.downloadUrl,
    required this.byteSize,
    required this.publishedAtMs,
    required this.hasUpdate,
    this.isDebugSigned = false,
  });

  final String currentVersion;
  final int currentBuildNumber;
  final String latestTag;
  final String releaseName;
  final String assetName;
  final String downloadUrl;
  final int byteSize;
  final int publishedAtMs;
  final bool hasUpdate;
  final bool isDebugSigned;
}

class AppUpdateService {
  AppUpdateService(this._bridge, {http.Client? httpClient})
      : _client = httpClient ?? http.Client();

  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/Xani113/Rivibe/releases/latest';

  final NativeAudioBridge _bridge;
  final http.Client _client;

  static int compareSemver(String a, String b) {
    List<int> parse(String raw) {
      final clean = raw.trim().replaceFirst(RegExp(r'^v'), '').split('+').first;
      final parts = clean.split('.');
      return [
        int.tryParse(parts.isNotEmpty ? parts[0] : '0') ?? 0,
        int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
        int.tryParse(parts.length > 2 ? parts[2] : '0') ?? 0,
      ];
    }

    final pa = parse(a);
    final pb = parse(b);
    for (var i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
    }
    return 0;
  }

  static Map<String, dynamic>? selectBestApkAsset(
    List<dynamic> assets,
    List<String> supportedAbis,
  ) {
    final mapByName = <String, Map<String, dynamic>>{};
    for (final raw in assets) {
      if (raw is Map<String, dynamic>) {
        final name = (raw['name'] ?? '').toString();
        final url = (raw['browser_download_url'] ?? '').toString();
        if (name.endsWith('.apk') && url.startsWith('https://')) {
          mapByName[name] = raw;
        }
      }
    }
    if (mapByName.isEmpty) return null;

    if (supportedAbis.contains('arm64-v8a') && mapByName.containsKey('rivibe-android.apk')) {
      return mapByName['rivibe-android.apk'];
    }
    if (supportedAbis.contains('armeabi-v7a') &&
        mapByName.containsKey('rivibe-android-armeabi-v7a.apk')) {
      return mapByName['rivibe-android-armeabi-v7a.apk'];
    }
    return mapByName['rivibe-android-universal.apk'] ??
        mapByName['rivibe-android.apk'] ??
        mapByName.values.first;
  }

  Future<AppReleaseUpdate> checkForUpdate() async {
    final buildInfo = await _bridge.getAppBuildInfo();
    final currentVersion = (buildInfo['versionName'] ?? '1.0.0').toString();
    final currentBuildNumber = (buildInfo['versionCode'] as num?)?.toInt() ?? 1;
    final installedAtMs = (buildInfo['lastUpdateTimeMs'] as num?)?.toInt() ?? 0;
    final abis = (buildInfo['supportedAbis'] as List<dynamic>? ?? const ['arm64-v8a'])
        .map((e) => e.toString())
        .toList(growable: false);

    final resp = await _client.get(
      Uri.parse(latestReleaseApiUrl),
      headers: const {'Accept': 'application/vnd.github+json'},
    ).timeout(const Duration(seconds: 12));

    if (resp.statusCode != 200) {
      throw Exception('Update check failed (HTTP ${resp.statusCode})');
    }

    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    final tag = (json['tag_name'] ?? '').toString();
    final releaseName = (json['name'] ?? tag).toString();
    final body = (json['body'] ?? '').toString();
    final assets = json['assets'] as List<dynamic>? ?? const [];
    final asset = selectBestApkAsset(assets, abis);
    if (asset == null) {
      return AppReleaseUpdate(
        currentVersion: currentVersion,
        currentBuildNumber: currentBuildNumber,
        latestTag: tag,
        releaseName: releaseName,
        assetName: '',
        downloadUrl: '',
        byteSize: 0,
        publishedAtMs: 0,
        hasUpdate: false,
      );
    }

    final isDebugSigned = body.contains('[signing:debug]');
    final buildMatch = RegExp(r'\[build:(\d+)\]').firstMatch(body);
    final remoteBuildNumber = buildMatch != null ? int.tryParse(buildMatch.group(1)!) : null;
    final localBaseBuild = currentBuildNumber % 1000;

    final updatedIso = (asset['updated_at'] ?? json['published_at'] ?? '').toString();
    final publishedAtMs = DateTime.tryParse(updatedIso)?.millisecondsSinceEpoch ?? 0;
    final isTagVersioned = RegExp(r'^v?\d+\.\d+\.\d+').hasMatch(tag);
    final bool hasUpdate;
    if (isDebugSigned) {
      hasUpdate = false;
    } else if (isTagVersioned) {
      hasUpdate = compareSemver(tag, currentVersion) > 0;
    } else if (remoteBuildNumber != null) {
      hasUpdate = remoteBuildNumber > localBaseBuild;
    } else {
      hasUpdate = installedAtMs > 0 && publishedAtMs > installedAtMs + 60000;
    }

    return AppReleaseUpdate(
      currentVersion: currentVersion,
      currentBuildNumber: currentBuildNumber,
      latestTag: tag,
      releaseName: releaseName,
      assetName: (asset['name'] ?? 'rivibe-android.apk').toString(),
      downloadUrl: (asset['browser_download_url'] ?? '').toString(),
      byteSize: (asset['size'] as num?)?.toInt() ?? 0,
      publishedAtMs: publishedAtMs,
      hasUpdate: hasUpdate,
      isDebugSigned: isDebugSigned,
    );
  }

  Future<String> downloadAndInstall(AppReleaseUpdate update) {
    return _bridge.downloadAndInstallApk(update.downloadUrl);
  }
}
