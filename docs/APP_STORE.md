# Mac App Store listing and review

- Name: **AIPacebar**
- Primary language: **English (U.S.)**
- Additional language: **Russian**
- Category: **Utilities**
- Bundle ID: **dev.oleg.aipacebar**
- App Store Connect app ID: **6841218762** ([macOS version page](https://appstoreconnect.apple.com/apps/6841218762/distribution/macos/version/inflight))
- SKU: **aipacebar-macos**
- Support: <https://github.com/olegbo/AIPacebar/issues>
- Privacy policy: <https://github.com/olegbo/AIPacebar/blob/main/docs/PRIVACY.md>
- The app uses Russian only if Russian is the first preferred language in macOS. Otherwise it uses English.
- App Privacy: **Diagnostics → Crash Data**, for **App Functionality**, not linked to the user and not used for tracking.

## English (U.S.)

- Subtitle: **Stay on pace with AI limits**
- Screenshot: [English onboarding](AppStore-onboarding-en.jpg), 1280 × 800
- Keywords: `weekly,usage,quota,menu bar,limits,work hours,progress`

AIPacebar shows your Claude and Codex weekly limits in the macOS menu bar. The colored bars show usage, while a white marker shows how much of your scheduled work time has passed. Set your workdays and hours, view one or both providers, and see when each limit resets.

Connect Codex by signing in to ChatGPT. Claude requires a compatible subscription and a snapshot from the Claude Code status line. Try Demo Mode to explore the app with sample data and no sign-in.

AIPacebar is an independent utility and is not affiliated with Anthropic or OpenAI.

## Русский

- Подзаголовок: **Темп недельного лимита**
- Скриншот: [Русское окно подключения](AppStore-onboarding-ru.jpg), 1280 × 800
- Ключевые слова: `лимит,меню,неделя,расход,прогресс,рабочее время`

AIPacebar показывает недельные лимиты Claude и Codex прямо в строке меню macOS. Цветные полосы показывают расход, а белая отметка — сколько рабочего времени уже прошло. Можно настроить рабочие дни и часы, выбрать одного или двух провайдеров и узнать, когда сбросится лимит.

Codex подключается через вход в ChatGPT. Для Claude нужна совместимая подписка и снимок, который экспортируется через status line Claude Code. В демо-режиме можно посмотреть интерфейс на примерах без входа.

AIPacebar — независимая утилита и не связана с Anthropic или OpenAI.

## Review notes

AIPacebar is a menu-bar utility. On first launch, the setup window opens. Click **Open Demo** (Russian: **Открыть демо**) to display two sample weekly limits without an account or an external executable. You can also select **Demo Mode** (Russian: **Демо-режим**) by clicking the AIPacebar pill in the macOS menu bar. The values are labelled as sample data. Choose **Exit Demo Mode** to return to live mode.

For live Codex usage, choose **Sign in to Codex…** and complete the OpenAI device authorization flow for your own account. The app bundles an OpenAI Codex app-server under its upstream license. It launches only that helper, signed to inherit App Sandbox, and does not invoke the installed Codex CLI.

Claude is optional. Its provider-generated usage snapshot contains only the usage percentage and epoch reset time. Choose **Choose Claude folder…** to grant read-only access to the folder containing `claude-weekly.json`. The demo does not require Claude Code or any external tool.

No login credentials are required to review the demo. No app-specific account is created.

## Sample snapshot for import testing

Save as `claude-weekly.json` in a dedicated folder. Replace the example reset time with a future Unix timestamp if needed.

```json
{"used_percentage":53.5,"resets_at":4102444800}
```
