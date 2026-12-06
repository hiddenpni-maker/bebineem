import 'package:flutter/material.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/socket_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fox_mascot.dart';
import '../room/room_screen.dart';

class HomeScreen extends StatefulWidget {
  final SocketService socketService;
  final LocaleController localeController;

  const HomeScreen({
    super.key,
    required this.socketService,
    required this.localeController,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.socketService.displayName;
  }

  Future<void> _handleCreateRoom() async {
    setState(() => _isBusy = true);
    final error = await widget.socketService.createRoom(
      name: _nameController.text.trim(),
    );
    if (!mounted) return;
    setState(() => _isBusy = false);

    if (error != null) {
      _showError(error);
      return;
    }
    _openRoom();
  }

  Future<void> _handleJoinRoom(AppStrings s) async {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      _showError(s.enterCodeError);
      return;
    }

    setState(() => _isBusy = true);
    final error = await widget.socketService.joinRoom(
      code: code,
      name: _nameController.text.trim(),
    );
    if (!mounted) return;
    setState(() => _isBusy = false);

    if (error != null) {
      _showError(error);
      return;
    }
    _openRoom();
  }

  void _openRoom() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RoomScreen(
          socketService: widget.socketService,
          localeController: widget.localeController,
        ),
      ),
    );
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppTheme.accent,
      ),
    );
  }

  Future<void> _openServerSettingsDialog(AppStrings s) async {
    final controller =
        TextEditingController(text: widget.socketService.serverUrl);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text(s.serverSettingsTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.serverSettingsDesc,
              style:
                  const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
                controller: controller,
                decoration: const InputDecoration(
                  hintText: 'https://bebineem-server.onrender.com',
                ),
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
            onPressed: () async {
              await widget.socketService.saveSettings(
                serverUrl: controller.text,
                displayName: _nameController.text,
              );
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(s.save),
          ),
        ],
      ),
    );
    controller.dispose();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings(widget.localeController.isPersian);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Row(
          children: [
            const FoxMascot(size: 36, animate: false),
            const SizedBox(width: 10),
            Text(
              s.appName,
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 22),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: widget.localeController.toggleLanguage,
            icon: const Icon(Icons.language, size: 18),
            label: Text(s.langBadge),
          ),
          IconButton(
            onPressed: () => _openServerSettingsDialog(s),
            icon: const Icon(Icons.settings_outlined),
            tooltip: s.serverSettingsTitle,
          ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.5),
            radius: 1.1,
            colors: [Color(0xFF1A1523), AppTheme.background],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(
                        child: FoxMascot(size: 86, animate: true),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        s.homeHeadline,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        s.homeSubtitle,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 22),
                      TextField(
                        controller: _nameController,
                        decoration: InputDecoration(
                          labelText: s.nameLabel,
                          hintText: s.nameHint,
                          prefixIcon: const Icon(Icons.person_outline),
                        ),
                      ),
                      const SizedBox(height: 18),
                      ElevatedButton.icon(
                        onPressed: _isBusy ? null : _handleCreateRoom,
                        icon: _isBusy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.add_circle_outline),
                        label: Text(s.createRoomBtn),
                      ),
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          const Expanded(
                            child: Divider(color: Color(0xFF2B3245)),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              s.orJoinDivider,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                          const Expanded(
                            child: Divider(color: Color(0xFF2B3245)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: TextField(
                          controller: _codeController,
                          textAlign: TextAlign.center,
                          decoration: InputDecoration(
                            hintText: s.roomCodeHint,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _isBusy ? null : () => _handleJoinRoom(s),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          side: const BorderSide(color: AppTheme.primary),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.login_rounded),
                        label: Text(s.joinRoomBtn),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
