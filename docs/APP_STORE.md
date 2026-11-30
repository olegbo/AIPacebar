# Mac App Store listing and review

- Name: **AIPacebar**
- Primary language: **Russian**
- Subtitle: **Темп недельного лимита**
- Category: **Utilities**
- Bundle ID: **dev.oleg.aipacebar**
- SKU: **aipacebar-macos**
- Support: <https://github.com/olegbo/AIPacebar/issues>
- Privacy policy: <https://github.com/olegbo/AIPacebar/blob/main/docs/PRIVACY.md>
- Screenshot: [AppStore-onboarding.jpg](AppStore-onboarding.jpg) (1280 × 800, in-app setup window with sample data)
- Keywords (RU): `лимит,меню,неделя,расход,прогресс,рабочее время`

## Описание

AIPacebar показывает недельные лимиты Claude и Codex прямо в строке меню macOS. Цветные полосы показывают расход, а белая отметка — сколько рабочего времени уже прошло. Можно настроить рабочие дни и часы, выбрать одного или двух провайдеров и узнать, когда сбросится лимит.

Codex подключается через вход в ChatGPT. Для Claude нужна совместимая подписка и снимок, который экспортируется через status line Claude Code. В демо-режиме можно посмотреть интерфейс на примерах без входа.

AIPacebar — независимая утилита и не связана с Anthropic или OpenAI.

## Review notes

AIPacebar is a menu-bar utility. On first launch, the setup window opens. Click **Открыть демо** (Open Demo) to display two sample weekly limits without an account or an external executable. You can also select **Демо-режим** (Demo Mode) by clicking the AIPacebar pill in the macOS menu bar. The values are labelled as sample data. Choose **Выйти из демо** to return to live mode.

For live Codex usage, choose **Войти в Codex…** (Sign in to Codex) and complete the OpenAI device authorization flow for your own account. The app bundles an OpenAI Codex app-server under its upstream license. It launches only that helper, signed to inherit App Sandbox, and does not invoke the installed Codex CLI.

Claude is optional. Its provider-generated usage snapshot contains only the usage percentage and epoch reset time. Choose **Подключить папку Claude…** to grant read-only access to the folder containing `claude-weekly.json`. The demo does not require Claude Code or any external tool.

No login credentials are required to review the demo. No app-specific account is created.

## Sample snapshot for import testing

Save as `claude-weekly.json` in a dedicated folder. Replace the example reset time with a future Unix timestamp if needed.

```json
{"used_percentage":53.5,"resets_at":4102444800}
```
