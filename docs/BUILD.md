# Сборка и загрузка в Apple

Здесь собрано всё, что нужно, чтобы собрать AIPacebar локально и отправить iPhone- или Mac-сборку в TestFlight и App Store. Подробности о карточках, ревью и GitHub-релизах есть в [RELEASING.md](RELEASING.md).

## Коротко

```sh
fastlane ios beta                # iPhone → TestFlight, внутренняя группа
fastlane ios release             # iPhone → App Store Connect, сборка годится для ревью
fastlane ios release submit:true # то же, плюс отправка версии на ревью
fastlane mac release             # Mac App Store → App Store Connect / TestFlight
```

Номер сборки лейна берёт сам: последний номер в App Store Connect плюс один. Версия берётся из `iOS/project.yml` для iPhone и из `project.yml` для Mac. Оба значения можно задать явно: `fastlane ios beta build:14 version:0.2.0`. Узнать следующий свободный номер без сборки: `fastlane ios next_build` или `fastlane mac next_build`.

Лейны вызывают те же shell-скрипты из `scripts/`, поэтому ручной путь (ниже) работает и без fastlane.

## Подготовка Mac один раз

1. Xcode с iOS и macOS SDK, вход в аккаунт команды `XCM3V46RCT` (Xcode → Settings → Accounts).
2. Инструменты: `brew install xcodegen fastlane sentry-cli`, [uv](https://docs.astral.sh/uv/) для Python-проверки TestFlight.
3. В связке ключей должен быть сертификат **Apple Distribution** команды `XCM3V46RCT`. Для Mac App Store нужен ещё **Mac Installer Distribution**.
4. Для iPhone установлены профили `AIPacebar Phone App Store` и `AIPacebar Widget App Store`. Mac-сборка подписывается автоматически, и Xcode сам скачивает профили.
5. API-ключ App Store Connect команды `XCM3V46RCT`: ID `A693629KWY`, файл `~/.appstoreconnect/private_keys/AuthKey_A693629KWY.p8`. Issuer ID берётся из App Store Connect или из настроенного локального хранилища: Users and Access → Integrations → App Store Connect API.
6. Скопировать `fastlane/.env.example` в `fastlane/.env` и заполнить `ASC_KEY_ID` и `ASC_ISSUER_ID`. Если ключ лежит в другом месте, указать `ASC_KEY_PATH`. Файл `fastlane/.env` в git не попадает, fastlane читает его сам при каждом запуске.
7. Для Mac App Store в тот же `.env` добавить `SENTRY_DSN` (Client Keys проекта `aipacebar` на `sentry.olegb.dev`) и `SENTRY_AUTH_TOKEN` с правом загружать debug files.

Проверка, что ключ работает: `fastlane ios next_build` печатает номер.

## iPhone

`fastlane ios beta` выполняет:

1. Получает следующий свободный номер сборки из App Store Connect.
2. `scripts/archive-phone.sh`: `xcodegen generate --spec iOS/project.yml`, затем Release-архив с ручной подписью Apple Distribution в `build/AIPacebarPhone.xcarchive`. Номер и версия одинаковые у приложения и виджета.
3. `scripts/upload-phone-testflight.sh`: экспортирует IPA с `testFlightInternalTestingOnly` в `build/phone-testflight-export-<build>/`, загружает её через лейн `iphone_testflight` и запускает `scripts/testflight-internal.py`. Этот скрипт до 10 минут ждёт, пока Apple обработает сборку, и проверяет, что она попала в группу **AIPacebar Internal Auto**. Если сборки там нет, добавляет её.

`fastlane ios release` делает то же без флага internal-only, так что сборку можно выбрать на странице версии и отправить на ревью. С `submit:true` лейн после обработки отправляет версию на ревью через `deliver`. Метаданные и скриншоты при этом не трогаются, их ведут вручную по [APP_STORE_IOS.md](APP_STORE_IOS.md). Ручной релиз после одобрения (`automatic_release: false`).

Для ручной сборки задайте `NEXT_BUILD_NUMBER` и `APP_VERSION` по данным App Store Connect.

```sh
BUILD_NUMBER="$NEXT_BUILD_NUMBER" APP_VERSION="$APP_VERSION" ./scripts/archive-phone.sh
./scripts/upload-phone-testflight.sh build/AIPacebarPhone.xcarchive            # internal
./scripts/upload-phone-testflight.sh --app-store build/AIPacebarPhone.xcarchive # для ревью
```

### Без API-ключа

Если в окружении нет `ASC_KEY_ID` и `ASC_ISSUER_ID`, `scripts/upload-phone-testflight.sh` загружает сборку через учётку, под которой залогинен Xcode (Settings → Accounts). Fastlane в этом случае не нужен. Номер сборки придётся задать вручную: если он занят, Apple отклонит загрузку с ошибкой «The bundle version must be higher than the previously uploaded version: ‘N’», и тогда нужно повторить с N + 1. Проверить, попала ли сборка в группу TestFlight, без ключа нельзя. Обычно Apple сама раздаёт её в **AIPacebar Internal Auto** после обработки.

```sh
BUILD_NUMBER="$NEXT_BUILD_NUMBER" APP_VERSION="$APP_VERSION" ./scripts/archive-phone.sh
./scripts/upload-phone-testflight.sh build/AIPacebarPhone.xcarchive
```

Для подписи и загрузки нужны доступ к Связке ключей и сеть. Если Xcode сообщает `Failed to Use Accounts` или не находит `Xcode-Token`, используйте API-ключ App Store Connect. Уже подписанный архив можно загрузить этим способом без пересборки, если Apple ещё не приняла его.

### Загруженные сборки

| Дата | Версия | Сборка | Как | Что внутри |
|---|---|---|---|---|
| 2026-12-06 | 0.1.0 | 14 | Xcode-учётка, internal | метки на пилюлях (`PacePillView`), до коммита |
| 2026-12-06 | 0.1.0 | 15 | Xcode-учётка, internal | крупные янтарные риски текущих значений на пилюлях |
| 2026-12-10 | 1.0 | 100 | API-ключ, internal | Несколько машин, Keychain, один источник в виджете |
| 2026-12-10 | 1.0 | 101 | API-ключ, internal | До двух источников одновременно на экране блокировки |

Обе сборки 1.0 проверены в группе **AIPacebar Internal Auto**. Тег GitHub `v1.0.1-preview.1` относится к Mac и Linux. В публичном `main` есть переключатели двух источников из сборки 101. Для архива с нужным номером по-прежнему задавайте номер сборки явно. Номера в таблице исторические. Перед выпуском проверяйте следующий номер в App Store Connect. Если Apple уже приняла IPA, но проверка не дождалась обработки, повторите проверку для нужной версии, а не загрузку:

```sh
uv run --project service --locked python scripts/testflight-internal.py \
  --version 1.0 --build 101 --wait-seconds 600 --apply
```

## Mac App Store

`fastlane mac release` выполняет:

1. Получает следующий свободный номер macOS-сборки.
2. `scripts/archive-store.sh` с `APPLE_TEAM_ID=XCM3V46RCT`. Внутри `scripts/prepare-store.sh` скачивает закреплённый Codex app-server (проверка SHA-256), склеивает universal-бинарник, собирает иконки и запускает `xcodegen generate`. Архив попадает в `build/AIPacebar.xcarchive`, скрипт проверяет подпись и обе архитектуры.
3. `scripts/upload-store-symbols.sh` загружает dSYM этого архива в Sentry. Шаг пропускается, если запустить с `no_sentry:true` без `SENTRY_DSN`. Такая сборка не будет присылать отчёты о сбоях.
4. `scripts/export-store.sh` экспортирует `build/store-export/AIPacebar.pkg`.
5. Загружает pkg в App Store Connect. Сборка появляется в TestFlight для macOS и на странице версии. С `submit:true` лейн дожидается обработки и отправляет версию на ревью.

Для ручной сборки задайте `NEXT_BUILD_NUMBER` и `APP_VERSION` по данным App Store Connect.

```sh
APPLE_TEAM_ID=XCM3V46RCT APP_BUILD_NUMBER=5 SENTRY_DSN=… ./scripts/archive-store.sh
SENTRY_URL=https://sentry.olegb.dev SENTRY_ORG=sentryolegbdev SENTRY_PROJECT=aipacebar \
  ./scripts/upload-store-symbols.sh
APPLE_TEAM_ID=XCM3V46RCT ./scripts/export-store.sh
```

Готовый pkg можно загрузить через Transporter или Xcode Organizer.

Перед ревью Mac-версии проверить пакет на чистом Mac: индикатор, демо, вход и выход Codex, обновление снимка Claude после выбора папки и перезапуска.

## Локальная сборка и тесты

```sh
swift test                              # тесты Mac-приложения и UsageCore
./scripts/test-claude-export.sh         # экспорт status line Claude
./scripts/build-app.sh --install        # build/AIPacebar.app → /Applications
./scripts/package-release.sh            # universal ZIP-превью в build/release/
./scripts/archive-store.sh              # Store-архив с ad-hoc подписью, без аккаунта
```

Тесты сервиса синхронизации описаны в [PHONE_SYNC.md](PHONE_SYNC.md#проверка). GitHub Actions на каждый push запускает `swift test`, проверку экспорта Claude и собирает превью. Jenkins на `wps3` тестирует и выкатывает сервис (см. [PRODUCTION_OPS.md](PRODUCTION_OPS.md)).

## Частые проблемы

- **`fastlane requires your locale to be set to UTF-8`**: в `fastlane/.env` должны быть `LC_ALL` и `LANG` из примера, либо их нужно экспортировать в shell.
- **`App Store Connect key not found`**: проверить имя файла `AuthKey_<KEY_ID>.p8` или задать `ASC_KEY_PATH`.
- **Ошибка профиля при архиве iPhone**: профили `AIPacebar Phone App Store` и `AIPacebar Widget App Store` устарели или не установлены. Скачать их заново в Developer → Profiles и открыть двойным щелчком.
- **`The bundle version must be higher`**: номер уже занят сборкой, которая ещё обрабатывается. Запустить с `build:<номер+1>`.
- **Fastlane не находит Issuer ID**: загрузить через учётку Xcode (раздел «Без API-ключа») или дописать `ASC_ISSUER_ID` в `fastlane/.env`.
- **Из песочницы Claude Code** сетевые вызовы к Apple и связка ключей недоступны. Лейны нужно запускать из обычного терминала или с отключённой песочницей.
