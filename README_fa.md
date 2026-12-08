<div align="center" dir="rtl">

<img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="76" height="76" alt="Etonify">

# Etonify

کلاینت متن‌باز VPN برای اندروید، بر پایهٔ نسخه‌ای از sing-box که برای Etonify تغییر کرده است.

<p dir="ltr">
  <a href="https://developer.android.com"><img src="https://img.shields.io/badge/Android-8.0%2B-14684D?style=flat&amp;logo=android&amp;logoColor=white" alt="Android 8.0+"></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.50.0-145D86?style=flat&amp;logo=flutter&amp;logoColor=white" alt="Flutter 3.50.0"></a>
</p>

**[دانلود APK](https://github.com/yamixdev/Etonify/releases/latest)** · [تاریخچهٔ تغییرات](CHANGELOG.md) · [Telegram](https://t.me/etonify)

<p dir="ltr">
<a href="README.md">English</a> · <a href="README_ru.md">Русский</a> · <a href="README_uk.md">Українська</a> · <a href="README_cn.md">简体中文</a> · <b>فارسی</b>
</p>

</div>

<div dir="rtl" align="right">

<a id="quick-start"></a>

## چطور وصل شوید؟

1. فایل APK را از [صفحهٔ انتشارهای GitHub](https://github.com/yamixdev/Etonify/releases) بگیرید. اگر نمی‌دانید کدام را انتخاب کنید، نسخهٔ **universal** را دانلود کنید.
2. Etonify را باز کنید، روی **+** بزنید و اشتراک یا سرور را از طریق لینک، کد QR، فایل یا کلیپ‌بورد اضافه کنید.
3. در بخش پروکسی‌ها سرور یا گروهی را انتخاب کنید، اتصال را روشن کنید و مجوز VPN اندروید را بدهید.

برای اتصال به سرور شخصی یا اشتراک یک ارائه‌دهنده نیاز دارید.

<a id="features"></a>

## با Etonify چه کارهایی می‌توان کرد؟

- **اشتراک‌های Xray روی هستهٔ sing-box.** پروفایل‌های سازگار گروه‌های تودرتو، قواعد مسیریابی و سرورهای پشتیبان را حفظ می‌کنند. Etonify می‌تواند برای TCP و UDP از متعادل‌کننده‌های جداگانه استفاده کند و وزن‌های ارائه‌دهنده را در leastLoad در نظر بگیرد.
- **سرور جدا برای هر شبکه.** یک سرور برای وای‌فای و سرور دیگری برای اینترنت همراه انتخاب کنید. اگر وای‌فای خودرو اینترنت نداشته باشد، با تنظیم استثناهای وای‌فای، VPN می‌تواند روی شبکهٔ همراه بماند، به شرطی که در دسترس باشد.
- **اتصال مستقیم به سرویس‌های روسی.** با این مجموعه‌قوانین، سرویس‌هایی مثل VK و Ozon مستقیم باز می‌شوند و بقیهٔ ترافیک از VPN می‌گذرد. قواعد هم دامنه‌ها و هم محدوده‌های IP را بررسی می‌کنند و می‌توانید با قواعد خودتان مسیر را عوض کنید.
- **چند منبع در یک پروفایل.** چند لینک اشتراک را به یک پروفایل اضافه کنید. اگر یکی از منابع به‌روز نشود، برنامه سرورهای آخرین بار را نگه می‌دارد و خطا را در تاریخچهٔ به‌روزرسانی نشان می‌دهد.
- **سنجش تأخیر پیش از اتصال.** وقتی VPN خاموش است، می‌توانید یک سرور یا یک گروه کامل را آزمایش کنید. نتیجهٔ هر آزمایش پس از پایان آن نمایش داده می‌شود.
- **دیدن قاعده‌ای که اعمال می‌شود.** دامنه یا IP را در **Check route** وارد کنید تا قاعدهٔ منطبق و مسیر پیش‌بینی‌شده را ببینید. برای دامنه‌ها، DNS مربوط به درخواست‌های A و AAAA هم نشان داده می‌شود.

مرور قابلیت‌ها و راهنمای تنظیم برنامه در **Settings → About → Help** است. جزئیات فنی در [تنظیمات هسته](docs/core-settings.md) آمده است.

<a id="compatibility"></a>

## سازگاری

- **اندروید ۸٫۰ و بالاتر.** فایل APK برای ARM64، نسخهٔ ۳۲ بیتی ARM و نسخهٔ universal در دسترس است.
- **زبان‌های برنامه.** انگلیسی و روسی.
- **ورودی‌ها.** لینک سرور، فایل‌های sing-box JSON، Xray JSON، Clash YAML و SIP008. سازگاری با Xray و Clash به فیلدهای استفاده‌شده در پروفایل بستگی دارد.
- **پروتکل‌ها.** VLESS، VMess، Trojan، Shadowsocks، Hysteria، Hysteria2، TUIC، AnyTLS، NaiveProxy، HTTP و SOCKS.

<a id="support"></a>
<a id="privacy"></a>

## اگر مشکلی پیش آمد

نسخهٔ Etonify، نسخهٔ اندروید و مراحلی را که به خطا می‌رسند بنویسید. برای مشکل اتصال، می‌توانید گزارش را از تنظیمات ذخیره کنید. گزارش ممکن است اطلاعات دستگاه و شبکه را داشته باشد. پیش از ارسال آن را مرور کنید و لینک‌های اشتراک و اطلاعات ورود را بردارید.

در تنظیمات عمومی می‌توانید مشخص کنید که شناسهٔ دستگاه (HWID) برای ارائه‌دهندگان اشتراک فرستاده شود یا نه.

[گزارش مشکل](https://github.com/yamixdev/Etonify/issues/new/choose) · [پشتیبانی در تلگرام](https://t.me/etonify?direct) · [گزارش خصوصی مشکل امنیتی](SECURITY.md)

<a id="versions"></a>
<a id="development"></a>
<a id="license"></a>

## کد و مجوز

MeowTeam از Etonify نگهداری می‌کند. کد با مجوز GPL-3.0-or-later منتشر می‌شود. [راهنمای مشارکت](CONTRIBUTING.md) · [نسخهٔ کلاینت](pubspec.yaml) · [نسخهٔ هسته](android/app/libs/libbox.provenance.json) · [مجوز](LICENSE) · [سازندگان](NOTICE.md) · [اجزای دیگر](THIRD_PARTY_NOTICES.md)

</div>
