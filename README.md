# AIPacebar

Индикатор в меню-баре macOS: сколько недельного лимита подписки Claude и Codex уже израсходовано, в «днях» из 7, и успеваете ли вы в рабочий темп. Интерфейс на русском, если русский выбран первым в языках macOS, иначе на английском.

- Для каждого провайдера своя пилюля: слева метка (`CL` — Claude, `CX` — Codex), справа заливка по расходу лимита и подпись `2.1/7`.
- Белая вертикальная черта показывает, сколько рабочего времени текущей недели уже прошло.
- Цвет: синий, пока расход не обгоняет рабочее время; оранжевый, если обгоняет меньше чем на 0.7 дня; красный, если больше.
- При наведении: процент лимита, сколько прошло недели по календарю и по рабочему времени, когда сброс.
- По клику: те же данные, обновление, рабочие часы и дни, выбор провайдеров, автозапуск.

«Неделя» здесь означает 7-дневное окно лимита, которое заканчивается в момент сброса, а не календарную неделю.

## Откуда данные

**Claude.** AIPacebar читает локальный снимок недельного лимита из [официальной status line Claude Code](https://code.claude.com/docs/en/statusline#rate-limit-fields). Снимок содержит только процент расхода и Unix-время сброса. Приложение не читает данные входа и не обращается к API Anthropic.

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

AIPacebar перечитывает источники каждые 5 минут, после выхода из сна и после сброса лимита.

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

## Поддержка и лицензия

[Загрузки](https://github.com/olegbo/AIPacebar/releases) · [Сообщить об ошибке](https://github.com/olegbo/AIPacebar/issues) · [Конфиденциальность](docs/PRIVACY.md) · [MIT](LICENSE)
