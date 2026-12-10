# AIPacebar для Ubuntu и Debian

Сборщик отправляет недельные лимиты Claude Code и Codex в AIPacebar для iPhone. Он работает в фоне под вашим пользователем. Открывать терминальную сессию каждый раз не нужно. Одна установка обслуживает одного Linux-пользователя.

## Установка через APT

Пакет подходит для Ubuntu 22.04+ и Debian 12+. Он не включает синхронизацию за вас. Для опроса лимитов понадобится вход хотя бы в один CLI, Claude Code или Codex.

Добавьте репозиторий с отдельным ключом подписи. Отпечаток ключа AIPacebar — `E853 72CA 3A3D 11DB 3578 464D 5313 A7E5 28B4 A890`.

```sh
sudo apt install ca-certificates curl gnupg
keyfile="$(mktemp)"
curl -fsSL https://olegbo.github.io/AIPacebar/aipacebar-archive-keyring.asc -o "$keyfile" &&
  fingerprint="$(gpg --batch --show-keys --with-colons "$keyfile" |
    awk -F: '$1 == "pub" { primary=1; next } $1 == "fpr" && primary { print $10; primary=0 }')" &&
  test "$fingerprint" = E85372CA3A3D11DB3578464D5313A7E528B4A890 &&
  sudo install -d -m 0755 /etc/apt/keyrings &&
  sudo install -m 0644 "$keyfile" /etc/apt/keyrings/aipacebar.asc &&
  printf '%s\n' 'deb [signed-by=/etc/apt/keyrings/aipacebar.asc] https://olegbo.github.io/AIPacebar/ ./' |
    sudo tee /etc/apt/sources.list.d/aipacebar.list &&
  sudo apt update &&
  sudo apt install aipacebar-collector
rm -f "$keyfile"
```

После установки запустите сборщик **без `sudo`**, под пользователем Claude Code или Codex:

```sh
/usr/bin/aipacebar-collector init
systemctl --user daemon-reload
systemctl --user enable --now aipacebar-collector.timer
systemctl --user start aipacebar-collector.service
```

Новые версии будут приходить через обычные `sudo apt update` и `sudo apt upgrade`. Облачная привязка и настройки остаются в домашнем каталоге пользователя.

### Переход с архива на пакет

Если сборщик уже установлен из архива, после установки `.deb` уберите старые пользовательские файлы, чтобы они не перекрывали пакет. Конфигурацию и ключ облака не удаляйте.

```sh
systemctl --user disable --now aipacebar-collector.timer
rm -f ~/.local/bin/aipacebar-collector \
  ~/.config/systemd/user/aipacebar-collector.service \
  ~/.config/systemd/user/aipacebar-collector.timer
systemctl --user daemon-reload
systemctl --user enable --now aipacebar-collector.timer
systemctl --user start aipacebar-collector.service
```

Если раньше включали резервный экспорт через status line Claude Code, после перехода выполните `/usr/bin/aipacebar-collector setup-claude`. Это обновит путь к сборщику.

## Установка из архива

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
aipacebar-collector pair
```

В AIPacebar на iPhone откройте «Источники», укажите имя машины и вставьте код. Он одноразовый и действует пять минут. В разделе «Виджет на экране блокировки» можно включить этот источник вместе со вторым.

## Проверка, пауза и удаление

```sh
systemctl --user status aipacebar-collector.timer
journalctl --user -u aipacebar-collector.service -n 30
aipacebar-collector check-claude
aipacebar-collector check-codex
```

Остановка таймера через `systemctl --user disable --now aipacebar-collector.timer` не удаляет уже отправленные данные. Чтобы удалить замеры с облачного сервера и отключить все iPhone этого источника, выполните `aipacebar-collector delete-cloud-data`. Если сборщик установлен из архива и `~/.local/bin` не входит в `PATH`, укажите полный путь к команде.

Сборщик отправляет в облако AIPacebar только проценты, время замера и время сброса. Учётные данные не передаются в AIPacebar. [Настройка нестандартных путей и подробности синхронизации](https://github.com/olegbo/AIPacebar/blob/main/docs/PHONE_SYNC.md#сборщик-для-ubuntu-и-debian).

Если один замер устарел, а другой свежий, не переподключайте iPhone вслепую. Код открывает уже сохранённые данные, а не запускает опрос. [Диагностика таймера и устаревших замеров](../docs/PHONE_SYNC.md#если-замеры-не-обновляются).
