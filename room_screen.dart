import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/room_models.dart';
import '../../core/services/socket_service.dart';
import '../../core/theme/app_theme.dart';
import '../chat/chat_panel.dart';
import '../player/bebineem_player.dart';
import '../subtitle/persian_srt_fixer.dart';

class RoomScreen extends StatefulWidget {
  final SocketService socketService;
  final LocaleController localeController;

  const RoomScreen({
    super.key,
    required this.socketService,
    required this.localeController,
  });

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> {
  String? _localFilePath;
  bool _showChat = true;
  StreamSubscription<String>? _errorSub;

  @override
  void initState() {
    super.initState();
    widget.socketService.addListener(_onRoomUpdate);
    _errorSub = widget.socketService.errorMessages.listen((msg) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: AppTheme.accent),
      );
    });
  }

  void _onRoomUpdate() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _pickLocalVideoFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['mkv', 'mp4', 'avi', 'mov', 'webm', 'm4v'],
    );
    if (result == null || result.files.single.path == null) return;

    final file = result.files.single;
    setState(() => _localFilePath = file.path);

    if (widget.socketService.canControl) {
      widget.socketService.setLocalMedia(title: file.name);
    }
  }

  Future<void> _openDirectUrlDialog(AppStrings s) async {
    final urlController = TextEditingController();
    final titleController = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text(s.directUrlDialogTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              s.directUrlDialogDesc,
              style:
                  const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
                controller: urlController,
                decoration: const InputDecoration(
                  hintText: 'https://example.com/movie.mkv',
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: titleController,
              decoration: InputDecoration(
                hintText: s.movieNameOptional,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            onPressed: () {
              final url = urlController.text.trim();
              if (url.isNotEmpty) {
                widget.socketService.setDirectUrlMedia(
                  url: url,
                  title: titleController.text.trim().isEmpty
                      ? s.directLinkTooltip
                      : titleController.text.trim(),
                );
                setState(() => _localFilePath = null);
              }
              Navigator.pop(ctx);
            },
            child: Text(s.playForRoom),
          ),
        ],
      ),
    );
    urlController.dispose();
    titleController.dispose();
  }

  Future<void> _pickAndBroadcastSubtitle(AppStrings s) async {
    if (!widget.socketService.canControl) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(s.onlyHostSubError)),
      );
      return;
    }

    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt'],
      withData: true,
    );
    if (result == null) return;

    final file = result.files.single;
    final bytes = file.bytes ??
        (file.path != null ? await File(file.path!).readAsBytes() : null);
    if (bytes == null) return;

    final repairedUtf8 = PersianSrtFixer.repairBytes(bytes);
    widget.socketService.uploadSubtitle(
      fileName: file.name,
      cleanedUtf8Content: repairedUtf8,
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(s.subtitleSent(file.name)),
        backgroundColor: AppTheme.success,
      ),
    );
  }

  void _copyInviteCode(String code, AppStrings s) {
    Clipboard.setData(ClipboardData(text: s.inviteText(code)));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(s.inviteCopied),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  void dispose() {
    widget.socketService.removeListener(_onRoomUpdate);
    _errorSub?.cancel();
    widget.socketService.leaveRoom();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings(widget.localeController.isPersian);
    final room = widget.socketService.room;
    if (room == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final isWide = MediaQuery.of(context).size.width >= 900;
    final myParticipant =
        room.participants.cast<ParticipantModel?>().firstWhere(
              (p) => p?.id == widget.socketService.socketId,
              orElse: () => null,
            );

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        titleSpacing: 8,
        title: Row(
          children: [
            Text('${s.roomLabel} ', style: const TextStyle(fontSize: 15)),
            InkWell(
              onTap: () => _copyInviteCode(room.code, s),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.primary.withOpacity(0.5)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      room.code,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.5,
                        color: AppTheme.primary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.copy, size: 14, color: AppTheme.primary),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            _buildParticipantsBadge(room.participants, s),
          ],
        ),
        actions: [
          if (widget.socketService.isHost)
            Tooltip(
              message: s.hostOnlyTooltip,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(s.hostOnlyLabel, style: const TextStyle(fontSize: 12)),
                  Switch(
                    value: room.hostOnlyControl,
                    activeColor: AppTheme.primary,
                    onChanged: (v) =>
                        widget.socketService.setHostOnlyControl(v),
                  ),
                ],
              ),
            ),
          IconButton(
            onPressed: _pickLocalVideoFile,
            icon: const Icon(Icons.folder_open),
            tooltip: s.pickLocalTooltip,
          ),
          if (widget.socketService.canControl) ...[
            IconButton(
              onPressed: () => _openDirectUrlDialog(s),
              icon: const Icon(Icons.link),
              tooltip: s.directLinkTooltip,
            ),
            IconButton(
              onPressed: () => _pickAndBroadcastSubtitle(s),
              icon: const Icon(Icons.subtitles_outlined),
              tooltip: s.uploadSubTooltip,
            ),
          ],
          IconButton(
            onPressed: () => setState(() => _showChat = !_showChat),
            icon: Icon(_showChat ? Icons.chat : Icons.chat_bubble_outline),
            tooltip: s.toggleChatTooltip,
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            if (myParticipant?.durationMismatch == true)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.warning.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.warning),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: AppTheme.warning,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        s.durationMismatchWarning,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: isWide
                  ? Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: BebineemPlayer(
                            socketService: widget.socketService,
                            strings: s,
                            localFilePath: _localFilePath,
                            onPickLocalFile: _pickLocalVideoFile,
                            onEnterDirectUrl: () => _openDirectUrlDialog(s),
                          ),
                        ),
                        if (_showChat) ...[
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 310,
                            child: ChatPanel(
                              socketService: widget.socketService,
                              strings: s,
                            ),
                          ),
                        ],
                      ],
                    )
                  : Column(
                      children: [
                        Expanded(
                          flex: _showChat ? 5 : 10,
                          child: BebineemPlayer(
                            socketService: widget.socketService,
                            strings: s,
                            localFilePath: _localFilePath,
                            onPickLocalFile: _pickLocalVideoFile,
                            onEnterDirectUrl: () => _openDirectUrlDialog(s),
                          ),
                        ),
                        if (_showChat) ...[
                          const SizedBox(height: 10),
                          Expanded(
                            flex: 4,
                            child: ChatPanel(
                              socketService: widget.socketService,
                              strings: s,
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildParticipantsBadge(
    List<ParticipantModel> participants,
    AppStrings s,
  ) {
    final bufferingCount = participants.where((p) => p.isBuffering).length;
    return Tooltip(
      message: participants
          .map((p) =>
              '${p.name}${p.isHost ? s.hostTag : ""}${p.isBuffering ? s.bufferingTag : ""}')
          .join('\n'),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.people_alt_outlined,
              size: 16,
              color: bufferingCount > 0 ? AppTheme.warning : AppTheme.success,
            ),
            const SizedBox(width: 6),
            Text(
              s.participantsCount(participants.length),
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
