// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get homeTabTitle => 'Главная';

  @override
  String get generalAppearanceTitle => 'Оформление';

  @override
  String get generalAppearanceSummary =>
      'Язык, тема, акцент и вид главного экрана';

  @override
  String get generalStartupTitle => 'Запуск и управление';

  @override
  String get generalStartupSummary => 'Автоподключение, VPN-плитка и вибрация';

  @override
  String get generalBackgroundTitle => 'Фоновая работа';

  @override
  String get generalBackgroundSummary =>
      'Оптимизация батареи и обновление подписок';

  @override
  String get generalPrivacyTitle => 'Приватность';

  @override
  String get generalPrivacySummary =>
      'Адреса серверов и идентификация устройства';

  @override
  String get homeNavigationTitle => 'Навигация на главной';

  @override
  String get navigationGalleryTitle => 'Навигация';

  @override
  String get navigationGalleryDocked => 'Нижняя навигация';

  @override
  String get navigationGalleryFloating => 'Плавающая навигация';

  @override
  String get navigationExperimentalBadge => 'Экспериментально';

  @override
  String get homeNavigationPanel => 'Выдвижная панель';

  @override
  String get homeNavigationTabs => 'Нижние вкладки';

  @override
  String get bottomNavigationStyleTitle => 'Стиль нижней панели';

  @override
  String get bottomNavigationStyleFloating => 'Плавающая';

  @override
  String get bottomNavigationStyleDocked => 'Закреплённая';

  @override
  String get coreConfigActive => 'Активен';

  @override
  String get coreConfigUntrackedDescription =>
      'Ядро работает. В этой сессии приложения нет записи о запуске его конфигурации.';

  @override
  String get experimentalNetworkSection => 'Сеть';

  @override
  String get experimentalSelectionSection => 'Выбор сервера';

  @override
  String get experimentalMemorySection => 'Память';

  @override
  String get subscriptionCustomInterval => 'Свой интервал';

  @override
  String get subscriptionIntervalValue => 'Интервал';

  @override
  String get subscriptionIntervalHours => 'Часы';

  @override
  String get subscriptionIntervalDays => 'Дни';

  @override
  String get subscriptionIntervalError =>
      'Введите целое число: от 1 часа до 365 дней.';

  @override
  String get subscriptionShareGroup => 'Поделиться группой';

  @override
  String get subscriptionShareFailed =>
      'Не удалось поделиться сервером или группой. Возможно, отсутствует нужный промежуточный прокси. Обновите профиль и попробуйте снова.';

  @override
  String get subscriptionGroupAutomatic => 'Автовыбор';

  @override
  String get subscriptionGroupSelector => 'Группа серверов';

  @override
  String get subscriptionExportJson => 'Экспорт JSON';

  @override
  String get subscriptionAllServers => 'Все серверы';

  @override
  String get subscriptionShowGroupMembers => 'Показывать серверы внутри групп';

  @override
  String get subscriptionProviderProfileUnsupported =>
      'Ядро VPN не поддерживает правила маршрутизации этого профиля.';

  @override
  String get subscriptionProviderManualNodeHint =>
      'В профиле есть несовместимые правила маршрутизации или автовыбора. Выбери сервер для ручного подключения по правилам Etonify.';

  @override
  String get subscriptionAdvancedSettings => 'Дополнительные настройки';

  @override
  String get subscriptionSearchServers => 'Название, протокол или адрес';

  @override
  String get subscriptionClearSearch => 'Очистить поиск';

  @override
  String get subscriptionNoServersFound => 'Серверы не найдены';

  @override
  String get subscriptionServersLoadFailed =>
      'Не удалось загрузить список серверов. Попробуйте ещё раз.';

  @override
  String get subscriptionExportFailed => 'Не удалось экспортировать профиль.';

  @override
  String get subscriptionServersChanged =>
      'Этот сервер удалён из профиля. Откройте список заново.';

  @override
  String get subscriptionRefreshInterval => 'Интервал обновления';

  @override
  String get subscriptionMoveUp => 'Переместить выше';

  @override
  String get subscriptionLocalFile => 'Импортированный файл';

  @override
  String get subscriptionCopy => 'Копировать';

  @override
  String get subscriptionErrorOffline =>
      'Нет подключения к сети. Подключитесь к Wi-Fi или мобильной сети и повторите попытку.';

  @override
  String get subscriptionBackgroundTitle => 'Обновлять подписки в фоне';

  @override
  String get subscriptionBackgroundDescription =>
      'Только подписки с автообновлением. Изменения применятся при следующем открытии.';

  @override
  String get autoConnectOnLaunchTitle => 'Подключаться при запуске';

  @override
  String get autoConnectOnLaunchDescription =>
      'Включать VPN с последним выбранным сервером при запуске приложения.';

  @override
  String get quickSettingsTileTitle => 'Добавить кнопку VPN в шторку';

  @override
  String get quickSettingsTileDescription =>
      'Подключать и отключать VPN без открытия приложения.';

  @override
  String get quickSettingsTileManualHint =>
      'Откройте редактирование быстрых настроек и перетащите плитку Etonify.';

  @override
  String get quickSettingsTileAlreadyAdded => 'Кнопка Etonify уже добавлена.';

  @override
  String get quickSettingsTileAddFailed =>
      'Не удалось добавить кнопку. Попробуйте через редактирование быстрых настроек.';

  @override
  String get subscriptionReportTitle => 'Обновления подписок';

  @override
  String get subscriptionReportEmpty => 'Автоматических обновлений пока нет.';

  @override
  String get subscriptionReportDetails => 'Подробнее';

  @override
  String get subscriptionReportSuccess => 'Обновлён';

  @override
  String get subscriptionReportBackground => 'Загружено в фоне';

  @override
  String subscriptionReportSummary(int success, int failed) {
    return 'Обновлено профилей: $success. Ошибок: $failed.';
  }

  @override
  String get subscriptionBackgroundSaveError =>
      'Не удалось запланировать фоновые обновления. Повторите попытку.';

  @override
  String get coreSettingsNatIndependent => 'Независимо от адресата';

  @override
  String get coreSettingsNatAddress => 'По адресу';

  @override
  String get coreSettingsNatAddressPort => 'По адресу и порту';

  @override
  String get coreSettingsChooseServer => 'Выберите сервер';

  @override
  String get coreSettingsMuxConnections => 'Максимум соединений';

  @override
  String get coreSettingsMuxMinStreams => 'Потоков до нового соединения';

  @override
  String get coreSettingsTitle => 'Настройки ядра';

  @override
  String get coreSettingsNoticeTitle => 'Перед изменением настроек';

  @override
  String get coreSettingsNotice =>
      'Обычно эти параметры менять не нужно. Неподходящие значения могут привести к обрывам связи, увеличить расход трафика и батареи. Меняйте по одному параметру. Вернуть исходные значения можно кнопкой сброса справа сверху.';

  @override
  String get coreSettingsContinue => 'Продолжить';

  @override
  String get coreSettingsDefault => 'По умолчанию';

  @override
  String get coreSettingsOff => 'Выключено';

  @override
  String get coreSettingsOn => 'Включено';

  @override
  String get coreSettingsManual => 'Вручную';

  @override
  String get coreSettingsAuto => 'Авто';

  @override
  String get coreSettingsApply => 'Применить';

  @override
  String get coreSettingsApplying => 'Проверка и применение…';

  @override
  String get coreSettingsFailed =>
      'Не удалось применить настройки. Прежние значения сохранены. Проверьте журнал или дождитесь завершения текущей операции подключения.';

  @override
  String get coreSettingsSaved => 'Настройки ядра применены';

  @override
  String get coreSettingsReset => 'Сбросить настройки ядра';

  @override
  String get coreSettingsResetBody =>
      'Сбросить только этот раздел? Подписки, DNS, маршрутизация и остальные настройки не изменятся. VPN может переподключиться.';

  @override
  String get coreSettingsDiscard => 'Отменить изменения?';

  @override
  String get coreSettingsDiscardBody => 'Изменения ещё не применены.';

  @override
  String get coreSettingsDiscardAction => 'Не сохранять';

  @override
  String get coreSettingsNetwork => 'Сеть';

  @override
  String get coreSettingsStrategy => 'Выбор сети';

  @override
  String get coreSettingsStrategyHelp =>
      'По умолчанию сеть выбирает ядро. Hybrid пробует доступные сети параллельно: скорость не суммируется, возможен расход мобильного трафика. Fallback пробует резервную сеть с задержкой. Явные настройки сети или интерфейса от провайдера имеют приоритет. Доступность сетей зависит от Android.';

  @override
  String get coreSettingsPrimaryNetwork => 'Предпочтительная сеть';

  @override
  String get coreSettingsFallbackNetwork => 'Резервная сеть';

  @override
  String get coreSettingsNetworkHelp =>
      'Авто оставляет выбор ядру. Выбор сети не включает Wi-Fi или мобильный интернет. Не выбирайте одну и ту же сеть основной и резервной.';

  @override
  String get coreSettingsCellular => 'Мобильная сеть';

  @override
  String get coreSettingsFallbackDelay => 'Задержка резерва, мс';

  @override
  String get coreSettingsFallbackDelayHelp =>
      'Сколько ждать перед попыткой через резервную сеть. 0 оставляет значение ядра.';

  @override
  String get coreSettingsConnections => 'Соединения';

  @override
  String get coreSettingsConnectTimeout => 'Таймаут подключения, с';

  @override
  String get coreSettingsConnectTimeoutHelp =>
      'Время ожидания соединения с прокси. Это не таймаут проверки пинга. 0 сохраняет значение подписки или ядра. Ручное значение заменяет настройки подключения прокси; в цепочке сокетом управляет выход, через который идёт соединение.';

  @override
  String get coreSettingsKeepAliveHelp =>
      'Проверяет простаивающие TCP-соединения. Это не ускорение интернета; на QUIC не влияет. По умолчанию сохраняются настройки провайдера. Короткие интервалы могут увеличить расход батареи.';

  @override
  String get coreSettingsKeepAlivePeriod => 'Простой до проверки, с';

  @override
  String get coreSettingsKeepAliveInterval => 'Интервал проверок, с';

  @override
  String get coreSettingsUdpFragment => 'Фрагментация UDP';

  @override
  String get coreSettingsUdpFragmentHelp =>
      'Разрешить или запретить IP-фрагментацию исходящих UDP-пакетов. Это не фрагментация TLS. По умолчанию сохраняется значение подписки или ядра. Сеть может отбрасывать фрагментированные пакеты.';

  @override
  String get coreSettingsNat => 'UDP / NAT';

  @override
  String get coreSettingsNatInactive =>
      'Применяется только при включённом VPN-входе.';

  @override
  String get coreSettingsMapping => 'Сопоставление UDP';

  @override
  String get coreSettingsMappingHelp =>
      'Определяет, используется ли одно UDP-сопоставление для разных адресатов или отдельное для каждого адреса и порта. По умолчанию выбор остаётся за ядром. Более строгие режимы могут повлиять на звонки и игры.';

  @override
  String get coreSettingsFiltering => 'Фильтрация UDP';

  @override
  String get coreSettingsFilteringHelp =>
      'Определяет, кто может присылать пакеты через существующее UDP-сопоставление: любой адресат, адрес после обращения к нему или конкретная пара адреса и порта. Не заменяет маршрутизацию и защиту от утечек.';

  @override
  String get coreSettingsNatMax => 'Максимум UDP-сессий';

  @override
  String get coreSettingsNatMaxHelp =>
      '0 оставляет автоматический лимит ядра. Высокий лимит может увеличить расход памяти, низкий может мешать работе при большом числе UDP-сессий. Без конкретной причины оставьте Авто.';

  @override
  String get coreSettingsUdpTimeout => 'Таймаут простоя UDP, с';

  @override
  String get coreSettingsUdpTimeoutHelp =>
      'Удаляет UDP-сессии после указанного периода бездействия. 0 оставляет значение ядра. Короткий таймаут может прерывать звонки и игры между пакетами.';

  @override
  String get coreSettingsAdvanced => 'Дополнительно';

  @override
  String get coreSettingsTlsTimeout => 'Таймаут TLS-рукопожатия, с';

  @override
  String get coreSettingsTlsTimeoutHelp =>
      'Время ожидания TLS-рукопожатия на поддерживаемых TCP-прокси. Не меняет проверку сертификатов или рукопожатие QUIC. 0 сохраняет значение подписки или ядра.';

  @override
  String get coreSettingsMux => 'Мультиплексирование';

  @override
  String get coreSettingsMuxHelp =>
      'Настройки применяются к одному серверу текущей подписки. Авто сохраняет явную настройку multiplex формата sing-box; без неё мультиплексирование выключено. Авто не определяет поддержку сервером. Xray Mux и XHTTP xmux работают иначе. Внутренние участники групп сохраняют настройки провайдера.';

  @override
  String get coreSettingsMuxServer => 'Сервер';

  @override
  String get coreSettingsMuxNoServer =>
      'В активной подписке нет подходящих отдельных серверов';

  @override
  String get coreSettingsMuxMode => 'Режим';

  @override
  String get coreSettingsMuxInheritedOn => 'Включено · задано подпиской';

  @override
  String get coreSettingsMuxInheritedOff => 'Выключено · задано подпиской';

  @override
  String get coreSettingsMuxNotSet => 'Выключено · не задано';

  @override
  String get coreSettingsMuxOverrideTitle => 'Изменить настройки сервера?';

  @override
  String get coreSettingsMuxOverrideBody =>
      'Сервер должен поддерживать мультиплексирование sing-box. Несовместимый протокол или padding могут помешать подключению. Локальная настройка заменит параметры multiplex из подписки только для этого сервера. Авто вернёт исходные значения.';

  @override
  String get coreSettingsMuxProtocol => 'Протокол мультиплексирования';

  @override
  String get coreSettingsMuxStreams => 'Потоков на соединение';

  @override
  String get coreSettingsMuxStreamsHelp =>
      'Максимум потоков на соединение перед открытием следующего. Используется max_streams, без несовместимых max_connections и min_streams. Большее значение не обязательно быстрее.';

  @override
  String get coreSettingsMuxPaddingHelp =>
      'Добавляет заполнение к мультиплексированному трафику. Требует поддержки на сервере; это не универсальный способ обхода блокировок.';

  @override
  String get coreSettingsInputRange =>
      'Введите целое число в указанном диапазоне.';

  @override
  String get coreSettingsSameNetwork =>
      'Выберите разные основную и резервную сети либо Авто.';

  @override
  String get subscriptionErrorHwid =>
      'Не удалось получить корректный HWID. Если задан свой ID, используйте от 10 до 64 латинских букв, цифр, знаков = или -.';

  @override
  String get subscriptionErrorHwidRequired =>
      'Провайдер отклонил запрос из-за HWID. Проверьте, разрешена ли отправка HWID для этой подписки. Если она уже включена, обратитесь к провайдеру.';

  @override
  String get subscriptionErrorDeviceLimitReached =>
      'Достигнут лимит устройств для этой подписки. Удалите старое устройство в кабинете или боте провайдера либо обратитесь к нему.';

  @override
  String get sendHwidToProvidersTitle => 'Отправлять HWID провайдерам';

  @override
  String get sendHwidToProvidersDescription =>
      'При включении ID устройства, модель и версия ОС передаются при загрузке всех подписок. При выключении действуют отдельные разрешения в подписках.';

  @override
  String get hwidDefaultEnabledNoticeTitle => 'Отправка HWID';

  @override
  String get hwidDefaultEnabledNoticeMessage =>
      'Отправка HWID включена по умолчанию. Многим провайдерам нужен ID устройства для выдачи и работы подписки, иначе клиент не поддерживается.\n\nОтключить можно в любой момент: Настройки -> Общие.';

  @override
  String get hwidDefaultEnabledNoticeAction => 'Понятно';

  @override
  String get autoCheckServersTitle => 'Автоматически проверять все серверы';

  @override
  String get autoCheckServersDescription =>
      'Проверять весь список при подключении, смене сети и выборе прокси. Выбранный сервер проверяется и без этой настройки.';

  @override
  String get autoCheckDisabledNoticeTitle => 'Автоматическая проверка';

  @override
  String get autoCheckDisabledNoticeMessage =>
      'Автопроверка всего списка выключена. Выбранный сервер проверяется после подключения и смены сети. При выборе автоматической группы её серверы проверяются один раз; общая автопроверка остаётся выключенной. Режим «Самый быстрый» проверяет отсутствующие или устаревшие результаты во всём списке и выбирает сервер с минимальным пингом. Проверить список вручную можно кнопкой-молнией.';

  @override
  String get autoCheckDisabledNoticeAction => 'Понятно';

  @override
  String proxiesProgressWorking(int working, int total) {
    return 'Работает $working / $total';
  }

  @override
  String proxiesProgressTested(int tested, int total) {
    return 'Проверено $tested / $total';
  }

  @override
  String proxiesProgressSkipped(int count) {
    return 'Исключено: $count';
  }

  @override
  String get proxiesProgressSkippedExplanation =>
      'Эти серверы не входят в очередь проверки текущего ядра. Они не считаются неработающими. Неподдерживаемые и некорректные конфигурации могут быть исключены; доступные подробности есть в логах запуска.';

  @override
  String get proxiesCheckPaused => 'Проверка приостановлена';

  @override
  String proxiesTotal(int total) {
    return 'Всего $total';
  }

  @override
  String get profiles => 'Профили';

  @override
  String get close => 'Закрыть';

  @override
  String get homeTab => 'Главная';

  @override
  String get proxiesTab => 'Прокси';

  @override
  String get proxiesTitle => 'Прокси';

  @override
  String get proxySwitching => 'Переключение';

  @override
  String get proxySelectionUnconfirmed => 'Не подтверждено';

  @override
  String get proxyUnavailable => 'Недоступен';

  @override
  String get proxyLatencyNoResult => 'Нет данных';

  @override
  String get proxyLatencyNoResultDescription =>
      'Результат проверки для этого сервера ещё не получен.';

  @override
  String get proxySelectorTitle => 'Выбор';

  @override
  String get proxyLowestName => 'Самый быстрый';

  @override
  String get proxyAutomaticSelectionLabel => 'Автовыбор';

  @override
  String get proxyChainLabel => 'Цепочка';

  @override
  String get proxyChainAddTitle => 'Добавить цепочку прокси';

  @override
  String get proxyChainAddTile => 'Добавить цепочку прокси';

  @override
  String get proxyChainChangeFirstHop => 'Изменить первый прокси';

  @override
  String get proxyChainRenameAction => 'Переименовать';

  @override
  String get proxyChainRenameTitle => 'Переименовать цепочку прокси';

  @override
  String get proxyChainRemoveAction => 'Удалить цепочку прокси';

  @override
  String get proxyChainNameLabel => 'Название';

  @override
  String get proxyChainFirstHopLabel => 'Первый прокси';

  @override
  String get proxyChainExitLabel => 'Выходной прокси';

  @override
  String get proxyChainExitSourceLabel => 'Подписка выхода';

  @override
  String get proxyChainRouteHint =>
      'Соединение идёт через первый прокси, затем через выходной. Сайты видят IP выходного прокси.';

  @override
  String get proxyChainCheckHint =>
      'Нажмите на задержку или «Нет данных», чтобы проверить сервер текущей подписки.';

  @override
  String get proxyChainSavedLatencyHint =>
      'Для выхода из другой подписки показан последний сохранённый замер. Обновить его можно в той подписке.';

  @override
  String get proxyChainNothingFound => 'Ничего не найдено';

  @override
  String get proxyChainNoAvailableTargets => 'Нет доступных выходных прокси';

  @override
  String get proxyChainSaveAction => 'Сохранить';

  @override
  String get hideProxyChainsTitle => 'Скрывать цепочки прокси';

  @override
  String get hideProxyChainsDescription =>
      'Убирает цепочки и кнопку добавления из списка «Прокси».';

  @override
  String get shareProxyTitle => 'Поделиться';

  @override
  String get proxyActionsTitle => 'Действия с сервером';

  @override
  String get shareGroupActiveServer => 'Данные активного сервера';

  @override
  String get proxyPin => 'Закрепить сервер';

  @override
  String get proxyUnpin => 'Открепить сервер';

  @override
  String get proxyPinned => 'Закреплённый сервер';

  @override
  String get proxyPinFailed =>
      'Не удалось сохранить закрепление. Возможно, сервер изменился.';

  @override
  String get proxyGroupOpenMembers => 'Показать серверы';

  @override
  String get shareProxyLinkLabel => 'Ссылка профиля';

  @override
  String get shareSingboxOutboundLabel => 'Конфигурация sing-box';

  @override
  String copiedToClipboard(String label) {
    return 'Скопировано: $label';
  }

  @override
  String get unavailableForThisType => 'Недоступно для этого типа';

  @override
  String get sort => 'Сортировка';

  @override
  String get sortByDefault => 'Как в подписке';

  @override
  String get sortByLatency => 'По задержке';

  @override
  String get sortByWorking => 'Только рабочие';

  @override
  String get proxyHideUnavailable => 'Скрывать недоступные';

  @override
  String get proxyListApply => 'Готово';

  @override
  String get sortByName => 'По имени';

  @override
  String get sortByCountry => 'По стране';

  @override
  String get settingsTitle => 'Настройки';

  @override
  String get generalSectionTitle => 'Общее';

  @override
  String get inboundTitle => 'Входящие соединения';

  @override
  String get dnsTitle => 'DNS';

  @override
  String get whitelistTitle => 'Белые списки';

  @override
  String get whitelistSubtitle => 'Резервные инструменты маршрутизации';

  @override
  String get experimentalTitle => 'Экспериментальные';

  @override
  String get securityTitle => 'Безопасность';

  @override
  String get securitySubtitle =>
      'Проверка TLS-сертификатов для серверов и подписок';

  @override
  String get securityTlsSectionTitle => 'TLS-сертификаты';

  @override
  String get securityUntrustedProxyCertificatesTitle =>
      'Разрешать недоверенные сертификаты прокси';

  @override
  String get securityUntrustedProxyCertificatesSubtitle =>
      'Подключаться к прокси-серверам с самоподписанными, просроченными или недоверенными сертификатами. Это снижает защиту от перехвата соединения.';

  @override
  String get securityUntrustedSubscriptionCertificatesTitle =>
      'Разрешать недоверенные сертификаты подписок';

  @override
  String get securityUntrustedSubscriptionCertificatesSubtitle =>
      'Обновлять HTTPS-подписки, даже если сертификат сайта невозможно проверить. Ссылку и содержимое подписки могут перехватить или подменить.';

  @override
  String get securityConfirmProxyTitle =>
      'Разрешить недоверенные сертификаты прокси?';

  @override
  String get securityConfirmProxyMessage =>
      'Проверка TLS-сертификатов будет отключена для всех прокси-соединений. Включайте это только для конфигураций, которым доверяете.';

  @override
  String get securityConfirmSubscriptionTitle =>
      'Разрешить недоверенные сертификаты подписок?';

  @override
  String get securityConfirmSubscriptionMessage =>
      'Проверка TLS-сертификатов будет отключена при обновлении HTTPS-подписок. Ссылку и содержимое подписки могут перехватить или подменить.';

  @override
  String get securityAllowAction => 'Разрешить';

  @override
  String get experimentalSubtitle =>
      'Сетевые эксперименты и переключение соединений';

  @override
  String get logsTitle => 'Логи';

  @override
  String get logsSubtitle => 'Конфигурация sing-box и события приложения';

  @override
  String get urlTestTitle => 'Проверка серверов';

  @override
  String get urlTestNotReadyMessage =>
      'Подключение ещё готовится. Повторите проверку через несколько секунд.';

  @override
  String get urlTestSubtitle =>
      'Проверка задержки и автоматический выбор сервера';

  @override
  String get vpnInTitle => 'VPN TUN';

  @override
  String get proxyInTitle => 'Прокси-вход';

  @override
  String get dnsDirectTitle => 'DNS для прямого трафика';

  @override
  String get dnsProxyTitle => 'DNS для трафика через прокси';

  @override
  String get aboutSectionTitle => 'О приложении';

  @override
  String get aboutSectionSubtitle =>
      'Версия, контрибьюторы, справка и диагностика.';

  @override
  String get aboutHeroSubtitle => 'VPN-клиент';

  @override
  String get aboutContributorsTitle => 'Контрибьюторы';

  @override
  String get aboutContactLabel => 'Написать разработчикам';

  @override
  String get aboutCoreSourceLabel => 'исходный код ядра';

  @override
  String get aboutDocumentationTitle => 'Справка';

  @override
  String get aboutDocumentationSubtitle =>
      'Настройка, возможности и решение проблем.';

  @override
  String get documentationPageTitle => 'Справка';

  @override
  String documentationReleaseTitle(String version) {
    return 'Что изменилось в $version';
  }

  @override
  String documentationUpdatedInVersion(String version) {
    return 'Обновлено в $version';
  }

  @override
  String documentationWifiSinceVersion(String version) {
    return 'Исключения для Wi-Fi с $version';
  }

  @override
  String get documentationGroupConnection => 'Подключение и обслуживание';

  @override
  String get documentationGroupDocuments => 'Документы';

  @override
  String get documentationImportTitle => 'Импорт профиля';

  @override
  String get documentationImportSummary =>
      'Ссылка, QR-код, файл и данные провайдера';

  @override
  String get documentationFlowInput => 'Ссылка или файл';

  @override
  String get documentationFlowProfile => 'Профиль';

  @override
  String get documentationFlowProxies => 'Серверы в «Прокси»';

  @override
  String get documentationImportLinkTitle => 'Ссылка или QR-код';

  @override
  String get documentationImportLinkBody =>
      'Скопируйте ссылку и выберите «Буфер обмена». Если код открыт на другом экране, выберите «QR-код». Для проверки или правки ссылки перед импортом откройте «Вручную».';

  @override
  String get documentationImportFileTitle => 'Конфигурация или экспорт профиля';

  @override
  String get documentationImportFileBody =>
      'Для списка ключей или текста конфигурации Xray / sing-box откройте «Вручную». Если конфигурация или профиль Etonify у вас в файле, выберите «Из файла». После импорта откройте «Прокси» и выберите сервер или группу.';

  @override
  String get documentationImportAuthTitle =>
      'Если провайдер запрашивает User-Agent или HWID';

  @override
  String get documentationImportAuthBody =>
      'Откройте «Вручную» и разверните настройки User-Agent. Включите только то, что указано в инструкции провайдера, и введите выданное значение, если оно есть.';

  @override
  String get documentationXrayTitle => 'Группы серверов Xray';

  @override
  String get documentationXraySummary =>
      'Как открыть серверы внутри профиля и выбрать узел вручную';

  @override
  String get documentationXrayGroupsTitle => 'Как увидеть участников группы';

  @override
  String get documentationXrayGroupsBody =>
      'Балансировщик выбирает сервер по правилам подписки. Такой профиль отображается одной строкой. Чтобы посмотреть его серверы по отдельности, откройте настройки подписки и включите «Показывать серверы внутри групп». Автовыбор внутри группы работает и при скрытом списке серверов.';

  @override
  String get documentationXrayFallbackTitle =>
      'Если правила профиля несовместимы';

  @override
  String get documentationXrayFallbackBody =>
      'Если клиент предложил список серверов, выберите один вручную. Соединение будет использовать правила Etonify для выбранного узла.';

  @override
  String get documentationTrafficRulesTitle => 'Правила трафика';

  @override
  String get documentationTrafficRulesSummary =>
      'Отправить адрес напрямую, через VPN или заблокировать';

  @override
  String get documentationTrafficRulesEditTitle => 'Задать маршрут для адреса';

  @override
  String get documentationTrafficRulesEditBody =>
      'Откройте «Маршрутизация → Правила трафика → Свои правила». Выберите точный домен, домен с поддоменами либо IP-адрес или подсеть. Укажите действие и сохраните список. Если правила пересекаются, поставьте нужное выше.';

  @override
  String get documentationTrafficRulesCheckTitle =>
      'Узнать, какое правило сработает';

  @override
  String get documentationTrafficRulesCheckBody =>
      'Нажмите «Проверить маршрут» и введите адрес. Если результат отличается от ожидаемого, посмотрите, какое правило его выбрало, и проверьте порядок списка.';

  @override
  String get documentationRuleFilesTitle => 'Георесурсы и блокировка рекламы';

  @override
  String get documentationRuleFilesSummary =>
      'Как обновить наборы маршрутизации и фильтр доменов';

  @override
  String get documentationRuleFilesUpdateTitle => 'Обновить все георесурсы';

  @override
  String get documentationRuleFilesBody =>
      'В разделе «Файлы георесурсов» нажмите «Проверить версию», чтобы сравнить даты установленного набора и последнего релиза RunetFreedom. «Обновить все файлы» также обновит списки прямых сервисов, нейросетей и соцсетей.';

  @override
  String get documentationAdBlockTitle => 'Включить фильтр рекламы';

  @override
  String get documentationAdBlockBody =>
      'Откройте «Маршрутизация → Блокировка рекламы», скачайте фильтр и включите его. Он блокирует домены из списка. Реклама с того же домена, что и контент, может остаться.';

  @override
  String get documentationNetworkSummary =>
      'Разный сервер для Wi-Fi и мобильной сети на Android';

  @override
  String get documentationNetworkPickTitle => 'Выбрать сервер для каждой сети';

  @override
  String get documentationNetworkPickBody =>
      'В настройках откройте «Серверы по типу сети», включите переключение и назначьте серверы для Wi-Fi и мобильной сети. Включите «Запоминать ручной выбор», чтобы смена сервера сохранялась только для текущего типа сети.';

  @override
  String get documentationNetworkWifiTitle =>
      'Если Wi-Fi подключён без интернета';

  @override
  String get documentationNetworkWifiBody =>
      '«Исключения для Wi-Fi» позволяют использовать мобильную сеть, когда Wi-Fi автомобиля или точки доступа не даёт интернета. Переключение возможно, если мобильная сеть доступна.';

  @override
  String get documentationChecksTitle => 'Проверка соединения';

  @override
  String get documentationChecksSummary =>
      'Что показывает пинг и какие данные взять для диагностики';

  @override
  String get documentationChecksResultTitle =>
      'Сервер подключён, но сайт не открывается';

  @override
  String get documentationChecksResultBody =>
      'Нажмите значение задержки на главной, чтобы повторить проверку активного сервера. Замер обращается к одному тестовому адресу. Попробуйте нужный сайт на другом сервере и при необходимости проверьте маршрут адреса в настройках.';

  @override
  String get documentationDiagnosticsTitle => 'Что приложить к обращению';

  @override
  String get documentationDiagnosticsBody =>
      'Откройте «О приложении → Ресурсы и диагностика» и экспортируйте логи после сбоя. В файле уже будут версия клиента, данные об устройстве и тип сети. Перед отправкой проверьте содержимое и опишите, что произошло.';

  @override
  String get documentationDnsTitle => 'DNS и раздельная маршрутизация';

  @override
  String get documentationDnsSummary =>
      'Какие приложения идут через VPN и когда доступен FakeIP';

  @override
  String get documentationRoutingTitle => 'Выбрать приложения для туннеля';

  @override
  String get documentationRoutingBody =>
      'В «Раздельной маршрутизации» режим «Через VPN» включает в туннель только выбранные приложения. В режиме «Вне VPN» выбранные приложения идут напрямую. Правила трафика применяются внутри туннеля.';

  @override
  String get documentationFakeIpTitle => 'Когда отключить FakeIP';

  @override
  String get documentationFakeIpBody =>
      'FakeIP выдаёт приложению временный IP-адрес, чтобы VPN мог связать соединение с доменом. Режим доступен в VPN TUN при выключенной раздельной маршрутизации. Если после включения перестало открываться отдельное приложение, выключите FakeIP в DNS и попробуйте снова.';

  @override
  String get documentationBackupTitle => 'Копии и обновления';

  @override
  String get documentationBackupSummary =>
      'Что сохраняет экспорт и где проверить версию клиента';

  @override
  String get documentationBackupCopyTitle => 'Как сохранить профили';

  @override
  String get documentationBackupBody =>
      'Экспорт настроек сохраняет параметры клиента. Для переноса серверов экспортируйте профили отдельно. Файл профиля содержит VPN-ключи, поэтому используйте пароль, если будете хранить файл в облаке или пересылать его.';

  @override
  String get documentationUpdatesTitle => 'Где проверить обновление клиента';

  @override
  String get documentationUpdatesBody =>
      'Откройте «О приложении → Обновления», чтобы сравнить установленную версию с доступной в выбранном канале.';

  @override
  String get telegramChannelLabel => 'Телеграм-канал';

  @override
  String get legalTermsTitle => 'Пользовательское соглашение';

  @override
  String get legalPrivacyTitle => 'Политика конфиденциальности';

  @override
  String get legalTermsSummary =>
      'Правила ответственного использования и ограничения ответственности.';

  @override
  String get legalPrivacySummary =>
      'Что Etonify хранит локально и какие данные не собирает.';

  @override
  String get legalGateTitle => 'Отказ от ответственности';

  @override
  String get legalGateBody =>
      'Etonify не предоставляет VPN-серверы. Вы добавляете профили сами и отвечаете за их использование и сохранность ключей.\n\nПриложение работает «как есть». Доступность сторонних серверов и сетей не гарантируется. Соблюдайте законы своей страны и правила сервисов.\n\nПрофили, настройки и логи хранятся на устройстве. При сетевых запросах сторонние сервисы могут видеть ваш IP-адрес.';

  @override
  String get legalAcceptAction => 'Принять';

  @override
  String get legalAcceptHint =>
      'Нажимая «Принять», вы принимаете пользовательское соглашение и подтверждаете ознакомление с политикой конфиденциальности.';

  @override
  String get legalImportBlockedMessage =>
      'Примите соглашение и политику конфиденциальности перед импортом подписок.';

  @override
  String get legalTermsBody =>
      '# Пользовательское соглашение Etonify\n\n## Что делает приложение\n\nEtonify — VPN-клиент для Android. **Приложение не продаёт и не выдаёт VPN-серверы:** пользователь самостоятельно добавляет подписки, профили и серверы сторонних поставщиков.\n\n## Ответственность пользователя\n\nИспользуйте Etonify в соответствии с законами вашей страны и правилами сервисов, к которым подключаетесь. Запрещено использовать клиент для атак, мошенничества, распространения вредоносного ПО, травли и других незаконных действий.\n\n- Вы отвечаете за добавленные профили и сохранность ключей.\n- Условия работы сторонних VPN-провайдеров определяют сами провайдеры.\n- MeowTeam не контролирует содержимое подписок и трафик сторонних серверов.\n\n## Работа и обновления\n\nEtonify предоставляется **как есть**. Мы исправляем ошибки и улучшаем безопасность, но не можем гарантировать работу каждого сервера, маршрута, DNS-резолвера, оператора связи или модифицированной прошивки Android. Обновления устанавливаются только после действия пользователя и системного подтверждения Android.\n\n## Обратная связь\n\nВопросы по клиенту и документам, сообщения об ошибках и пожелания можно отправить разработчикам: **https://t.me/etonify?direct**.\n\nПродолжая, вы подтверждаете, что прочитали эти условия и принимаете ответственность за использование клиента.';

  @override
  String get legalPrivacyBody =>
      '# Политика конфиденциальности Etonify\n\n## Коротко\n\nВ Etonify **нет рекламы, аналитических SDK и скрытого трекинга**. MeowTeam не продаёт пользовательские данные и не получает ваши VPN-ключи автоматически.\n\n## Что хранится на устройстве\n\nЛокально сохраняются подписки, профили, выбранные серверы, настройки, диагностические логи и скачанные пользователем файлы правил. Резервная копия или экспорт могут содержать ключи доступа — храните такие файлы приватно.\n\n## Когда приложение обращается в сеть\n\n- При импорте и обновлении подписки запрос отправляется по указанному пользователем адресу. Владелец этого сервера видит обычные данные сетевого запроса, включая IP-адрес.\n- Проверка обновлений клиента и правил обращается к GitHub и указанным в интерфейсе источникам.\n- Тест скорости выполняется по вашей команде. Клиент передаёт тестовые данные серверам Apple через выбранный прокси. Результаты хранятся на устройстве. Их можно удалить на экране теста.\n- HWID отправляется подписочному сервису только для профилей, где пользователь разрешил эту функцию.\n\n## Разрешения Android\n\n- **VPN service** создаёт системный VPN-туннель.\n- **QUERY_ALL_PACKAGES** используется только для показа установленных приложений в раздельной маршрутизации. Список приложений не отправляется MeowTeam.\n- **Камера** используется только для сканирования QR-кодов.\n- **Уведомления** показывают состояние VPN-сервиса.\n- **Установка APK** используется только для обновления, которое подтвердил пользователь. Android отдельно показывает системное окно установки.\n\n## Логи и обращения\n\nЛоги хранятся на устройстве. Начиная с версии 0.4.1, при экспорте Android добавляет время экспорта, версии приложения и ядра, производителя и модель устройства, версию Android, архитектуру, тип сети и состояние VPN. Файл может содержать отчёты о сбое или нехватке памяти, а также технические сведения из журнала. Etonify сохраняет файл по вашему запросу. Он отправляется получателю, только если вы сами им поделитесь. Перед отправкой проверьте содержимое. Данные, добровольно отправленные в Telegram, обрабатываются по правилам Telegram.\n\nВопросы о конфиденциальности можно отправить напрямую разработчикам: **https://t.me/etonify?direct**.';

  @override
  String get coreVersionLabel => 'Версия ядра';

  @override
  String get debugMenuTitle => 'Отладка';

  @override
  String get debugMenuSubtitle =>
      'Скрытый раздел для отладки и служебных действий.';

  @override
  String get debugNetworkHeartbeatTitle => 'Проверка сети';

  @override
  String debugNetworkHeartbeatSubtitle(int seconds) {
    return 'Повторно выбирает сеть по умолчанию, если Android пропустил событие смены сети. Текущий интервал: $seconds с. Применится при следующем запуске VPN.';
  }

  @override
  String get debugWakeLockTitle => 'Не давать процессору засыпать';

  @override
  String get debugWakeLockSubtitle =>
      'Не даёт Android переводить процессор в сон во время работы VPN. Может увеличить расход батареи и нагрев, поэтому по умолчанию выключено.';

  @override
  String get debugRecordSnapshot => 'Записать снимок производительности';

  @override
  String get debugSnapshotDone => 'Снимок производительности добавлен в логи';

  @override
  String get debugRuntimeMeasurementTitle => 'Измерение работы в фоне';

  @override
  String get debugRuntimeMeasurementSubtitle =>
      'Раз в 5 секунд измеряет CPU, память, задачи ядра, соединения и трафик VPN. Работает только после запуска и не меняет маршрутизацию VPN.';

  @override
  String debugRuntimeMeasurementDuration(String duration) {
    return 'Длительность: $duration';
  }

  @override
  String debugRuntimeMeasurementProgress(String elapsed, String duration) {
    return 'Идёт: $elapsed из $duration';
  }

  @override
  String get debugRuntimeMeasurementStart => 'Запустить измерение';

  @override
  String get debugRuntimeMeasurementStop => 'Остановить измерение';

  @override
  String get debugRuntimeMeasurementSave => 'Сохранить отчёт';

  @override
  String get debugRuntimeMeasurementIdle => 'Готово к измерению';

  @override
  String get debugRuntimeMeasurementCompleted => 'Измерение завершено';

  @override
  String get debugRuntimeMeasurementStopped => 'Измерение остановлено';

  @override
  String get debugRuntimeMeasurementCollecting => 'Собираем данные…';

  @override
  String get debugRuntimeMeasurementHealthy =>
      'За время измерения аномального роста ресурсов не найдено.';

  @override
  String get debugRuntimeMeasurementHighCpu =>
      'Высокая нагрузка на процессор при небольшом трафике VPN. Вероятна фоновая работа системной части или ядра.';

  @override
  String get debugRuntimeMeasurementGoroutineGrowth =>
      'Во время измерения выросло количество задач ядра.';

  @override
  String get debugRuntimeMeasurementMemoryGrowth =>
      'Память процесса заметно выросла во время измерения.';

  @override
  String get debugRuntimeMeasurementConnectionChurn =>
      'При низком трафике было много соединений ядра.';

  @override
  String get debugRuntimeMeasurementUnavailable =>
      'Пока недостаточно данных для оценки.';

  @override
  String get debugRuntimeMeasurementSaved =>
      'Отчёт измерения готов к сохранению';

  @override
  String get teamDeveloperDdosxdRole => 'Ядро, сеть и собственные протоколы';

  @override
  String get teamDeveloperYamixdevRole => 'Клиент Etonify и выпуск обновлений';

  @override
  String get teamDeveloperVerificationInfo => 'Участник проекта Etonify.';

  @override
  String get languageSettingTitle => 'Язык';

  @override
  String get themeSettingTitle => 'Тема';

  @override
  String get accentColorTitle => 'Акцент';

  @override
  String get appearanceTitle => 'Оформление';

  @override
  String get languageSystem => 'Системный';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageRussian => 'Русский';

  @override
  String get themeSystem => 'Системная';

  @override
  String get themeLight => 'Светлая';

  @override
  String get themeDark => 'Тёмная';

  @override
  String get themeAmoled => 'AMOLED';

  @override
  String get diagnosticsTitle => 'Ресурсы и диагностика';

  @override
  String get diagnosticsSubtitle => 'Память, состояние ядра и диагностика.';

  @override
  String get aboutResourcesTitle => 'Ресурсы';

  @override
  String get aboutResourcesSubtitle =>
      'Снимок состояния Android и ядра по запросу. Нагрузка на процессор измеряется в течение одной секунды.';

  @override
  String get aboutResourcesPssTitle => 'Память процесса';

  @override
  String get aboutResourcesPssSubtitle =>
      'PSS — основная оценка памяти с учётом доли общих страниц. RSS показывает все страницы в RAM, Private Dirty — принадлежащие только процессу изменённые страницы, Swap PSS — долю памяти в swap. Эти значения нельзя складывать.';

  @override
  String get aboutResourcePss => 'Всего PSS';

  @override
  String get aboutResourceRss => 'Всего RSS';

  @override
  String get aboutResourceSwapPss => 'Swap PSS';

  @override
  String get aboutResourcePrivateDirty => 'Private Dirty';

  @override
  String get aboutResourceNativePss => 'Нативный PSS';

  @override
  String get aboutResourceDalvikPss => 'Android VM PSS';

  @override
  String get aboutResourceOtherPss => 'Прочий PSS';

  @override
  String get aboutResourceGraphicsPss => 'Графика PSS';

  @override
  String get aboutResourceCodePss => 'Код PSS';

  @override
  String get aboutResourceStackPss => 'Стек PSS';

  @override
  String get aboutResourcesRuntimeTitle => 'Клиент и ядро';

  @override
  String get aboutResourceNativeHeap => 'Нативная куча';

  @override
  String get aboutResourceJavaHeap => 'Куча Java';

  @override
  String get aboutResourceCoreMemory => 'RSS процесса по данным ядра';

  @override
  String get aboutResourceFlutterImageCache => 'Кэш изображений Flutter';

  @override
  String get aboutResourceCoreGoroutines => 'Горутины ядра';

  @override
  String get aboutResourceCoreConnections => 'Соединения ядра (вход. / исход.)';

  @override
  String get aboutResourcesSystemTitle => 'Система';

  @override
  String get aboutResourceProcessCpu => 'CPU процесса, все ядра';

  @override
  String get aboutResourceSystemMemory => 'Свободная RAM системы';

  @override
  String get aboutResourceBatteryTemp => 'Температура батареи';

  @override
  String get updatesTitle => 'Обновления';

  @override
  String get updatesSubtitle => 'Проверить новую версию и установить её.';

  @override
  String get updatesChecking => 'Проверка обновлений…';

  @override
  String get updatesCheckAction => 'Проверить';

  @override
  String get updatesChannelMenuAction => 'Канал обновлений';

  @override
  String get updatesChannelTitle => 'Канал обновлений';

  @override
  String get updatesChannelStable => 'Stable';

  @override
  String get updatesChannelStableSubtitle =>
      'Стабильные версии для повседневного использования.';

  @override
  String get updatesChannelBeta => 'Beta';

  @override
  String get updatesChannelBetaSubtitle =>
      'Тестовые alpha-, beta- и RC-версии из GitHub Pre-release.';

  @override
  String get updatesChannelBetaWarning =>
      'Тестовые версии могут содержать ошибки. Вернуться на Stable можно, когда стабильная сборка станет новее установленной.';

  @override
  String get updatesPrereleaseVersionTooltip => 'Тестовая версия';

  @override
  String get updatesRetryAction => 'Повторить';

  @override
  String get updatesUnsupportedAndroidTitle => 'Обновление не поддерживается';

  @override
  String updatesUnsupportedAndroidSubtitle(String version, int minSdk) {
    return 'Версия $version требует Android SDK $minSdk или новее. Для этого устройства останется доступна последняя совместимая версия.';
  }

  @override
  String get updatesDownloadAction => 'Скачать обновление';

  @override
  String get updatesLaterAction => 'Позже';

  @override
  String get updatesUniversalApk => 'Универсальный';

  @override
  String get updatesPackageArm64 => 'ARMv8 (64 бита)';

  @override
  String get updatesPackageArm32 => 'ARMv7 (32 бита)';

  @override
  String get updatesPackageAndroid => 'Для Android';

  @override
  String get updatesPackageHelp => 'О пакете обновления';

  @override
  String get updatesPackageArm64Help =>
      'Для устройств с 64-битным процессором ARM.';

  @override
  String get updatesPackageArm32Help =>
      'Для устройств с 32-битным процессором ARM.';

  @override
  String get updatesPackageX64Help =>
      'Для устройств и эмуляторов с 64-битным процессором x86.';

  @override
  String get updatesPackageUniversalHelp =>
      'Включает несколько архитектур и подходит большему числу устройств. Такой файл обычно больше.';

  @override
  String get updatesPackageAndroidHelp =>
      'Android проверит, можно ли установить этот пакет на вашем устройстве.';

  @override
  String get updatesEtonifyTitle => 'Обновление Etonify';

  @override
  String get updatesCancelDownload => 'Отменить скачивание';

  @override
  String get updatesCancellingDownload => 'Отменяем скачивание…';

  @override
  String get updatesInstallAction => 'Установить обновление';

  @override
  String get updatesUpdateNow => 'Обновить сейчас';

  @override
  String get updatesDownloadWarning =>
      'Не закрывайте Etonify до завершения загрузки.';

  @override
  String get updatesOpeningInstaller => 'Открываем системный установщик…';

  @override
  String get updatesInstallPermissionHint =>
      'Разрешите установку приложений из Etonify, затем снова нажмите «Установить обновление».';

  @override
  String get updatesInstallPermissionTitle => 'Нужно разрешение';

  @override
  String get updatesInstallPermissionMessage =>
      'Разрешите Etonify установку приложений в настройках Android, затем вернитесь сюда.';

  @override
  String get updatesInstallPermissionOpen => 'Открыть настройки';

  @override
  String get updatesInstallPermissionGranted =>
      'Разрешение на установку APK включено.';

  @override
  String get updatesInstallModeTitle => 'Установка обновлений';

  @override
  String get updatesInstallModeAsk => 'Спрашивать каждый раз';

  @override
  String get updatesInstallModeAskSubtitle =>
      'Выбирайте, открывать ли установщик после загрузки.';

  @override
  String get updatesInstallModeManual => 'Вручную';

  @override
  String get updatesInstallModeManualSubtitle =>
      'Скачать сейчас, установить позже.';

  @override
  String get updatesInstallModeAuto => 'Автоматически';

  @override
  String get updatesInstallModeAutoSubtitle =>
      'Открыть установщик Android после загрузки.';

  @override
  String get updatesInstallMethodTitle => 'Как установить обновление?';

  @override
  String get updatesInstallMethodManualTitle => 'Только скачать';

  @override
  String get updatesInstallMethodManualSubtitle =>
      'Установить обновление можно позже с этого экрана.';

  @override
  String get updatesInstallMethodAutoTitle => 'Скачать и установить';

  @override
  String get updatesInstallMethodAutoSubtitle =>
      'После загрузки откроется установщик Android.';

  @override
  String get updatesInstallMethodRemember => 'Запомнить выбор';

  @override
  String get updatesApkVerificationTitle => 'Проверка APK';

  @override
  String get updatesApkVerificationVerified => 'SHA-256 совпадает';

  @override
  String get updatesApkVerificationUnavailable => 'SHA-256 не указан в релизе';

  @override
  String get updatesApkVerificationFailed => 'SHA-256 не совпадает';

  @override
  String get updatesDownloadedFileMissing =>
      'Файл обновления не найден. Скачайте APK заново.';

  @override
  String get updatesDeleteCachedApkAction => 'Удалить установочный APK';

  @override
  String get updatesDeleteCachedApkTitle => 'Удалить установочный APK?';

  @override
  String updatesDeleteCachedApkMessage(Object version) {
    return 'Будет удалён скачанный APK обновления $version и старые временные APK-файлы Etonify из кэша приложения.';
  }

  @override
  String updatesDeleteCachedApkDone(int count) {
    return 'Кэш обновлений очищен. Удалено файлов: $count.';
  }

  @override
  String get updatesUpToDateTitle => 'Etonify обновлён';

  @override
  String updatesUpToDateSubtitle(String version) {
    return 'Установленная версия: $version';
  }

  @override
  String get updatesCurrentVersionNewerTitle => 'Установленная версия новее';

  @override
  String updatesCurrentVersionNewerSubtitle(
    String currentVersion,
    String channelVersion,
  ) {
    return 'Установлена $currentVersion. В выбранном канале доступна $channelVersion; обновление не требуется.';
  }

  @override
  String get updatesNoChannelReleaseTitle => 'В этом канале пока нет версий';

  @override
  String get updatesNoBetaReleaseSubtitle =>
      'На GitHub пока нет опубликованных Pre-release версий Etonify.';

  @override
  String get updatesNoStableReleaseSubtitle =>
      'На GitHub пока нет опубликованной стабильной версии Etonify.';

  @override
  String get updatesAvailableTitle => 'Доступно обновление';

  @override
  String get updatesAvailableSnack => 'Доступно обновление клиента';

  @override
  String updatesAvailableSnackVersion(Object version) {
    return 'Доступно обновление клиента $version';
  }

  @override
  String get updatesOpenAction => 'Открыть';

  @override
  String get updatesDownloadingTitle => 'Скачиваем обновление';

  @override
  String get updatesStageWaitingForNetwork => 'Ожидаем сеть…';

  @override
  String get updatesStageCleaning => 'Очищаем старые файлы…';

  @override
  String get updatesStageVerifying => 'Проверяем APK и подпись…';

  @override
  String get updatesDownloadedTitle => 'Обновление скачано';

  @override
  String get updatesDownloadedSubtitle =>
      'Подтвердите обновление в установщике Android.';

  @override
  String get updatesErrorTitle => 'Не удалось проверить обновления';

  @override
  String get updatesErrorSubtitle =>
      'Если GitHub заблокирован в этой сети, Etonify попробует снова завтра.';

  @override
  String get updatesCurrentVersion => 'Текущая версия';

  @override
  String get updatesLatestVersion => 'Новая версия';

  @override
  String get updatesAsset => 'Пакет обновления';

  @override
  String updatesLastChecked(String time) {
    return 'Проверено: $time';
  }

  @override
  String get updatesReleaseNotesTitle => 'Что нового';

  @override
  String get changelogCheckUpdates => 'Проверить обновления';

  @override
  String get changelogOpenUpdates => 'Открыть обновления';

  @override
  String get updatesNoReleaseNotes => 'В релизе нет описания изменений.';

  @override
  String updatesProgressBytes(String downloaded, String total) {
    return '$downloaded / $total';
  }

  @override
  String updatesProgressSpeedEta(String speed, String eta) {
    return '$speed/с · осталось $eta';
  }

  @override
  String updatesEtaSeconds(int seconds) {
    return '$seconds с';
  }

  @override
  String updatesEtaMinutes(int minutes, int seconds) {
    return '$minutes мин $seconds с';
  }

  @override
  String get updatesUnknownSize => 'Размер неизвестен';

  @override
  String get appVersionLabel => 'Версия приложения';

  @override
  String get currentProfileLabel => 'Текущий профиль';

  @override
  String get selectedProxyLabel => 'Выбранный прокси';

  @override
  String get onboardingStatusLabel => 'Стартовый экран';

  @override
  String get onboardingSeen => 'Завершён';

  @override
  String get showOnboardingAgain => 'Показать стартовый экран снова';

  @override
  String get settingsFootnote =>
      'Эти настройки хранятся только на этом устройстве.';

  @override
  String get connected => 'Подключено';

  @override
  String get tapToConnect => 'Нажмите для подключения';

  @override
  String get resolvingIp => 'Определяем IP…';

  @override
  String get millisecondsUnit => ' мс';

  @override
  String get refreshLatency => 'Обновить задержку';

  @override
  String get checkingLatency => 'Проверка задержки';

  @override
  String get checkingLatencyShort => 'Проверка…';

  @override
  String get openTrafficDashboard => 'Открыть мониторинг трафика';

  @override
  String get refreshActiveSubscription => 'Обновить текущую подписку';

  @override
  String get refreshActiveSubscriptionUnavailable =>
      'Ручной импорт нельзя обновить';

  @override
  String activeSubscriptionRefreshComplete(String name) {
    return '$name обновлена';
  }

  @override
  String get trafficDashboardTitle => 'Мониторинг трафика';

  @override
  String get serverNetworkTitle => 'Сервер и сеть';

  @override
  String get serverNetworkExitIp => 'Выходной IP VPN';

  @override
  String get serverNetworkEndpoint => 'Адрес сервера';

  @override
  String get serverNetworkPort => 'Порт';

  @override
  String get serverNetworkProtocol => 'Протокол';

  @override
  String get serverNetworkTransport => 'Транспорт';

  @override
  String get serverNetworkSecurity => 'Защита';

  @override
  String get serverNetworkOrganization => 'ISP / организация сети';

  @override
  String get serverNetworkCountry => 'Расположение IP';

  @override
  String get serverNetworkCity => 'Город';

  @override
  String get serverNetworkTimezone => 'Часовой пояс';

  @override
  String get serverNetworkPrefix => 'Подсеть';

  @override
  String get serverNetworkRefresh => 'Обновить сведения о сети';

  @override
  String get serverNetworkError =>
      'Сведения о сети недоступны. На работу VPN это не влияет.';

  @override
  String get serverNetworkSource =>
      'Данные об IP: ip.guide. При открытии подробностей выходной IP передаётся этому сервису. Геолокация приблизительная.';

  @override
  String get serverNetworkPending => 'Ожидаем подтверждённый выходной IP VPN';

  @override
  String get trafficDashboardSubtitle =>
      'Скорость, трафик за сессию и данные подключения';

  @override
  String get trafficDashboardDownload => 'Загрузка';

  @override
  String get trafficDashboardUpload => 'Отдача';

  @override
  String get trafficDashboardSessionTraffic => 'Трафик сессии';

  @override
  String get trafficDashboardConnectedFor => 'Время работы';

  @override
  String get trafficDashboardGraphTitle => 'Скорость сети';

  @override
  String trafficDashboardGraphMax(String speed) {
    return 'Пик $speed';
  }

  @override
  String get trafficDashboardNoSamples => 'Ждём данные трафика';

  @override
  String get trafficDashboardConnectionState => 'Подключение';

  @override
  String get trafficDashboardCurrentProfile => 'Профиль';

  @override
  String get trafficDashboardActiveProxy => 'Прокси';

  @override
  String get trafficDashboardServerIp => 'IP сервера';

  @override
  String get trafficDashboardPublicIp => 'Внешний IP';

  @override
  String get trafficDashboardPublicIpHint =>
      'Внешний адрес текущего подключения';

  @override
  String get trafficDashboardPublicIpRefresh => 'Обновить внешний IP';

  @override
  String get trafficDashboardPublicIpError =>
      'Не удалось обновить IP. Попробуйте ещё раз.';

  @override
  String get trafficDashboardPublicIpCooldown =>
      'Обновление доступно раз в 4 секунды';

  @override
  String get trafficDashboardDownloadTotal => 'Скачано';

  @override
  String get trafficDashboardUploadTotal => 'Отдано';

  @override
  String get trafficDashboardStateConnected => 'Подключено';

  @override
  String get trafficDashboardStateConnecting => 'Подключаемся';

  @override
  String get trafficDashboardStateDisconnected => 'Отключено';

  @override
  String trafficDashboardUptimeHours(int hours, int minutes) {
    return '$hours ч $minutes мин';
  }

  @override
  String trafficDashboardUptimeMinutes(int minutes, int seconds) {
    return '$minutes мин $seconds с';
  }

  @override
  String trafficDashboardUptimeSeconds(int seconds) {
    return '$seconds с';
  }

  @override
  String get notAvailableShort => 'н/д';

  @override
  String daysLeft(int days) {
    return 'Осталось $days дн.';
  }

  @override
  String get daysLeftUnlimited => 'Осталось ∞ дн.';

  @override
  String get unlimitedTraffic => 'Безлимит';

  @override
  String get unlimitedSymbol => '∞';

  @override
  String get welcomeGreeting => 'Привет';

  @override
  String get welcomeTitlePrefix => 'Добро пожаловать в';

  @override
  String get welcomeSubtitle => 'Быстрый Android VPN-клиент';

  @override
  String get welcomeTapHint => 'нажмите, чтобы продолжить';

  @override
  String get hapticTitle => 'Вибрация';

  @override
  String get hapticSubtitle => 'Лёгкая вибрация для важных действий';

  @override
  String get statusNotificationTitle => 'Статус в уведомлении';

  @override
  String get statusNotificationSubtitle =>
      'Показывает выбранный сервер, скорость и пинг при активном VPN.';

  @override
  String get notificationSettingsTitle => 'Уведомление VPN';

  @override
  String get notificationSettingsSubtitle =>
      'Сервер, трафик, пинг и частота обновления.';

  @override
  String get notificationTrafficDisplayTitle => 'Что показывать в уведомлении';

  @override
  String get notificationTrafficDisplaySubtitle =>
      'Скорость, общий объём или оба значения.';

  @override
  String get notificationTrafficDisplaySpeed => 'Текущая скорость';

  @override
  String get notificationTrafficDisplayTotal => 'Всего передано';

  @override
  String get notificationTrafficDisplayBoth => 'Скорость и общий объём';

  @override
  String get notificationTrafficTotalLabel => 'Всего трафика';

  @override
  String get notificationTrafficRefreshTitle => 'Обновление трафика';

  @override
  String get notificationTrafficRefreshSubtitle =>
      'Как часто обновлять данные в уведомлении.';

  @override
  String notificationTrafficRefreshSeconds(int seconds) {
    return '$seconds с';
  }

  @override
  String get notificationConnected => 'VPN подключён';

  @override
  String get notificationPingChecking => '...';

  @override
  String get notificationPingUnavailable => 'Пинг недоступен';

  @override
  String get notificationRefreshPingAction => 'Проверить пинг';

  @override
  String get notificationStopAction => 'Остановить';

  @override
  String get hideServerIpTitle => 'Скрывать IP сервера';

  @override
  String get hideServerIpSubtitle => 'Маскирует последние два октета IP-адреса';

  @override
  String get memoryLimitTitle => 'Мягкий лимит памяти ядра';

  @override
  String get memoryLimitEnabledSubtitle =>
      'Необязательный адаптивный лимит памяти Go-части sing-box. Значение применяется сразу и не ограничивает память всего приложения.';

  @override
  String get memoryLimitDisabledSubtitle =>
      'Выключено. Go-часть sing-box управляет памятью без заданного Etonify лимита и может удерживать больше RAM. Вступит в силу после перезапуска приложения.';

  @override
  String get memoryLimitDisableWarningTitle => 'Выключить мягкий лимит ядра?';

  @override
  String get memoryLimitDisableWarningMessage =>
      'Без мягкого лимита Go-часть sing-box может дольше удерживать свободную память. Это не меняет лимиты Flutter или Android и не влияет на автоматическое завершение приложения системой. Изменение вступит в силу после перезапуска Etonify.';

  @override
  String get memoryLimitDisableConfirm => 'Выключить';

  @override
  String get enableInboundTitle => 'Включить';

  @override
  String get vpnInDescription =>
      'VPN TUN создаёт системное VPN-подключение Android для трафика устройства. Правила маршрутизации определяют, что идёт через прокси, а что — напрямую.';

  @override
  String get vpnInboundEnabledSubtitle =>
      'Создаёт системный VPN-туннель для трафика устройства';

  @override
  String get inboundNoneEnabled =>
      'Выберите VPN или локальный прокси перед запуском.';

  @override
  String get mtuTitle => 'MTU';

  @override
  String get mtuSubtitle => 'Размер пакета TUN-интерфейса';

  @override
  String get mtuInputRange => 'Введите значение от 1280 до 9000.';

  @override
  String get mtuInvalidValue => 'Укажите значение от 1280 до 9000.';

  @override
  String get strictRouteTitle => 'Не допускать обход VPN';

  @override
  String get strictRouteSubtitle =>
      'Жёстко направляет трафик через VPN и снижает шанс утечек мимо туннеля';

  @override
  String get tunImplementationTitle => 'Сетевой стек TUN';

  @override
  String get tunImplementationSubtitle =>
      'Определяет, как клиент обрабатывает TCP- и UDP-трафик внутри VPN';

  @override
  String get tunImplementationNative => 'sing-tun (рекомендуется)';

  @override
  String get tunImplementationNativeSubtitle =>
      'Встроенный сетевой стек для обработки VPN-трафика.';

  @override
  String get tunImplementationSystem => 'Системный (System)';

  @override
  String get tunImplementationSystemSubtitle =>
      'TCP и UDP обрабатывает сетевой стек Android. Совместимость зависит от устройства и прошивки.';

  @override
  String get vpnEnableIpv6Title => 'Поддержка IPv6';

  @override
  String get vpnEnableIpv6Subtitle =>
      'Маршрутизировать IPv6 через TUN. Отключите, если у провайдера или прокси не работает IPv6.';

  @override
  String get proxyInDescription =>
      'Локальный HTTP/SOCKS-прокси для приложений и устройств, где адрес прокси указан вручную. Это не системный VPN Android.';

  @override
  String get proxyInboundEnabledSubtitle =>
      'Запускает локальный HTTP/SOCKS-прокси для приложений и устройств';

  @override
  String get allowLanConnectionsTitle =>
      'Разрешить соединения из локальной сети';

  @override
  String get allowLanConnectionsSubtitle =>
      'Разрешает подключения из локальной сети; без этого доступен только телефон';

  @override
  String get portTitle => 'Порт';

  @override
  String get proxyPortSubtitle => 'Порт локального HTTP/SOCKS-прокси';

  @override
  String get connectionModeTitle => 'Режим подключения';

  @override
  String get connectionModeSubtitle =>
      'VPN охватывает трафик устройства. Локальный прокси работает только там, где его адрес указан вручную.';

  @override
  String get connectionModeVpn => 'VPN';

  @override
  String get connectionModeVpnSubtitle =>
      'Системный Android VPN для всего трафика телефона';

  @override
  String get connectionModeProxy => 'Прокси';

  @override
  String get connectionModeProxySubtitle =>
      'Локальный HTTP/SOCKS без системного VPN';

  @override
  String connectionModeActiveStatus(String mode) {
    return 'Активно: $mode';
  }

  @override
  String get connectionModeVpnStatusName => 'VPN TUN';

  @override
  String get connectionModeProxyStatusName => 'Прокси';

  @override
  String get advancedTunTitle => 'Расширенные параметры TUN';

  @override
  String get advancedTunSubtitle =>
      'MTU, защита маршрутов и реализация сетевого стека';

  @override
  String get localProxyTitle => 'Локальный прокси';

  @override
  String get localProxySubtitle =>
      'Дополнительный HTTP/SOCKS-вход для ручной настройки приложений';

  @override
  String get localProxySettingsSubtitle => 'Адрес, порт и данные доступа';

  @override
  String get lanProxySecurityTitle => 'Доступ защищён';

  @override
  String get lanProxySecuritySubtitle =>
      'Для подключений из локальной сети нужны логин и пароль. Авторизация ограничивает доступ, но не шифрует локальную сеть.';

  @override
  String get proxyUsernameTitle => 'Логин';

  @override
  String get proxyUsernameSubtitle =>
      'От 1 до 64 символов, без пробелов и двоеточия';

  @override
  String get proxyPasswordTitle => 'Пароль';

  @override
  String get regenerateProxyPasswordTitle => 'Сменить пароль';

  @override
  String get copyProxyCredentialsTitle => 'Копировать данные подключения';

  @override
  String get proxyCredentialsCopied => 'Данные прокси скопированы';

  @override
  String get proxyEndpointTitle => 'Адрес';

  @override
  String get proxyLanAddressHint => 'IP телефона';

  @override
  String get dnsUsePresetTitle => 'Использовать готовую настройку';

  @override
  String get dnsResolverTitle => 'DNS-сервер';

  @override
  String get dnsResolverHelpTooltip => 'Для чего нужен этот DNS-сервер?';

  @override
  String get dnsDirectResolverHelp =>
      'Находит IP-адреса сайтов, к которым приложение подключается напрямую. По умолчанию эти DNS-запросы тоже идут напрямую.';

  @override
  String get dnsProxyResolverHelp =>
      'Находит IP-адреса сайтов, которые открываются через прокси. Запросы идут через выбранный прокси.';

  @override
  String get dnsDirectPresetSubtitle => 'По умолчанию Яндекс DNS';

  @override
  String get dnsYandexPreset => 'Яндекс DNS';

  @override
  String get dnsYandexDohPreset => 'Яндекс DoH';

  @override
  String get dnsDirectResolverSubtitle => 'DNS для прямых запросов без прокси';

  @override
  String get dnsProxyPresetSubtitle =>
      'Рекомендуется https://dns.cloudflare.com/dns-query';

  @override
  String get dnsProxyResolverSubtitle => 'DNS для запросов через прокси';

  @override
  String get dnsResolverTypeTitle => 'Вариант резолвера';

  @override
  String get dnsPresetDevice => 'Сеть устройства';

  @override
  String get dnsPresetCustom => 'Вручную';

  @override
  String get dnsPresetDeviceSubtitle =>
      'Использовать DNS текущей Android-сети.';

  @override
  String get dnsPresetCustomSubtitle =>
      'Введите IP-адрес или имя хоста. По умолчанию используется UDP; также доступны tcp://, tls:// и https://.';

  @override
  String get dnsPresetUdpSubtitle =>
      'Обычный DNS через UDP: быстро, но без шифрования.';

  @override
  String get dnsPresetTcpSubtitle =>
      'Обычный DNS через TCP: иногда стабильнее, но без шифрования.';

  @override
  String get dnsPresetTlsSubtitle =>
      'DNS через TLS: шифрованное соединение на порту 853.';

  @override
  String get dnsPresetHttpsSubtitle =>
      'DNS через HTTPS: шифрованные запросы, которые можно отправлять через прокси.';

  @override
  String get dnsProtectionTitle => 'Защита';

  @override
  String get dnsSecureOnlyTitle => 'Только шифрованный DNS';

  @override
  String get dnsSecureOnlySubtitle =>
      'Запросы трафика идут по DoH или DoT. Обычные серверы заменятся шифрованными. Для поиска адресов серверов может использоваться системный DNS.';

  @override
  String get dnsDirectThroughProxyTitle =>
      'Отправлять прямые DNS-запросы через прокси';

  @override
  String get dnsDirectThroughProxySubtitle =>
      'Если выбран прокси, через него идут запросы к указанному прямому DNS. Сайты открываются напрямую.';

  @override
  String get dnsSharedProxyPreset => 'Как для трафика через прокси';

  @override
  String get dnsSharedProxyDescription =>
      'Прямые сайты используют тот же DNS-сервер, что и трафик через прокси. Сами сайты открываются напрямую.';

  @override
  String get dnsSystemProxyUnavailable =>
      'Системный DNS нельзя направить через прокси. Выберите другой DNS-сервер, чтобы включить эту опцию.';

  @override
  String get urlTestUrlTitle => 'Адрес проверки';

  @override
  String get urlTestUrlSubtitle =>
      'Если подписка задаёт свой адрес, используется он';

  @override
  String get urlTestIntervalTitle => 'Интервал проверки, сек.';

  @override
  String get urlTestIntervalCompactTitle => 'Интервал проверки';

  @override
  String get urlTestIntervalSubtitle =>
      'Частота проверки прокси для автоматического выбора';

  @override
  String get urlTestTimeoutTitle => 'Таймаут проверки, сек.';

  @override
  String get urlTestTimeoutCompactTitle => 'Таймаут проверки';

  @override
  String get urlTestTimeoutSubtitle =>
      'Сколько ждать ответа от одного прокси перед ошибкой';

  @override
  String get urlTestConcurrencyTitle => 'Одновременные проверки';

  @override
  String get urlTestConcurrencySubtitle =>
      'Сколько серверов URLTest проверяет одновременно';

  @override
  String get urlTestSingleRetestTitle => 'Быстрая перепроверка, сек.';

  @override
  String get urlTestSingleRetestCompactTitle => 'Быстрая перепроверка';

  @override
  String get urlTestSingleRetestSubtitle =>
      'Через сколько сделать одну быструю перепроверку после сбоя прокси';

  @override
  String get locationLookupTitle => 'Локации';

  @override
  String get locationLookupSubtitle => 'IP и страна через сами прокси';

  @override
  String get locationLookupLimitTitle => 'Проверять лучших прокси';

  @override
  String get locationLookupLimitSubtitle =>
      'После URLTest приложение определит внешний IP и страну у указанного количества самых быстрых серверов';

  @override
  String get locationLookupTimeoutTitle => 'Таймаут запроса';

  @override
  String get locationLookupTimeoutSubtitle =>
      'Сколько ждать внешний IP и страну для одного сервера';

  @override
  String get locationLookupConcurrencyTitle => 'Параллельные запросы';

  @override
  String get locationLookupConcurrencySubtitle =>
      'Сколько запросов локации можно выполнять одновременно';

  @override
  String settingsSecondsShort(int seconds) {
    return '$seconds сек.';
  }

  @override
  String get serverRequestTitle => 'Запрос к серверу';

  @override
  String get sendHwidTitle => 'Отправлять HWID';

  @override
  String get sendHwidSubtitle => 'Нужно некоторым Happ-подпискам';

  @override
  String get sendHwidGlobalEnabledSubtitle =>
      'HWID отправляется по общему разрешению для провайдеров. Выключение здесь не отменяет общую настройку.';

  @override
  String get useCustomHwidTitle => 'Задать свой HWID';

  @override
  String get useCustomHwidSubtitle => 'Вместо HWID этого устройства';

  @override
  String get customUserAgentTitle => 'Свой User-Agent';

  @override
  String get customUserAgentSubtitle =>
      'Заменяет стандартный User-Agent Etonify для этой подписки';

  @override
  String get customHwidTitle => 'Свой HWID';

  @override
  String get customHwidSubtitle =>
      'Оставьте пустым, чтобы использовать HWID устройства';

  @override
  String get customRequestHeadersTitle => 'Свои заголовки';

  @override
  String get customRequestHeadersSubtitle =>
      'По одному заголовку на строку в формате Header: value';

  @override
  String get hwidTitle => 'HWID';

  @override
  String get hwidSubtitle =>
      'Идентификатор устройства, который используют некоторые провайдеры подписок';

  @override
  String get hwidValueTitle => 'Ваш HWID';

  @override
  String get coreStartFailedTitle => 'Не удалось запустить ядро';

  @override
  String coreStartFailedMessage(String message) {
    return 'Не удалось запустить sing-box.\n\n$message';
  }

  @override
  String get vpnStopFailed =>
      'VPN не удалось полностью выключить. Откройте логи и повторите попытку.';

  @override
  String get clearLogsTitle => 'Очистить журнал приложения';

  @override
  String get logsFilterTitle => 'Фильтр';

  @override
  String get logsFilterAll => 'Все';

  @override
  String get singBoxLogLevelTitle => 'Уровень логов sing-box';

  @override
  String get logLevelTrace => 'Trace';

  @override
  String get logLevelDebug => 'Debug';

  @override
  String get logLevelInfo => 'Info';

  @override
  String get logLevelWarning => 'Warning';

  @override
  String get logLevelError => 'Error';

  @override
  String get noLogsTitle => 'Логов пока нет';

  @override
  String get logsNoMatches => 'Записей этого уровня пока нет';

  @override
  String get logsExportTitle => 'Экспорт логов';

  @override
  String get logsExportPrivacyTitle => 'Политика конфиденциальности обновилась';

  @override
  String get logsExportDescription =>
      'В отчёт добавляются версии Etonify и ядра, модель устройства, версия Android, тип сети и состояние VPN. Etonify сохраняет отчёт по вашему запросу. Вы сами решаете, отправлять ли его.';

  @override
  String get logsExportPrivacyDecline => 'Не сейчас';

  @override
  String get logsExportPrivacyAccept => 'Согласиться и экспортировать';

  @override
  String get logsExportSaved => 'Файл с логами сохранён';

  @override
  String get logsExportFailed => 'Не удалось сохранить логи';

  @override
  String get continueLabel => 'Начать';

  @override
  String get subscriptionsTab => 'Подписки';

  @override
  String get subscriptionsTitle => 'Подписки';

  @override
  String get settingsProfilesChecksTitle => 'Подписки и проверка';

  @override
  String get settingsProfilesChecksSubtitle =>
      'Проверка серверов · HWID · параметры профилей';

  @override
  String get addSubscription => 'Добавить подписку';

  @override
  String get addSubscriptionQuickTitle => 'Добавить профиль';

  @override
  String get addSubscriptionQuickSubtitle =>
      'Выберите способ импорта подписки.';

  @override
  String get addSubscriptionFromClipboard => 'Буфер обмена';

  @override
  String get addSubscriptionManual => 'Вручную';

  @override
  String get addSubscriptionReadingClipboard => 'Читаем буфер обмена…';

  @override
  String get addSubscriptionReadingFile => 'Читаем файл…';

  @override
  String get addSubscriptionImporting => 'Импортируем подписку…';

  @override
  String get addSubscriptionSaving => 'Сохраняем профиль…';

  @override
  String get addSubscriptionDone => 'Подписка добавлена';

  @override
  String get clipboardEmpty => 'Буфер обмена пуст';

  @override
  String get scanQrCode => 'Сканировать QR';

  @override
  String get showQrCode => 'Показать QR';

  @override
  String get subscriptionQrTitle => 'QR подписки';

  @override
  String get subscriptionQrHint =>
      'Отсканируйте этот код на другом устройстве, чтобы импортировать подписку.';

  @override
  String get subscriptionQrUnsupported =>
      'Эту подписку пока нельзя показать как QR.';

  @override
  String get invalidQrSubscription =>
      'В QR-коде нет поддерживаемой ссылки подписки.';

  @override
  String get subscriptionUrl => 'URL подписки';

  @override
  String get editSubscriptionUrlAction => 'Изменить URL';

  @override
  String get saveAction => 'Сохранить';

  @override
  String get subscriptionUrlEditHint =>
      'Профиль обновляется по одному URL. Если старый импорт объединил несколько ссылок, оставьте нужную, а остальные источники добавьте отдельными профилями. После сохранения обновите подписку.';

  @override
  String get subscriptionUrlSingleSourceRequired =>
      'Оставьте один URL. Остальные источники добавьте отдельными профилями.';

  @override
  String get subscriptionUrlOrContent => 'Ссылка или конфигурация';

  @override
  String get subscriptionUrlOrContentHint =>
      'Например, https://…, vless://… или JSON';

  @override
  String get importFromFile => 'Из файла';

  @override
  String get invalidSubscriptionFile => 'Не удалось прочитать файл подписки';

  @override
  String get backupUseSettingsImport =>
      'Это резервная копия Etonify. Импортируйте её через Настройки → Импорт.';

  @override
  String get subscriptionName => 'Название (необязательно)';

  @override
  String get add => 'Добавить';

  @override
  String get cancel => 'Отмена';

  @override
  String get delete => 'Удалить';

  @override
  String get refresh => 'Обновить';

  @override
  String get reparseProxies => 'Пересобрать список прокси';

  @override
  String get subscriptionLocalImportBadge => 'Локальный импорт';

  @override
  String get refreshAll => 'Обновить все';

  @override
  String get refreshSubscriptions => 'Обновить подписки';

  @override
  String get subscriptionSortTitle => 'Сортировка подписок';

  @override
  String get subscriptionSortManual => 'Текущий порядок';

  @override
  String get subscriptionSortByName => 'По названию';

  @override
  String get subscriptionSortByUpdated => 'По обновлению';

  @override
  String get subscriptionSortByServers => 'По количеству прокси';

  @override
  String get subscriptionActionsTitle => 'Действия подписки';

  @override
  String get subscriptionCopyUrl => 'Скопировать URL';

  @override
  String get subscriptionShowUrlQr => 'Показать QR-код URL';

  @override
  String get subscriptionUrlCopied => 'URL подписки скопирован';

  @override
  String get subscriptionImportHelpAction => 'Помощь';

  @override
  String subscriptionsRefreshAllComplete(int updated, int failed) {
    return 'Обновлено подписок: $updated, ошибок: $failed';
  }

  @override
  String subscriptionsRefreshAllProgress(int completed, int total) {
    return 'Обновляем: $completed из $total';
  }

  @override
  String get deleteSubscription => 'Удалить подписку?';

  @override
  String get deleteSubscriptionConfirm =>
      'Все прокси из этой подписки будут удалены.';

  @override
  String get subscriptionDetailsTitle => 'Подписка';

  @override
  String get subscriptionMovedTitle => 'Подписка переехала';

  @override
  String get ignoreAction => 'Игнорировать';

  @override
  String get updateUrlAction => 'Обновить URL';

  @override
  String get autoUpdateTitle => 'Автообновление';

  @override
  String get disableAutoUpdateTitle => 'Отключить автообновление';

  @override
  String get disabledLabel => 'Отключено';

  @override
  String refreshesEvery(String interval) {
    return 'Обновляется через: $interval';
  }

  @override
  String get usageTitle => 'Использование';

  @override
  String spentTraffic(String usage) {
    return 'Потрачено $usage';
  }

  @override
  String untilDate(String date) {
    return 'До $date';
  }

  @override
  String get infoTitle => 'Информация';

  @override
  String get supportUrlLabel => 'Поддержка';

  @override
  String get websiteLabel => 'Сайт';

  @override
  String get newUrlTitle => 'Новый URL';

  @override
  String get movedSubscriptionMessage =>
      'Сервер сообщил, что подписка переехала на новый URL.';

  @override
  String get movedSubscriptionPrompt =>
      'Сервер сообщает новый URL подписки. Обновить его сейчас или оставить текущий?';

  @override
  String get noSubscriptions => 'Подписок пока нет';

  @override
  String get noProxies => 'Нет прокси';

  @override
  String get noSubscriptionsHint => 'Нажмите «+», чтобы добавить URL подписки';

  @override
  String outboundsCount(int count) {
    return '$count прокси';
  }

  @override
  String subscriptionServersCount(int count) {
    return '$count прокси';
  }

  @override
  String get subscriptionReparseRecommended => 'Нужно перепарсить';

  @override
  String get subscriptionProxyTypeLabel => 'Прокси';

  @override
  String moreProxies(int count) {
    return '…ещё $count прокси';
  }

  @override
  String lastUpdatedDateTime(String date, String time) {
    return 'Обновлено $date в $time';
  }

  @override
  String trafficUsage(String used, String total) {
    return '$used / $total';
  }

  @override
  String get expired => 'Срок истёк';

  @override
  String get loading => 'Загрузка…';

  @override
  String get error => 'Ошибка';

  @override
  String get invalidUrl => 'Введите корректный URL';

  @override
  String get fetchFailed => 'Не удалось загрузить подписку';

  @override
  String get subscriptionSavedWithFetchWarning =>
      'Подписка сохранена, но сервер не ответил. Можно поменять HWID или заголовки и обновить её позже.';

  @override
  String subscriptionSavedWithFetchWarningReason(String reason) {
    return 'Подписка сохранена без серверов. Причина: $reason Проверьте ссылку, HWID или заголовки и обновите подписку.';
  }

  @override
  String get subscriptionErrorInvalidUrl =>
      'Ссылка подписки некорректна. Скопируйте её заново и проверьте, что она начинается с http:// или https://.';

  @override
  String get subscriptionErrorHttpsRequired =>
      'Для загрузки подписки используйте адрес HTTPS. Обычный HTTP разрешён только для локальных loopback-адресов.';

  @override
  String get subscriptionErrorUnsafeRedirect =>
      'Сервер попытался перенаправить подписку с HTTPS на небезопасный HTTP. Etonify заблокировал переход.';

  @override
  String get subscriptionErrorRedirect =>
      'Ссылка перенаправляет неправильно или слишком много раз. Запроси у провайдера прямую ссылку.';

  @override
  String get subscriptionErrorHttp400 =>
      'Сервер отклонил запрос (HTTP 400). Проверьте ссылку и её параметры.';

  @override
  String get subscriptionErrorHttp401 =>
      'Авторизация не пройдена (HTTP 401). Токен, логин или HWID могут быть неверными.';

  @override
  String get subscriptionErrorHttp402 =>
      'Требуется оплата (HTTP 402). Продли подписку или обратись к провайдеру.';

  @override
  String get subscriptionErrorHttp403 =>
      'Доступ запрещён (HTTP 403). Подписка могла истечь, быть заблокирована или требовать правильный HWID.';

  @override
  String get subscriptionErrorHttp404 =>
      'Подписка не найдена (HTTP 404). Ссылку могли удалить или скопировать неправильно.';

  @override
  String get subscriptionErrorHttp408 =>
      'Сервер подписки не ответил вовремя (HTTP 408). Повторите попытку позже.';

  @override
  String get subscriptionErrorHttp410 =>
      'Подписка истекла или удалена (HTTP 410). Запроси у провайдера новую ссылку.';

  @override
  String get subscriptionErrorHttp429 =>
      'Слишком много запросов (HTTP 429). Немного подожди перед повторной попыткой.';

  @override
  String get subscriptionErrorHttp500 =>
      'Внутренняя ошибка сервера подписки (HTTP 500). Это проблема на стороне провайдера.';

  @override
  String get subscriptionErrorHttp502 =>
      'Шлюз подписки недоступен (HTTP 502). Сейчас провайдер не может связаться со своим сервером.';

  @override
  String get subscriptionErrorHttp503 =>
      'Сервис подписки временно недоступен (HTTP 503), возможно из-за технических работ.';

  @override
  String get subscriptionErrorHttp504 =>
      'Сервер провайдера не ответил вовремя (HTTP 504). Повторите попытку позже.';

  @override
  String subscriptionErrorHttpStatus(int status) {
    return 'Сервер подписки вернул HTTP $status. Проверьте статус провайдера или запросите новую ссылку.';
  }

  @override
  String get subscriptionErrorDns =>
      'Не удалось найти сервер подписки. Проверьте домен, DNS и подключение к интернету.';

  @override
  String get subscriptionErrorConnection =>
      'Не удалось подключиться к серверу подписки. Проверьте подключение и повторите попытку позже.';

  @override
  String get subscriptionErrorTls =>
      'Не удалось установить защищённое соединение с сервером подписки. Его TLS-сертификат может быть неверным или просроченным.';

  @override
  String get subscriptionErrorEmptyResponse =>
      'Сервер вернул пустой ответ. Ссылка могла истечь либо у провайдера возникли проблемы.';

  @override
  String get subscriptionErrorHtmlResponse =>
      'Сервер вернул веб-страницу вместо подписки. Возможно, ссылка открывает страницу входа или ошибку.';

  @override
  String get subscriptionErrorResponseTooLarge =>
      'Ответ подписки слишком большой и заблокирован для защиты приложения.';

  @override
  String get subscriptionErrorNoUsableProxies =>
      'В подписке не найдено поддерживаемых прокси-серверов. Она может быть пустой, просроченной или иметь неподдерживаемый формат.';

  @override
  String get wireGuardUnsupportedMessage =>
      'Начиная с версии 0.3.1 Etonify не поддерживает WireGuard из-за проблем со стабильностью протокола. Используйте сервер с другим протоколом.';

  @override
  String get wireGuardServersSkippedMessage =>
      'Серверы WireGuard пропущены. Начиная с версии 0.3.1 Etonify не поддерживает WireGuard из-за проблем со стабильностью протокола.';

  @override
  String get subscriptionErrorInvalidContent =>
      'Ответ сервера не является корректной подпиской. Проверьте, что ссылка ведёт прямо на файл подписки.';

  @override
  String get subscriptionErrorHappInvalid =>
      'Не удалось расшифровать ссылку Happ или найти внутри неё корректный URL подписки. Скопируйте свежую ссылку и повторите попытку.';

  @override
  String get subscriptionErrorUnknown =>
      'Не удалось обработать подписку. Проверьте ссылку и откройте диагностику — там сохранена техническая причина.';

  @override
  String get sourceLabel => 'Источник';

  @override
  String importedFromFileLabel(String name) {
    return 'Импортировано из файла: $name';
  }

  @override
  String get deepLinkImportTitle => 'Импорт подписки';

  @override
  String get deepLinkImportMessage =>
      'Вы действительно хотите импортировать эту подписку?';

  @override
  String get deepLinkImportNameLabel => 'Название';

  @override
  String get deepLinkImportAction => 'Импортировать';

  @override
  String get deepLinkImportSourceLabel => 'Исходная ссылка';

  @override
  String get deepLinkImportResolvedUrlLabel => 'Расшифрованный URL подписки';

  @override
  String get deepLinkImportHappBadge => 'Подписка Happ';

  @override
  String get deepLinkImportHappNotice =>
      'Некоторым Happ-подпискам нужен HWID. Etonify отправит его только после вашего подтверждения.';

  @override
  String get deepLinkImportHappSendHwidAction =>
      'Отправить HWID и импортировать';

  @override
  String get deepLinkImportHappWithoutHwidAction => 'Импортировать без HWID';

  @override
  String get deepLinkImportHappCancelAction => 'Не импортировать';

  @override
  String get deepLinkImportUserAgentLabel => 'User-Agent';

  @override
  String get deepLinkImportHwidLabel => 'HWID';

  @override
  String get deepLinkImportHwidValue =>
      'Будет отправлен только после подтверждения';

  @override
  String deepLinkImportSuccess(String name) {
    return 'Подписка \"$name\" импортирована';
  }

  @override
  String deepLinkImportAlreadyExists(String name) {
    return 'Подписка \"$name\" уже добавлена';
  }

  @override
  String get happCryptoLinkImportedLabel => 'Импортировано из ссылки Happ';

  @override
  String get happCryptoLinkTitle => 'Ссылка Happ';

  @override
  String get happCryptUnsupportedTitle => 'Happ crypt5';

  @override
  String get happCryptUnsupportedMessage =>
      'Эта ссылка Happ пока не поддерживается.';

  @override
  String get happImportTitle => 'Подписка Happ';

  @override
  String get happImportMessage =>
      'Для этой Happ-подписки может понадобиться HWID. Отправьте его сейчас или импортируйте подписку без HWID.';

  @override
  String get subscriptionOperationSlowWarning =>
      'Сервер подписки отвечает дольше обычного. Если это повторяется, проверьте ссылку или подключение.';

  @override
  String get subscriptionOperationTimeout =>
      'Сервер подписки не ответил вовремя. Проверьте ссылку или подключение и повторите попытку.';

  @override
  String get continueAction => 'Продолжить';

  @override
  String get routingTitle => 'Маршрутизация';

  @override
  String get routingSubtitle => 'Правила маршрутизации трафика';

  @override
  String get bypassLocalNetworkTitle => 'Обход локальной сети';

  @override
  String get bypassLocalNetworkSubtitle =>
      'Направляет адреса локальной сети напрямую, вне VPN';

  @override
  String get russiaRoutesTitle => 'Умная маршрутизация';

  @override
  String get russiaRoutesRunetFreedomBadge => 'runetfreedom';

  @override
  String get russiaRoutesDomainListBadge => 'domain-list-community';

  @override
  String get russiaRoutesSubtitle =>
      'Российские сервисы — напрямую, остальные ресурсы — через VPN.';

  @override
  String get russiaRoutesInstallAction => 'Скачать правила';

  @override
  String get russiaRoutesReinstallAction => 'Обновить';

  @override
  String get russiaRoutesUpdateAction => 'Проверить';

  @override
  String russiaRoutesUpdateAvailable(String version) {
    return 'Доступна новая версия правил: $version';
  }

  @override
  String get russiaRoutesLatest => 'Установлена последняя версия правил.';

  @override
  String get russiaRoutesEnableTitle => 'Включить умную маршрутизацию';

  @override
  String get russiaRoutesEnabledSubtitle =>
      'Применять подготовленные правила к VPN-подключению.';

  @override
  String get russiaRoutesMissingSubtitle =>
      'Встроенная база доступна без интернета и подключится при включении.';

  @override
  String get russiaRoutesPreparingStatus => 'Обновляем правила...';

  @override
  String get russiaRoutesPreparingHint =>
      'Установленные правила доступны до окончания обновления.';

  @override
  String get russiaRoutesStageChecking => 'Проверяем версию правил…';

  @override
  String get russiaRoutesStageDownloading => 'Скачиваем архив правил…';

  @override
  String get russiaRoutesStageVerifying => 'Проверяем целостность архива…';

  @override
  String get russiaRoutesStageExtracting => 'Распаковываем файлы георесурсов…';

  @override
  String get russiaRoutesStageCategories => 'Обновляем списки сервисов…';

  @override
  String get russiaRoutesStageCompiling => 'Собираем локальные правила…';

  @override
  String get russiaRoutesStageActivating => 'Применяем правила…';

  @override
  String get russiaRoutesStageComplete => 'Правила обновлены';

  @override
  String russiaRoutesDownloadProgress(String completed, String total) {
    return 'Загружено $completed из $total.';
  }

  @override
  String russiaRoutesItemsProgress(int completed, int total) {
    return 'Обработано списков: $completed из $total.';
  }

  @override
  String russiaRoutesItemsProcessed(int completed) {
    return 'Проверено категорий: $completed.';
  }

  @override
  String get russiaRoutesMissingStatus => 'Правила ещё не установлены';

  @override
  String get russiaRoutesMissingHint =>
      'Сначала подключим встроенную базу, затем в фоне проверим и загрузим свежую версию.';

  @override
  String get russiaRoutesReadyHint =>
      'Правила сохранены локально. Новые версии проверяются при запуске, не чаще раза в сутки.';

  @override
  String russiaRoutesReadyStatus(String versionTag) {
    return 'Готово · $versionTag';
  }

  @override
  String get russiaRoutesLiveSource => 'runetfreedom';

  @override
  String get russiaRoutesBundledSource => 'встроенная база';

  @override
  String russiaRoutesSourceMeta(
    String source,
    String verifiedAt,
    int fileCount,
  ) {
    return 'Источник: $source · $verifiedAt · файлов: $fileCount';
  }

  @override
  String russiaRoutesMeta(
    String installedAt,
    String domainListUpdatedAt,
    int categoryCount,
    int domainCount,
  ) {
    return 'runetfreedom: $installedAt · domain-list-community: $domainListUpdatedAt · категорий: $categoryCount · доменов: $domainCount';
  }

  @override
  String get adBlockTitle => 'Блокировка рекламы';

  @override
  String get adBlockSubtitle =>
      'Клиент скачивает локальный набор правил и подключает его к маршрутизации.';

  @override
  String get adBlockDownloadAction => 'Скачать';

  @override
  String get adBlockDownloadAndEnableAction => 'Скачать и включить';

  @override
  String get adBlockUpdateAction => 'Обновить';

  @override
  String get adBlockEnableTitle => 'Включить локальную блокировку';

  @override
  String get adBlockEnabledSubtitle =>
      'Использовать скачанный набор правил для блокировки доменов через DNS и маршрутизацию.';

  @override
  String get adBlockMissingSubtitle =>
      'Сначала скачайте фильтр, чтобы включить блокировку.';

  @override
  String get adBlockDownloadingStatus =>
      'Скачиваем и собираем локальный фильтр...';

  @override
  String get adBlockDeletingStatus => 'Удаляем фильтр…';

  @override
  String get adBlockStageConnecting => 'Подключаемся к AdGuard…';

  @override
  String get adBlockStageDownloading => 'Скачиваем список фильтра…';

  @override
  String get adBlockStageCompiling => 'Собираем локальный набор правил…';

  @override
  String get adBlockStageActivating => 'Безопасно заменяем правила…';

  @override
  String get adBlockStageComplete => 'Фильтр обновлён';

  @override
  String get adBlockPreparingHint => 'Подготавливаем загрузку…';

  @override
  String adBlockDownloadedProgress(String completed) {
    return 'Скачано $completed';
  }

  @override
  String adBlockDownloadProgress(String completed, String total) {
    return '$completed из $total';
  }

  @override
  String adBlockDownloadProgressEta(
    String completed,
    String total,
    int seconds,
  ) {
    return '$completed из $total · осталось около $seconds с';
  }

  @override
  String get adBlockMissingStatus => 'Фильтр ещё не скачан';

  @override
  String get adBlockMissingHint =>
      'Скачайте фильтр AdGuard, чтобы включить блокировку. Фильтр сохранится на устройстве.';

  @override
  String adBlockReadyStatus(int blockedCount) {
    return 'Фильтр готов, доменов: $blockedCount';
  }

  @override
  String adBlockMeta(String updatedAt, int allowedCount) {
    return 'Обновлено: $updatedAt · исключений: $allowedCount';
  }

  @override
  String get splitRoutingTitle => 'Раздельная маршрутизация';

  @override
  String get splitRoutingSubtitle =>
      'Выберите, какие приложения работают через VPN, а какие — напрямую.';

  @override
  String get splitRoutingUnavailableTitle => 'Временно недоступно';

  @override
  String get splitRoutingUnavailableMessage =>
      'Раздельная маршрутизация сейчас работает нестабильно. Попробуйте отключить её и проверьте обновления клиента.';

  @override
  String get splitRoutingTunOnly =>
      'Работает только в режиме VPN. Локальный прокси не управляет приложениями.';

  @override
  String get splitRoutingModeTitle => 'Режим';

  @override
  String get splitRoutingModeDisabled => 'Выключено';

  @override
  String get splitRoutingModeDisabledSubtitle =>
      'Раздельная маршрутизация не используется';

  @override
  String get splitRoutingModeProxySelected => 'Через VPN';

  @override
  String get splitRoutingModeProxySelectedSubtitle =>
      'Только выбранные приложения работают через VPN';

  @override
  String get splitRoutingModeBypassSelected => 'Вне VPN';

  @override
  String get splitRoutingModeBypassSelectedSubtitle =>
      'Выбранные приложения работают напрямую';

  @override
  String get splitRoutingLockdownWarning =>
      'Android Always-on VPN с опцией «Блокировать соединения без VPN» может отключить сеть у приложений, выбранных для работы вне VPN.';

  @override
  String get splitRoutingAppsTitle => 'Приложения';

  @override
  String get splitRoutingAppVisibilityNotice =>
      'Etonify получает список установленных приложений только для выбора. Список остаётся на устройстве.';

  @override
  String get splitRoutingPackagesTitle => 'Имена пакетов';

  @override
  String get splitRoutingPackagesHint => 'com.termux\norg.mozilla.firefox';

  @override
  String get splitRoutingPackagesHelper =>
      'Имя пакета, например org.telegram.messenger';

  @override
  String get splitRoutingPickAppsAction => 'Выбрать приложения';

  @override
  String get splitRoutingPickAppsTitle => 'Выбор приложений';

  @override
  String get splitRoutingSearchHint => 'Поиск по приложению или имени пакета';

  @override
  String get splitRoutingAndroidOnly =>
      'Выбор приложений доступен только на Android';

  @override
  String get splitRoutingLoadAppsFailed =>
      'Не удалось загрузить список приложений';

  @override
  String splitRoutingSelectedCount(int count) {
    return 'Выбрано: $count';
  }

  @override
  String get splitRoutingNoAppsTitle => 'Приложения ещё не выбраны';

  @override
  String get splitRoutingNoAppsSubtitle =>
      'Выберите приложения для этого режима';

  @override
  String get splitRoutingManualEditorTitle => 'Ручной список пакетов';

  @override
  String get splitRoutingManualEditorSubtitle => 'Ручной ввод имён пакетов';

  @override
  String refreshIntervalDaysShort(int count) {
    return '$count дн.';
  }

  @override
  String refreshIntervalHoursShort(int count) {
    return '$count ч.';
  }

  @override
  String refreshIntervalMinutesShort(int count) {
    return '$count мин.';
  }

  @override
  String get happCrypt5Supported => 'Доступно';

  @override
  String get happCrypt5Unsupported => 'Недоступно';

  @override
  String get happCrypt5Checking => 'Проверяем Happ crypt5...';

  @override
  String get happCrypt5SupportedDescription =>
      'Эта сборка открывает ссылки Happ crypt5.';

  @override
  String get happCrypt5UnsupportedDescription =>
      'В этой сборке нет файлов Happ crypt5. Обычные подписки работают.';

  @override
  String get subscriptionLikelyRequiresHwidTitle => 'Похоже, нужен HWID';

  @override
  String get subscriptionLikelyRequiresHwidWarning =>
      'Похоже, эта подписка требует HWID. Сервер вернул только один сервер с app/HWID в названии. Откройте настройки подписки и включите отправку HWID.';

  @override
  String get subscriptionLikelyRequiresHwidMessage =>
      'Сервер вернул только один сервер, и его название похоже на заглушку про app или HWID.\n\nВозможно, подписка ожидает HWID устройства в запросе.\n\nВключить отправку HWID и сразу обновить подписку?';

  @override
  String get subscriptionLikelyRequiresHwidAction => 'Включить HWID';

  @override
  String get subscriptionHwidEnabledAndUpdated =>
      'Отправка HWID включена. Подписка обновлена.';

  @override
  String get noValidOutboundsTitle => 'Нет рабочих узлов';

  @override
  String get noValidOutboundsWarning =>
      'В этой подписке не осталось рабочих серверов: они были отфильтрованы при проверке. Проверьте подписку или обновите её.';

  @override
  String get noValidOutboundsMessage =>
      'В этой подписке не осталось рабочих серверов.\n\nВсе узлы были отфильтрованы ещё до запуска, поэтому клиент не будет запускать sing-box с пустым списком прокси.\n\nПроверьте подписку, обновите её или импортируйте корректную.';

  @override
  String get noValidOutboundsAfterDropInvalidWarning =>
      'В выбранной подписке не осталось рабочих серверов после фильтрации. Проверьте её содержимое или обновите подписку.';

  @override
  String get noValidOutboundsAfterDropInvalidMessage =>
      'Все оставшиеся серверы в выбранной подписке были отброшены при запуске.\n\nКлиент остановился до передачи некорректной конфигурации в sing-box.\n\nПроверьте содержимое подписки и обновите или замените её.';

  @override
  String get experimentalTcpFastOpenTitle => 'TCP Fast Open';

  @override
  String get experimentalTcpFastOpenSubtitle =>
      'Может ускорить установление TCP-соединения. Результат зависит от сети и поддержки сервера.';

  @override
  String get experimentalTcpMultiPathTitle => 'TCP Multipath';

  @override
  String get experimentalTcpMultiPathSubtitle =>
      'Использует несколько сетевых путей. Может помочь при смене сети, но иногда работает нестабильно.';

  @override
  String get experimentalInterruptConnectionsTitle =>
      'Рвать активные соединения при смене узла';

  @override
  String get experimentalInterruptConnectionsSubtitle =>
      'Быстрее применяет смену прокси, но старые соединения приложений могут оборваться.';

  @override
  String get experimentalUrlTestStrictToleranceTitle =>
      'Точный автовыбор (1 мс)';

  @override
  String get experimentalUrlTestStrictToleranceSubtitle =>
      'Строже выбирает самый быстрый прокси, но может чаще переключать сервер.';

  @override
  String get experimentalFakeIpTitle => 'Подменять DNS-ответы (FakeIP)';

  @override
  String get experimentalFakeIpSubtitle =>
      'Подставляет временные IP-адреса, чтобы VPN мог направлять соединения по доменам. Некоторые приложения могут быть несовместимы.';

  @override
  String get experimentalFakeIpUnavailableSubtitle =>
      'Доступно только в VPN TUN без раздельной маршрутизации.';

  @override
  String get tlsFragmentationTitle => 'Фрагментация TLS';

  @override
  String get tlsFragmentationSubtitle =>
      'Разбивает TLS-рукопожатие на части. Иногда помогает при DPI, но может замедлить подключение.';

  @override
  String get tlsFragmentationModeDisabled => 'Выключено';

  @override
  String get tlsFragmentationModeDisabledSubtitle =>
      'Не меняет TLS настройки серверов.';

  @override
  String get tlsFragmentationModeRecord => 'Фрагментация TLS-записей';

  @override
  String get tlsFragmentationModeRecordSubtitle =>
      'Более мягкий режим. Рекомендуется начать с него.';

  @override
  String get tlsFragmentationModeFragment => 'Фрагментация TLS';

  @override
  String get tlsFragmentationModeFragmentSubtitle =>
      'Более агрессивный режим с задержкой резервного подключения 300 мс.';

  @override
  String get blockLeaksTitle => 'Блокировать STUN';

  @override
  String get blockLeaksSubtitle =>
      'Блокирует распознанный UDP STUN в трафике через Etonify. Может мешать звонкам и другим приложениям, использующим WebRTC.';

  @override
  String get addSubscriptionCaption => 'Добавьте подписку по ссылке или файлу';

  @override
  String get pasteSubscriptionLink => 'Вставьте ссылку подписки';

  @override
  String get orManually => 'Или вручную';

  @override
  String get pasteAction => 'Вставить';

  @override
  String get cancelAction => 'Отмена';

  @override
  String get settingsMenuImport => 'Импорт';

  @override
  String get settingsMenuExport => 'Экспорт';

  @override
  String get settingsResetAction => 'Сбросить настройки';

  @override
  String get settingsResetTitle => 'Сбросить настройки?';

  @override
  String get settingsResetMessage =>
      'Все настройки клиента вернутся к значениям по умолчанию. Подписки и выбранный сервер сохранятся.';

  @override
  String get settingsResetSuccess => 'Настройки сброшены';

  @override
  String get backupExportSettings => 'Экспортировать настройки';

  @override
  String get backupExportProfileEncrypted =>
      'Экспортировать подписки с паролем';

  @override
  String get backupExportProfilePlain =>
      'Экспортировать подписки без шифрования';

  @override
  String get backupPlainWarningTitle => 'Файл будет содержать VPN-ключи';

  @override
  String get backupPlainWarningMessage =>
      'Незашифрованный экспорт сможет прочитать любой, кто получит файл. Используйте шифрование, если не полностью доверяете месту хранения и передаче.';

  @override
  String get backupPlainImportTitle => 'Незашифрованный профиль';

  @override
  String get backupPlainImportMessage =>
      'Этот файл содержит подписки и VPN-ключи без шифрования. Импортируйте только если доверяете источнику.';

  @override
  String get backupPasswordCreateTitle => 'Создайте пароль для экспорта';

  @override
  String get backupPasswordEnterTitle => 'Введите пароль профиля';

  @override
  String get backupPasswordHint => 'Пароль';

  @override
  String get backupSaved => 'Файл резервной копии сохранён';

  @override
  String get backupImported => 'Импорт завершён';

  @override
  String get backupUnsupportedVersion =>
      'Этот формат резервной копии не поддерживается этой версией клиента.';

  @override
  String get backupNewerVersionTitle => 'Файл из более новой версии клиента';

  @override
  String backupNewerVersionMessage(String version) {
    return 'Этот файл создан в Etonify $version. Некоторые настройки могут примениться не полностью. Продолжить?';
  }

  @override
  String get splitRoutingEmptyWhitelist =>
      'Выберите хотя бы одно приложение или отключите раздельную маршрутизацию перед запуском VPN.';

  @override
  String get splitRoutingUnknownAppLabel => 'Приложение не найдено';

  @override
  String get splitRoutingLoadingAppLabel => 'Ищем приложение…';

  @override
  String get connectionStagePreparing => 'Подготовка VPN';

  @override
  String get connectionStageConfiguring => 'Сборка конфигурации';

  @override
  String get connectionStageStarting => 'Запуск ядра';

  @override
  String get connectionStageStopping => 'Остановка VPN';

  @override
  String get connectionStageRecovering => 'Восстановление';

  @override
  String get connectionStageSelectingProxy => 'Выбор сервера';

  @override
  String get vpnStartTimedOut =>
      'VPN не запустился за 15 секунд. Запуск остановлен.';

  @override
  String get vpnStartFailed => 'Не удалось запустить VPN.';

  @override
  String get trafficRulesTitle => 'Правила трафика';

  @override
  String get trafficRuleOverridesTitle => 'Свои правила';

  @override
  String get trafficRuleEnabled => 'Правило включено';

  @override
  String get trafficRuleBlock => 'Блокировать';

  @override
  String get trafficRuleDeleted => 'Правило удалено';

  @override
  String get trafficRuleUndo => 'Вернуть';

  @override
  String get trafficRuleOverridesHint =>
      'Правила проверяются сверху вниз перед готовым набором. Перетащите правило, чтобы изменить порядок.';

  @override
  String get trafficRuleViaVpn => 'Через VPN';

  @override
  String get trafficRuleDirect => 'Напрямую';

  @override
  String get trafficRuleExactDomain => 'Точный домен';

  @override
  String get trafficRuleDomainSuffix => 'Домен и поддомены';

  @override
  String get trafficRuleIpCidr => 'IP-адрес или подсеть';

  @override
  String get trafficRuleInvalid => 'Проверьте формат адреса.';

  @override
  String get trafficRuleDuplicate => 'Правило для этого адреса уже есть.';

  @override
  String get trafficRuleEdit => 'Изменить правило';

  @override
  String get trafficRuleMatchType => 'Тип совпадения';

  @override
  String get trafficRuleRoute => 'Маршрут';

  @override
  String get trafficRouteInvalidTarget => 'Введите домен или IP-адрес.';

  @override
  String get trafficRoutePreviewFailed => 'Не удалось проверить маршрут.';

  @override
  String get trafficRoutePreviewTitle => 'Проверить маршрут';

  @override
  String get trafficRoutePreviewHint =>
      'Предпросмотр по настройкам. Введите домен или IP-адрес.';

  @override
  String get trafficRouteTarget => 'Домен или IP-адрес';

  @override
  String get trafficRouteBlocked => 'Заблокировано';

  @override
  String get trafficRouteUndetermined => 'Нужны данные соединения';

  @override
  String get trafficRouteDefault => 'Правило по умолчанию';

  @override
  String get trafficRuleBundleCurated => 'Список прямых сервисов';

  @override
  String get trafficRuleBundleAi => 'Нейросети';

  @override
  String get trafficRuleBundleSocial => 'Социальные сети';

  @override
  String get trafficRuleDataReady => 'Готово';

  @override
  String get trafficRuleDataUnavailable => 'Недоступно';

  @override
  String get trafficRuleDataSavedCopy =>
      'Ошибка обновления. Используется сохранённая копия.';

  @override
  String trafficRuleDataUpdateBundle(String bundle) {
    return 'Обновить $bundle';
  }

  @override
  String get trafficRouteLocalDns => 'Системный DNS';

  @override
  String get trafficRulesSettingsTitle => 'Правила трафика';

  @override
  String get trafficRulesSettingsSubtitle =>
      'Выберите одно проверенное правило для доменов и IP-маршрутов.';

  @override
  String get trafficRulesCurrentLabel => 'Активное правило';

  @override
  String get trafficRulesNone => 'Не выбрано';

  @override
  String get trafficRulesUsePresetTitle => 'Использовать готовое правило';

  @override
  String get trafficRulesUsePresetSubtitle =>
      'Выберите готовое правило для маршрутизации доменов и IP-адресов.';

  @override
  String get trafficRulesUsePresetAction => 'Применить правило';

  @override
  String get trafficRulesDisablePreset => 'Отключить правило';

  @override
  String get trafficRulesQuickSelection => 'Быстрый выбор';

  @override
  String get trafficRulesDeveloperSection => 'Правила от разработчика';

  @override
  String get trafficRulesDeveloperSubtitle =>
      'Проверенные правила с подробным описанием.';

  @override
  String get trafficRulesVerified => 'Проверено';

  @override
  String get trafficRulesVerifiedInfo =>
      'Проверено MeowTeam. Создано официальным разработчиком.';

  @override
  String get trafficRulesOnlyOne =>
      'Одновременно можно включить только одно правило трафика — так правила не конфликтуют между собой.';

  @override
  String get trafficRulesAvailableOffline =>
      'После подготовки правило работает без подключения к интернету.';

  @override
  String get trafficRulesDataReady => 'Данные правила готовы';

  @override
  String get trafficRulesDataMissing => 'Данные правила ещё не подготовлены';

  @override
  String get trafficRulesUpdateData => 'Обновить данные правил';

  @override
  String get trafficRulesDeleteData => 'Удалить данные правил';

  @override
  String get trafficRulesRussianTitle => '.RU без VPN';

  @override
  String get trafficRulesRussianSubtitle =>
      'Российские сервисы и локальные адреса работают в обход VPN.';

  @override
  String get trafficRulesRussianSummary =>
      'Российские сервисы без VPN, остальной трафик через VPN.';

  @override
  String get trafficRulesAiTitle => 'Нейросети через VPN';

  @override
  String get trafficRulesAiSubtitle =>
      'Популярные нейросети идут через VPN, остальной трафик — напрямую.';

  @override
  String get trafficRulesAiSummary =>
      'Нейросети через VPN, остальной трафик напрямую.';

  @override
  String get trafficRulesSocialTitle => 'Социальные сети через VPN';

  @override
  String get trafficRulesSocialSubtitle =>
      'Популярные соцсети и мессенджеры идут через VPN, остальной трафик — напрямую.';

  @override
  String get trafficRulesSocialSummary =>
      'Соцсети и мессенджеры через VPN, остальной трафик напрямую.';

  @override
  String get trafficRulesDetails => 'Состав правила';

  @override
  String get trafficRulesDescription => 'Описание';

  @override
  String get trafficRulesAuthor => 'Автор';

  @override
  String get trafficRulesRoutingDomains => 'Маршрутизация доменов';

  @override
  String get trafficRulesSettings => 'Настройки';

  @override
  String get trafficRulesDefaultRoute => 'Всё остальное';

  @override
  String get trafficRulesDirect => 'Напрямую';

  @override
  String get trafficRulesVpn => 'Через VPN';

  @override
  String get trafficRulesIncludes => 'Включает';

  @override
  String get trafficRulesLocalNetwork =>
      'Локальная сеть всегда работает напрямую';

  @override
  String get trafficRulesChoose => 'Выбрать правило';

  @override
  String get trafficRulesChosen => 'Выбрано';

  @override
  String get trafficRulesDisabled => 'Отключено';

  @override
  String get trafficRulesPreparing => 'Подготавливаем правило…';

  @override
  String get trafficRulesApplying => 'Применяем правило…';

  @override
  String get logsJumpToLatest => 'К последним записям';

  @override
  String proxyOpenGroup(String name) {
    return 'Открыть группу: $name';
  }

  @override
  String get proxyGroupNoAvailableServersMessage =>
      'В этой группе нет доступных серверов. Выберите другую группу или повторите проверку.';

  @override
  String get trafficRulesPrepareFailed =>
      'Не удалось подготовить данные правила. Проверьте интернет и повторите попытку.';

  @override
  String get remoteDownloadConnectTimeout =>
      'Не удалось подключиться к серверу за 5 секунд. Проверьте интернет или активный VPN и повторите попытку.';

  @override
  String get remoteDownloadResponseTimeout =>
      'Сервер не начал отвечать за 5 секунд. Проверьте интернет или активный VPN и повторите попытку.';

  @override
  String get remoteDownloadRetryWithoutVpn => 'Пробуем без VPN';

  @override
  String get remoteDownloadRetryWithoutVpnHint =>
      'VPN-маршрут не ответил. Повторяем через Wi-Fi или мобильную сеть.';

  @override
  String get remoteDownloadIdleTimeout =>
      'Загрузка остановлена: сервер не передавал данные 7 секунд. Попробуйте ещё раз.';

  @override
  String get routingRuleFilesTitle => 'Файлы георесурсов';

  @override
  String get routingRuleFilesSettingsTitle => 'Файлы георесурсов';

  @override
  String routingRuleFilesSettingsReady(int count) {
    return 'Готово файлов: $count';
  }

  @override
  String get routingRuleFilesSettingsPreparing =>
      'Встроенные файлы будут подготовлены при открытии';

  @override
  String get routingRuleFilesReadyTitle => 'Файлы георесурсов готовы';

  @override
  String get routingRuleFilesReadySubtitle =>
      'Файлы SRS хранятся на устройстве и работают без интернета.';

  @override
  String get routingRuleFilesPreparingTitle => 'Готовим встроенные георесурсы';

  @override
  String get routingRuleFilesPreparingSubtitle =>
      'Подготавливаем локальные файлы георесурсов для правил трафика.';

  @override
  String get routingRuleFilesSourceTitle => 'Источник';

  @override
  String get routingRuleFilesVersionTitle => 'Установленный релиз RunetFreedom';

  @override
  String get routingRuleFilesLatestVersionTitle =>
      'Последний релиз RunetFreedom';

  @override
  String get routingRuleFilesCheckAction => 'Проверить релиз RunetFreedom';

  @override
  String get routingRuleFilesPartialUpdate =>
      'Часть наборов не обновилась. Сохранённые файлы доступны.';

  @override
  String routingRuleFilesBundleCount(int installed, int total) {
    return 'Установлено наборов: $installed из $total';
  }

  @override
  String get routingRuleFilesMissingBundlesHint =>
      'Обновление загрузит недостающие наборы.';

  @override
  String get routingRuleFilesCountTitle => 'Файлы';

  @override
  String get routingRuleFilesTotalSizeTitle => 'Общий размер';

  @override
  String get routingRuleFilesScopeTitle => 'Сейчас в приоритете Россия';

  @override
  String get routingRuleFilesScopeSubtitle =>
      'Набор пока содержит правила для российских сетей и сервисов. География будет расширяться в следующих обновлениях.';

  @override
  String get routingRuleFilesOpenSourceFailed =>
      'Не удалось открыть страницу источника. Попробуйте ещё раз.';

  @override
  String routingRuleFilesSourceMeta(String source, String version, int count) {
    return 'Источник: $source · версия: $version · файлов: $count';
  }

  @override
  String get routingRuleFilesUpdateAction => 'Обновить все файлы';

  @override
  String get routingRuleFilesUpdatingAction => 'Обновляем файлы…';

  @override
  String routingRuleFilesEta(String duration) {
    return 'Осталось примерно: $duration';
  }

  @override
  String routingRuleFilesSecondsShort(int seconds) {
    return '$seconds с';
  }

  @override
  String routingRuleFilesMinutesShort(int minutes) {
    return '$minutes мин';
  }

  @override
  String get routingRuleFilesListTitle => 'Файлы георесурсов';

  @override
  String get routingRuleFilesEmptyTitle => 'Файлы ещё не готовы';

  @override
  String get routingRuleFilesEmptySubtitle =>
      'Откройте экран ещё раз или нажмите «Обновить файлы».';

  @override
  String trafficRulesRuleCount(int count) {
    return 'Категорий: $count';
  }

  @override
  String get coreIntegrationTitle => 'Ядро и конфигурация';

  @override
  String get coreIntegrationSubtitle =>
      'Фактическое состояние встроенного ядра и последнего конфига, а не только положение переключателей в интерфейсе.';

  @override
  String get coreApiLabel => 'API ядра';

  @override
  String get coreCompatibilityLabel => 'Совместимость';

  @override
  String get coreCompatible => 'Совместимо';

  @override
  String get coreIncompatible => 'Несовместимо';

  @override
  String get coreConfigStateLabel => 'Состояние конфига';

  @override
  String get coreConfigApplied => 'Применён';

  @override
  String get coreConfigValidated => 'Проверен';

  @override
  String get coreConfigFailed => 'Ошибка';

  @override
  String get coreConfigSuperseded => 'Заменён новым';

  @override
  String get coreConfigNotApplied => 'Ещё не применялся';

  @override
  String get coreConfigPending => 'Применяется…';

  @override
  String get coreRuntimeStateLabel => 'Состояние VPN';

  @override
  String get coreRuntimeRunning => 'Работает';

  @override
  String get coreRuntimeStopped => 'Остановлен';

  @override
  String get coreRuntimeGenerationLabel => 'Поколение runtime';

  @override
  String get coreConfigSchemaLabel => 'Схема конфига';

  @override
  String get coreLastChangeLabel => 'Последнее применение';

  @override
  String get splitRoutingApply => 'Применить';

  @override
  String get splitRoutingEnabled => 'Маршрутизация приложений';

  @override
  String get splitRoutingSystemApps => 'Системные';

  @override
  String get splitRoutingOnlySelected => 'Выбранные';

  @override
  String get splitRoutingResetTitle => 'Раздельная маршрутизация сброшена';

  @override
  String get splitRoutingResetFailed =>
      'Не удалось завершить сброс. Автоподключение пока приостановлено. Попробуйте снова нажать подключение.';

  @override
  String get splitRoutingResetMessage =>
      'Раздел переработан. Старые списки очищены, раздельная маршрутизация отключена. Выберите приложения заново для каждого режима. VPN остановлен, чтобы маршруты приложений не изменились без вашего подтверждения.';

  @override
  String get splitRoutingResetPageMessage =>
      'Раздел переработан, старые списки однократно сброшены. Настройте каждый режим отдельно. При следующих запусках новые списки сохранятся.';

  @override
  String get splitRoutingConfigure => 'Настроить';

  @override
  String get splitRoutingLater => 'Позже';

  @override
  String get splitRoutingRulesHint =>
      'Приложения внутри VPN также следуют правилам трафика. Прямые правила могут обходить выбранный прокси.';

  @override
  String get splitRoutingLimit =>
      'В каждом режиме можно выбрать до 128 приложений.';

  @override
  String get splitRoutingUnsavedTitle => 'Изменения не сохранены';

  @override
  String get splitRoutingUnsavedMessage =>
      'Примените изменения или отмените их перед выходом.';

  @override
  String get splitRoutingDiscard => 'Отменить изменения';

  @override
  String get splitRoutingApplyFailed =>
      'Не удалось применить или сохранить настройки. Проверьте подключение и попробуйте ещё раз.';

  @override
  String get routingBlockLeaksCompact => 'Блокировать STUN';

  @override
  String get routingBlockLeaksSummary =>
      'Ограничивает STUN в трафике через Etonify';

  @override
  String get routingBypassLocalSummary => 'Локальные адреса работают напрямую';

  @override
  String get routingAdBlockSummary => 'Локальный фильтр доменов';

  @override
  String get batteryOptimizationTitle => 'Работа в фоне';

  @override
  String get batteryOptimizationExempt => 'Без ограничений батареи';

  @override
  String get batteryOptimizationRestricted => 'Ограничено батареей';

  @override
  String get batteryOptimizationUnavailable => 'Недоступно на этом устройстве';

  @override
  String get batteryOptimizationChecking => 'Проверяем системные настройки…';

  @override
  String get batteryOptimizationDescription =>
      'Разрешите работу в фоне, если VPN отключается при выключенном экране. Это может увеличить расход батареи. У прошивки могут быть дополнительные ограничения.';

  @override
  String get batteryOptimizationOpenFailed =>
      'Не удалось открыть настройки батареи. Откройте их в настройках Android.';

  @override
  String get proxyExclusionsTitle => 'Исключения серверов';

  @override
  String get proxyExclusionsApplyFailed =>
      'Не удалось применить исключения. Настройки не сохранены.';

  @override
  String get proxyExclusionsHint =>
      'Исключённые серверы скрываются из списка и не участвуют в проверках и автовыборе. Текущее подключение сохраняется.';

  @override
  String get proxyExclusionsSearch => 'Поиск серверов';

  @override
  String get proxyExclusionsConditions => 'Условия исключения';

  @override
  String get proxyExclusionsAddCondition => 'Добавить условие';

  @override
  String get proxyExclusionsEditCondition => 'Изменить условие';

  @override
  String get proxyExclusionsConditionHint =>
      'Все выбранные параметры должны совпасть. Если выбрано несколько стран, подходит любая из них.';

  @override
  String get proxyExclusionsProtocol => 'Протокол';

  @override
  String get proxyExclusionsSecurity => 'Защита';

  @override
  String get proxyExclusionsTransport => 'Транспорт';

  @override
  String get proxyExclusionsCountry => 'Страны';

  @override
  String get proxyExclusionsAny => 'Любой';

  @override
  String get proxyExclusionsEmpty => 'Серверы не найдены';

  @override
  String get proxyExclusionsManual => 'Отдельные серверы';

  @override
  String get trafficDashboardPublicIpCached =>
      'Последний известный IP · не удалось обновить';

  @override
  String get proxyExclusionsEnableCondition => 'Включить условие';

  @override
  String get proxyExclusionsDisableCondition => 'Выключить условие';

  @override
  String get localListLabel => 'Локальный список';

  @override
  String get localListNameLabel => 'Название';

  @override
  String get localListNameRequired => 'Укажите название списка';

  @override
  String get localListContentLabel =>
      'Ссылки на прокси или конфигурация (необязательно)';

  @override
  String get localListQuickAddLabel => 'Быстрое добавление';

  @override
  String get localListQuickAddDescription => 'Показывать в меню «Поделиться»';

  @override
  String get localListAddProxyLabel => 'Добавить в локальный список';

  @override
  String get localListAlreadyAdded => 'Уже добавлено';

  @override
  String get localListProxyAdded => 'Прокси добавлен в список';

  @override
  String get localListAddProxyFailed => 'Не удалось добавить прокси в список';

  @override
  String get networkServersTitle => 'Серверы по типу сети';

  @override
  String get networkServersEnabled => 'Переключать по типу сети';

  @override
  String get networkServersWifi => 'Wi-Fi';

  @override
  String get networkServersMobile => 'Мобильная сеть';

  @override
  String get networkServersRemember => 'Запоминать ручной выбор';

  @override
  String get networkServersRememberDescription =>
      'Сохранять ручной выбор отдельно для Wi-Fi и мобильной сети.';

  @override
  String get networkServersWifiExceptions => 'Исключения для Wi-Fi';

  @override
  String get networkServersWifiExceptionsDescription =>
      'При доступной мобильной сети VPN пропускает Wi-Fi автомобильной системы и Wi-Fi без подтверждённого интернета.';

  @override
  String get networkServersKeepCurrent => 'Оставлять текущий сервер';

  @override
  String get networkServersUnavailable => 'Сервер недоступен';

  @override
  String get networkServersSettingsError =>
      'Не удалось сохранить настройки серверов по типу сети';

  @override
  String get localListPasteContentLabel => 'Ссылки на прокси или конфигурация';

  @override
  String get localListContentRequired =>
      'Вставьте ссылки на прокси или конфигурацию';

  @override
  String get dnsQuickResolvers => 'Быстрый выбор';

  @override
  String get dnsResolverInvalid =>
      'Введи адрес DNS или URL с udp://, tcp://, tls:// или https://.';

  @override
  String get dnsResolverEncryptedRequired =>
      'Введи адрес DoH (https://) или DoT (tls://).';

  @override
  String get routingRuleFilesLastFullCheck => 'Последнее полное обновление';

  @override
  String get routingRuleFilesPartialTitle => 'Часть ресурсов не обновилась';

  @override
  String get speedTestTitle => 'Тест скорости';

  @override
  String get speedTestViaVpn => 'Замер через активный VPN';

  @override
  String get speedTestReady => 'Можно начать';

  @override
  String get speedTestPreparing => 'Подключение к серверу теста';

  @override
  String get speedTestMeasuringLatency => 'Замер задержки';

  @override
  String get speedTestStart => 'Начать тест';

  @override
  String get speedTestStop => 'Остановить тест';

  @override
  String get speedTestAgain => 'Повторить тест';

  @override
  String get speedTestPing => 'Задержка';

  @override
  String get speedTestDownload => 'Загрузка';

  @override
  String get speedTestUpload => 'Отдача';

  @override
  String get speedTestMbps => 'Мбит/с';

  @override
  String get speedTestMs => 'мс';

  @override
  String get speedTestDataUse =>
      'Тест обращается к серверам Apple через выбранный прокси и может расходовать много трафика.';

  @override
  String get speedTestConnectVpn => 'Подключи VPN, чтобы начать замер.';

  @override
  String get speedTestFailed =>
      'Не удалось завершить замер. Проверь подключение VPN и попробуй снова.';

  @override
  String get speedTestInterrupted =>
      'Замер прерван. Запусти его заново, чтобы получить результат.';

  @override
  String get speedTestHistory => 'История замеров';

  @override
  String get speedTestClearHistory => 'Очистить историю замеров?';

  @override
  String get speedTestClearHistoryMessage =>
      'Все результаты теста на этом устройстве будут удалены.';

  @override
  String get speedTestClear => 'Очистить историю';

  @override
  String get speedTestHistoryError =>
      'Не удалось открыть или сохранить историю замеров.';

  @override
  String speedTestResponsiveness(int download, int upload) {
    return 'Под нагрузкой: ↓ $download · ↑ $upload RPM';
  }
}
