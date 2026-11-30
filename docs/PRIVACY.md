# Конфиденциальность AIPacebar

AIPacebar не передаёт данные разработчику, не показывает рекламу, не включает аналитические SDK и не выполняет трекинг. Выбранные провайдеры, рабочие дни и часы хранятся локально. В Mac App Store версии macOS также сохраняет разрешение на чтение папки Claude, которую вы выбрали.

**Claude.** Приложение читает только процент недельного лимита и время сброса из локального снимка. AIPacebar не обращается к API Anthropic и не получает данные входа, содержимое чатов или журналы Claude Code.

**Codex.** Выпуск GitHub запрашивает данные лимита у локально установленного Codex CLI. Версия Mac App Store использует встроенный официальный Codex app-server. Вход и сетевые запросы к OpenAI обрабатывает сам Codex. Встроенный helper хранит собственную сессию внутри контейнера macOS, а интерфейс AIPacebar не читает и не передаёт токены. Выход из Codex доступен в меню версии Mac App Store. Данные, передаваемые OpenAI в рамках работы Codex, обрабатываются согласно [политике OpenAI](https://openai.com/policies/privacy-policy/).

Вопросы по приватности можно отправить через [страницу поддержки](https://github.com/olegbo/AIPacebar/issues). Не прикладывайте свои токены, ключи или файлы сессий.

## Privacy policy (English)

AIPacebar does not send data to its developer, use analytics or advertising SDKs, or track users. It stores work hours, workdays and provider preferences on your Mac. The Mac App Store edition stores macOS's read permission for the Claude folder you choose.

For Claude, AIPacebar reads only the weekly usage percentage and reset time from a local status-line snapshot. It does not contact Anthropic or access Claude credentials, transcripts or logs.

For Codex, the GitHub edition reads weekly usage from the user-installed Codex CLI. The Mac App Store edition embeds OpenAI's Codex app-server. Codex handles sign-in and requests to OpenAI. The embedded helper keeps its session inside the macOS app container and the AIPacebar UI never reads or shares the tokens. Sign-out is available in the Store edition's menu. OpenAI's handling of Codex data is governed by its [privacy policy](https://openai.com/policies/privacy-policy/).

For questions, see [AIPacebar support](https://github.com/olegbo/AIPacebar/issues). Do not include credentials or session files in public reports.
