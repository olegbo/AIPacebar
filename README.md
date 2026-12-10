# AIPacebar

Индикатор в строке меню macOS для недельных лимитов Claude и Codex и месячных лимитов Cursor. Интерфейс на русском, если русский выбран первым в языках macOS, иначе на английском.

- У каждого провайдера своя пилюля с логотипом. На Mac верхняя полоска показывает расход, нижняя — сколько рабочих часов по графику уже прошло с начала недельного окна. Ночью и в выходные по графику нижняя полоска не движется.
- `0.8 vs 0.3/7` на Mac означает, что израсходовано 0.8 из 7 долей лимита и прошло 0.3 из 7 долей запланированного рабочего времени. Подключённый iPhone использует тот же график, но набор пилюль выбирается отдельно на iPhone.
- При наведении: процент лимита, сколько прошло недели по календарю и по рабочему времени, когда сброс.
- В меню можно независимо включать пилюли Claude, Codex, Cursor Models и Cursor Other Models. Если включено больше двух пилюль, они занимают две колонки. Если все выключены, остаётся значок AIPacebar.
- Цвет всей пилюли плавно меняется от зелёного через жёлтый к красному. Жёлтый означает, что расход идёт вровень с рабочим временем. Чем сильнее расход отстаёт или опережает, тем заметнее зелёный или красный оттенок. Без данных пилюля серая.
- В том же меню можно обновить данные, изменить рабочий график и настроить автозапуск.

«Неделя» здесь означает 7-дневное окно лимита, которое заканчивается в момент сброса, а не календарную неделю.

Рабочий график, видимые пилюли и выбор автозапуска автоматически общие для версии Mac App Store и сборок Mac, подписанных командой AIPacebar. При обновлении приложение переносит предыдущие настройки, если их ещё нет в общем контейнере. Подключать папку вручную не нужно. Локальные сборки без подписи команды используют отдельный файл в Application Support. Данные входа и настройка синхронизации iPhone не переносятся.

## Откуда данные

**Claude.** При локальной сборке из исходников приложение может запрашивать недельный лимит у Anthropic (`api.anthropic.com/api/oauth/usage`, те же цифры, что в `/usage`) с токеном входа Claude Code из Связки ключей или `~/.claude/.credentials.json`. Это недокументированный API, он может измениться. При первом запуске macOS может запросить доступ к Связке ключей. Публичное превью с GitHub и версия Mac App Store используют снимок status line и не читают этот токен.

Если API недоступен, локальная сборка тоже читает снимок недельного лимита из [официальной status line Claude Code](https://code.claude.com/docs/en/statusline#rate-limit-fields). Снимок содержит только процент расхода и время сброса. Он обновляется во время работы Claude Code. Если снимок старше трёх часов, пилюля тускнеет, рядом с числом появляются часы, а в подсказке указана дата замера.

Чтобы подключить Claude, поместите приложение в `/Applications` и добавьте поле `statusLine` в пользовательский `~/.claude/settings.json`, не перезаписывая остальные настройки:

```json
{
  "statusLine": {
    "type": "command",
    "command": "/Applications/AIPacebar.app/Contents/Resources/claude-statusline-export"
  }
}
```

Если status line уже настроена, сохраните её и добавьте вызов экспортёра в существующий скрипт, после чтения входного JSON в переменную `input`:

```sh
printf '%s' "$input" | /Applications/AIPacebar.app/Contents/Resources/claude-statusline-export
```

В версии Mac App Store после первого экспорта выберите «Подключить Claude…» и укажите папку `~/Library/Application Support/AIPacebar`. Достаточно разрешения на чтение.

Claude Code обновляет снимок во время работы, начиная с первого ответа в сессии, для поддерживаемых подписок (Pro, Max и Ultra). Выберите Claude в меню AIPacebar и нажмите «Обновить». Приложение не запускает Claude Code ради опроса и не показывает выдуманный ноль после сброса, пока нового снимка нет.

**Codex.** Приложение запускает `codex app-server` и вызывает метод `account/rateLimits/read` по JSON-RPC через stdio. Из этого же источника берёт данные `/status` в самом CLI. Вход выполняет Codex (`codex login`), его токены приложение не читает. Протокол помечен в Codex как экспериментальный. Бинарник ищется в `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin`, `~/.npm-global/bin`, `~/.bun/bin`, а потом через `zsh -lc 'command -v codex'`.

При первом запуске Codex включается, если найден его CLI. Claude подключается автоматически при наличии снимка или вручную через меню. Выбранный режим сохраняется.

**Cursor.** Войдите в настольное приложение Cursor и включите «Cursor Models» или «Cursor Other Models» в разделе «Показывать в строке меню». Можно включить обе пилюли. Они показывают расход и рабочий темп в процентах за расчётный период Cursor. В версии Mac App Store сначала нажмите «Подключить папку Cursor…» и выберите `~/Library/Application Support/Cursor/User/globalStorage`.

AIPacebar использует локальную сессию приложения Cursor и недокументированный API кабинета. Сессия браузера не используется. Если API не возвращает отдельный лимит для этого аккаунта, на пилюле будет прочерк. Cursor пока не синхронизируется с iPhone.

AIPacebar перечитывает источники каждые 5 минут, после выхода из сна и после сброса лимита.

В AIPacebar на iPhone можно подключить несколько машин и выбрать до двух источников для виджета на экране блокировки. [Настройка синхронизации и виджета](docs/PHONE_SYNC.md).

## Ubuntu и Debian

Сборщик AIPacebar опрашивает недельные лимиты Claude Code и Codex в фоне и отправляет их на iPhone. [Установка и подключение через APT или архив](collector/README.md). Для сопровождения см. [публикацию APT-пакетов](docs/PUBLISH_APT.md) и [архитектуру синхронизации](docs/SYNC_DESIGN.md).

## Сборка

```sh
./scripts/build-app.sh            # build/AIPacebar.app
./scripts/build-app.sh --install  # плюс копия в /Applications
open build/AIPacebar.app
swift test
```

## Публичная сборка

Превью для GitHub поддерживает Codex через установленный CLI и Claude через локальный экспорт status line.

```sh
./scripts/package-release.sh  # универсальный ZIP и SHA-256 в build/release/
```

Для релиза и Mac App Store см. [подготовку к публикации](docs/RELEASING.md). Исходник иконки — [SVG](Assets/AIPacebar.svg). Чтобы обновить PNG после правки SVG, выполните `rsvg-convert -w 1024 -h 1024 Assets/AIPacebar.svg -o Assets/AIPacebar.png`, затем запустите `./scripts/build-icons.sh`.

## Сборка и загрузка в Apple

iPhone- и Mac-сборки собираются и загружаются в App Store Connect через fastlane. Номер сборки лейн берёт сам: последний номер в App Store Connect плюс один.

```sh
cp fastlane/.env.example fastlane/.env  # один раз: ASC_KEY_ID, ASC_ISSUER_ID, для Mac ещё SENTRY_*
fastlane ios beta                       # iPhone → TestFlight для внутренних тестеров
fastlane ios release                    # iPhone, сборка для ревью; submit:true отправит на ревью
fastlane mac release                    # Mac App Store: архив, dSYM в Sentry, pkg, загрузка
```

Команда разработчика `XCM3V46RCT`. API-ключ App Store Connect: `A693629KWY`, файл `~/.appstoreconnect/private_keys/AuthKey_A693629KWY.p8`. Issuer ID берётся в App Store Connect → Users and Access → Integrations.

Если API-ключа нет, iPhone-сборку можно загрузить через учётку, под которой залогинен Xcode. Номер в этом случае задаётся вручную, следующий свободный — 15:

```sh
BUILD_NUMBER=15 ./scripts/archive-phone.sh
./scripts/upload-phone-testflight.sh build/AIPacebarPhone.xcarchive
```

Сертификаты, профили, ручной путь без fastlane, история загрузок и частые ошибки описаны в [BUILD.md](docs/BUILD.md).

## Поддержка и лицензия

[Загрузки](https://github.com/olegbo/AIPacebar/releases) · [Сообщить об ошибке](https://github.com/olegbo/AIPacebar/issues) · [Конфиденциальность](docs/PRIVACY.md) · [MIT](LICENSE)
