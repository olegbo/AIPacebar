# Виджет AIPacebar для iPhone

На iOS 26+ пилюли Claude и Codex включаются независимо в разделе «Показывать на iPhone». Этот выбор сохраняется на телефоне и действует для приложения и виджетов. По умолчанию включены обе. Если выключить обе, виджет сообщит об этом. Настройки видимости Mac не меняются. Верхняя полоска показывает расход недельного лимита, нижняя — рабочее время по графику и часовому поясу Mac. Live Activity не используется.

Сервис FastAPI хранит в PostgreSQL последние замеры, настройки отображения и регистрацию виджета. Redis будит обработчик пушей после записи. Если сигнал потеряется, обработчик повторно проверит очередь в PostgreSQL. Когда меняется расход, дата сброса или настройки Mac, сервис отправляет пуш WidgetKit. Пуш не содержит процент расхода, он просит iOS перечитать замер. Если изменилось только время замера, сервис сохраняет его без пуша. [Документация WidgetKit](https://developer.apple.com/documentation/widgetkit/updating-widgets-with-widgetkit-push-notifications).

## Дизайн пилюль

![Согласованный макет двух стеклянных пилюль с логотипами Claude и Codex](pace-pills-mockup.svg)

Слева в каждой пилюле значок без названия. Верхняя полоска показывает расход в цвете провайдера, нижняя — рабочее время на общей голубой шкале. Для Claude используется терракотовый `#D97757`, для Codex — сине-фиолетовый градиент по мотивам иконки OpenAI. Эффект стекла создают прозрачный фон и блик по ободку. [Палитра Claude](https://platform.claude.com/docs/en/manage-claude/oauth-apps/linked-billing/link-button) · [Иконка Codex](https://cdn.openai.com/pdf/8a9f00cf-d379-4e20-b06f-dd7ba5196a11/OAI_WhitePaper_Codex-maxxing26.pdf#page=14).

В сборках App Store и виджете iPhone используются нейтральные значки Apple SF Symbols. Речевое облако обозначает Claude, терминал обозначает Codex. Ранние макеты выше сохраняют согласованный вариант с фирменными значками.

`0.8 vs 0.3/7` означает, что израсходовано 0.8 из 7 долей лимита, а с начала окна провайдера прошло 0.3 из 7 долей запланированных рабочих часов. Это не счётчик токенов или часов. Макет выше сохраняет первоначальный цветовой вариант.

[Превью из общего SwiftUI-компонента](pace-pills-preview.png) показывает три варианта сверху вниз: строка меню macOS, цветные пилюли iPhone и монохромная версия для экрана блокировки. На экране блокировки оттенок выбирает iOS, поэтому в монохромном варианте полоски различаются яркостью. [Режимы WidgetKit](https://developer.apple.com/documentation/widgetkit/WidgetRenderingMode).

## Локальный запуск на Mac

Этот стенд используется для разработки и старых сборок. В актуальной сборке iPhone адрес зафиксирован, локальное подключение из приложения недоступно.

Нужны `uv`, Python 3.12+, PostgreSQL и Redis из Homebrew. Если PostgreSQL и Redis уже запущены, переиспользуйте их.

```sh
brew install uv postgresql@18 redis
brew services start postgresql@18
brew services start redis
PGPORT=5437 "$(brew --prefix postgresql@18)/bin/createdb" aipacebar_sync
cd service
uv sync --locked
cp .env.example .env
chmod 600 .env
openssl rand -hex 32
openssl rand -hex 32
```

Запишите два разных случайных значения в `.env`, одно в `PACE_WRITER_KEY`, второе в `PACE_READER_KEY`. На этом Mac Homebrew PostgreSQL слушает на порту 5437, поэтому `DATABASE_URL=postgresql://127.0.0.1:5437/aipacebar_sync`. На другой машине замените порт в обеих командах, если он отличается.

```sh
uv run --locked --env-file .env uvicorn pace_sync:app --host 127.0.0.1 --port 8766
```

`http://127.0.0.1:8766/healthz` проверяет доступность PostgreSQL и Redis. Для теста со старой сборкой iPhone запустите тот же процесс с `--host 0.0.0.0` в доверенной сети Wi-Fi и укажите в приложении LAN-адрес Mac, например `http://mac.local:8766`. Не выставляйте этот HTTP-порт в интернет. Чтобы видеть расход вне домашней сети, нужен доступный iPhone HTTPS-адрес или приватная сеть. Пуш сам данные не приносит.

### Подключить Mac и старую сборку iPhone

1. В `~/Library/Application Support/AIPacebar/phone-sync.json` создайте конфигурацию ниже с ключом записи и ограничьте доступ к файлу командой `chmod 600`. Для sandbox-сборки используйте папку `Library/Application Support/AIPacebar` внутри контейнера приложения. AIPacebar перечитывает файл после каждого успешного замера. Без файла синхронизация выключена. Демо-данные не отправляются.
2. Выполните `xcodegen generate --spec iOS/project.yml` и откройте `iOS/AIPacebarPhone.xcodeproj`. Схема `AIPacebarPhone` использует Team ID `XCM3V46RCT`. Для установки на iPhone настройте App Group `group.dev.oleg.aipacebar.phone` для приложения и расширения и включите Push Notifications. Идентификатор приложения — `dev.oleg.aipacebar.phone`.
3. В iOS-приложении укажите адрес сервиса и *ключ чтения*. Нажмите «Сохранить и обновить» и дайте приложению доступ к локальной сети, если iOS спросит. Добавьте прямоугольный виджет AIPacebar под часами вручную. Это одноразовая настройка.
4. Чтобы включить пуши, задайте `APNS_TEAM_ID`, `APNS_KEY_ID` и `APNS_KEY_FILE` в `.env` и перезапустите сервис. Нужен ключ APNs вашей команды с доступом к приложению. Для сборки разработки оставьте `APNS_ENVIRONMENT=development`. Без ключа сервис работает, а виджет обновляется по расписанию iOS.

Пример `phone-sync.json` для Mac:

```json
{"baseURL":"http://127.0.0.1:8766","writerKey":"PASTE_WRITER_KEY_HERE"}
```

### Туннель для старой сборки

Направьте HTTPS-туннель на шлюз `mobile_gateway:app`, а не на основной FastAPI-сервис. В отдельном файле `.env.gateway` с правами `600` задайте `PACE_READER_KEY` из основной конфигурации и новый случайный `PACE_MOBILE_KEY`. На iPhone укажите публичный HTTPS-адрес и `PACE_MOBILE_KEY`. Ключ записи основного сервиса шлюзу не нужен.

```sh
uv run --locked --env-file .env.gateway uvicorn mobile_gateway:app --host 127.0.0.1 --port 8767 --no-access-log
```

Шлюз разрешает чтение замеров и настроек, а также регистрацию или отзыв токена виджета. Запись замеров и настроек и служебные маршруты снаружи недоступны. Для TestFlight выберите `APNS_ENVIRONMENT=production`. Готовность обработчика можно проверить локально через `/healthz` основного сервиса. Ответ `"apns": true` означает, что обработчик запущен, но не подтверждает доставку на iPhone. Её проверяют на заблокированном iPhone с выключенным Wi-Fi после изменения расхода.

### Ручная подпись сборки для iPhone

Если Xcode не может получить профили автоматически, установите профили iOS App Development из Apple Developer Console. Для этой команды они называются `AIPacebar Phone iOS Development` и `AIPacebar Widget iOS Development`. Для сборки из корня проекта передайте имена профилей явно:

```sh
xcodebuild -project iOS/AIPacebarPhone.xcodeproj -scheme AIPacebarPhone \
  -destination 'generic/platform=iOS' -derivedDataPath build/phone-device \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY='Apple Development' \
  PACE_IOS_APP_PROFILE='AIPacebar Phone iOS Development' \
  PACE_IOS_WIDGET_PROFILE='AIPacebar Widget iOS Development' build
```

Оба профиля должны включать один и тот же App Group, разрешение на пуши в среде разработки, сертификат подписи и нужный iPhone. Ключ APNs в профили не входит.

### TestFlight

iOS-бета находится в отдельной [карточке AIPacebar for iPhone](https://appstoreconnect.apple.com/apps/6843359513/distribution). Она использует Bundle ID `dev.oleg.aipacebar.phone` и внутреннюю группу `AIPacebar Internal Auto`. Карточка macOS с Apple ID `6841218762` остаётся отдельной.

Для архива Release используются профили `AIPacebar Phone App Store` и `AIPacebar Widget App Store`, сертификат Apple Distribution команды `XCM3V46RCT` и экспорт с параметром `testFlightInternalTestingOnly`. Для пушей в TestFlight сервису нужно передавать `APNS_ENVIRONMENT=production`. Сборки Debug продолжают использовать среду разработки.

Apple автоматически раздаёт новые iPhone-сборки группе **AIPacebar Internal Auto** после обработки. Для сборок из Xcode Cloud нужно отдельно проверить назначение. Скрипт загрузки считывает номер и версию из архива, ждёт обработки Apple и проверяет доступность именно этой сборки. Если её ещё нет в группе, скрипт добавляет её. Нужны `ASC_KEY_PATH`, `ASC_KEY_ID` и `ASC_ISSUER_ID` для команды AIPacebar. Старая группа **AIPacebar Internal** сохранена, новые сборки вручную туда добавлять не нужно. [Правила автораздачи Apple](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers).

```sh
fastlane ios beta   # архив, загрузка и проверка группы, см. BUILD.md
```

Если архив уже загружен через Xcode, повторно загружать его не нужно. Передайте фактическую версию и номер сборки:

```sh
uv run --project service --locked python scripts/testflight-internal.py \
  --version 0.1.0 --build 9 --wait-seconds 300 --apply
```

Сервис хранит процент расхода, время исходного замера и время сброса отдельно для каждого провайдера. Приложение и виджет переводят процент расхода и прошедшее рабочее время в доли от семи. Если сервер старой версии ещё не отдаёт настройки Mac, iPhone показывает локально выбранные источники и календарное время. После 20 минут без свежего замера он показывает значок часов рядом с устаревшим значением, а после сброса ждёт первый замер нового окна. Старые сборки iPhone продолжают читать только Codex. Время смены состояния и фактическое обновление после пуша определяет iOS.

### Проверка

```sh
cd service
PACE_TEST_DATABASE_URL=postgresql://127.0.0.1:5437/aipacebar_sync uv run --locked python -m pytest -q
```

Тесты используют отдельную схему PostgreSQL и отдельный канал Redis. APNs в тестах заменяется заглушкой. Для проверки на iPhone добавьте виджет, заблокируйте телефон, дождитесь изменения расхода Codex и запишите три отметки времени: когда Mac увидел новый замер, когда APNs доставила уведомление, когда изменилась цифра под часами.

## Облачное подключение

В разделе «Источники» на iPhone введите код или ключ чтения и нажмите «Подключить источник».
Если вы уже пользовались облаком, сохранённый ключ продолжит работать. Если
прежний ключ перенесли с туннеля на прод, подтвердите его в этом же поле.
Адрес задан в приложении, отдельный туннель не нужен.

Для нового iPhone в это же поле можно вставить одноразовый код из меню
AIPacebar на Mac. Код действует пять минут. Выбор Claude и Codex хранится на iPhone. Каждый источник использует свой рабочий график, если сборщик его передаёт.

Если Mac выключен или спит, сервер отдаёт последний замер. iOS сама решает, когда
обновить виджет. Отправка APNs не гарантирует немедленного обновления. Пункт
«Удалить данные облачной синхронизации» удаляет замеры, настройки и подключения
iPhone с облачного сервера. Он не отключает ранее настроенный локальный сервис.

## Сборщик для Ubuntu и Debian

Установите сборщик от имени пользователя, под которым уже работают Claude Code и Codex. У каждого пользователя своё облачное подключение. Переустановка файлов не меняет подключение, пока сохранён каталог конфигурации. Ключ записи хранится в `~/.config/aipacebar/collector.json` с правами `0600`. Для конфигурации сборщик учитывает `XDG_CONFIG_HOME`.

```sh
install -d ~/.local/bin ~/.config/systemd/user
install -m 0755 collector/pace-collector.py ~/.local/bin/aipacebar-collector
install -m 0644 collector/aipacebar-collector.service collector/aipacebar-collector.timer ~/.config/systemd/user/
~/.local/bin/aipacebar-collector check-codex
~/.local/bin/aipacebar-collector init
~/.local/bin/aipacebar-collector check-claude
systemctl --user daemon-reload
systemctl --user enable --now aipacebar-collector.timer
systemctl --user start aipacebar-collector.service
```

Для запуска после выхода из SSH и до первого входа после перезагрузки проверьте `loginctl show-user "$(id -un)" -p Linger`. Если непрерывный сбор нужен, а значение равно `no`, включите его через `loginctl enable-linger "$(id -un)"` от пользователя с нужными правами.

Если Codex установили позже или перенесли, выполните `~/.local/bin/aipacebar-collector init --codex /путь/к/codex`. Облачный ключ и привязка к iPhone сохранятся.

Если используете нестандартные `XDG_CONFIG_HOME` или `CODEX_HOME`, задайте их перед `init`. Команда сохраняет пути в `~/.config/aipacebar/systemd.env`, чтобы таймер после перезагрузки использовал тот же профиль. Ключей в этом файле нет.

Claude и Codex обновляются в фоне, без открытой сессии. Для Claude сборщик использует уже настроенный вход Claude Code и опрашивает лимит примерно раз в пять минут. `setup-claude` можно использовать дополнительно для замеров из status line, если прямой опрос недоступен. В AIPacebar отправляются только замеры, а учётные данные Claude Code используются локально для запроса к Anthropic.

Запустите `~/.local/bin/aipacebar-collector pair`, вставьте одноразовый код в разделе «Источники» на iPhone и задайте имя. Повторный код от того же источника обновляет привязку. В разделе «Виджет на экране блокировки» можно отметить до двух источников. Виджет покажет их одновременно. Для нескольких источников нужны актуальные версии облачного API и приложения iPhone.

Чтобы удалить облачные замеры Linux и отключить все iPhone от этого источника, выполните `~/.local/bin/aipacebar-collector delete-cloud-data`. Сборщик удалит локальный ключ после подтверждения сервера. Таймер останется включён, но перестанет отправлять данные. Для новой синхронизации снова выполните `init`. Удаление источника в приложении iPhone отзывает доступ только этого телефона, не удаляя данные на сервере.

## Прод на wps3

Облачный API `cloud:app` работает отдельно от локального `pace_sync:app`.
Публичный адрес — `https://aipacebar.olegb.dev`. Nginx принимает HTTPS и передаёт
запросы на `127.0.0.1:8874`. Продовая база находится на `postgresql-147` в приватной сети. AIPacebar
подключается по TLS с проверкой имени сервера (`sslmode=verify-full`). Нативный
Redis на localhost используется для уведомлений воркера.

Из корня репозитория Jenkins выполняет `Jenkinsfile`: поднимает временные
PostgreSQL и Redis только на время тестов, выполняет тесты, выкладывает проверенный коммит из `main`
в отдельный каталог и переключает `current`. При неудачной проверке возвращает
предыдущий релиз. Конфигурация задачи находится в `deploy/jenkins-job.xml`.
Jenkins опрашивает Bitbucket каждые пять минут.

Первичная настройка хоста выполняется администратором через
`deploy/bootstrap-wps3.sh`. Рабочий файл окружения находится в
`/var/www/aipacebar/shared/.env` и создаётся по `deploy/production.env.example`.
Пароль PostgreSQL хранится в `shared/postgresql.pgpass` с правами `0600`.
Публичный сертификат базы лежит в `shared/postgresql-147.crt`. Ключ APNs хранится
отдельно с правами `0600`. Перед первым запуском настройте
ключ и его ID, затем создайте принадлежащий root файл
`/etc/aipacebar-deploy.ready` и выполните сборку в Jenkins. Без этого файла
проверяются тесты, а выкладка пропускается. После развёртывания проверьте
`/healthz`, выдачу кода, чтение с iPhone и обновление виджета на реальном устройстве.
Не переносите персональную базу с Mac в прод. Резервные копии продовой базы
настраиваются на сервере PostgreSQL.
