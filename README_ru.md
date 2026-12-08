<div align="center">

<img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="76" height="76" alt="Etonify">

# Etonify

VPN-клиент для Android с открытым кодом на базе форка sing-box.

<p dir="ltr">
  <a href="https://developer.android.com"><img src="https://img.shields.io/badge/Android-8.0%2B-14684D?style=flat&amp;logo=android&amp;logoColor=white" alt="Android 8.0+"></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.50.0-145D86?style=flat&amp;logo=flutter&amp;logoColor=white" alt="Flutter 3.50.0"></a>
</p>

**[Скачать APK](https://github.com/yamixdev/Etonify/releases/latest)** · [История изменений](CHANGELOG.md) · [Telegram](https://t.me/etonify)

<p dir="ltr">
<a href="README.md">English</a> · <b>Русский</b> · <a href="README_uk.md">Українська</a> · <a href="README_cn.md">简体中文</a> · <a href="README_fa.md">فارسی</a>
</p>

</div>

<a id="quick-start"></a>

## Как подключиться

1. Скачай APK со страницы [релизов GitHub](https://github.com/yamixdev/Etonify/releases). Если не знаешь, какой файл нужен, бери **universal**.
2. Открой Etonify, нажми **+** и добавь подписку или сервер по ссылке, через QR-код, из файла или буфера обмена.
3. Выбери сервер или группу в разделе **Прокси**, включи VPN и подтверди запрос Android.

Для подключения нужен свой сервер или подписка провайдера.

<a id="features"></a>

## Что умеет Etonify

- **Xray-подписки на ядре sing-box.** В совместимых профилях сохраняются вложенные группы, маршруты и резервные серверы. Например, Etonify умеет использовать разные балансировщики для TCP и UDP и учитывать веса провайдера в leastLoad.
- **Свой сервер для каждой сети.** Назначь один сервер для Wi-Fi, другой для мобильного интернета. Если Wi-Fi в машине без интернета, исключения для Wi-Fi позволяют VPN остаться на мобильной сети, пока она доступна.
- **Российские сервисы напрямую.** С этим пресетом VK, Ozon и другие сервисы из списков идут напрямую, остальной трафик через VPN. Правила учитывают домены и IP-сети, а свой маршрут можно задать отдельно.
- **Несколько источников в одном профиле.** Добавь несколько ссылок в одну подписку. Если один источник не обновился, клиент сохранит его прежние серверы и покажет ошибку в истории обновлений.
- **Пинг до подключения.** Проверь отдельный сервер или целую группу, пока VPN выключен. Результаты появляются по мере завершения проверок.
- **Почему сайт идёт этим маршрутом.** Введи домен или IP в **Проверить маршрут**. Клиент покажет, какое правило сработает и куда пойдёт трафик. Для домена также видно, какой DNS обслужит запросы A и AAAA.

Чтобы посмотреть обзор возможностей и инструкции, открой **Настройки → О приложении → Справка**. Технические подробности есть в [документации ядра](docs/core-settings.md).

<a id="compatibility"></a>

## Совместимость

- **Android 8.0 и новее.** Есть APK для ARM64, 32-битного ARM и универсальный вариант.
- **Языки приложения.** Русский и английский.
- **Импорт.** Ссылки на серверы, sing-box JSON, Xray JSON, Clash YAML и SIP008. Совместимость Xray и Clash зависит от полей профиля.
- **Протоколы.** VLESS, VMess, Trojan, Shadowsocks, Hysteria и Hysteria2, TUIC, AnyTLS, NaiveProxy, HTTP и SOCKS.

<a id="support"></a>
<a id="privacy"></a>

## Если что-то пошло не так

Укажи версию Etonify, версию Android и шаги, на которых возникла ошибка. При проблемах с подключением можно выгрузить журнал через **Настройки → Логи**. В отчёте могут быть сведения об устройстве и сети. Перед отправкой просмотри файл и убери ссылки подписок и данные доступа.

Отправкой идентификатора устройства (HWID) провайдерам можно управлять в **Настройки → Основное**.

[Сообщить об ошибке](https://github.com/yamixdev/Etonify/issues/new/choose) · [Поддержка в Telegram](https://t.me/etonify?direct) · [Сообщить об уязвимости приватно](SECURITY.md)

<a id="versions"></a>
<a id="development"></a>
<a id="license"></a>

## Исходники и лицензия

Etonify разрабатывает MeowTeam. Код доступен по GPL-3.0-or-later. [Как помочь проекту](CONTRIBUTING.md) · [Версия клиента](pubspec.yaml) · [Версия ядра](android/app/libs/libbox.provenance.json) · [Лицензия](LICENSE) · [Авторы](NOTICE.md) · [Сторонние компоненты](THIRD_PARTY_NOTICES.md)
