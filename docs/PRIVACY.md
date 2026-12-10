# Конфиденциальность AIPacebar

AIPacebar не показывает рекламу, не собирает аналитику использования и не отслеживает пользователей. Выбранные провайдеры, рабочие дни и часы хранятся локально. В версии из Mac App Store macOS также сохраняет разрешение на чтение папки Claude, которую вы выбрали.

**Отчёты о сбоях.** Версия из Mac App Store отправляет разработчику через Sentry технические отчёты об аварийных завершениях приложения. Они нужны для исправления ошибок и могут содержать время сбоя, версию приложения и стек вызовов. Мы не связываем эти отчёты с учётными записями и не включаем в них токены, чаты или показатели лимитов. Версия с GitHub не отправляет такие отчёты.

**Claude.** Версия из Mac App Store читает только процент недельного лимита и время сброса из локального снимка. Она не обращается к API Anthropic и не получает данные входа, содержимое чатов или журналы Claude Code.

Выпуск с GitHub берёт недельный лимит у Anthropic: читает токен входа Claude Code из Связки ключей macOS или из `~/.claude/.credentials.json` и запрашивает `api.anthropic.com/api/oauth/usage`. Это те же цифры, что показывает `/usage` в Claude Code. Токен отправляется только в Anthropic, не сохраняется и не обновляется приложением. Из ответа используются процент недельного лимита и время сброса. Если запрос не удался, выпуск с GitHub читает локальный снимок, как версия из App Store. Содержимое чатов и журналы Claude Code приложение не читает.

**Codex.** Выпуск GitHub запрашивает данные лимита у локально установленного Codex CLI. Версия Mac App Store использует встроенный официальный Codex app-server. Вход и сетевые запросы к OpenAI обрабатывает сам Codex. Встроенный helper хранит собственную сессию внутри контейнера macOS, а интерфейс AIPacebar не читает и не передаёт токены. Выход из Codex доступен в меню версии Mac App Store. Данные, передаваемые OpenAI в рамках работы Codex, обрабатываются согласно [политике OpenAI](https://openai.com/policies/privacy-policy/).

Вопросы по приватности можно отправить через [страницу поддержки](https://github.com/olegbo/AIPacebar/issues). Не прикладывайте свои токены, ключи или файлы сессий.

**Cursor.** При включении пилюли AIPacebar читает токен входа из локальной базы Cursor и отправляет его только на `cursor.com` для запроса лимитов. AIPacebar не сохраняет токен и не читает сессию браузера, чаты или проекты. Версия Mac App Store сохраняет разрешение macOS на чтение выбранной папки Cursor. Замеры Cursor остаются на Mac.

**Виджет iPhone.** Если вы включили синхронизацию, Mac отправляет выбранному сервису процент расхода Claude и Codex, время замера и время сброса каждого лимита, рабочий график и часовой пояс Mac. Для совместимости со старыми сборками передаётся и выбор пилюль Claude и Codex на Mac. Выбор пилюль на iPhone хранится на телефоне и не отправляется серверу. Сервис хранит эти настройки, последние замеры, идентификатор установки и токен WidgetKit, если виджет его получил. При обновлении сервис передаёт Apple токен и сигнал перечитать данные. Цифры не входят в пуш. Токены входа Claude и Codex не передаются. Без настройки синхронизация выключена. Текущая версия для iPhone использует aipacebar.olegb.dev. Ручное подключение к локальному сервису было доступно в старых сборках. Данные облачной синхронизации можно удалить в меню AIPacebar на Mac. На Ubuntu и Debian для этого служит команда `aipacebar-collector delete-cloud-data`. При удалении данных все подключённые к источнику iPhone теряют доступ. Сборщик Linux передаёт только проценты и время замеров и сброса лимитов Claude и Codex.

## Privacy policy (English)

AIPacebar does not display ads, collect usage analytics, or track users. It stores work hours, workdays and provider preferences on your Mac. The Mac App Store edition stores macOS's read permission for the Claude folder you choose.

**iPhone widget.** If you enable sync, your Mac sends the usage percentage, observation time, and reset time for Claude and Codex to the selected sync service, along with the work schedule and Mac time zone. The visible Mac providers are also sent for compatibility with older builds. Your iPhone’s own provider selection stays on the device. The service stores these settings, the latest readings, an installation identifier, and a WidgetKit token if the widget receives one. The service sends Apple the token and a refresh signal, without usage values. It does not send Claude or Codex credentials. Sync is off until configured. The current iPhone app uses aipacebar.olegb.dev. Older builds supported manual connections to a local service. To remove cloud sync data and disconnect all paired iPhones, use the AIPacebar menu on your Mac or run `aipacebar-collector delete-cloud-data` on Ubuntu or Debian. The Linux collector sends only Claude and Codex usage percentages, observation times, and reset times.

**Crash reports.** The Mac App Store edition sends technical crash reports to the developer through Sentry to help fix crashes. They can include the crash time, app version, and stack trace. We do not link reports to accounts or include tokens, conversations, or quota information in them. The GitHub edition does not send crash reports.

For Claude, the Mac App Store edition reads only the weekly usage percentage and reset time from a local status-line snapshot. It does not contact Anthropic or access Claude credentials, transcripts or logs.

The GitHub edition gets the weekly limit from Anthropic. It reads Claude Code's sign-in token from the macOS Keychain or `~/.claude/.credentials.json` and requests `api.anthropic.com/api/oauth/usage`, the same numbers `/usage` shows in Claude Code. The token goes only to Anthropic; the app does not store or refresh it. It uses the weekly usage percentage and reset time from the reply. If the request fails, the GitHub edition reads the local snapshot instead, like the Store edition. It does not read transcripts or Claude Code logs.

For Codex, the GitHub edition reads weekly usage from the user-installed Codex CLI. The Mac App Store edition embeds OpenAI's Codex app-server. Codex handles sign-in and requests to OpenAI. The embedded helper keeps its session inside the macOS app container and the AIPacebar UI never reads or shares the tokens. Sign-out is available in the Store edition's menu. OpenAI's handling of Codex data is governed by its [privacy policy](https://openai.com/policies/privacy-policy/).

When a Cursor pill is enabled, AIPacebar reads the sign-in token from Cursor's local database and sends it only to `cursor.com` to fetch usage limits. AIPacebar does not store the token or read browser sessions, chats or projects. The Mac App Store edition saves macOS read permission for the Cursor folder you select. Cursor readings stay on the Mac.

For questions, see [AIPacebar support](https://github.com/olegbo/AIPacebar/issues). Do not include credentials or session files in public reports.
