import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/remote_config_service.dart';
import '../../core/services/resumable_updater_service.dart';
import '../../core/services/socket_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fox_mascot.dart';
import '../home/home_screen.dart';

class FoxUpdaterScreen extends StatefulWidget {
  final SocketService socketService;
  final LocaleController localeController;

  const FoxUpdaterScreen({
    super.key,
    required this.socketService,
    required this.localeController,
  });

  @override
  State<FoxUpdaterScreen> createState() => _FoxUpdaterScreenState();
}

class _FoxUpdaterScreenState extends State<FoxUpdaterScreen> {
  final RemoteConfigService _configService = RemoteConfigService();
  final ResumableUpdaterService _updater = ResumableUpdaterService();

  int _lineIndex = 0;
  Timer? _lineTimer;
  String? _statusOverride;
  RemoteAppConfig? _remoteConfig;
  bool _hasUpdate = false;
  bool _isMandatoryUpdate = false;

  @override
  void initState() {
    super.initState();
    _updater.addListener(_onUpdaterChanged);
    _lineTimer = Timer.periodic(const Duration(milliseconds: 2200), (_) {
      if (!mounted) return;
      setState(() => _lineIndex = (_lineIndex + 1) % 4);
    });
    _bootstrap();
  }

  void _onUpdaterChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _bootstrap() async {
    final config = await _configService.fetchConfig();
    final s = AppStrings(widget.localeController.isPersian);

    if (config != null && config.servers.isNotEmpty) {
      if (mounted) {
        setState(() => _statusOverride = s.pickingFastestServer);
      }
      final healthyServer = await _configService.pickHealthyServer(config.servers);
      if (healthyServer != null) {
        await widget.socketService.applyRemoteServers(
          activeUrl: healthyServer,
          fallbackList: config.servers,
        );
      }
    }

    if (config != null &&
        config.currentPlatformDownload != null &&
        RemoteConfigService.isNewerVersion(
          config.latestVersion,
          RemoteConfigService.currentAppVersion,
        )) {
      final target = config.currentPlatformDownload!;
      final existingBytes = await _updater.inspectExistingProgress(
        version: config.latestVersion,
        fileName: target.fileName,
      );

      final mandatory = RemoteConfigService.isNewerVersion(
        config.minRequiredVersion,
        RemoteConfigService.currentAppVersion,
      );

      if (!mounted) return;
      final latestS = AppStrings(widget.localeController.isPersian);
      setState(() {
        _remoteConfig = config;
        _hasUpdate = true;
        _isMandatoryUpdate = mandatory;
        _statusOverride = existingBytes > 0
            ? latestS.resumeUpdateHeadline(config.latestVersion)
            : latestS.updateFound(config.latestVersion);
      });

      if (_updater.status != UpdateDownloadStatus.completed) {
        unawaited(
          _updater.startOrResumeDownload(
            url: target.url,
            version: config.latestVersion,
            fileName: target.fileName,
          ),
        );
      }
      return;
    }

    await Future<void>.delayed(const Duration(milliseconds: 900));
    _enterHome();
  }

  void _enterHome() {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 420),
        pageBuilder: (_, __, ___) => HomeScreen(
          socketService: widget.socketService,
          localeController: widget.localeController,
        ),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  void dispose() {
    _lineTimer?.cancel();
    _updater.removeListener(_onUpdaterChanged);
    _updater.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings(widget.localeController.isPersian);
    final witty = s.wittyLines[_lineIndex % s.wittyLines.length];
    final subtitleText = _hasUpdate
        ? (_statusOverride ?? s.updateFound(_remoteConfig!.latestVersion))
        : (_statusOverride ?? witty);

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.35),
            radius: 1.15,
            colors: [
              Color(0xFF1E1726),
              AppTheme.background,
            ],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Positioned(
                top: 12,
                left: 12,
                child: TextButton.icon(
                  onPressed: widget.localeController.toggleLanguage,
                  icon: const Icon(Icons.language, size: 18),
                  label: Text(s.langBadge),
                ),
              ),
              Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(28),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const FoxMascot(
                          size: 132,
                          animate: true,
                          showOrbitRing: true,
                        ),
                        const SizedBox(height: 18),
                        Text(
                          s.appName,
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 8),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 300),
                          child: Text(
                            subtitleText,
                            key: ValueKey(subtitleText),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 14,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 28),
                        if (_hasUpdate)
                          _buildUpdateCard(s)
                        else
                          const SizedBox(
                            width: 180,
                            child: ClipRRect(
                              borderRadius:
                                  BorderRadius.all(Radius.circular(8)),
                              child: LinearProgressIndicator(
                                minHeight: 5,
                                color: AppTheme.primary,
                                backgroundColor: AppTheme.surfaceElevated,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUpdateCard(AppStrings s) {
    final config = _remoteConfig!;
    final target = config.currentPlatformDownload!;
    final pct = (_updater.progress * 100).round();
    final isDownloading = _updater.status == UpdateDownloadStatus.downloading;
    final isCompleted = _updater.status == UpdateDownloadStatus.completed;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    gradient: AppTheme.foxGradient,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    s.versionChip(config.latestVersion),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (_updater.wasResumed && !isCompleted)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.success.withOpacity(0.16),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppTheme.success),
                    ),
                    child: Text(
                      s.resumedBadge,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.success,
                      ),
                    ),
                  ),
              ],
            ),
            if (config.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 14),
              ...config.releaseNotes.map(
                (note) => Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('• ',
                          style: TextStyle(color: AppTheme.primary)),
                      Expanded(
                        child: Text(
                          note,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LinearProgressIndicator(
                value: _updater.totalBytes > 0 ? _updater.progress : null,
                minHeight: 10,
                color: isCompleted ? AppTheme.success : AppTheme.primary,
                backgroundColor: AppTheme.surfaceElevated,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isCompleted
                      ? s.downloadComplete
                      : s.downloadProgress(
                          pct,
                          _formatBytes(_updater.downloadedBytes),
                          _formatBytes(_updater.totalBytes),
                        ),
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
                if (isDownloading && _updater.speedBytesPerSec > 0)
                  Text(
                    '${(_updater.speedBytesPerSec / 1024).round()} KB/s',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.primarySoft,
                    ),
                  ),
              ],
            ),
            if (_updater.errorMessage != null) ...[
              const SizedBox(height: 10),
              Text(
                _updater.errorMessage!,
                style: const TextStyle(fontSize: 12, color: AppTheme.warning),
              ),
            ],
            const SizedBox(height: 16),
            if (isCompleted)
              ElevatedButton.icon(
                onPressed: () async {
                  final err = await _updater.launchInstaller();
                  if (err != null && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(err)),
                    );
                  }
                },
                icon: const Icon(Icons.install_desktop_rounded),
                label: Text(s.installNow),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: isDownloading
                          ? _updater.pauseDownload
                          : () => _updater.startOrResumeDownload(
                                url: target.url,
                                version: config.latestVersion,
                                fileName: target.fileName,
                              ),
                      icon: Icon(
                        isDownloading
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      label: Text(
                        isDownloading ? s.pauseDownload : s.resumeDownload,
                      ),
                    ),
                  ),
                  if (!_isMandatoryUpdate) ...[
                    const SizedBox(width: 10),
                    TextButton(
                      onPressed: _enterHome,
                      child: Text(s.later),
                    ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }
}
