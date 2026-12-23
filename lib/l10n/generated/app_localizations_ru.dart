// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get splitTitle => 'Раздельное туннелирование';

  @override
  String get splitRejected =>
      'Не удалось применить правила. Выберите меньший список или отключите раздельное туннелирование.';

  @override
  String get splitEnable => 'Использовать правила';

  @override
  String get splitOn => 'Включено';

  @override
  String get splitOff => 'Выключено';

  @override
  String get splitWhen =>
      'Изменения вступят в силу при следующем подключении из Caelo.';

  @override
  String get splitEmpty => 'Добавьте список ниже, затем включите правила.';

  @override
  String get splitDirect => 'Из списка напрямую';

  @override
  String get splitDirectHint => 'Остальные адреса через VPN.';

  @override
  String get splitOnly => 'Только список через VPN';

  @override
  String get splitOnlyHint => 'Остальные адреса напрямую.';

  @override
  String get splitScope =>
      'Правила действуют по IP. В подсеть могут попасть другие сайты с общими адресами. DNS сервера остаётся в туннеле.';

  @override
  String get splitLists => 'Списки адресов';

  @override
  String get splitLink => 'Добавить по ссылке';

  @override
  String get splitLinkHint =>
      'Вставьте прямую HTTPS-ссылку на список в формате JSON или TXT. Ссылка сохранится только после добавления списка.';

  @override
  String get splitReplaceFile => 'Заменить файлом';

  @override
  String get splitReplace => 'Заменить список';

  @override
  String get splitCheckIP => 'Найти IP в списке';

  @override
  String get splitFind => 'Найти';

  @override
  String get splitNoMatch => 'Этого адреса нет в списке.';

  @override
  String get splitBadIP => 'Введите адрес IPv4 или IPv6.';

  @override
  String get splitFile => 'Импортировать файл';

  @override
  String get splitManual => 'Ввести адреса';

  @override
  String get splitDomain => 'Получить IP домена';

  @override
  String get splitDomainHint =>
      'Caelo запросит адреса домена у текущего DNS. Сохранятся только IP из предпросмотра. Со временем они могут измениться.';

  @override
  String get splitManualHint =>
      'Введите IP-адреса или подсети в формате CIDR, по одному в строке.';

  @override
  String get splitFormats =>
      'Списки JSON, правила ip_cidr из sing-box или TXT с IP и подсетями CIDR. До 64 МБ на файл.';

  @override
  String get splitPreview => 'Предпросмотр';

  @override
  String get splitAdd => 'Добавить список';

  @override
  String get splitRemove => 'Удалить список?';

  @override
  String get splitAuto => 'Обновлять раз в сутки';

  @override
  String get splitAutoHint =>
      'Пока Caelo открыто, активные списки по ссылке обновляются раз в сутки. Файлы хранятся локально.';

  @override
  String get splitRefresh => 'Обновить';

  @override
  String get splitStale =>
      'Обновить не удалось. Используется сохранённый список.';

  @override
  String get splitSaved => 'Сохранено';

  @override
  String get splitInvalidUrl =>
      'Введите HTTPS-ссылку на список без логина и пароля.';

  @override
  String get splitInvalid =>
      'Проверьте формат списка и префиксы подсетей. Нужен хотя бы один IP-адрес.';

  @override
  String get splitDownload =>
      'Не удалось загрузить список. Проверьте ссылку и подключение.';

  @override
  String get splitLookup => 'Не удалось получить IP домена.';

  @override
  String get splitLimit =>
      'Допускается до 32 списков, 64 МБ на файл и 8 192 активных подсети. Попробуйте выбрать меньше сервисов.';

  @override
  String get splitStorage =>
      'Не удалось прочитать или сохранить правила на устройстве.';

  @override
  String get splitReset => 'Сбросить правила';

  @override
  String get splitConfirmReset =>
      'Удалить все сохранённые списки и отключить раздельное туннелирование?';

  @override
  String get splitSystem =>
      'Для раздельного туннелирования нужна системная служба Caelo. В этой версии VPN работает только внутри приложения.';

  @override
  String get appTitle => 'Caelo';

  @override
  String get welcome => 'Добро пожаловать';

  @override
  String get welcomeExplanation =>
      'Вставьте ссылку приглашения, чтобы подключить аккаунт и получить его серверы и конфигурации.';

  @override
  String get invitationPlaceholder => 'https://…';

  @override
  String get invitationEmpty => 'Вставьте ссылку приглашения';

  @override
  String get invitationInvalid => 'Проверьте ссылку приглашения';

  @override
  String get invitationUnavailable => 'Сейчас не удалось проверить приглашение';

  @override
  String get continueAction => 'Продолжить';

  @override
  String get cancel => 'Отмена';

  @override
  String get qrLogin => 'Войти по QR';

  @override
  String get importOwnConfiguration => 'Добавить свой файл конфигурации';

  @override
  String get configurationFileInvalid =>
      'Выберите корректный файл WireGuard .conf';

  @override
  String get forgetAccount => 'Отключить аккаунт';

  @override
  String get selectedServer => 'Текущий сервер';

  @override
  String get chooseServer => 'Выберите сервер';

  @override
  String get statusDisconnected => 'Отключено';

  @override
  String get statusConnecting => 'Подключение';

  @override
  String get statusConnected => 'Подключено';

  @override
  String get statusDisconnecting => 'Отключение';

  @override
  String get statusFailed => 'Не удалось подключиться';

  @override
  String get serviceOlderThanApp =>
      'Служба Caelo старее приложения. Переустановите Caelo, чтобы обновить её.';

  @override
  String get appOlderThanService =>
      'Приложение старее службы Caelo. Обновите Caelo.';

  @override
  String get connect => 'Подключить';

  @override
  String get disconnect => 'Отключить';

  @override
  String viaNode(String node) {
    return 'через $node';
  }

  @override
  String protocolAndPing(String protocol, int ping) {
    return '$protocol · $ping мс';
  }

  @override
  String get currentConnection => 'Текущее подключение';

  @override
  String get serverPreparing => 'Готовим подключение…';

  @override
  String latency(int ping) {
    return '$ping мс';
  }

  @override
  String get noSubscription => 'Подписки пока нет';

  @override
  String get addSubscription => 'Добавить подписку';

  @override
  String get noConfig => 'Конфиг не добавлен';

  @override
  String get configuration => 'Конфиг';

  @override
  String get configurationName => 'Название конфигурации';

  @override
  String get configurationEmoji => 'Флаг или эмодзи';

  @override
  String get configurationDescription => 'Описание сервера';

  @override
  String get customServerDescription => 'Пользовательская конфигурация';

  @override
  String get configurationEmpty => 'Вставьте конфигурацию';

  @override
  String get addConfiguration => 'Добавить конфигурацию';

  @override
  String get customConfiguration => 'Свой конфиг';

  @override
  String get configurationInstalled => 'Добавлен';

  @override
  String get configurationNone => 'Нет';

  @override
  String get configurationPlaceholder => 'Вставь сюда AmneziaWG .conf';

  @override
  String get configurationWarning =>
      'Хранится в контейнере приложения без шифрования. Используй ключ, который не жалко перевыпустить.';

  @override
  String get save => 'Сохранить';

  @override
  String get remove => 'Удалить';

  @override
  String get localTunnelOnly =>
      'Только этот процесс — трафик других приложений пока не идёт';

  @override
  String get reconnectDifferently => 'Переподключиться иначе';

  @override
  String get settings => 'Настройки';

  @override
  String get subscriptions => 'Подписки';

  @override
  String get appearanceLanguage => 'Язык';

  @override
  String get languageSystem => 'Системный';

  @override
  String get languageRussian => 'Русский';

  @override
  String get languageEnglish => 'English';

  @override
  String get about => 'О программе';

  @override
  String get version => 'Версия';

  @override
  String get core => 'Ядро';

  @override
  String get coreUnavailable => 'не загружено';

  @override
  String get licence => 'Лицензия';

  @override
  String get sourceCode => 'Исходный код';

  @override
  String get done => 'Готово';

  @override
  String get theme => 'Тема';

  @override
  String get themeSystem => 'Системная';

  @override
  String get themeLight => 'Светлая';

  @override
  String get themeDark => 'Тёмная';

  @override
  String get appearance => 'Оформление';

  @override
  String get masking => 'Маскировка';

  @override
  String get maskGroup => 'Подключение';

  @override
  String get maskEnabled => 'Включено';

  @override
  String get maskDisabled => 'Выключено';

  @override
  String get maskServerProfile => 'Профиль сервера';

  @override
  String get maskSelectProfile => 'Выбрать вручную';

  @override
  String get maskTestProfile => 'Проверить профиль';

  @override
  String get maskTestOnlyNote =>
      'Проверим только выбранный профиль. Если он сработает, Caelo запомнит его для этого сервера.';

  @override
  String get maskTestOnlyFailed =>
      'Профиль не прошёл проверку. Сохранённые настройки не изменились.';

  @override
  String get maskRevert => 'Вернуть сохранённый профиль';

  @override
  String get maskNetworkChanged => 'Сеть изменилась. Повторите проверку.';

  @override
  String get maskNetworkMobile => 'Мобильный интернет';

  @override
  String get maskNetworkOffline => 'Нет подключения к сети';

  @override
  String get maskAuto => 'Автоподбор';

  @override
  String get maskStability => 'Длительная проверка';

  @override
  String get maskStabilityNote =>
      'Проверим 4 ответа HTTPS с паузами по 5 с. Для VLESS откроем два потока одновременно. Для XHTTP при этом заново подключимся к серверу.';

  @override
  String get maskStabilitySearch =>
      'Если связь оборвётся, Caelo перейдёт к следующему профилю. Поиск может занять несколько минут.';

  @override
  String maskStabilityProgress(int count, int total) {
    return 'Получено ответов: $count из $total';
  }

  @override
  String get maskStable => 'Пробные запросы · 4 из 4';

  @override
  String get maskAutoNote =>
      'При подключении Caelo начинает с последнего рабочего профиля. Вы можете выбрать другой и проверить его вручную.';

  @override
  String get maskPriority => 'Стартовые профили';

  @override
  String get maskFind => 'Подобрать профиль';

  @override
  String get maskFinding => 'Подбираем профиль…';

  @override
  String maskSearching(int current, int total) {
    return '$current из $total';
  }

  @override
  String get maskStop => 'Остановить';

  @override
  String get maskStopping => 'Завершаем попытку…';

  @override
  String get maskFound => 'Профиль сохранён для этого сервера';

  @override
  String get maskNotFound =>
      'Ни один профиль не прошёл проверку. Проверьте сеть и повторите поиск.';

  @override
  String get maskUnsupported =>
      'Нет совместимых профилей для этой конфигурации.';

  @override
  String get maskSearchNote =>
      'Проверим совместимые варианты по очереди до первого успешного HTTPS-запроса. Поиск может занять несколько минут.';

  @override
  String get maskInUse => 'Текущий профиль';

  @override
  String get maskOn => 'Включена';

  @override
  String get maskOff => 'Выключена';

  @override
  String get maskIntro =>
      'Меняет начало прямого соединения с VPN-сервером. Выбранные профили применяются при следующем подключении.';

  @override
  String get maskProfiles => 'Профили';

  @override
  String get maskNone => 'Без маскировки';

  @override
  String get maskSearch => 'Название или код профиля';

  @override
  String get maskNoMatches => 'Нет подходящих профилей';

  @override
  String get maskReset => 'Вернуть начальные профили';

  @override
  String get maskProbe => 'Проверка сервера';

  @override
  String get maskProbeNote =>
      'Проверка выполняет HTTPS-запрос через выбранный узел. Системные маршруты не меняются.';

  @override
  String get maskTest => 'Проверить';

  @override
  String get maskTesting => 'Проверяем соединение…';

  @override
  String get maskOK => 'Пробный запрос прошёл';

  @override
  String get maskFailed =>
      'Сервер не ответил или профиль несовместим. Попробуйте другой вариант.';

  @override
  String get maskConnected =>
      'Для проверки отключите VPN. Изменения настроек применятся при следующем подключении.';

  @override
  String get maskUse => 'Выбрать для подключения';

  @override
  String get maskSaveError => 'Не удалось сохранить выбор.';

  @override
  String get maskLoadError => 'Не удалось загрузить профили.';

  @override
  String get maskTestNode => 'Сервер для проверки';

  @override
  String get maskUdpTitle => 'UDP · AWG и HTTP/3';

  @override
  String get maskUdpNote =>
      'В AmneziaWG профиль действует и при обновлении ключей. Для VLESS через HTTP/3 доступны совместимые варианты начала обмена.';

  @override
  String get maskTcpNote =>
      'Для VLESS поверх TCP. Профили с записями TLS доступны только при TLS. Для HTTP/3 выберите UDP.';

  @override
  String maskOnResume(int seconds) {
    return 'После паузы $seconds с';
  }

  @override
  String maskInterval(int seconds) {
    return 'При обмене раз в $seconds с';
  }

  @override
  String maskWrites(int count) {
    return 'Записей TCP — $count';
  }

  @override
  String maskPadding(int size) {
    return 'Дополнение 1–$size Б';
  }

  @override
  String get maskBefore => 'До рукопожатия';

  @override
  String get maskAfter => 'После рукопожатия';

  @override
  String get maskByte => 'Б';

  @override
  String get maskMs => 'мс';

  @override
  String get maskFallback => 'Выберите профиль ещё раз';

  @override
  String get maskCurrent => 'Сервер выбран. Запустите VPN на главном экране.';

  @override
  String get maskDefault => 'Основной';

  @override
  String get diagnostics => 'Диагностика';

  @override
  String get diagnosticLog => 'Журнал диагностики';

  @override
  String get diagnosticLogOn => 'Вести журнал диагностики';

  @override
  String get diagnosticLogNote =>
      'По умолчанию выключено. Журнал хранится на устройстве. В выгрузке видны названия серверов, профили, тип сети и счётчики трафика. Ключи, адреса и ссылки скрыты.';

  @override
  String get trafficChecking => 'Проверяем интернет';

  @override
  String get trafficVerified => 'Интернет через VPN проверен';

  @override
  String get trafficNoReply =>
      'Нет подтверждения доступа в интернет. Проверки через VPN не прошли.';

  @override
  String get trafficNotVerified =>
      'VPN активен. Прохождение трафика через туннель не подтверждено.';

  @override
  String get trafficDnsIssue =>
      'По IP ответ есть, но DNS не смог найти адрес по имени.';

  @override
  String get trafficPartial =>
      'Активны отдельные маршруты. Проверка интернета пропущена.';

  @override
  String get trafficTest => 'Проверить интернет';

  @override
  String get trafficLast => 'Последняя проверка';

  @override
  String get trafficDeviceFailed =>
      'Запрос из Xray прошёл. Запросы телефона через системный VPN не прошли.';

  @override
  String get trafficBothFailed =>
      'Запросы с телефона и из Xray не прошли. Соединение с выходом VPN не подтверждено.';

  @override
  String get trafficEngineStalled =>
      'Пакеты поступают в Xray. Счётчик отправки на сервер не вырос.';

  @override
  String get trafficOutboundOnly =>
      'VPN отправил данные, но за время проверки ничего не получил.';

  @override
  String get trafficNoPackets =>
      'Контрольные запросы не прошли. Счётчик отправки VPN не вырос.';

  @override
  String get trafficOnlyIP =>
      'Основная проверка не прошла. Резервный адрес ответил.';

  @override
  String get trafficHttpsFailure =>
      'В туннеле есть обмен данными, но обе проверки HTTPS завершились ошибкой.';

  @override
  String get logShareError =>
      'Не удалось выгрузить журнал. Попробуйте скопировать его.';

  @override
  String get logIntro =>
      'События приложения, ядра и туннеля. Время указано в UTC.';

  @override
  String get viewLog => 'Посмотреть журнал';

  @override
  String get logCopy => 'Скопировать';

  @override
  String get logClear => 'Очистить';

  @override
  String get logExport => 'Выгрузить';

  @override
  String get logCopied => 'Скопировано';

  @override
  String get logCleared => 'Очищено';

  @override
  String get logEmpty => 'Пока ничего не записано';

  @override
  String get logDisabled => 'Запись выключена';

  @override
  String get updates => 'Обновления';

  @override
  String get checkForUpdates => 'Проверять обновления';

  @override
  String get updateCheckNote =>
      'Caelo спрашивает у статического файла, есть ли версия новее. Запрос не содержит идентификаторов и одинаков у всех установок, а когда поднят туннель — идёт через него. Выключатель прекращает отправку, а не прячет ответ.';

  @override
  String get checkNow => 'Проверить сейчас';

  @override
  String get updateChecking => 'Проверяем…';

  @override
  String get updateCurrent => 'У вас последняя версия';

  @override
  String updateFound(String version) {
    return 'Доступна версия $version';
  }

  @override
  String updateDownload(String size) {
    return 'Скачать ($size МБ)';
  }

  @override
  String get updateDownloading => 'Скачиваем…';

  @override
  String get updateInstalling => 'Передано установщику';

  @override
  String get updateNeedsPermission =>
      'Android должен разрешить Caelo устанавливать обновления.';

  @override
  String get updateOpenSettings => 'Открыть настройки';

  @override
  String get updateNotOurs => 'Скачанный файл не подписан Caelo и был удалён.';

  @override
  String get updateFailed => 'Скачивание не завершилось.';

  @override
  String get updateHandOverFailed =>
      'Не удалось запустить установщик. Файл скачан и проверен — его не открыл Android.';

  @override
  String get automaticServer => 'Автоматически';

  @override
  String get automaticServerDescription => 'Выбирается сам';

  @override
  String get automaticallyChosen => 'Выбран автоматически';

  @override
  String get noServers => 'Серверов пока нет. Добавьте подписку в настройках.';

  @override
  String get noServerReachable =>
      'Ни один сервер не ответил. Проверьте интернет и попробуйте ещё раз.';

  @override
  String get chosenServerUnreachable =>
      'Этот сервер не отвечает. Выберите другой или «Автоматически».';

  @override
  String get startupUnconfirmed =>
      'При запуске VPN не удалось получить ответ через сервер. Попробуйте другой профиль или сервер.';

  @override
  String get forgetAccountTitle => 'Отключить аккаунт?';

  @override
  String get forgetAccountMessage =>
      'Серверы и конфигурации будут удалены с этого устройства. Чтобы вернуться, понадобится ссылка приглашения.';

  @override
  String get forgetAccountConfirm => 'Отключить';

  @override
  String get updateNotInstalled => 'Обновление не установилось';

  @override
  String get updateNotInstalledExplanation =>
      'Если вы отменили установку, ничего страшного — можно попробовать ещё раз. Если Android сообщил о конфликте пакетов, удалите Caelo и установите новую версию со страницы релизов.';

  @override
  String get updateTryAgain => 'Попробовать снова';

  @override
  String get subscriptionGone =>
      'Подписка больше не действует. Получите новую ссылку приглашения и вставьте её: Настройки → Отключить аккаунт.';

  @override
  String get connectionLost =>
      'Сервер перестал отвечать. Проверьте подключение или выберите другой сервер.';

  @override
  String get serverMaintenance => 'На обслуживании';

  @override
  String get serverNotIssued =>
      'Сейчас недоступен: сервер не выдал подключение';

  @override
  String chosenServerRemoved(String name) {
    return 'Сервер $name удалён из подписки. Выберите другой или нажмите ещё раз — подключимся автоматически.';
  }

  @override
  String get qrPointCamera => 'Наведите камеру на QR-код подписки в панели';

  @override
  String get qrNotInvitation =>
      'Это не QR-код приглашения Caelo. Откройте подписку в панели и отсканируйте её код.';

  @override
  String get qrCameraUnavailable =>
      'Камера недоступна. Разрешите Caelo пользоваться камерой в настройках телефона или вставьте ссылку приглашения.';

  @override
  String get updateInstallationNotStarted => 'Установка не началась';

  @override
  String get updateWindowsInstallerStopped =>
      'Возможно, вы отменили запрос разрешения Windows, или установщик не смог продолжить. Caelo остаётся открытым. Можно попробовать ещё раз.';

  @override
  String get updateInstall => 'Обновить';

  @override
  String get updateInstallingNow => 'Устанавливаем обновление…';

  @override
  String get updateLinuxFailed =>
      'Обновление не установилось. Можно обновить вручную: sudo apt upgrade (или sudo dnf upgrade caelo).';

  @override
  String get updateWindowsHandOverFailed =>
      'Не удалось запустить установщик. Файл скачан и проверен — попробуйте ещё раз или запустите установщик со страницы релизов.';

  @override
  String get serviceNeedsRelogin =>
      'Caelo пока не может обратиться к своей службе. Выйдите из системы и войдите снова (или перезагрузитесь), чтобы сеанс получил выданный доступ.';

  @override
  String get serviceNeedsGroup =>
      'Caelo не может обратиться к своей службе: нет доступа. Выполните в терминале: sudo usermod -aG caelo \$USER — затем выйдите из системы и войдите снова.';

  @override
  String get linkAddTitle => 'Добавить подписку?';

  @override
  String linkAddMessage(String host) {
    return 'Ссылка от $host. Caelo будет подключаться через серверы этой подписки.';
  }

  @override
  String get linkAddConfirm => 'Добавить';

  @override
  String get linkReplaceTitle => 'Заменить подписку?';

  @override
  String linkReplaceMessage(String host) {
    return 'Ссылка от $host. Подписка на этом устройстве будет отключена, а её серверы удалены: вернуть её можно только по её ссылке.';
  }

  @override
  String get linkReplaceConfirm => 'Заменить';

  @override
  String get linkKnownTitle => 'Уже добавлена';

  @override
  String get linkKnownMessage => 'Эта подписка уже есть на этом устройстве.';

  @override
  String get linkFailedTitle => 'Не удалось добавить подписку';

  @override
  String get subscriptionEmpty =>
      'В подписке пока нет серверов. Спросите того, кто дал ссылку.';

  @override
  String subscriptionSkipped(int count, String reasons) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Не показано $count серверов: эта версия Caelo их не поддерживает',
      few: 'Не показаны $count сервера: эта версия Caelo их не поддерживает',
      one: 'Не показан $count сервер: эта версия Caelo его не поддерживает',
    );
    return '$_temp0 ($reasons).';
  }

  @override
  String get packetTransportStopped =>
      'Передача в VPN остановилась. Отключите VPN и подключитесь снова. До отключения трафик остаётся заблокированным.';
}
