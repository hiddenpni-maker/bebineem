enum MediaMode { none, local, url }

class MediaSourceModel {
  final MediaMode mode;
  final String title;
  final String? url;
  final double? durationSec;

  const MediaSourceModel({
    required this.mode,
    required this.title,
    this.url,
    this.durationSec,
  });

  factory MediaSourceModel.fromJson(Map<String, dynamic> json) {
    final modeStr = json['mode'] as String? ?? 'none';
    final mode = switch (modeStr) {
      'local' => MediaMode.local,
      'url' => MediaMode.url,
      _ => MediaMode.none,
    };
    return MediaSourceModel(
      mode: mode,
      title: json['title'] as String? ?? '',
      url: json['url'] as String?,
      durationSec: (json['durationSec'] as num?)?.toDouble(),
    );
  }
}

class PlaybackStateModel {
  final bool isPlaying;
  final double positionSec;
  final int updatedAtMs;
  final bool pausedForBuffer;
  final String? bufferingUserName;

  const PlaybackStateModel({
    required this.isPlaying,
    required this.positionSec,
    required this.updatedAtMs,
    this.pausedForBuffer = false,
    this.bufferingUserName,
  });

  factory PlaybackStateModel.fromJson(Map<String, dynamic> json) {
    return PlaybackStateModel(
      isPlaying: json['isPlaying'] as bool? ?? false,
      positionSec: (json['positionSec'] as num?)?.toDouble() ?? 0.0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
      pausedForBuffer: json['pausedForBuffer'] as bool? ?? false,
      bufferingUserName: json['bufferingUserName'] as String?,
    );
  }
}

class SubtitleModel {
  final String fileName;
  final String content;
  final double offsetSec;
  final int updatedAtMs;

  const SubtitleModel({
    required this.fileName,
    required this.content,
    required this.offsetSec,
    required this.updatedAtMs,
  });

  SubtitleModel copyWith({double? offsetSec}) {
    return SubtitleModel(
      fileName: fileName,
      content: content,
      offsetSec: offsetSec ?? this.offsetSec,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  factory SubtitleModel.fromJson(Map<String, dynamic> json) {
    return SubtitleModel(
      fileName: json['fileName'] as String? ?? 'subtitle.srt',
      content: json['content'] as String? ?? '',
      offsetSec: (json['offsetSec'] as num?)?.toDouble() ?? 0.0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }
}

class ParticipantModel {
  final String id;
  final String name;
  final bool isHost;
  final bool isBuffering;
  final double? localDurationSec;
  final bool durationMismatch;

  const ParticipantModel({
    required this.id,
    required this.name,
    required this.isHost,
    required this.isBuffering,
    this.localDurationSec,
    required this.durationMismatch,
  });

  factory ParticipantModel.fromJson(Map<String, dynamic> json) {
    return ParticipantModel(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'کاربر',
      isHost: json['isHost'] as bool? ?? false,
      isBuffering: json['isBuffering'] as bool? ?? false,
      localDurationSec: (json['localDurationSec'] as num?)?.toDouble(),
      durationMismatch: json['durationMismatch'] as bool? ?? false,
    );
  }
}

class ChatMessageModel {
  final String id;
  final String senderId;
  final String senderName;
  final String text;
  final int sentAtMs;

  const ChatMessageModel({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.sentAtMs,
  });

  factory ChatMessageModel.fromJson(Map<String, dynamic> json) {
    return ChatMessageModel(
      id: json['id'] as String? ?? '',
      senderId: json['senderId'] as String? ?? '',
      senderName: json['senderName'] as String? ?? 'کاربر',
      text: json['text'] as String? ?? '',
      sentAtMs: (json['sentAtMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }
}

class FloatingReactionModel {
  final String id;
  final String emoji;
  final String senderName;
  final int sentAtMs;

  const FloatingReactionModel({
    required this.id,
    required this.emoji,
    required this.senderName,
    required this.sentAtMs,
  });

  factory FloatingReactionModel.fromJson(Map<String, dynamic> json) {
    return FloatingReactionModel(
      id: json['id'] as String? ?? '',
      emoji: json['emoji'] as String? ?? '😂',
      senderName: json['senderName'] as String? ?? 'کاربر',
      sentAtMs: (json['sentAtMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }
}

class RoomStateModel {
  final String code;
  final String hostId;
  final bool hostOnlyControl;
  final MediaSourceModel media;
  final PlaybackStateModel playback;
  final SubtitleModel? subtitle;
  final List<ParticipantModel> participants;
  final List<ChatMessageModel> recentMessages;

  const RoomStateModel({
    required this.code,
    required this.hostId,
    required this.hostOnlyControl,
    required this.media,
    required this.playback,
    required this.subtitle,
    required this.participants,
    required this.recentMessages,
  });

  RoomStateModel copyWith({
    PlaybackStateModel? playback,
    SubtitleModel? subtitle,
    List<ChatMessageModel>? recentMessages,
  }) {
    return RoomStateModel(
      code: code,
      hostId: hostId,
      hostOnlyControl: hostOnlyControl,
      media: media,
      playback: playback ?? this.playback,
      subtitle: subtitle ?? this.subtitle,
      participants: participants,
      recentMessages: recentMessages ?? this.recentMessages,
    );
  }

  factory RoomStateModel.fromJson(Map<String, dynamic> json) {
    return RoomStateModel(
      code: json['code'] as String? ?? '',
      hostId: json['hostId'] as String? ?? '',
      hostOnlyControl: json['hostOnlyControl'] as bool? ?? false,
      media: MediaSourceModel.fromJson(
        (json['media'] as Map<String, dynamic>?) ?? const {},
      ),
      playback: PlaybackStateModel.fromJson(
        (json['playback'] as Map<String, dynamic>?) ?? const {},
      ),
      subtitle: json['subtitle'] != null
          ? SubtitleModel.fromJson(json['subtitle'] as Map<String, dynamic>)
          : null,
      participants: ((json['participants'] as List<dynamic>?) ?? const [])
          .map((e) => ParticipantModel.fromJson(e as Map<String, dynamic>))
          .toList(),
      recentMessages: ((json['recentMessages'] as List<dynamic>?) ?? const [])
          .map((e) => ChatMessageModel.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}
