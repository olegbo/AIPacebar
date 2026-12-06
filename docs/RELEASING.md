# Выпуск AIPacebar

## GitHub

GitHub-сборка поддерживает Codex через локальный CLI и Claude через [официальную status line Claude Code](https://code.claude.com/docs/en/statusline#rate-limit-fields). Данные входа обоих провайдеров остаются у их собственных клиентов.

1. Исходники проекта публикуются под MIT в [olegbo/AIPacebar](https://github.com/olegbo/AIPacebar). Не добавлять `.claude/`, локальные сборки или сертификаты.
2. Запустить `swift test`. GitHub Actions повторит тесты и загрузит универсальное превью как артефакт CI. Workflow не публикует релизы.
3. Для локального превью запустить `./scripts/package-release.sh`. ZIP и SHA-256 появляются в `build/release/`. Превью без нотарификации не является готовым публичным установочным файлом.
4. Для публичного ZIP использовать сертификат **Developer ID Application** своего аккаунта и настроенный профиль `notarytool`. Скрипт подписывает приложение, ждёт нотарификации, прикрепляет и проверяет билет, затем пакует ZIP. Не добавлять ключи в репозиторий.

```bash
APP_VERSION=1.0 APP_BUILD_NUMBER=1 \
APP_SIGN_IDENTITY='Developer ID Application: …' \
NOTARY_PROFILE='…' ./scripts/package-release.sh --notarize
```

5. Проверить скачанный ZIP на чистом Mac, включая Gatekeeper, первый запуск в меню-баре, работу с авторизованным Codex и экспортом Claude, ошибки без CLI и без снимка, сброс и автозапуск. Проверить обе архитектуры. Опубликовать проверенный ZIP и SHA-256 через GitHub Releases. У сборок без Developer ID и нотарификации оставлять пометку pre-release. [Нотарификация macOS](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/).

Черновик примечаний к выпуску:

> AIPacebar показывает недельные лимиты Claude и Codex и сравнивает расход с вашим рабочим временем. Для Claude требуется подключить экспорт status line, для Codex — установить CLI и войти в него. macOS 13+, Apple silicon и Intel.

## Mac App Store

Работаем с существующей [карточкой AIPacebar в App Store Connect](https://appstoreconnect.apple.com/apps/6841218762/distribution/macos/version/inflight). Её Apple ID — `6841218762`, Bundle ID — `dev.oleg.aipacebar`. В App Store Connect и Xcode выбирайте команду, которой принадлежит эта карточка. В командах сборки ниже указан её Team ID `XCM3V46RCT`.

Для тестов APNs выбирайте эту же команду в Apple Push Notifications Console и подписывайте тестовую сборку в ней. Если в консоли открыта другая команда, переключите команду или Apple Account. Не меняйте команду подписи ради доступа к консоли.

Store-версия собирается отдельной схемой Xcode. Она включает App Sandbox, читает снимок Claude из выбранной пользователем папки и запускает встроенный подписанный Codex app-server. Для Codex нужен отдельный вход в этой версии приложения. Используется собственный каталог helper-процесса внутри контейнера. Установленный в системе CLI не нужен. Для проверки без аккаунта есть явный «Демо-режим».

```bash
brew install xcodegen
./scripts/archive-store.sh                     # локальный архив с ad-hoc подписью
APPLE_TEAM_ID=XCM3V46RCT ./scripts/archive-store.sh
APPLE_TEAM_ID=XCM3V46RCT ./scripts/export-store.sh
```

Последние команды требуют входа в Xcode или командного API-ключа App Store Connect с доступом к команде AIPacebar. Для API-ключа задайте `ASC_KEY_PATH`, `ASC_KEY_ID` и `ASC_ISSUER_ID`. Для экспорта Xcode использует профиль Mac App Store, Apple Distribution и Mac Installer Distribution. Скрипты не отправляют приложение в Apple. Ожидаемые результаты — `build/AIPacebar.xcarchive` и `build/store-export/AIPacebar.pkg`.

При сборке для публикации задайте `SENTRY_DSN` из Client Keys проекта `aipacebar` и следующий свободный `APP_BUILD_NUMBER` в App Store Connect. Без DSN архив можно собрать для локальной проверки, но отчёты о сбоях отправляться не будут. После архивации перед экспортом загрузите символы того же архива:

```bash
# SENTRY_AUTH_TOKEN заранее загрузить из хранилища секретов.
SENTRY_URL=https://sentry.olegb.dev SENTRY_ORG=sentryolegbdev SENTRY_PROJECT=aipacebar \
  ./scripts/upload-store-symbols.sh
```

Перед отправкой:

1. Загрузить сборку через Xcode Organizer и выбрать её на странице версии в существующей карточке AIPacebar.
2. Заполнить [карточку и инструкции для ревьюера](APP_STORE.md), URL приватности и поддержки, возрастную анкету и сведения об экспортном соответствии. Указать English (U.S.) основным языком, добавить Russian и загрузить [английский](AppStore-onboarding-en.jpg) и [русский](AppStore-onboarding-ru.jpg) скриншоты размером 1280 × 800. Для пересъёмки запустить `./scripts/capture-store-screenshot.sh en docs/AppStore-onboarding-en.jpg` или `./scripts/capture-store-screenshot.sh ru docs/AppStore-onboarding-ru.jpg`. [Требования Apple к скриншотам](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/#mac).
3. Проверить подписанный пакет на чистом Mac: индикатор, демо, вход и выход Codex, а также обновление снимка Claude после выбора папки и перезапуска. Только потом отправлять версию на ревью.

[Требования App Sandbox](https://developer.apple.com/documentation/security/app-sandbox) · [Импорт пользовательских файлов](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox) · [Подпись вложенного helper](https://developer.apple.com/documentation/xcode/embedding-a-helper-tool-in-a-sandboxed-app).

Codex app-server входит только в Store-сборку. Скрипт подготовки проверяет SHA-256 официальных архивов, а пакет включает файлы лицензии и уведомлений Codex. MIT распространяется на собственный код AIPacebar, не на Codex. [Релиз Codex](https://github.com/openai/codex/releases/tag/rust-v0.172.0).

## TestFlight для iPhone

Сборку подписываем командой `XCM3V46RCT`. Выберите следующий свободный номер
сборки в App Store Connect. Номер меняется одновременно у приложения и виджета.

```bash
BUILD_NUMBER=12
xcodegen generate --spec iOS/project.yml
xcodebuild -project iOS/AIPacebarPhone.xcodeproj -scheme AIPacebarPhone \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$PWD/build/AIPacebarPhone.xcarchive" \
  "CURRENT_PROJECT_VERSION=$BUILD_NUMBER" CODE_SIGN_STYLE=Manual \
  'CODE_SIGN_IDENTITY=Apple Distribution' \
  'PACE_IOS_APP_PROFILE=AIPacebar Phone App Store' \
  'PACE_IOS_WIDGET_PROFILE=AIPacebar Widget App Store' archive

./scripts/upload-phone-testflight.sh build/AIPacebarPhone.xcarchive
```

Перед загрузкой задайте `ASC_KEY_PATH`, `ASC_KEY_ID` и `ASC_ISSUER_ID` для команды
AIPacebar. Скрипт экспортирует IPA локально, загружает её через Fastlane и
проверяет, что сборка доступна в `AIPacebar Internal Auto`. Эта сборка
предназначена для внутренних тестеров. Для сборки, которую можно отправить на
публичное ревью, используйте `--app-store` перед путём к архиву. Этот параметр
меняет экспорт, но не отправляет сборку на ревью. Если Apple уже приняла IPA, но проверка
доступности не дождалась обработки, не загружайте её повторно:

```bash
uv run --project service --locked python scripts/testflight-internal.py \
  --version 0.1.0 --build "$BUILD_NUMBER" --wait-seconds 600 --apply
```
