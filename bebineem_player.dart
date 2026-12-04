import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/models/room_models.dart';
import '../../core/services/socket_service.dart';
import '../../core/theme/app_theme.dart';
import '../subtitle/persian_srt_fixer.dart';
import 'sync_engine.dart';

class BebineemPlayer extends StatefulWidget {
  final SocketService socketService;
  final String? localFilePath;
  final VoidCallback onPickLocalFile;
  final VoidCallback onEnterDirectUrl;

  const BebineemPlayer({
    super.key,
    required this.socketService,
    required this.localFilePath,
    required this.onPickLocalFile,
    required this.onEnterDirectUrl,
  });

  @override
  State<BebineemPlayer> createState() => _BebineemPlayerState();
}

class _BebineemPlayerState extends State<BebineemPlayer> {
  late final Player _player;
  late final VideoController _videoController;

  StreamSubscription<PlaybackStateModel>? _playbackSub;
  StreamSubscription<SubtitleModel>? _subtitleSub;
  StreamSubscription<FloatingReactionModel>? _reactionSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _playingSub;

  Timer? _driftTimer;
  String? _loadedSourceKey;
  bool _applyingRemoteSync = false;
  bool _isBufferingLocal = false;
  bool _isPlayingLocal = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _currentRate = 1.0;
  double _volume = 100.0;
  String _syncBadgeText = 'آماده';
  bool _isDraggingSlider = false;
  double _dragSliderValue = 0.0;

  final List<_ActiveReaction> _activeReactions = [];

  @override
  void initState() {
    super.initState();
    _player = Player(
      configuration: const PlayerConfiguration(
        title: 'ببینیم',
      ),
    );
    _videoController = VideoController(_player);

    _bindPlayerStreams();
    _bindSocketStreams();

    // Check smooth drift every 1.2 seconds while playing.
    _driftTimer = Timer.periodic(
      const Duration(milliseconds: 1200),
      (_) => _runSmoothDriftCheck(),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncMediaSourceIfNeeded();
      final room = widget.socketService.room;
      if (room?.subtitle != null) {
        _applySubtitle(room!.subtitle!);
      }
    });
  }

  @override
  void didUpdateWidget(covariant BebineemPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.localFilePath != widget.localFilePath) {
      _syncMediaSourceIfNeeded();
    }
  }

  void _bindPlayerStreams() {
    _positionSub = _player.stream.position.listen((pos) {
      if (!mounted) return;
      setState(() => _position = pos);
    });

    _durationSub = _player.stream.duration.listen((dur) {
      if (!mounted) return;
      setState(() => _duration = dur);
      if (dur.inSeconds > 1) {
        widget.socketService.reportLocalDuration(dur.inMilliseconds / 1000.0);
      }
    });

    _playingSub = _player.stream.playing.listen((playing) {
      if (!mounted) return;
      setState(() => _isPlayingLocal = playing);
    });

    _bufferingSub = _player.stream.buffering.listen((buffering) {
      if (_isBufferingLocal == buffering) return;
      _isBufferingLocal = buffering;
      if (_loadedSourceKey != null) {
        widget.socketService.sendBufferingState(buffering);
      }
    });
  }

  void _bindSocketStreams() {
    widget.socketService.addListener(_onRoomChanged);

    _playbackSub = widget.socketService.playbackUpdates.listen((playback) {
      _applyRemotePlayback(playback);
    });

    _subtitleSub = widget.socketService.subtitleUpdates.listen((subtitle) {
      _applySubtitle(subtitle);
    });

    _reactionSub = widget.socketService.reactionUpdates.listen((reaction) {
      if (!mounted) return;
      final item = _ActiveReaction(reaction: reaction);
      setState(() => _activeReactions.add(item));
      Future.delayed(const Duration(milliseconds: 2600), () {
        if (!mounted) return;
        setState(() => _activeReactions.remove(item));
      });
    });
  }

  void _onRoomChanged() {
    if (!mounted) return;
    _syncMediaSourceIfNeeded();
    setState(() {});
  }

  Future<void> _syncMediaSourceIfNeeded() async {
    final room = widget.socketService.room;
    if (room == null) return;

    String? targetUri;
    if (room.media.mode == MediaMode.url && (room.media.url?.isNotEmpty ?? false)) {
      targetUri = room.media.url;
    } else if (widget.localFilePath != null && widget.localFilePath!.isNotEmpty) {
      targetUri = widget.localFilePath;
    }

    if (targetUri == null || targetUri == _loadedSourceKey) return;

    _loadedSourceKey = targetUri;
    _applyingRemoteSync = true;
    try {
      await _player.open(Media(targetUri), play: false);
      if (room.subtitle != null) {
        await _applySubtitle(room.subtitle!);
      }
      await _applyRemotePlayback(room.playback);
    } finally {
      _applyingRemoteSync = false;
    }
  }

  Future<void> _applyRemotePlayback(PlaybackStateModel playback) async {
    if (_loadedSourceKey == null) return;
    _applyingRemoteSync = true;
    try {
      final targetSec = SmoothSyncEngine.computeTargetPositionSec(
        playback,
        widget.socketService.estimatedServerNowMs,
      );
      final localSec = _position.inMilliseconds / 1000.0;
      final drift = (targetSec - localSec).abs();

      if (drift > 1.0) {
        await _player.seek(Duration(milliseconds: (targetSec * 1000).round()));
      }

      if (_currentRate != 1.0) {
        _currentRate = 1.0;
        await _player.setRate(1.0);
      }

      if (playback.isPlaying && !_isPlayingLocal) {
        await _player.play();
      } else if (!playback.isPlaying && _isPlayingLocal) {
        await _player.pause();
      }

      if (mounted) {
        setState(() {
          if (playback.pausedForBuffer) {
            _syncBadgeText =
                'در انتظار بافر ${playback.bufferingUserName ?? "کاربر"}...';
          } else {
            _syncBadgeText = 'همگام';
          }
        });
      }
    } finally {
      _applyingRemoteSync = false;
    }
  }

  Future<void> _runSmoothDriftCheck() async {
    final room = widget.socketService.room;
    if (room == null || _loadedSourceKey == null || _applyingRemoteSync) return;
    if (!room.playback.isPlaying || _isBufferingLocal || _isDraggingSlider) {
      return;
    }

    final localSec = _position.inMilliseconds / 1000.0;
    final decision = SmoothSyncEngine.evaluate(
      localPositionSec: localSec,
      remoteState: room.playback,
      estimatedServerNowMs: widget.socketService.estimatedServerNowMs,
    );

    if (decision.action == SyncActionType.hardSeek) {
      _applyingRemoteSync = true;
      try {
        await _player.seek(
          Duration(milliseconds: (decision.targetPositionSec * 1000).round()),
        );
        if (_currentRate != 1.0) {
          _currentRate = 1.0;
          await _player.setRate(1.0);
        }
        if (mounted) setState(() => _syncBadgeText = 'همگام‌سازی مجدد');
      } finally {
        _applyingRemoteSync = false;
      }
      return;
    }

    if ((decision.targetRate - _currentRate).abs() > 0.005) {
      _currentRate = decision.targetRate;
      await _player.setRate(_currentRate);
      if (mounted) {
        setState(() {
          if (decision.action == SyncActionType.smoothSpeedUp) {
            _syncBadgeText = 'تنظیم نرم (1.05x)';
          } else if (decision.action == SyncActionType.smoothSlowDown) {
            _syncBadgeText = 'تنظیم نرم (0.95x)';
          } else {
            _syncBadgeText = 'همگام';
          }
        });
      }
    }
  }

  Future<void> _applySubtitle(SubtitleModel subtitle) async {
    if (_loadedSourceKey == null || subtitle.content.isEmpty) return;
    try {
      final shifted = PersianSrtFixer.shiftSrtTimestamps(
        subtitle.content,
        subtitle.offsetSec,
      );
      final tempDir = await getTemporaryDirectory();
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}bebineem_sub_${subtitle.updatedAtMs}.srt',
      );
      await file.writeAsString(shifted, flush: true);
      await _player.setSubtitleTrack(
        SubtitleTrack.uri(
          file.uri.toString(),
          title: subtitle.fileName,
          language: 'fa',
        ),
      );
    } catch (_) {
      // Ignore transient temp-file errors; next update will retry cleanly.
    }
  }

  void _togglePlayPause() {
    if (!widget.socketService.canControl) {
      _showHostOnlyToast();
      return;
    }
    final posSec = _position.inMilliseconds / 1000.0;
    widget.socketService.sendPlaybackState(
      isPlaying: !_isPlayingLocal,
      positionSec: posSec,
    );
  }

  void _seekTo(double seconds) {
    if (!widget.socketService.canControl) {
      _showHostOnlyToast();
      return;
    }
    widget.socketService.sendPlaybackState(
      isPlaying: _isPlayingLocal,
      positionSec: seconds,
    );
  }

  void _showHostOnlyToast() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('در این اتاق فقط میزبان مجاز به کنترل پخش است.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mins:$secs';
    }
    return '$mins:$secs';
  }

  @override
  void dispose() {
    _driftTimer?.cancel();
    widget.socketService.removeListener(_onRoomChanged);
    _playbackSub?.cancel();
    _subtitleSub?.cancel();
    _reactionSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _bufferingSub?.cancel();
    _playingSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.socketService.room;
    final hasVideo = _loadedSourceKey != null;
    final maxSeconds =
        _duration.inMilliseconds > 0 ? _duration.inMilliseconds / 1000.0 : 1.0;
    final currentSeconds = _isDraggingSlider
        ? _dragSliderValue
        : (_position.inMilliseconds / 1000.0).clamp(0.0, maxSeconds);

    return Column(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Container(
              color: Colors.black,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasVideo)
                    Video(
                      controller: _videoController,
                      controls: NoVideoControls,
                      subtitleViewConfiguration: SubtitleViewConfiguration(
                        style: GoogleFonts.vazirmatn(
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          backgroundColor: const Color(0x99000000),
                          height: 1.45,
                        ),
                        textAlign: TextAlign.center,
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
                      ),
                    )
                  else
                    _buildEmptyVideoState(room),

                  // Top-right sync status badge
                  if (hasVideo)
                    Positioned(
                      top: 12,
                      right: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.65),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: _currentRate != 1.0
                                ? AppTheme.primary
                                : Colors.white24,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.sync,
                              size: 14,
                              color: _currentRate != 1.0
                                  ? AppTheme.primary
                                  : AppTheme.success,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _syncBadgeText,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                  // Floating translucent reactions in bottom-left corner
                  Positioned(
                    left: 16,
                    bottom: 20,
                    child: IgnorePointer(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: _activeReactions
                            .map((item) => _FloatingReactionBubble(item: item))
                            .toList(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        // Custom synchronized control bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFF23293A)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Text(
                    _formatDuration(_position),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  Expanded(
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Slider(
                        value: currentSeconds,
                        min: 0.0,
                        max: maxSeconds,
                        activeColor: AppTheme.primary,
                        inactiveColor: const Color(0xFF2B3245),
                        onChangeStart: (v) {
                          setState(() {
                            _isDraggingSlider = true;
                            _dragSliderValue = v;
                          });
                        },
                        onChanged: (v) {
                          setState(() => _dragSliderValue = v);
                        },
                        onChangeEnd: (v) {
                          setState(() => _isDraggingSlider = false);
                          _seekTo(v);
                        },
                      ),
                    ),
                  ),
                  Text(
                    _formatDuration(_duration),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  IconButton.filled(
                    onPressed: hasVideo ? _togglePlayPause : null,
                    style: IconButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.black,
                    ),
                    icon: Icon(_isPlayingLocal ? Icons.pause : Icons.play_arrow),
                    tooltip: _isPlayingLocal ? 'توقف' : 'پخش',
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: hasVideo
                        ? () => _seekTo((currentSeconds - 10).clamp(0, maxSeconds))
                        : null,
                    icon: const Icon(Icons.replay_10),
                    tooltip: '۱۰ ثانیه عقب',
                  ),
                  IconButton(
                    onPressed: hasVideo
                        ? () => _seekTo((currentSeconds + 10).clamp(0, maxSeconds))
                        : null,
                    icon: const Icon(Icons.forward_10),
                    tooltip: '۱۰ ثانیه جلو',
                  ),
                  const SizedBox(width: 10),
                  const Icon(Icons.volume_up, size: 18, color: AppTheme.textSecondary),
                  SizedBox(
                    width: 85,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Slider(
                        value: _volume,
                        min: 0,
                        max: 100,
                        activeColor: Colors.white70,
                        onChanged: (v) {
                          setState(() => _volume = v);
                          _player.setVolume(v);
                        },
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (room?.subtitle != null) _buildSubtitleOffsetControls(room!.subtitle!),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSubtitleOffsetControls(SubtitleModel subtitle) {
    final canControl = widget.socketService.canControl;
    final sign = subtitle.offsetSec >= 0 ? '+' : '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.subtitles, size: 16, color: AppTheme.primary),
          const SizedBox(width: 6),
          Text(
            'زیرنویس: $sign${subtitle.offsetSec.toStringAsFixed(1)}s',
            style: const TextStyle(fontSize: 12),
          ),
          if (canControl) ...[
            IconButton(
              constraints: const BoxConstraints(),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              icon: const Icon(Icons.remove, size: 16),
              tooltip: '۰.۵ ثانیه عقب‌تر',
              onPressed: () =>
                  widget.socketService.setSubtitleOffset(subtitle.offsetSec - 0.5),
            ),
            IconButton(
              constraints: const BoxConstraints(),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              icon: const Icon(Icons.add, size: 16),
              tooltip: '۰.۵ ثانیه جلوتر',
              onPressed: () =>
                  widget.socketService.setSubtitleOffset(subtitle.offsetSec + 0.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyVideoState(RoomStateModel? room) {
    final isLocalModeWaiting =
        room != null && room.media.mode == MediaMode.local && widget.localFilePath == null;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.movie_creation_outlined,
              size: 56,
              color: AppTheme.primary,
            ),
            const SizedBox(height: 14),
            Text(
              isLocalModeWaiting
                  ? 'میزبان فایل «${room.media.title}» را انتخاب کرده است'
                  : 'هنوز فیلمی برای پخش انتخاب نشده است',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              isLocalModeWaiting
                  ? 'همان فایل فیلم را از دستگاه خودت انتخاب کن تا بدون مصرف ترافیک، هم‌زمان پخش شود.'
                  : 'فایل MKV/MP4 را از سیستم انتخاب کن یا لینک مستقیم دانلود فیلم را وارد کن.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: widget.onPickLocalFile,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('انتخاب فایل محلی (MKV / MP4)'),
                ),
                if (widget.socketService.canControl)
                  OutlinedButton.icon(
                    onPressed: widget.onEnterDirectUrl,
                    icon: const Icon(Icons.link),
                    label: const Text('پخش از لینک مستقیم'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActiveReaction {
  final FloatingReactionModel reaction;
  _ActiveReaction({required this.reaction});
}

class _FloatingReactionBubble extends StatelessWidget {
  final _ActiveReaction item;

  const _FloatingReactionBubble({required this.item});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 2400),
      builder: (context, t, child) {
        final opacity = t < 0.7 ? 0.92 : (1.0 - (t - 0.7) / 0.3).clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(0, -t * 54),
          child: Opacity(opacity: opacity, child: child),
        );
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.55),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(item.reaction.emoji, style: const TextStyle(fontSize: 20)),
            const SizedBox(width: 6),
            Text(
              item.reaction.senderName,
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }
}
