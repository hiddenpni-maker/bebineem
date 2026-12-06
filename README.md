# ببینیم (Bebineem) 🦊🎬

**یه سینمای آنلاین دنج و بی‌دردسر برای اینکه با دوستات یا عشقت از راه دور هم‌زمان فیلم ببینین؛ چه روی ویندوز، چه روی اندروید!**

**A cozy, zero-headache watch-party app for Windows & Android — made so you and your friends can watch movies together in sync without lag or broken subtitles.**

---

## چرا «ببینیم» با بقیه فرق داره؟ | Why Bebineem?

- **فایل‌های MKV و x265 رو بدون دردسر پخش می‌کنه:** دیگه خبری از صفحه سیاه یا قطع شدن صدای AC3 مثل مرورگرها نیست؛ مستقیم با موتور `libmpv` پخش میشه.
  *(Plays MKV, x265, and AC3/EAC3 natively using `libmpv` — no browser codec headaches.)*
- **دردسر زیرنویس فارسی تمومه:** فقط میزبان فایل `.srt` رو می‌ندازه تو برنامه؛ خود برنامه انکودینگ خراب (حروف عجیب‌غریب) رو درست می‌کنه، نقطه‌گذاری راست‌به‌چپ رو مرتب می‌کنه و هم‌زمان برای کل اتاق می‌فرسته.
  *(Automatic Persian SRT fixer & instant subtitle broadcast from host to everyone in the room.)*
- **سینک نرم بدون پرش رو مخ:** اگه اینترنت یک نفر یه لحظه کُند بشه، فیلم مدام تیک نمی‌زنه؛ سرعت خیلی نامحسوس روی `1.05x` میره تا نرم به بقیه برسه.
  *(Smooth drift correction at 1.05x/0.95x instead of jarring jumps, plus auto-pause when someone buffers.)*
- **دو حالت تماشا بدون مصرف ترافیک سرور:** هم می‌تونین فایل رو از گوشی/کامپیوتر خودتون انتخاب کنین، هم لینک مستقیم دانلود بدین.
  *(Watch using local files on your device or direct download URLs — zero video traffic goes through the server.)*
- **دوزبانه (فارسی و انگلیسی) + آپدیت روباهی قابل ادامه:** وسط دانلود آپدیت از برنامه بیای بیرون، دفعه بعد از همون درصد قبلی ادامه میده!
  *(Full FA/EN bilingual UI with a Discord-style Fox updater that resumes downloads where you left off.)*

---

## شروع سریع | Quick Start

### ۱. روشن کردن سرور رایگان (بدون نیاز به کدنویسی)
مخزن رو روی گیت‌هاب بذار و توی `render.yaml` یا Render.com با ۲ کلیک وصل کن تا سرور رایگان بالا بیاد. راهنمای کاملش داخل فایل [`DEPLOY_FREE.md`](./DEPLOY_FREE.md) هست.

### ۲. اجرای سرور روی سیستم خودت (اختیاری)
```bash
cd server
cp .env.example .env
npm install
npm run dev
```

### ۳. اجرای اپلیکیشن (ویندوز و اندروید)
```bash
cd app
flutter create --platforms=android,windows --project-name bebineem --org ir.bebineem .
flutter pub get
flutter test
flutter run -d windows   # or: flutter run -d android
```
