import 'dart:async';
import 'dart:convert';
import 'dart:io';

class UpdateDownloadTarget {
  final String url;
  final String fileName;

  const UpdateDownloadTarget({
    required this.url,
    required this.fileName,
  });

  factory UpdateDownloadTarget.fromJson(Map<String, dynamic> json) {
    return UpdateDownloadTarget(
      url: (json['url'] as String? ?? '').trim(),
      fileName: (json['fileName'] as String? ?? 'bebineem-update.bin').trim(),
    );
  }
}

class RemoteAppConfig {
  final List<String> servers;
  final String latestVersion;
  final String minRequiredVersion;
  final List<String> releaseNotes;
  final UpdateDownloadTarget? windowsDownload;
  final UpdateDownloadTarget? androidDownload;

  const RemoteAppConfig({
    required this.servers,
    required this.latestVersion,
    required this.minRequiredVersion,
    required this.releaseNotes,
    this.windowsDownload,
    this.androidDownload,
  });

  UpdateDownloadTarget? get currentPlatformDownload {
    if (Platform.isWindows) return windowsDownload;
    if (Platform.isAndroid) return androidDownload;
    return null;
  }

  factory RemoteAppConfig.fromJson(Map<String, dynamic> json) {
    final downloads = (json['downloads'] as Map<String, dynamic>?) ?? const {};
    return RemoteAppConfig(
      servers: ((json['servers'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString().trim().replaceAll(RegExp(r'/+$'), ''))
          .where((e) => e.startsWith('http://') || e.startsWith('https://'))
          .toList(),
      latestVersion: (json['latestVersion'] as String? ?? '1.0.0').trim(),
      minRequiredVersion:
          (json['minRequiredVersion'] as String? ?? '1.0.0').trim(),
      releaseNotes: ((json['releaseNotes'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      windowsDownload: downloads['windows'] is Map<String, dynamic>
          ? UpdateDownloadTarget.fromJson(
              downloads['windows'] as Map<String, dynamic>,
            )
          : null,
      androidDownload: downloads['android'] is Map<String, dynamic>
          ? UpdateDownloadTarget.fromJson(
              downloads['android'] as Map<String, dynamic>,
            )
          : null,
    );
  }
}

/// Loads `config.json` from GitHub and automatically selects the first healthy
/// backend server from the fallback list.
class RemoteConfigService {
  static const String currentAppVersion = '1.0.0';

  /// Replace USERNAME with your GitHub username after pushing `remote-config/config.json`.
  static const String defaultRemoteConfigUrl =
      'https://raw.githubusercontent.com/USERNAME/bebineem/main/remote-config/config.json';

  /// Compares two semantic version strings (e.g. "1.2.0" > "1.0.5").
  static bool isNewerVersion(String candidate, String current) {
    final a = _parseVersion(candidate);
    final b = _parseVersion(current);
    for (int i = 0; i < 3; i++) {
      if (a[i] > b[i]) return true;
      if (a[i] < b[i]) return false;
    }
    return false;
  }

  static List<int> _parseVersion(String raw) {
    final clean = raw.split('+').first.split('-').first.trim();
    final parts = clean.split('.');
    return List<int>.generate(3, (i) {
      if (i >= parts.length) return 0;
      return int.tryParse(parts[i]) ?? 0;
    });
  }

  Future<RemoteAppConfig?> fetchConfig({String? customUrl}) async {
    final url = (customUrl ?? defaultRemoteConfigUrl).trim();
    if (url.isEmpty || url.contains('USERNAME/bebineem')) {
      return null;
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 6));
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final response = await request.close().timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) return null;

      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        return RemoteAppConfig.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Checks `/health` on each server in order and returns the first live URL.
  Future<String?> pickHealthyServer(List<String> candidates) async {
    for (final baseUrl in candidates) {
      if (await isServerHealthy(baseUrl)) {
        return baseUrl;
      }
    }
    return candidates.isNotEmpty ? candidates.first : null;
  }

  Future<bool> isServerHealthy(String baseUrl) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final uri = Uri.parse('$baseUrl/health');
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 4));
      final response = await request.close().timeout(const Duration(seconds: 4));
      await response.drain<void>();
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}
