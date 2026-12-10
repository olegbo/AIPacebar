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

### Выпуски 10 декабря 2026 года

- [GitHub 1.0.1 Preview](https://github.com/olegbo/AIPacebar/releases/tag/v1.0.1-preview.1) содержит DMG и ZIP для macOS 13+ на Apple silicon и Intel. Это ad-hoc-подпись без нотарификации. Публичный вариант исключает код чтения данных входа Claude и использует снимок status line. Локальная сборка из исходников может опрашивать Claude напрямую.
- К тому же выпуску приложены архив Ubuntu/Debian и пакет `aipacebar-collector_1.0.1_all.deb` с контрольными суммами SHA-256. Обновление через `apt upgrade` требует подключения [подписанного репозитория](https://olegbo.github.io/AIPacebar/). См. [порядок публикации APT](PUBLISH_APT.md).
- Публикация на GitHub не обновляет Mac App Store. iPhone 1.0 (100) и 1.0 (101) выпущены отдельным каналом TestFlight.

Перед публикацией Mac проверяйте `lipo -archs`, `codesign --verify --strict`, целостность ZIP и DMG и совпадение SHA-256 с файлами в GitHub. Если при параллельной сборке падают тесты Codex с короткими тайм-аутами, повторите полный прогон через `swift test --no-parallel`.

## Mac App Store

Коротко: `fastlane mac release` собирает архив, загружает dSYM в Sentry, экспортирует pkg и отправляет его в App Store Connect. Подробности есть в [BUILD.md](BUILD.md#mac-app-store). Ниже описано, что делает каждый шаг.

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

Сборка и загрузка одной командой `fastlane ios beta`. Номер сборки берётся автоматически. Подготовка ключей, ручной путь и типичные ошибки описаны в [BUILD.md](BUILD.md#iphone).
