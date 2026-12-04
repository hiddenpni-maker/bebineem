import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppLang { fa, en }

class LocaleController extends ChangeNotifier {
  static const String _prefLang = 'bebineem_app_lang';
  AppLang _lang = AppLang.fa;

  AppLang get lang => _lang;
  bool get isPersian => _lang == AppLang.fa;
  Locale get locale =>
      isPersian ? const Locale('fa', 'IR') : const Locale('en', 'US');
  TextDirection get textDirection =>
      isPersian ? TextDirection.rtl : TextDirection.ltr;

  Future<void> loadSavedLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefLang);
    if (saved == 'en') {
      _lang = AppLang.en;
    } else {
      _lang = AppLang.fa;
    }
    notifyListeners();
  }

  Future<void> toggleLanguage() async {
    _lang = isPersian ? AppLang.en : AppLang.fa;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefLang, isPersian ? 'fa' : 'en');
  }
}

/// Casual, friendly bilingual strings (Persian + English) for Bebineem.
class AppStrings {
  final bool fa;
  const AppStrings(this.fa);

  String get appName => fa ? 'ببینیم' : 'Bebineem';
  String get langBadge => fa ? 'EN' : 'FA';

  // Splash & Fox Updater
  List<String> get wittyLines => fa
      ? const [
          'روباه داره پاپ‌کورن آماده می‌کنه...',
          'داریم دنبال سریع‌ترین سرور می‌گردیم...',
          'زیرنویس فارسی داره مرتب میشه...',
          'چراغ‌های سینما داره کم میشه...',
        ]
      : const [
          'The fox is popping some popcorn...',
          'Finding the fastest server for you...',
          'Polishing subtitles and sync engine...',
          'Dimming the cinema lights...',
        ];

  String get checkingServers => fa
      ? 'داریم سرورها و آپدیت جدید رو چک می‌کنیم...'
      : 'Checking servers and updates...';
  String get pickingFastestServer =>
      fa ? 'در حال انتخاب سریع‌ترین سرور...' : 'Picking the healthiest server...';
  String updateFound(String ver) =>
      fa ? 'نسخه جدید $ver اومده!' : 'New version $ver is ready!';
  String resumeUpdateHeadline(String ver) =>
      fa ? 'ادامه دانلود نسخه $ver' : 'Resuming download for v$ver';
  String versionChip(String ver) => fa ? 'نسخه $ver' : 'v$ver';
  String get resumedBadge =>
      fa ? 'ادامه از قبل (بدون دانلود مجدد)' : 'Resumed where you left off';
  String get downloadComplete =>
      fa ? 'دانلود تموم شد! آماده‌ست برای نصب' : 'Download complete (100%)';
  String downloadProgress(int pct, String done, String total) =>
      fa ? '$pct٪  •  $done از $total' : '$pct%  •  $done of $total';
  String get installNow => fa ? 'نصب نسخه جدید' : 'Install Update';
  String get pauseDownload => fa ? 'توقف موقت' : 'Pause';
  String get resumeDownload => fa ? 'ادامه دانلود' : 'Resume';
  String get later => fa ? 'بعداً' : 'Later';

  // Home Screen
  String get homeHeadline => fa
      ? 'با دوستات فیلم ببین، بدون لگ و دردسر زیرنویس'
      : 'Watch together with zero lag and clean subtitles';
  String get homeSubtitle => fa
      ? 'نه ثبت‌نام می‌خواد نه رمز! یه اتاق بساز، کدش رو بفرست و بزن بریم.'
      : 'No sign-up, no password. Make a room, share the code, and hit play.';
  String get nameLabel =>
      fa ? 'اسمت چی باشه؟ (اختیاری)' : 'Your nickname (optional)';
  String get nameHint =>
      fa ? 'مثلاً: سارا، علی، ممد...' : 'e.g. Alex, Sara...';
  String get createRoomBtn =>
      fa ? 'ساخت اتاق جدید با یک کلیک' : 'Create Room in 1 Click';
  String get orJoinDivider =>
      fa ? 'یا برو تو اتاق دوستات' : 'or join a friend’s room';
  String get roomCodeHint => fa
      ? 'کد اتاق (مثلاً K7M4P9) یا لینک دعوت'
      : 'Room code (e.g. K7M4P9) or invite link';
  String get joinRoomBtn => fa ? 'ورود به اتاق' : 'Join Room';
  String get enterCodeError => fa
      ? 'اول کد اتاق یا لینک دعوت رو وارد کن!'
      : 'Please enter a room code or invite link first.';
  String get serverSettingsTitle =>
      fa ? 'تنظیمات آدرس سرور' : 'Server Address Settings';
  String get serverSettingsDesc => fa
      ? 'آدرس سرور ببینیم رو اینجا بذار (اگه سرور پشتیبان باشه خودکار وصل میشه به سالم‌ترینش):'
      : 'Set your Bebineem sync server URL (backup servers auto-failover if configured):';
  String get cancel => fa ? 'بی‌خیال' : 'Cancel';
  String get save => fa ? 'ذخیره' : 'Save';

  // Room Screen
  String get roomLabel => fa ? 'اتاق' : 'Room';
  String get hostOnlyLabel => fa ? 'فقط میزبان' : 'Host only';
  String get hostOnlyTooltip => fa
      ? 'اگه روشن باشه فقط میزبان می‌تونه فیلم رو استپ یا جلو/عقب کنه'
      : 'Only the host can play, pause, or seek';
  String get pickLocalTooltip => fa ? 'انتخاب فایل فیلم' : 'Pick local movie';
  String get directLinkTooltip => fa ? 'لینک مستقیم فیلم' : 'Direct movie link';
  String get uploadSubTooltip =>
      fa ? 'ارسال زیرنویس فارسی (.srt)' : 'Send subtitle (.srt)';
  String get toggleChatTooltip =>
      fa ? 'باز و بسته کردن چت' : 'Show/hide chat';
  String participantsCount(int n) => fa ? '$n نفر' : '$n online';
  String get hostTag => fa ? ' (میزبان)' : ' (Host)';
  String get bufferingTag => fa ? ' • بافر' : ' • buffering';
  String get durationMismatchWarning => fa
      ? 'مدت‌زمان فایل تو با فایل میزبان فرق داره! ممکنه نسخه سانسورشده یا یه فایل دیگه انتخاب کرده باشی.'
      : 'Your file duration differs from the host’s video. You might have a different cut.';
  String get inviteCopied => fa
      ? 'کد و لینک دعوت کپی شد! بفرست برای دوستات.'
      : 'Invite code & link copied!';
  String inviteText(String code) => fa
      ? 'بیا تو اتاق ببینیم! کد: $code\nلینک: bebineem://room/$code'
      : 'Join my Bebineem room! Code: $code\nLink: bebineem://room/$code';
  String get onlyHostSubError => fa
      ? 'فقط میزبان می‌تونه زیرنویس اتاق رو عوض کنه.'
      : 'Only the host can change the room subtitle.';
  String subtitleSent(String name) => fa
      ? 'زیرنویس «$name» مرتب شد و برای همه فرستاده شد!'
      : 'Subtitle "$name" repaired and sent to everyone!';
  String get directUrlDialogTitle =>
      fa ? 'پخش از لینک مستقیم' : 'Stream from Direct URL';
  String get directUrlDialogDesc => fa
      ? 'لینک مستقیم دانلود فیلم (MKV یا MP4) رو بذار تا همه از همونجا ببینن:'
      : 'Paste a direct video link (MKV or MP4) to stream together:';
  String get movieNameOptional =>
      fa ? 'اسم فیلم (اختیاری)' : 'Movie title (optional)';
  String get playForRoom => fa ? 'پخش برای اتاق' : 'Play for Room';

  // Player
  String get readyBadge => fa ? 'آماده' : 'Ready';
  String get syncedBadge => fa ? 'همگام' : 'Synced';
  String get resyncBadge => fa ? 'همگام‌سازی مجدد' : 'Resynced';
  String get smoothFastBadge => fa ? 'تنظیم نرم (1.05x)' : 'Smooth catch-up (1.05x)';
  String get smoothSlowBadge => fa ? 'تنظیم نرم (0.95x)' : 'Smooth slow-down (0.95x)';
  String waitingBufferBadge(String name) =>
      fa ? 'صبر برای اینترنت $name...' : 'Waiting for $name...';
  String get onlyHostControlToast => fa
      ? 'توی این اتاق فقط میزبان می‌تونه پخش رو کنترل کنه.'
      : 'Only the host can control playback in this room.';
  String get playTooltip => fa ? 'پخش' : 'Play';
  String get pauseTooltip => fa ? 'توقف' : 'Pause';
  String get back10Tooltip => fa ? '۱۰ ثانیه عقب' : 'Back 10s';
  String get forward10Tooltip => fa ? '۱۰ ثانیه جلو' : 'Forward 10s';
  String subtitleOffsetLabel(String sign, double offset) => fa
      ? 'زیرنویس: $sign${offset.toStringAsFixed(1)}s'
      : 'Sub: $sign${offset.toStringAsFixed(1)}s';
  String get subEarlierTooltip => fa ? '۰.۵ ثانیه عقب‌تر' : '0.5s earlier';
  String get subLaterTooltip => fa ? '۰.۵ ثانیه جلوتر' : '0.5s later';
  String hostPickedLocal(String title) => fa
      ? 'میزبان فایل «$title» رو انتخاب کرده'
      : 'Host picked "$title"';
  String get noMovieYet =>
      fa ? 'هنوز فیلمی انتخاب نشده!' : 'No movie selected yet';
  String get pickLocalHint => fa
      ? 'تو هم همون فایل فیلم رو از دستگاهت انتخاب کن تا بدون مصرف ترافیک با هم ببینین.'
      : 'Pick the same local video file on your device to watch in sync with zero traffic.';
  String get pickAnySourceHint => fa
      ? 'فایل MKV/MP4 رو از سیستمت بردار یا لینک مستقیم دانلود فیلم رو بده.'
      : 'Pick an MKV/MP4 file from your device or paste a direct download link.';
  String get pickLocalBtn =>
      fa ? 'انتخاب فایل محلی (MKV / MP4)' : 'Pick Local File (MKV / MP4)';
  String get pickUrlBtn => fa ? 'پخش از لینک مستقیم' : 'Direct Link';

  // Chat
  String get chatEmpty => fa
      ? 'گپ رو شروع کن یا یه ری‌اکشن بفرست!'
      : 'Say hi or drop a reaction!';
  String get chatHint => fa ? 'یه چیزی بنویس...' : 'Type a message...';
}
