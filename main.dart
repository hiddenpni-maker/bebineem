import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';
import 'core/l10n/app_strings.dart';
import 'core/services/socket_service.dart';
import 'core/theme/app_theme.dart';
import 'features/updater/fox_updater_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  final socketService = SocketService();
  final localeController = LocaleController();
  await Future.wait([
    socketService.loadSavedSettings(),
    localeController.loadSavedLanguage(),
  ]);

  runApp(
    BebineemApp(
      socketService: socketService,
      localeController: localeController,
    ),
  );
}

class BebineemApp extends StatelessWidget {
  final SocketService socketService;
  final LocaleController localeController;

  const BebineemApp({
    super.key,
    required this.socketService,
    required this.localeController,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: localeController,
      builder: (context, _) {
        final s = AppStrings(localeController.isPersian);
        return MaterialApp(
          title: s.appName,
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkCinemaTheme(),
          locale: localeController.locale,
          supportedLocales: const [Locale('fa', 'IR'), Locale('en', 'US')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (context, child) {
            return Directionality(
              textDirection: localeController.textDirection,
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: FoxUpdaterScreen(
            socketService: socketService,
            localeController: localeController,
          ),
        );
      },
    );
  }
}
