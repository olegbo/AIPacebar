# AIPacebar для Ubuntu и Debian

Сборщик отправляет недельные лимиты Claude Code и Codex в AIPacebar для iPhone. Он работает в фоне под вашим пользователем. Открывать терминальную сессию каждый раз не нужно. Одна установка обслуживает одного Linux-пользователя.

## Установка

Понадобятся Python 3.10+, пользовательский systemd и уже настроенный вход в Claude Code или Codex. Можно пользоваться одним из двух провайдеров. Запускайте команды без `sudo`, под тем же пользователем, который вошёл в CLI.

Скачайте `AIPacebar-collector-linux.tar.gz` и соседний файл `.sha256` со [страницы релиза](https://github.com/olegbo/AIPacebar/releases/tag/v1.0.1-preview.1). Из каталога загрузок выполните:

```sh
sha256sum -c AIPacebar-collector-linux.tar.gz.sha256 &&
tar -xzf AIPacebar-collector-linux.tar.gz &&
./AIPacebar-collector-linux/install.sh
```

Установщик копирует сборщик в `~/.local/bin` и запускает пользовательский таймер. При обновлении повторите установку. Облачный ключ и существующие привязки сохранятся, если вы оставили прежний каталог конфигурации.

Для работы после выхода из SSH и перезагрузки проверьте `loginctl show-user "$(id -un)" -p Linger`. Если значение `no`, пользователь с нужными правами может включить lingering командой `loginctl enable-linger "$(id -un)"`.

## Подключение iPhone

```sh
~/.local/bin/aipacebar-collector pair
```

В AIPacebar на iPhone откройте «Источники», укажите имя машины и вставьте код. Он одноразовый и действует пять минут. В разделе «Виджет на экране блокировки» можно включить этот источник вместе со вторым.

## Проверка, пауза и удаление

```sh
systemctl --user status aipacebar-collector.timer
journalctl --user -u aipacebar-collector.service -n 30
~/.local/bin/aipacebar-collector check-claude
~/.local/bin/aipacebar-collector check-codex
```

Остановка таймера через `systemctl --user disable --now aipacebar-collector.timer` не удаляет уже отправленные данные. Чтобы удалить замеры с облачного сервера и отключить все iPhone этого источника, выполните `~/.local/bin/aipacebar-collector delete-cloud-data`.

Сборщик отправляет в облако AIPacebar только проценты, время замера и время сброса. Учётные данные не передаются в AIPacebar. [Настройка нестандартных путей и подробности синхронизации](https://github.com/olegbo/AIPacebar/blob/main/docs/PHONE_SYNC.md#сборщик-для-ubuntu-и-debian).
