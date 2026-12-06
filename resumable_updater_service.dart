import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

enum UpdateDownloadStatus {
  idle,
  downloading,
  paused,
  completed,
  error,
}

/// Resumable HTTP Range downloader for in-app updates.
///
/// Saves downloaded bytes to `<appSupport>/updates/<version>_<fileName>.part`.
/// If the user closes the app or loses connection mid-download, the next launch
/// detects the `.part` file and resumes seamlessly via `Range: bytes=X-`.
class ResumableUpdaterService extends ChangeNotifier {
  UpdateDownloadStatus _status = UpdateDownloadStatus.idle;
  int _downloadedBytes = 0;
  int _totalBytes = 0;
  double _speedBytesPerSec = 0;
  bool _wasResumed = false;
  String? _errorMessage;
  String? _completedFilePath;

  HttpClient? _activeClient;
  bool _pauseRequested = false;

  UpdateDownloadStatus get status => _status;
  int get downloadedBytes => _downloadedBytes;
  int get totalBytes => _totalBytes;
  double get speedBytesPerSec => _speedBytesPerSec;
  bool get wasResumed => _wasResumed;
  String? get errorMessage => _errorMessage;
  String? get completedFilePath => _completedFilePath;

  double get progress {
    if (_totalBytes <= 0) return 0.0;
    return (_downloadedBytes / _totalBytes).clamp(0.0, 1.0);
  }

  Future<File> _getFinalFile(String version, String fileName) async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}updates');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final safeVer = version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    return File('${dir.path}${Platform.pathSeparator}${safeVer}_$fileName');
  }

  Future<File> _getPartFile(String version, String fileName) async {
    final finalFile = await _getFinalFile(version, fileName);
    return File('${finalFile.path}.part');
  }

  /// Checks if a partial or completed download already exists from a prior session.
  Future<int> inspectExistingProgress({
    required String version,
    required String fileName,
  }) async {
    final finalFile = await _getFinalFile(version, fileName);
    if (await finalFile.exists()) {
      final len = await finalFile.length();
      if (len > 0) {
        _downloadedBytes = len;
        _totalBytes = len;
        _completedFilePath = finalFile.path;
        _status = UpdateDownloadStatus.completed;
        notifyListeners();
        return len;
      }
    }

    final partFile = await _getPartFile(version, fileName);
    if (await partFile.exists()) {
      final len = await partFile.length();
      if (len > 0) {
        _downloadedBytes = len;
        _wasResumed = true;
        notifyListeners();
        return len;
      }
    }
    return 0;
  }

  Future<void> startOrResumeDownload({
    required String url,
    required String version,
    required String fileName,
  }) async {
    if (_status == UpdateDownloadStatus.downloading) return;

    _pauseRequested = false;
    _errorMessage = null;

    final finalFile = await _getFinalFile(version, fileName);
    if (await finalFile.exists() && await finalFile.length() > 0) {
      _completedFilePath = finalFile.path;
      _downloadedBytes = await finalFile.length();
      _totalBytes = _downloadedBytes;
      _status = UpdateDownloadStatus.completed;
      notifyListeners();
      return;
    }

    final partFile = await _getPartFile(version, fileName);
    int existingBytes = 0;
    if (await partFile.exists()) {
      existingBytes = await partFile.length();
    }

    _downloadedBytes = existingBytes;
    _wasResumed = existingBytes > 0;
    _status = UpdateDownloadStatus.downloading;
    notifyListeners();

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    _activeClient = client;

    IOSink? sink;
    try {
      final request = await client.getUrl(Uri.parse(url));
      if (existingBytes > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingBytes-');
      }

      final response = await request.close();

      if (response.statusCode == 206) {
        // Server honored Range header — append right where we left off!
        final contentRange = response.headers.value(HttpHeaders.contentRangeHeader);
        final parsedTotal = _parseTotalFromContentRange(contentRange);
        _totalBytes = parsedTotal ?? (existingBytes + response.contentLength);
        sink = partFile.openWrite(mode: FileMode.append);
      } else if (response.statusCode == 200) {
        // Server ignored Range — start cleanly from byte 0.
        existingBytes = 0;
        _downloadedBytes = 0;
        _wasResumed = false;
        _totalBytes = response.contentLength > 0 ? response.contentLength : 0;
        sink = partFile.openWrite(mode: FileMode.write);
      } else if (response.statusCode == 416 && existingBytes > 0) {
        // Already downloaded completely.
        await partFile.rename(finalFile.path);
        _completedFilePath = finalFile.path;
        _totalBytes = existingBytes;
        _status = UpdateDownloadStatus.completed;
        notifyListeners();
        return;
      } else {
        throw HttpException('کد خطای سرور دانلود: ${response.statusCode}');
      }

      int windowBytes = 0;
      DateTime windowStart = DateTime.now();

      await for (final chunk in response) {
        if (_pauseRequested) {
          await sink.flush();
          await sink.close();
          sink = null;
          _status = UpdateDownloadStatus.paused;
          _speedBytesPerSec = 0;
          notifyListeners();
          return;
        }

        sink.add(chunk);
        _downloadedBytes += chunk.length;
        windowBytes += chunk.length;

        final now = DateTime.now();
        final elapsedMs = now.difference(windowStart).inMilliseconds;
        if (elapsedMs >= 300) {
          _speedBytesPerSec = (windowBytes * 1000.0) / elapsedMs;
          windowBytes = 0;
          windowStart = now;
          notifyListeners();
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await partFile.rename(finalFile.path);

      _completedFilePath = finalFile.path;
      _totalBytes = _downloadedBytes;
      _speedBytesPerSec = 0;
      _status = UpdateDownloadStatus.completed;
      notifyListeners();
    } catch (err) {
      await sink?.flush();
      await sink?.close();
      if (_pauseRequested) {
        _status = UpdateDownloadStatus.paused;
      } else {
        _status = UpdateDownloadStatus.error;
        _errorMessage =
            'دانلود موقتاً متوقف شد. هر زمان دوباره بزنی از همین‌جا ادامه می‌دهد.';
      }
      _speedBytesPerSec = 0;
      notifyListeners();
    } finally {
      client.close(force: true);
      if (_activeClient == client) {
        _activeClient = null;
      }
    }
  }

  void pauseDownload() {
    if (_status != UpdateDownloadStatus.downloading) return;
    _pauseRequested = true;
    _activeClient?.close(force: true);
  }

  /// Launches the downloaded `.exe` (Windows) or `.apk` (Android) installer.
  Future<String?> launchInstaller() async {
    final path = _completedFilePath;
    if (path == null || !await File(path).exists()) {
      return 'فایل نصبی پیدا نشد.';
    }

    try {
      if (Platform.isWindows) {
        await Process.start(path, const [], mode: ProcessStartMode.detached);
        return null;
      }
      final result = await OpenFilex.open(path);
      if (result.type != ResultType.done) {
        return result.message;
      }
      return null;
    } catch (_) {
      return 'اجرای فایل نصبی با خطا مواجه شد.';
    }
  }

  int? _parseTotalFromContentRange(String? header) {
    if (header == null) return null;
    final slashIdx = header.lastIndexOf('/');
    if (slashIdx == -1 || slashIdx + 1 >= header.length) return null;
    return int.tryParse(header.substring(slashIdx + 1).trim());
  }

  @override
  void dispose() {
    _pauseRequested = true;
    _activeClient?.close(force: true);
    super.dispose();
  }
}
