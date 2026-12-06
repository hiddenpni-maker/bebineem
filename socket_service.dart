import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../models/room_models.dart';

class SocketService extends ChangeNotifier {
  static const String _prefServerUrl = 'bebineem_server_url';
  static const String _prefDisplayName = 'bebineem_display_name';
  static const String defaultServerUrl = 'http://localhost:3000';

  io.Socket? _socket;
  String _serverUrl = defaultServerUrl;
  List<String> _fallbackServers = const [];
  String _displayName = '';
  bool _isConnected = false;
  bool _isConnecting = false;
  String? _lastError;
  RoomStateModel? _room;

  /// Estimated offset in ms: `serverTimeMs - clientTimeMs`.
  int _clockOffsetMs = 0;

  final StreamController<PlaybackStateModel> _playbackUpdates =
      StreamController<PlaybackStateModel>.broadcast();
  final StreamController<SubtitleModel> _subtitleUpdates =
      StreamController<SubtitleModel>.broadcast();
  final StreamController<FloatingReactionModel> _reactionUpdates =
      StreamController<FloatingReactionModel>.broadcast();
  final StreamController<String> _errorMessages =
      StreamController<String>.broadcast();

  String get serverUrl => _serverUrl;
  List<String> get fallbackServers => _fallbackServers;
  String get displayName => _displayName;
  bool get isConnected => _isConnected;
  bool get isConnecting => _isConnecting;
  String? get lastError => _lastError;
  RoomStateModel? get room => _room;
  String? get socketId => _socket?.id;
  int get clockOffsetMs => _clockOffsetMs;

  int get estimatedServerNowMs =>
      DateTime.now().millisecondsSinceEpoch + _clockOffsetMs;

  bool get isHost =>
      _room != null && socketId != null && _room!.hostId == socketId;

  bool get canControl {
    if (_room == null) return false;
    if (!_room!.hostOnlyControl) return true;
    return isHost;
  }

  Stream<PlaybackStateModel> get playbackUpdates => _playbackUpdates.stream;
  Stream<SubtitleModel> get subtitleUpdates => _subtitleUpdates.stream;
  Stream<FloatingReactionModel> get reactionUpdates => _reactionUpdates.stream;
  Stream<String> get errorMessages => _errorMessages.stream;

  Future<void> loadSavedSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _serverUrl = prefs.getString(_prefServerUrl) ?? defaultServerUrl;
    _displayName = prefs.getString(_prefDisplayName) ?? '';
    notifyListeners();
  }

  /// Applies servers fetched from GitHub `config.json` without overwriting
  /// a custom local override unless the saved value is still default.
  Future<void> applyRemoteServers({
    required String activeUrl,
    required List<String> fallbackList,
  }) async {
    _fallbackServers = fallbackList;
    if (_serverUrl == defaultServerUrl || fallbackList.contains(_serverUrl)) {
      _serverUrl = activeUrl;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefServerUrl, activeUrl);
    }
    notifyListeners();
  }

  Future<void> saveSettings({
    required String serverUrl,
    required String displayName,
  }) async {
    final cleanedUrl = serverUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final prefs = await SharedPreferences.getInstance();
    if (cleanedUrl.isNotEmpty) {
      _serverUrl = cleanedUrl;
      await prefs.setString(_prefServerUrl, cleanedUrl);
    }
    _displayName = displayName.trim();
    await prefs.setString(_prefDisplayName, _displayName);
    notifyListeners();
  }

  /// Connects to the active server and automatically fails over to any backup
  /// servers from `config.json` if the primary server is unreachable.
  Future<bool> ensureConnected() async {
    if (_socket != null && _isConnected) {
      return true;
    }

    final candidates = <String>[
      _serverUrl,
      ..._fallbackServers.where((u) => u != _serverUrl),
    ];

    for (final candidate in candidates) {
      final ok = await _connectToUrl(candidate);
      if (ok) {
        _serverUrl = candidate;
        return true;
      }
    }
    return false;
  }

  Future<bool> _connectToUrl(String targetUrl) async {
    _disconnectInternal();
    _isConnecting = true;
    _lastError = null;
    notifyListeners();

    final completer = Completer<bool>();
    final socket = io.io(
      targetUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .disableAutoConnect()
          .enableReconnection()
          .setReconnectionAttempts(4)
          .setTimeout(6000)
          .build(),
    );

    _socket = socket;

    socket.onConnect((_) {
      _isConnected = true;
      _isConnecting = false;
      _lastError = null;
      _calibrateClock();
      notifyListeners();
      if (!completer.isCompleted) {
        completer.complete(true);
      }
    });

    socket.onConnectError((_) {
      _isConnected = false;
      _isConnecting = false;
      _lastError = 'اتصال به سرور برقرار نشد. آدرس سرور را بررسی کنید.';
      notifyListeners();
      if (!completer.isCompleted) {
        completer.complete(false);
      }
    });

    socket.onDisconnect((_) {
      _isConnected = false;
      notifyListeners();
    });

    _bindRoomListeners(socket);
    socket.connect();

    return completer.future.timeout(
      const Duration(seconds: 7),
      onTimeout: () {
        _isConnecting = false;
        _lastError = 'پاسخی از سرور دریافت نشد (Timeout).';
        notifyListeners();
        return false;
      },
    );
  }

  void _bindRoomListeners(io.Socket socket) {
    socket.on('room:updated', (data) {
      if (data is Map<String, dynamic>) {
        _room = RoomStateModel.fromJson(data);
        _playbackUpdates.add(_room!.playback);
        if (_room!.subtitle != null) {
          _subtitleUpdates.add(_room!.subtitle!);
        }
        notifyListeners();
      }
    });

    socket.on('sync:update', (data) {
      if (data is Map<String, dynamic> && _room != null) {
        final playbackJson = data['playback'] as Map<String, dynamic>?;
        if (playbackJson != null) {
          final playback = PlaybackStateModel.fromJson(playbackJson);
          _room = _room!.copyWith(playback: playback);
          _playbackUpdates.add(playback);
          notifyListeners();
        }
      }
    });

    socket.on('subtitle:broadcast', (data) {
      if (data is Map<String, dynamic> && _room != null) {
        final subtitle = SubtitleModel.fromJson(data);
        _room = _room!.copyWith(subtitle: subtitle);
        _subtitleUpdates.add(subtitle);
        notifyListeners();
      }
    });

    socket.on('subtitle:offset_updated', (data) {
      if (data is Map<String, dynamic> && _room?.subtitle != null) {
        final offset = (data['offsetSec'] as num?)?.toDouble() ?? 0.0;
        final updated = _room!.subtitle!.copyWith(offsetSec: offset);
        _room = _room!.copyWith(subtitle: updated);
        _subtitleUpdates.add(updated);
        notifyListeners();
      }
    });

    socket.on('chat:message', (data) {
      if (data is Map<String, dynamic> && _room != null) {
        final msg = ChatMessageModel.fromJson(data);
        final nextMessages = [..._room!.recentMessages, msg];
        _room = _room!.copyWith(recentMessages: nextMessages);
        notifyListeners();
      }
    });

    socket.on('chat:reaction', (data) {
      if (data is Map<String, dynamic>) {
        _reactionUpdates.add(FloatingReactionModel.fromJson(data));
      }
    });

    socket.on('room:error', (data) {
      if (data is Map<String, dynamic>) {
        final msg = data['message'] as String? ?? 'خطایی رخ داد.';
        _errorMessages.add(msg);
      }
    });
  }

  void _calibrateClock() {
    final socket = _socket;
    if (socket == null || !_isConnected) return;
    final t0 = DateTime.now().millisecondsSinceEpoch;
    socket.emitWithAck('time:ping', {'clientTimeMs': t0}, ack: (res) {
      if (res is Map<String, dynamic>) {
        final t1 = DateTime.now().millisecondsSinceEpoch;
        final serverTime = (res['serverTimeMs'] as num?)?.toInt();
        if (serverTime != null) {
          final rtt = t1 - t0;
          _clockOffsetMs = serverTime - (t0 + (rtt ~/ 2));
        }
      }
    });
  }

  Future<String?> createRoom({required String name}) async {
    await saveSettings(serverUrl: _serverUrl, displayName: name);
    final connected = await ensureConnected();
    if (!connected) {
      return _lastError ?? 'اتصال به سرور ممکن نیست.';
    }

    final completer = Completer<String?>();
    _socket!.emitWithAck('room:create', {'name': name}, ack: (res) {
      if (res is Map<String, dynamic> && res['ok'] == true) {
        _room = RoomStateModel.fromJson(res['room'] as Map<String, dynamic>);
        notifyListeners();
        completer.complete(null);
      } else {
        completer.complete('ساخت اتاق با خطا مواجه شد.');
      }
    });
    return completer.future;
  }

  Future<String?> joinRoom({
    required String code,
    required String name,
  }) async {
    await saveSettings(serverUrl: _serverUrl, displayName: name);
    final connected = await ensureConnected();
    if (!connected) {
      return _lastError ?? 'اتصال به سرور ممکن نیست.';
    }

    final normalizedCode = _extractRoomCode(code);
    final completer = Completer<String?>();
    _socket!.emitWithAck(
      'room:join',
      {'code': normalizedCode, 'name': name},
      ack: (res) {
        if (res is Map<String, dynamic> && res['ok'] == true) {
          _room = RoomStateModel.fromJson(res['room'] as Map<String, dynamic>);
          notifyListeners();
          completer.complete(null);
        } else {
          final error =
              (res is Map<String, dynamic> ? res['error'] as String? : null) ??
                  'ورود به اتاق انجام نشد.';
          completer.complete(error);
        }
      },
    );
    return completer.future;
  }

  /// Supports both raw 6-char codes and invite links like `bebineem://room/ABC123`.
  String _extractRoomCode(String input) {
    final trimmed = input.trim();
    final match = RegExp(r'room/([A-Za-z0-9]+)', caseSensitive: false)
        .firstMatch(trimmed);
    if (match != null) {
      return match.group(1)!.toUpperCase();
    }
    return trimmed.toUpperCase();
  }

  void leaveRoom() {
    _socket?.emit('room:leave');
    _room = null;
    notifyListeners();
  }

  void setHostOnlyControl(bool hostOnly) {
    _socket?.emit('room:set_control_mode', {'hostOnlyControl': hostOnly});
  }

  void setLocalMedia({required String title, double? durationSec}) {
    _socket?.emit('media:set', {
      'mode': 'local',
      'title': title,
      if (durationSec != null) 'durationSec': durationSec,
    });
  }

  void setDirectUrlMedia({required String url, required String title}) {
    _socket?.emit('media:set', {
      'mode': 'url',
      'url': url,
      'title': title,
    });
  }

  void reportLocalDuration(double durationSec) {
    _socket?.emit('media:duration', {'durationSec': durationSec});
  }

  void sendPlaybackState({
    required bool isPlaying,
    required double positionSec,
  }) {
    _socket?.emit('sync:state', {
      'isPlaying': isPlaying,
      'positionSec': positionSec,
    });
  }

  void sendBufferingState(bool isBuffering) {
    _socket?.emit('sync:buffer', {'isBuffering': isBuffering});
  }

  void uploadSubtitle({
    required String fileName,
    required String cleanedUtf8Content,
  }) {
    _socket?.emit('subtitle:upload', {
      'fileName': fileName,
      'content': cleanedUtf8Content,
    });
  }

  void setSubtitleOffset(double offsetSec) {
    _socket?.emit('subtitle:offset', {'offsetSec': offsetSec});
  }

  void sendChatMessage(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _socket?.emit('chat:send', {'text': trimmed});
  }

  void sendReaction(String emoji) {
    _socket?.emit('chat:reaction', {'emoji': emoji});
  }

  void _disconnectInternal() {
    _socket?.dispose();
    _socket = null;
    _isConnected = false;
  }

  @override
  void dispose() {
    _disconnectInternal();
    _playbackUpdates.close();
    _subtitleUpdates.close();
    _reactionUpdates.close();
    _errorMessages.close();
    super.dispose();
  }
}
