# Обновление APT-репозитория AIPacebar

Репозиторий доступен по адресу [olegbo.github.io/AIPacebar](https://olegbo.github.io/AIPacebar/). GitHub Pages обслуживает корень ветки `apt` с файлом `.nojekyll`. Исходники сборщика и инструкция находятся в основной ветке. На Debian или Ubuntu нужны `dpkg-deb` и `apt-ftparchive` из пакета `apt-utils`.

1. Соберите новую версию и добавьте её в каталог `pool` чистого checkout ветки `apt`.
2. Обновите индекс. Сохраните предыдущие пакеты в `pool`, чтобы скачивание уже начатых обновлений не прерывалось.

```sh
./scripts/package-collector-deb.sh VERSION /путь/к/ветке-apt/pool
./scripts/index-collector-apt.sh /путь/к/ветке-apt
```

Подпишите новый `Release` ключом AIPacebar. Отпечаток ключа указан в [инструкции установки](../collector/README.md#установка-через-apt). На машине публикации GPG-хранилище находится в `~/.local/share/aipacebar-apt/gnupg`, пароль — в Связке ключей пользователя публикации.

```sh
cd /путь/к/ветке-apt
key=E85372CA3A3D11DB3578464D5313A7E528B4A890
ring="$HOME/.local/share/aipacebar-apt/gnupg"
security find-generic-password -a aipacebar-apt -s dev.oleg.aipacebar.apt-signing -w |
  gpg --homedir "$ring" --batch --yes --pinentry-mode loopback --passphrase-fd 0 \
    --local-user "$key" --digest-algo SHA256 --output InRelease --clearsign Release
security find-generic-password -a aipacebar-apt -s dev.oleg.aipacebar.apt-signing -w |
  gpg --homedir "$ring" --batch --yes --pinentry-mode loopback --passphrase-fd 0 \
    --local-user "$key" --digest-algo SHA256 --armor --output Release.gpg --detach-sign Release
```

Проверьте подпись публичным ключом. Опубликуйте пакет и оба файла подписи в одном коммите ветки `apt`. После выкладки проверьте `apt update` и `apt-cache policy aipacebar-collector` на Debian или Ubuntu. Приватный ключ и его пароль в GitHub не добавляются.

## Проверка выпуска

- Исходники и скрипты находятся в `main`, а открытый ключ, пакеты и подписанные метаданные — в `apt`. Не заменяйте опубликованный `.deb` другим содержимым под тем же номером. Выпустите новую версию и подпишите новые индексы.
- После публикации дождитесь статуса Pages `built` и HTTP 200 для `InRelease` с публичного HTTPS-адреса. Наличие файла в ветке Git не означает, что он уже доступен APT.
- На Debian для 1.0.1 проверили подпись, `apt-cache policy`, скачивание и SHA-256. `apt-get -s upgrade` предложил 1.0.0 → 1.0.1. Использовали временные списки APT и копию состояния пакетов, не меняя системную установку.
- Инструкция проверяет отпечаток и отклоняет файл с дополнительными первичными ключами. Не отключайте проверку подписи. При переносе машины публикации нужна защищённая резервная копия ключа и пароль из Связки ключей.
- Пакет не создаёт облачный источник и не включает таймер. Пользователь выполняет `init` и включает свой таймер. При переходе с архива [удалите старые файлы, которые перекрывают пакет](../collector/README.md#переход-с-архива-на-пакет), не удаляя конфигурацию.
