<div align="center">

<img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="76" height="76" alt="Etonify">

# Etonify

VPN-клієнт для Android із відкритим кодом на основі форка sing-box.

<p dir="ltr">
  <a href="https://developer.android.com"><img src="https://img.shields.io/badge/Android-8.0%2B-14684D?style=flat&amp;logo=android&amp;logoColor=white" alt="Android 8.0+"></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.50.0-145D86?style=flat&amp;logo=flutter&amp;logoColor=white" alt="Flutter 3.50.0"></a>
</p>

**[Завантажити APK](https://github.com/yamixdev/Etonify/releases/latest)** · [Історія змін](CHANGELOG.md) · [Telegram](https://t.me/etonify)

<p dir="ltr">
<a href="README.md">English</a> · <a href="README_ru.md">Русский</a> · <b>Українська</b> · <a href="README_cn.md">简体中文</a> · <a href="README_fa.md">فارسی</a>
</p>

</div>

<a id="quick-start"></a>

## Як підключитися

1. Завантажте APK зі сторінки [релізів GitHub](https://github.com/yamixdev/Etonify/releases). Якщо не знаєте, який файл обрати, завантажте **universal**.
2. Відкрийте Etonify, натисніть **+** і додайте підписку або сервер за посиланням, через QR-код, із файлу чи буфера обміну.
3. Оберіть сервер або групу в розділі **Проксі**, увімкніть VPN і підтвердьте запит Android.

Для підключення потрібен власний сервер або підписка від провайдера.

<a id="features"></a>

## Що вміє Etonify

- **Підписки Xray на ядрі sing-box.** У сумісних профілях зберігаються вкладені групи, маршрути й резервні сервери. Etonify може використовувати різні балансувальники для TCP і UDP та враховувати ваги провайдера в leastLoad.
- **Окремий сервер для кожної мережі.** Призначте один сервер для Wi-Fi, а інший для мобільного інтернету. Якщо Wi-Fi в авто без інтернету, винятки для Wi-Fi дозволяють VPN залишитися в мобільній мережі, доки вона доступна.
- **Російські сервіси напряму.** З цим набором правил VK, Ozon та інші сервіси зі списків підключаються напряму, а решта трафіку йде через VPN. Правила враховують домени й діапазони IP. Маршрут можна змінити власним правилом.
- **Кілька джерел в одному профілі.** Додайте кілька посилань до однієї підписки. Якщо джерело не оновиться, застосунок збереже його попередні сервери й покаже помилку в історії оновлень.
- **Перевірка до підключення.** Вимірюйте затримку окремого сервера або цілої групи з вимкненим VPN. Результати з’являються після кожної перевірки.
- **Яке правило спрацює.** Введіть домен або IP у **Check route**, щоб побачити правило та прогнозований маршрут. Для доменів також видно, який DNS обробить запити A та AAAA.

Огляд можливостей та інструкції з налаштування відкриваються через **Settings → About → Help**. Технічні подробиці є в розділі [Налаштування ядра](docs/core-settings.md).

<a id="compatibility"></a>

## Сумісність

- **Android 8.0 і новіші версії.** Є APK для ARM64, 32-бітного ARM і універсальний варіант.
- **Мови застосунку.** Англійська й російська.
- **Імпорт.** Посилання на сервери, sing-box JSON, Xray JSON, Clash YAML і SIP008. Сумісність із Xray та Clash залежить від полів профілю.
- **Протоколи.** VLESS, VMess, Trojan, Shadowsocks, Hysteria та Hysteria2, TUIC, AnyTLS, NaiveProxy, HTTP і SOCKS.

<a id="support"></a>
<a id="privacy"></a>

## Якщо щось не працює

Вкажіть версію Etonify, версію Android і кроки, на яких виникає помилка. Якщо проблема з підключенням, експортуйте журнал у налаштуваннях. Звіт може містити дані про пристрій і мережу. Перегляньте його перед надсиланням і приберіть посилання на підписки та дані доступу.

Надсилання ідентифікатора пристрою (HWID) провайдерам можна налаштувати в загальних налаштуваннях.

[Повідомити про помилку](https://github.com/yamixdev/Etonify/issues/new/choose) · [Підтримка в Telegram](https://t.me/etonify?direct) · [Повідомити про вразливість приватно](SECURITY.md)

<a id="versions"></a>
<a id="development"></a>
<a id="license"></a>

## Код і ліцензія

Etonify розробляє MeowTeam. Код доступний за ліцензією GPL-3.0-or-later. [Як долучитися](CONTRIBUTING.md) · [Версія клієнта](pubspec.yaml) · [Версія ядра](android/app/libs/libbox.provenance.json) · [Ліцензія](LICENSE) · [Автори](NOTICE.md) · [Сторонні компоненти](THIRD_PARTY_NOTICES.md)
