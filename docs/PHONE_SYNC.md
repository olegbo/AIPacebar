# Виджет AIPacebar для iPhone

На iOS 26+ в приложении и виджетах видны две пилюли, по одной для Claude и Codex. Верхняя полоска показывает расход недельного лимита, нижняя — время с начала недельного окна. Например, `5.5 vs 6/7` означает, что израсходовано 5.5 из 7 долей лимита и прошло 6 из 7 дней. В режиме экрана блокировки iOS тонирует виджет, поэтому полоски различаются яркостью. Live Activity не используется. Mac берёт лимиты из тех же источников, что и пилюли в строке меню. При включённой синхронизации Mac собирает оба замера, даже если в строке меню видна только одна пилюля.

Сервис на FastAPI хранит последний замер и регистрацию виджета в PostgreSQL. Redis будит обработчик пушей после записи. Если сигнал потеряется, обработчик повторно проверит очередь в PostgreSQL. Когда расход или дата сброса меняются, сервис отправляет пуш WidgetKit. Пуш не содержит процент расхода, он просит iOS перечитать замер. Если изменилось только время замера, сервис сохраняет его без пуша. [Документация WidgetKit](https://developer.apple.com/documentation/widgetkit/updating-widgets-with-widgetkit-push-notifications).

## Дизайн пилюль

![Согласованный макет двух стеклянных пилюль с логотипами Claude и Codex](pace-pills-mockup.svg)

Слева в каждой пилюле логотип без названия. Верхняя полоска показывает расход в цвете провайдера, нижняя — время на общей серебристой шкале. Для Claude используется терракотовый `#D97757`, для Codex — сине-фиолетовый градиент по мотивам иконки OpenAI. Эффект стекла создают прозрачный фон и блик по ободку. [Палитра Claude](https://platform.claude.com/docs/en/manage-claude/oauth-apps/linked-billing/link-button) · [Иконка Codex](https://cdn.openai.com/pdf/8a9f00cf-d379-4e20-b06f-dd7ba5196a11/OAI_WhitePaper_Codex-maxxing26.pdf#page=14).

`5.5 vs 6/7` — это 5.5 из 7 долей недельного лимита и 6 из 7 прошедших дней. Первое число — доля лимита, а не счётчик токенов. Второе считается от начала окна конкретного провайдера, независимо от рабочих часов.

[Превью из общего SwiftUI-компонента](pace-pills-preview.png) показывает три варианта сверху вниз: строка меню macOS, цветные пилюли iPhone и монохромная версия для экрана блокировки. На экране блокировки оттенок выбирает iOS, поэтому в монохромном варианте полоски различаются яркостью. [Режимы WidgetKit](https://developer.apple.com/documentation/widgetkit/WidgetRenderingMode).

## Локальный запуск на Mac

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

`http://127.0.0.1:8766/healthz` проверяет доступность PostgreSQL и Redis. Для теста с iPhone запустите тот же процесс с `--host 0.0.0.0` в доверенной сети Wi-Fi и укажите в приложении LAN-адрес Mac, например `http://mac.local:8766`. Не выставляйте этот HTTP-порт в интернет. Чтобы видеть расход вне домашней сети, нужен доступный iPhone HTTPS-адрес или приватная сеть. Пуш сам данные не приносит.

### Подключить Mac и iPhone

1. В `~/Library/Application Support/AIPacebar/phone-sync.json` создайте конфигурацию ниже с ключом записи и ограничьте доступ к файлу командой `chmod 600`. Для sandbox-сборки используйте папку `Library/Application Support/AIPacebar` внутри контейнера приложения. AIPacebar перечитывает файл после каждого успешного замера. Без файла синхронизация выключена. Демо-данные не отправляются.
2. Выполните `xcodegen generate --spec iOS/project.yml` и откройте `iOS/AIPacebarPhone.xcodeproj`. Схема `AIPacebarPhone` использует Team ID `XCM3V46RCT`. Для установки на iPhone настройте App Group `group.dev.oleg.aipacebar.phone` для приложения и расширения и включите Push Notifications. Идентификатор приложения — `dev.oleg.aipacebar.phone`.
3. В iOS-приложении укажите адрес сервиса и *ключ чтения*. Нажмите «Сохранить и обновить» и дайте приложению доступ к локальной сети, если iOS спросит. Добавьте прямоугольный виджет AIPacebar под часами вручную. Это одноразовая настройка.
4. Чтобы включить пуши, задайте `APNS_TEAM_ID`, `APNS_KEY_ID` и `APNS_KEY_FILE` в `.env` и перезапустите сервис. Нужен ключ APNs вашей команды с доступом к приложению. Для сборки разработки оставьте `APNS_ENVIRONMENT=development`. Без ключа сервис работает, а виджет обновляется по расписанию iOS.

Пример `phone-sync.json` для Mac:

```json
{"baseURL":"http://127.0.0.1:8766","writerKey":"PASTE_WRITER_KEY_HERE"}
```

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

iOS-бета находится в отдельной [карточке AIPacebar for iPhone](https://appstoreconnect.apple.com/apps/6843359513/distribution). Она использует Bundle ID `dev.oleg.aipacebar.phone` и внутреннюю группу `AIPacebar Internal`. Карточка macOS с Apple ID `6841218762` остаётся отдельной.

Для архива Release используются профили `AIPacebar Phone App Store` и `AIPacebar Widget App Store`, сертификат Apple Distribution команды `XCM3V46RCT` и экспорт с параметром `testFlightInternalTestingOnly`. Для пушей в TestFlight сервису нужно передавать `APNS_ENVIRONMENT=production`. Сборки Debug продолжают использовать среду разработки.

Сервис хранит процент расхода, время исходного замера и время сброса отдельно для каждого провайдера. Приложение и виджет переводят процент расхода и календарное время в доли от семи. После 20 минут без свежего замера он показывает значок часов рядом с устаревшим значением, а после сброса ждёт первый замер нового окна. Старые сборки iPhone продолжают читать только Codex. Время смены состояния и фактическое обновление после пуша определяет iOS.

### Проверка

```sh
cd service
PACE_TEST_DATABASE_URL=postgresql://127.0.0.1:5437/aipacebar_sync uv run --locked python -m pytest -q
```

Тесты используют отдельную схему PostgreSQL и отдельный канал Redis. APNs в тестах заменяется заглушкой. Для проверки на iPhone добавьте виджет, заблокируйте телефон, дождитесь изменения расхода Codex и запишите три отметки времени: когда Mac увидел новый замер, когда APNs доставила уведомление, когда изменилась цифра под часами.
