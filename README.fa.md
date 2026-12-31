<div align="center" dir="rtl">

<img src="assets/logos/folio_agent_logo.svg" alt="لوگوی FolioAgent" width="96" height="96" />

# FolioAgent

**تحلیل هوشمند آفلاین اسناد و عامل هوش مصنوعی محلی؛ چندپلتفرمی و با اولویت حریم خصوصی.**

اسناد محلی خود را در **لینوکس**، **ویندوز**، **اندروید**، **macOS** و **iOS / iPadOS** جستجو کنید، حاشیه‌نویسی کنید، به هم پیوند دهید و با آن‌ها گفتگو کنید — با قدرت Flutter، موتور جستجوی SQLite FTS5 و یک موتور محاسباتی توکار به زبان Rust با دسترسی صفر به شبکه.

[![CI](https://github.com/agapa-co/FolioAgent/actions/workflows/ci.yml/badge.svg)](https://github.com/agapa-co/FolioAgent/actions/workflows/ci.yml)
[![آخرین نسخه](https://img.shields.io/github/v/release/agapa-co/FolioAgent?include_prereleases&label=Release)](https://github.com/agapa-co/FolioAgent/releases/latest)
[![مجوز: GPL-3.0-or-later](https://img.shields.io/badge/License-GPL--3.0--or--later-111111)](LICENSE)
[![پلتفرم‌ها](https://img.shields.io/badge/Platforms-Linux%20%7C%20Windows%20%7C%20Android%20%7C%20macOS%20%7C%20iOS-111111)](#installation)
[![آفلاین‌محور](https://img.shields.io/badge/Privacy-100%25%20Offline--First-111111)](#privacy--security)

[ویژگی‌ها](#key-features) •
[تصاویر برنامه](#screenshots) •
[نصب](#installation) •
[ساخت از سورس](#manual-installation-building-from-source) •
[مشارکت](#contributing) •
[حمایت و دونیت](#support--donations)

**فارسی** | [English](README.md)

</div>

---

<div dir="rtl">

## چرا FolioAgent؟

بیشتر ابزارهای امروزی مدیریت دانش و هوش مصنوعی از شما می‌خواهند فایل‌هایتان را روی سرورهای راه دور بارگذاری کنید، یادداشت‌هایتان را در فضاهای ابری انحصاری قفل می‌کنند، یا به محض قطع شدن اینترنت از کار می‌افتند.

**FolioAgent این رویکرد را کاملاً دگرگون می‌کند:**

- **آفلاین‌محور و خصوصی به‌صورت پیش‌فرض:** بدون نیاز به هیچ سرور پشتیبان (Backend)، بدون هیچ ترافیک شبکه‌ای هنگام اجرا، بدون تله‌متری و بدون تبلیغات.
- **فایل‌های شما متعلق به خودتان می‌مانند:** اسناد اصلی کاملاً فقط‌خواندنی (Read-only) باقی می‌مانند. حاشیه‌نویسی‌ها، هایلایت‌ها، برچسب‌ها، بردارهای معنایی (Embeddings) و نمایه‌ها در یک پایگاه داده محلی SQLite ذخیره می‌شوند؛ در حالی که مسیرهای بومی فایل‌ها، نشانی‌های Storage Access Framework (SAF) اندروید و نشانک‌های امنیتی اپل (Security-Scoped Bookmarks) به‌طور کامل حفظ می‌شوند.
- **موتور جستجوی کامل بدون نیاز به هیچ LLM:** جستجوی آنی کلیدواژه‌ای، بردارهای معنایی ONNX، بازرتبه‌بندی (Cross-Encoder Reranking)، تشخیص متن آفلاین (OCR)، مطالعه فعال و گراف دانش قطعی (Knowledge Graph) همگی به‌صورت مستقل و بدون نیاز به پیکربندی هیچ مدل گفتگویی اجرا می‌شوند.
- **سرعت بومی با موتور توکار Rust:** یک موتور محاسباتی توکار به زبان Rust با دسترسی صفر به شبکه و ایزوله‌سازی نمادها (Symbol-isolated)، به پیمایش پوشه‌ها، هش‌گیری سخت‌افزاری SHA-256، تجزیه جریانی (Streaming) اسناد، جستجوی برداری نگاشت‌شده در حافظه (Memory-mapped) با شتاب‌دهی SIMD، پیش‌پردازش OCR، تشخیص فایل‌های تکراری و مقایسه تفاوت اسناد (Diffing) شتاب می‌بخشد — همراه با مسیر جایگزین مطمئن به زبان Dart خالص.

---

<a id="screenshots"></a>

## تصاویر برنامه

| جستجوی ترکیبی و فیلترها (دسکتاپ) | نمایشگر سند و مطالعه فعال |
| :---: | :---: |
| ![جستجو و فیلترها](screenshots/search-desktop.png) | ![نمایشگر سند و حاشیه‌نویسی‌ها](screenshots/viewer-annotations.png) |

| دستیار هوش مصنوعی محلی با استناد به منابع | گراف دانش و چیدمان موبایل |
| :---: | :---: |
| ![دستیار هوش مصنوعی و استنادها](screenshots/ai-assistant.png) | ![چیدمان موبایل](screenshots/mobile-layout.png) |

---

<a id="key-features"></a>

## ویژگی‌های کلیدی

### تحلیل هوشمند اسناد و بیش از ۲۰ فرمت آفلاین
- **اسناد غنی و اداری:** فایل‌های PDF (مبتنی بر PDFium همراه با رندر صفحات و استفاده خودکار از OCR برای صفحات اسکن‌شده)، DOCX، XLSX، PPTX، EPUB، ODT، ODS، ODP و RTF.
- **وب، ایمیل و متن ساده:** فایل‌های HTML / MHTML آفلاین و پاک‌سازی‌شده، آرشیو ایمیل‌های استاندارد RFC-5322 (<code dir="ltr">.eml</code> و <code dir="ltr">.mbox</code>)، فایل‌های Markdown، جدول‌های CSV مجازی‌سازی‌شده، متن ساده و کد منبع با رنگ‌آمیزی نحوی (Syntax Highlighting) و نمای ساختاری نمادها (Symbol Outlines).
- **رسانه و فایل‌های اسکن‌شده:** تشخیص متن آفلاین (OCR) برای تصاویر (`PNG`، `JPEG`، `WEBP`، `BMP`، `TIFF`) و فایل‌های PDF اسکن‌شده از طریق `OCRia-nano`، مدل‌های VLM GGUF OCR، Apple Vision، Windows OCR، Android OCR و Tesseract (شامل بسته‌های زبانی درون‌برنامه‌ای <code dir="ltr">.traineddata</code> از جمله انگلیسی و فارسی)، به‌علاوه تبدیل گفتار به متن برای فایل‌های صوتی و یادداشت‌های صوتی با مدل‌های محلی و اختیاری Whisper / Moonshine ONNX.

### جستجوی ترکیبی و مدیریت دانش شخصی
- **جستجوی کلیدواژه‌ای + معنایی + بازرتبه‌بندی‌شده:** ترکیب جستجوی تمام‌متن SQLite FTS5 با مدل‌های محلی بردار معنایی (ONNX Embedding)، جستجوی برداری نگاشت‌شده در حافظه (Int8 SIMD Memory-mapped) و بازرتبه‌بندی اختیاری با مدل‌های Cross-Encoder.
- **زبان جستجوی درون‌خطی (Search DSL) و جستجوهای ذخیره‌شده:** امکان فیلتر کردن مستقیم در نوار جستجو با عملگرهای <code dir="ltr">type:</code>، <code dir="ltr">folder:</code>، <code dir="ltr">tag:</code>، <code dir="ltr">collection:</code>، <code dir="ltr">after:</code>، <code dir="ltr">before:</code>، <code dir="ltr">size:</code> و <code dir="ltr">has:</code> (مانند `has:notes`، `has:ocr` و غیره).
- **مطالعه فعال و گراف دانش:** اتصال هایلایت‌ها و یادداشت‌های Markdown به موقعیت دقیق درون اسناد، سازمان‌دهی فایل‌ها در پوشه‌های مختلف با برچسب‌های سلسله‌مراتبی و مجموعه‌ها (Collections)، کاوش ارتباط میان اسناد در یک گراف دانش قطعی بدون نیاز به LLM، پیگیری تغییرات در خط زمانی فعالیت‌ها (Activity Timeline) و شناسایی فایل‌های کاملاً تکراری، شبه‌تکراری و از نظر معنایی تکراری.

### دستیار هوش مصنوعی محلی و اختیاری
- **مدل‌های محلی درون‌برنامه‌ای:** اجرای مستقیم مدل‌های GGUF (از طریق `llama.cpp` با موتورهای پردازشی CPU، Vulkan، CUDA، OpenCL و Hexagon همراه با بازگشت خودکار به حالت ایمن CPU در صورت خطا) و مدل‌های NPU مبتنی بر `LiteRT-LM` در داخل FolioAgent، یا افزودن فایل‌های مدل محلی با اتصال مستقیم بدون کپی‌برداری (Zero-copy linking).
- **سرورهای محلی و خارجی:** امکان اتصال به سرورهای استنتاج محلی (Ollama، سرور `llama.cpp` یا سرورهای محلی سازگار با OpenAI)، یا فعال‌سازی اختیاری API‌های OpenAI و Anthropic پشت یک کلید قطع سراسری (Kill-Switch)، پنجره‌های تأیید صریح برای هر سرور (Endpoint) و ذخیره‌سازی امن کلیدها در کلیددان سیستم‌عامل (OS Keyring).
- **RAG مستند و ابزارهای مطالعه:** خط لوله بازیابی ۷ مرحله‌ای با ارجاعات قابل کلیک به منبع در حالت‌های `Document-only` (فقط سند)، `Hybrid` (ترکیبی) و `General assistant` (دستیار عمومی)، ۲۴ ابزار با سطوح دسترسی لایه‌بندی‌شده و مرحله تأیید برای خروجی گرفتن، انشعاب‌گیری از گفتگوها (Conversation Branching)، فشرده‌سازی چرخشی حافظه گفتگو، گردش‌کارهای سفارشی و قابل استفاده مجدد، و فلش‌کارت‌های تکرار با فاصله (الگوریتم SM-2) همراه با خروجی برای Anki.

### ظرافت چندپلتفرمی، مدیریت انرژی و همگام‌سازی
- **رابط کاربری تطبیق‌پذیر Ink UI:** طراحی تک‌رنگ با کنتراست بالا مطابق استاندارد WCAG AA با رنگ‌های تأکیدی قابل انتخاب، پوسته‌های روشن و تاریک، پشتیبانی کامل از راست‌به‌چپ (RTL) و متن‌های دوجهته (شامل فونت متغیر تعبیه‌شده‌ی Vazirmatn)، کلیدهای میان‌بر صفحه‌کلید (`Ctrl/Cmd+K`، `Ctrl/Cmd+Shift+P`، `Ctrl/Cmd+B`، `Ctrl/Cmd+N`) و پشتیبانی از حالت کاهش حرکت (Reduced Motion) برای دسترس‌پذیری.
- **هوشمندی در برابر باتری و حالت صرفه‌جویی انرژی:** توقف خودکار نمایه‌سازی و محاسبات سنگین برداری در پس‌زمینه، محدود کردن استخر رشته‌های پردازشی (Thread Pools) کتابخانه‌ی `rayon` در Rust، و پرسش از کاربر پیش از اجرای مدل‌های محلی سنگین در زمان کم بودن شارژ باتری یا فعال بودن حالت Power Saver سیستم‌عامل.
- **پشتیبان‌گیری، همگام‌سازی و خودکارسازی:** پشتیبان‌گیری JSON بدون ذخیره اطلاعات محرمانه، بسته‌های قابل حمل نمایه و بردارهای معنایی با فرمت <code dir="ltr">.folioindex.zip</code>، حالت قابل حمل ویندوز (Windows Portable Mode با فایل `portable.flag`)، همگام‌سازی CRDT کاملاً بدون فضای ابری (از طریق پوشه اشتراکی و شبکه محلی LAN به‌صورت همتا به همتا)، سرور محلی و اختیاری MCP به‌صورت فقط‌خواندنی، رابط خط فرمان بدون رابط گرافیکی (Headless CLI) و افزونه آفلاین وب‌کلیپر (Web Clipper) برای Chrome و Firefox در مسیر <code dir="ltr">extensions/web_clipper/</code>.

---

<a id="installation"></a>

## نصب

<p>
  <a href="https://github.com/agapa-co/FolioAgent/releases/latest">
    <img src="https://img.shields.io/badge/Download_Latest_Release-GitHub_Releases-111111?style=for-the-badge&logo=github&logoColor=white" alt="دانلود آخرین نسخه از GitHub Releases" />
  </a>
</p>

رفتن مستقیم به پلتفرم شما: [لینوکس (APT / AUR / AppImage)](#linux) • [ویندوز](#windows) • [اندروید](#android) • [macOS](#macos) • [iOS / iPadOS](#ios--ipados) • [ساخت از سورس](#manual-installation-building-from-source)

<a id="linux"></a>

### لینوکس

#### دبیان، اوبونتو، لینوکس مینت، Pop!_OS و توزیع‌های مشتق‌شده (`apt`)

مخزن رسمی و امضاشده‌ی APT را یک‌بار اضافه کنید تا FolioAgent را نصب کرده و به‌روزرسانی‌ها را از طریق `apt` دریافت کنید:

<div dir="ltr">

```bash
curl -fsSL https://agapa-co.github.io/FolioAgent/apt/folio-agent.gpg \
  | sudo tee /usr/share/keyrings/folio-agent.gpg >/dev/null
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/folio-agent.gpg] https://agapa-co.github.io/FolioAgent/apt stable main" \
  | sudo tee /etc/apt/sources.list.d/folio-agent.list
sudo apt update && sudo apt install folio-agent
```

</div>

> نصب یک‌باره را ترجیح می‌دهید؟ بسته‌ی <code dir="ltr">.deb</code> را از [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest) دانلود کرده و دستور <span dir="ltr">`sudo apt install ./folio-agent_<version>_amd64.deb`</span> را اجرا کنید.

#### آرچ لینوکس و توزیع‌های مشتق‌شده (AUR)

بسته [`folio-agent-bin`](https://aur.archlinux.org/packages/folio-agent-bin) را مستقیماً از AUR نصب کنید:

<div dir="ltr">

```bash
yay -S folio-agent-bin
```

</div>

*(با <code dir="ltr">paru -S folio-agent-bin</code> یا هر ابزار کمکی دیگر AUR نیز قابل نصب است.)*

#### سایر توزیع‌های لینوکس (AppImage و آرشیو)

آخرین نسخه قابل حمل **AppImage** یا آرشیو **<code dir="ltr">.tar.gz</code>** را از [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest) دانلود کنید.

برای نسخه‌ی AppImage (معماری `x86_64` — یک فایل اجرایی قابل حمل):

<div dir="ltr">

```bash
chmod +x FolioAgent-v*-linux-x86_64.AppImage
./FolioAgent-v*-linux-x86_64.AppImage
```

</div>

<a id="windows"></a>

### ویندوز

- **دانلود مستقیم:** آخرین نسخه ویندوز را از [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest) دریافت کنید:
  - **نصب‌کننده (پیشنهادی):** فایل `FolioAgent-v*-windows-x64-setup.exe` را دانلود و اجرا کنید.
  - **نسخه قابل حمل (Portable ZIP):** فایل `FolioAgent-v*-windows-x64-portable.zip` را از حالت فشرده خارج کرده و یک فایل با نام `portable.flag` در کنار `folio_agent.exe` قرار دهید تا تمامی داده‌های برنامه در همان پوشه و به‌صورت مستقل نگهداری شوند.
- **WinGet:** به‌زودی.

<a id="android"></a>

### اندروید

- **دانلود مستقیم:** آخرین فایل APK را از [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest) دریافت کنید:
  - **بیشتر دستگاه‌های جدید:** فایل `FolioAgent-v*-android-arm64-v8a.apk` را دانلود کنید (یا اگر از معماری دستگاه خود مطمئن نیستید، نسخه `universal` را انتخاب کنید).
  - **نسخه کاملاً متن‌باز (FOSS):** برای نسخه‌ای بدون Google ML Kit و بدون دسترسی `REQUEST_INSTALL_PACKAGES`، فایل `FolioAgent-v*-android-foss-*.apk` را دانلود کنید.
- **F-Droid:** به‌زودی.

<a id="macos"></a>

### macOS

فایل `FolioAgent-v*-macos-universal.dmg` (سازگار با Apple Silicon و Intel) را از [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest) دانلود کنید:

1. فایل <code dir="ltr">.dmg</code> را باز کرده و **FolioAgent.app** را به پوشه‌ی **Applications** بکشید.
2. برنامه‌ی **FolioAgent** را اجرا کنید (شتاب‌دهی گرافیکی Metal به‌صورت خودکار روی پردازنده‌های Apple Silicon فعال می‌شود).
3. اگر در اولین اجرا سیستم Gatekeeper جلوی اجرای این نسخه دارای امضای موقت (Ad-hoc signed) را گرفت، به مسیر **System Settings → Privacy & Security → Open Anyway** بروید — نیازی به حساب توسعه‌دهنده اپل (Apple Developer) نیست.

<a id="ios--ipados"></a>

### iOS / iPadOS

فایل `FolioAgent-v*-ios-arm64-unsigned.ipa` را از [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest) دانلود کرده و با یک حساب رایگان اپل به‌صورت جانبی نصب (Sideload) کنید.

<details>
<summary><strong>راهنمای نصب جانبی (AltStore Classic / SideStore / Sideloadly)</strong></summary>

1. فایل `FolioAgent-v*-ios-arm64-unsigned.ipa` را از [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest) دانلود کنید.
2. یکی از ابزارهای سازگار نصب جانبی را نصب کنید:
   - [AltStore Classic](https://altstore.io)
   - [SideStore](https://sidestore.io)
   - [Sideloadly](https://sideloadly.io)
3. ابزار انتخابی را با یک حساب رایگان اپل پیکربندی کرده، فایل IPA دانلودشده را وارد و سپس نصب کنید.
4. در صورت نیاز، حالت توسعه‌دهنده را از مسیر **Settings → Privacy & Security → Developer Mode** فعال کنید.
5. در صورت درخواست سیستم، از مسیر **Settings → General → VPN & Device Management** به پروفایل توسعه‌دهنده اعتماد (Trust) کنید.
6. برنامه‌ی **FolioAgent** را اجرا کنید و پیش از پایان مهلت ۷ روزه، امضای برنامه را تمدید (Refresh) نمایید.

*راه‌اندازی اولیه نصب جانبی، بسته به ابزار انتخابی، ممکن است به یک رایانه ویندوزی یا مک نیاز داشته باشد.*

</details>

### راستی‌آزمایی فایل‌ها، به‌روزرسانی و افزونه‌ها

- **بررسی اصالت و سلامت فایل دانلودشده:** در هر نسخه از GitHub Releases فایل `SHA256SUMS.txt` قرار دارد — می‌توانید با دستور <code dir="ltr">sha256sum -c SHA256SUMS.txt --ignore-missing</code> سلامت فایل را بررسی کنید.
- **به‌روزرسان خودکار درون‌برنامه‌ای:** در مسیر **Settings → Updates** (تنظیمات ← به‌روزرسانی‌ها) می‌توانید بررسی خودکار به‌روزرسانی‌ها را فعال کنید (به‌صورت دستی یا روزانه/هفتگی/ماهانه همراه با کش ETag و راستی‌آزمایی SHA-256 پیش از نصب).
- **رابط خط فرمان بدون رابط گرافیکی (Headless CLI):** می‌توانید مستقیماً از ترمینال روی نمایه‌ی SQLite محلی خود جستجو کنید:

  <div dir="ltr">

  ```bash
  folio_agent search "quarterly budget"
  folio_agent stats
  ```

  </div>

<details>
<summary><strong>اختیاری: افزونه آفلاین وب‌کلیپر (Chrome / Edge / Brave / Firefox)</strong></summary>

صفحات وب را به‌صورت Markdown تمیز یا HTML آفلاین پاک‌سازی‌شده، مستقیماً در یکی از پوشه‌های تحت نظر FolioAgent ذخیره کنید:

1. **Chrome / Edge / Brave:** نشانی `chrome://extensions` را باز کرده، گزینه‌ی **Developer mode** را فعال کنید، روی **Load unpacked** کلیک کرده و پوشه‌ی [<code dir="ltr">extensions/web_clipper/</code>](extensions/web_clipper/manifest.json) را انتخاب کنید.
2. **Firefox:** نشانی `about:debugging#/runtime/this-firefox` را باز کرده، روی **Load Temporary Add-on** کلیک کنید و فایل `extensions/web_clipper/manifest.json` را انتخاب کنید.
3. پوشه‌ی `Downloads/FolioAgent-Clips` مرورگر خود را به‌عنوان پوشه تحت نظر در بخش **Library** (کتابخانه) اضافه کنید.

</details>

---

<a id="manual-installation-building-from-source"></a>

## نصب دستی (ساخت از سورس)

<details>
<summary><strong>مشاهده راهنمای ساخت از سورس (Flutter + Rust)</strong></summary>

### پیش‌نیازها

- **Flutter SDK** (کانال stable با Dart SDK نسخه‌ی <span dir="ltr">`>=3.10.4`</span>) — [flutter.dev/get-started](https://docs.flutter.dev/get-started/install)
- **ابزارهای زبان Rust** (`rustc` و `cargo` نسخه‌ی stable) — [rustup.rs](https://rustup.rs/)
- **وابستگی‌های ساخت برای هر پلتفرم:**
  - **لینوکس:** `clang`، `cmake`، `ninja-build`، `pkg-config`، `libgtk-3-dev`، `liblzma-dev`، `libsecret-1-dev`
  - **ویندوز:** Visual Studio 2022 همراه با <span dir="ltr">*Desktop development with C++*</span> (و ابزار [Inno Setup 6](https://jrsoftware.org/isinfo.php) در صورت ساخت نصب‌کننده‌ی <code dir="ltr">.exe</code>)
  - **اندروید:** Java 21، Android SDK + NDK، ابزار [`cargo-ndk`](https://github.com/bbqsrc/cargo-ndk) و هدف‌های کامپایل `aarch64-linux-android`، `armv7-linux-androideabi` و `x86_64-linux-android`
  - **macOS / iOS:** Xcode همراه با Command Line Tools و هدف‌های Rust شامل `aarch64-apple-darwin`، `x86_64-apple-darwin` و `aarch64-apple-ios`

### ۱. کلون کردن مخزن

<div dir="ltr">

```bash
git clone https://github.com/agapa-co/FolioAgent.git
cd FolioAgent
```

</div>

### ۲. ساخت موتور محاسباتی توکار Rust

<div dir="ltr">

```bash
cargo build --manifest-path rust/Cargo.toml --release -p folio_ffi
```

</div>

### ۳. نصب وابستگی‌های Flutter و اجرا

<div dir="ltr">

```bash
flutter pub get
flutter run
```

</div>

### ۴. ساخت بسته‌های انتشار برای هر پلتفرم

<details>
<summary><strong>لینوکس (x64)</strong></summary>

نصب وابستگی‌های سیستمی (دبیان / اوبونتو):

<div dir="ltr">

```bash
sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev
```

</div>

ساخت موتور Rust، نسخه انتشار Flutter و بسته‌بندی <code dir="ltr">.tar.gz</code> (و AppImage در صورت نصب بودن `appimagetool`):

<div dir="ltr">

```bash
./packaging/linux/build_linux_release.sh
```

</div>

</details>

<details>
<summary><strong>ویندوز (x64 — نصب‌کننده و ZIP قابل حمل)</strong></summary>

ساخت موتور Rust، نسخه انتشار Flutter، نسخه قابل حمل ZIP و نصب‌کننده Inno Setup:

<div dir="ltr">

```powershell
.\packaging\windows\build_windows_release.ps1
```

</div>

</details>

<details>
<summary><strong>اندروید (APK / AAB)</strong></summary>

نصب هدف‌های اندرویدی Rust و ابزار `cargo-ndk`:

<div dir="ltr">

```bash
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
cargo install cargo-ndk
```

</div>

ساخت کتابخانه‌های بومی Rust با تراز صفحه‌ی <span dir="ltr">16 KB</span> و فایل APK انتشار:

<div dir="ltr">

```bash
./packaging/android/build_android_release.sh
```

</div>

</details>

<details>
<summary><strong>macOS (نسخه Universal DMG / ZIP) و iOS (فایل IPA)</strong></summary>

نسخه‌ی Universal برای macOS (`arm64` و `x64`):

<div dir="ltr">

```bash
rustup target add aarch64-apple-darwin x86_64-apple-darwin
./packaging/macos/build_macos_release.sh
```

</div>

نسخه‌ی iOS / iPadOS (`arm64`):

<div dir="ltr">

```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
./packaging/ios/build_ios_release.sh
```

</div>

</details>

*راهنماهای بسته‌بندی و توزیع:* [`packaging/debian`](packaging/debian/README.md) • [`packaging/aur`](packaging/aur/README.md) • [`packaging/windows/winget`](packaging/windows/winget/README.md) • [`packaging/fdroid`](packaging/fdroid/README.md)

</details>

---

## ساختار پروژه

<div dir="ltr">

```text
FolioAgent/
├── lib/
│   ├── main.dart
│   ├── theme.dart
│   ├── ui/
│   ├── domain/
│   ├── data/
│   ├── services/
│   ├── client/
│   ├── providers/
│   └── application/
├── rust/
│   ├── crates/
│   ├── linker/
│   └── deny.toml
├── packages/
│   └── folio_rust/
├── packaging/
├── extensions/
│   └── web_clipper/
└── test/
```

</div>

| مسیر | توضیح |
| --- | --- |
| `lib/main.dart` | راه‌اندازی اولیه برنامه، نقطه ورود رابط خط فرمان (Headless CLI)، حالت قابل حمل (Portable Mode) و ثبت گزارش کرش‌ها |
| `lib/theme.dart` | توکن‌های سیستم طراحی Ink شامل رنگ‌ها، تایپوگرافی، انحنای گوشه‌ها (Radius)، ارتفاع (Elevation) و انیمیشن‌ها |
| <code dir="ltr">lib/ui/</code> | اجزای پایه رابط کاربری Ink UI بدون وابستگی خارجی |
| <code dir="ltr">lib/domain/</code> | ماژول‌های لایه دامنه به زبان Dart خالص (<code dir="ltr">contracts/</code> و <code dir="ltr">entities/</code>)، خطاها و رابط‌های مخازن داده |
| <code dir="ltr">lib/data/</code> | پایگاه داده SQLite مبتنی بر Drift، جدول‌های FTS5، کلاس‌های DAO و پیاده‌سازی مخازن داده |
| <code dir="ltr">lib/services/</code> | تجزیه‌کننده‌های فایل (Parsers)، نمایه‌سازی، جستجو، هوش مصنوعی محلی (ارائه‌دهندگان، هماهنگ‌سازی و عامل)، لاگ‌گیری، سرویس‌های پلتفرم و همگام‌سازی |
| <code dir="ltr">lib/client/</code> | سازنده‌ی (Factory) اختیاری `DioClient` برای نشانی‌های پیکربندی‌شده توسط کاربر و دانلود مدل‌ها |
| <code dir="ltr">lib/providers/</code> | گراف وابستگی‌های Riverpod 3 و Notifier‌های هر بخش (`ai`، `core`، `library`، `search`، `system`، `ui`، `viewer`) |
| <code dir="ltr">lib/application/</code> | پوسته تطبیق‌پذیر Ink UI (<code dir="ltr">core/{routing,feedback,shortcuts,utils,widgets}</code>) و صفحات ماژولار ویژگی‌ها |
| <code dir="ltr">rust/crates/</code> | بسته‌های Rust شامل `folio_core`، `folio_fs`، `folio_extract`، `folio_search`، `folio_vision`، `folio_analytics` و `folio_ffi` |
| <code dir="ltr">rust/linker/</code> | نقشه‌های ایزوله‌سازی نمادها (Symbol Isolation Maps) برای بیلدهای لینوکس و اپل |
| `rust/deny.toml` | فهرست مجوزهای مجاز و ممنوعیت اکید وابستگی‌های HTTP، TLS و شبکه |
| <code dir="ltr">packages/folio_rust/</code> | اتصال‌های C-ABI FFI به زبان Dart خالص برای `libfolio_rust` |
| <code dir="ltr">packaging/</code> | اسکریپت‌های ساخت نسخه انتشار و بسته‌بندی برای لینوکس، ویندوز، اندروید، macOS و iOS |
| <code dir="ltr">extensions/web_clipper/</code> | افزونه آفلاین وب‌کلیپر Manifest V3 برای مرورگرهای Chrome و Firefox |
| <code dir="ltr">test/</code> | آزمون‌های طراحی، واحد (Unit)، داده، ویجت، امنیت و سرتاسری (End-to-End) |

---

<a id="privacy--security"></a>

## حریم خصوصی و امنیت

- **صفر درخواست شبکه هنگام اجرا:** تأییدشده با آزمون‌های خودکار حریم خصوصی آفلاین و قوانین `cargo-deny` که استفاده از هرگونه بسته HTTP، TLS و WebSocket را در فضای کاری Rust ممنوع می‌کند.
- **حفظ فایل‌های اصلی به‌صورت فقط‌خواندنی:** FolioAgent هرگز فایل‌های اصلی شما را در محل تغییر نمی‌دهد.
- **ایزوله‌سازی اکید اطلاعات محرمانه:** کلیدهای اختیاری API منحصراً در کلیددان امن سیستم‌عامل (`flutter_secure_storage`) ذخیره می‌شوند، از گزارش‌های خطا حذف (Redact) می‌گردند و هرگز در پایگاه داده SQLite یا فایل‌های پشتیبان JSON نوشته نمی‌شوند.
- **تجزیه‌کننده‌های مقاوم‌سازی‌شده:** فایل‌های آرشیوی ZIP/OOXML/EPUB/ODF محدودیت تعداد ورودی‌ها، محدودیت نسبت فشرده‌سازی و مسدودسازی پیمایش مسیر (Path Traversal) را اعمال می‌کنند؛ همچنین پیش‌نمایش‌های HTML و ایمیل به‌صورت آفلاین اسکریپت‌ها و منابع راه دور را حذف می‌کنند.

---

<a id="contributing"></a>

## مشارکت در توسعه

مشارکت‌ها، گزارش باگ‌ها، ترجمه‌ها و پیشنهادهای ویژگی جدید با کمال میل پذیرفته می‌شوند!

1. مخزن را **Fork** کنید و یک شاخه جدید برای ویژگی خود بسازید (<code dir="ltr">git checkout -b feat/your-feature</code>).
2. مرزهای معماری تمیز (Clean Architecture) مخزن را رعایت کنید:
   - پوشه‌ی <code dir="ltr">lib/domain/</code> را به زبان Dart خالص نگه دارید (بدون ایمپورت `drift`، `dio` یا `dart:io`).
   - در پوشه‌ی <code dir="ltr">lib/application/</code> به‌جای رنگ‌ها، اندازه‌های فونت یا انحناهای ثابت (Hardcoded)، از توکن‌های تم Ink در `lib/theme.dart` استفاده کنید.
   - برای سازگاری با زبان‌های راست‌به‌چپ (RTL)، از API‌های جهت‌دار چیدمان (`EdgeInsetsDirectional`، `AlignmentDirectional` و `BorderRadiusDirectional`) استفاده کنید.
   - هرگز درخواست‌های شبکه اجباری یا تله‌متری اضافه نکنید.
3. پیش از باز کردن Pull Request، مجموعه کامل آزمون‌ها و بررسی‌ها را اجرا کنید:

   بررسی‌های Dart و Flutter:

   <div dir="ltr">

   ```bash
   dart format --page-width 140 .
   flutter analyze
   flutter test
   ```

   </div>

   بررسی‌های فضای کاری Rust:

   <div dir="ltr">

   ```bash
   cargo fmt --manifest-path rust/Cargo.toml --check
   cargo clippy --manifest-path rust/Cargo.toml --workspace --all-targets -- -D warnings
   cargo test --manifest-path rust/Cargo.toml --workspace
   cargo deny --manifest-path rust/Cargo.toml check
   ```

   </div>

4. یک Pull Request باز کنید و تغییرات و نحوه آزمایش آن‌ها را توضیح دهید. برای ویژگی‌های بزرگ‌تر یا پیشنهادهای معماری، لطفاً ابتدا یک [Issue](https://github.com/agapa-co/FolioAgent/issues) ثبت کنید تا پیش از پیاده‌سازی درباره رویکرد آن گفتگو شود.

---

<a id="support--donations"></a>

## حمایت و دونیت

FolioAgent کاملاً رایگان، متن‌باز، بدون تبلیغات و آفلاین‌محور است. اگر این برنامه به مدیریت اسناد شما کمک کرده و در زمانتان صرفه‌جویی می‌کند، می‌توانید از طریق کمک مالی داوطلبانه با رمزارزها از ادامه توسعه آن حمایت کنید (این بخش در هر زمان از داخل برنامه نیز از مسیر **Settings → Support & Donate** یا دکمه‌ی **Support** در نوار کناری دسکتاپ در دسترس است).

| رمزارز | شبکه | نشانی کیف‌پول |
| --- | --- | --- |
| **Bitcoin Cash (BCH)** | Bitcoin Cash | <code dir="ltr">qryuxykmfrm8u2cu7pss73d6qr2gav4czc93xvmxph</code> |
| **Tether USD (USDT)** | BNB Smart Chain (BEP20) | <code dir="ltr">0x93ec146FCD30F3A72AfE095240a13A408E1feb75</code> |
| **TRON (TRX)** | Tron | <code dir="ltr">0x93ec146FCD30F3A72AfE095240a13A408E1feb75</code> |
| **Monero (XMR)** | Monero Mainnet | <code dir="ltr">0x93ec146FCD30F3A72AfE095240a13A408E1feb75</code> |

امکان حمایت مالی ندارید؟ **ستاره دادن به مخزن (Star)**، معرفی FolioAgent به دیگران، گزارش باگ‌ها یا ارسال Pull Request به همان اندازه ارزشمند و کمک‌کننده است!

---

## ساخته‌شده با

- [Flutter](https://flutter.dev/) و [Riverpod](https://riverpod.dev/)
- [Rust](https://www.rust-lang.org/) (موتور محاسباتی توکار با رابط C-ABI)
- [Drift](https://drift.simonbinder.eu/) و [SQLite FTS5](https://www.sqlite.org/fts5.html)
- [llama.cpp](https://github.com/ggml-org/llama.cpp) / [llamadart](https://pub.dev/packages/llamadart) و [ONNX Runtime](https://onnxruntime.ai/)
- [PDFium / pdfrx](https://pub.dev/packages/pdfrx)
- فونت متغیر [Vazirmatn](https://github.com/rastikerdar/vazirmatn) (تحت مجوز SIL OFL-1.1)

---

## مجوز

FolioAgent یک نرم‌افزار آزاد است که تحت مجوز **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)** منتشر می‌شود. برای مشاهده شرایط کامل، فایل [LICENSE](LICENSE) را مطالعه کنید. اجزای شخص ثالث تعبیه‌شده در برنامه، مجوزهای متن‌باز مربوط به خود را حفظ می‌کنند (برای نمونه فونت Vazirmatn تحت مجوز SIL OFL-1.1).

</div>
