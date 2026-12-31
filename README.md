# IKEv2 VPN — Omarchy Bar Widget

A bar widget for [Omarchy](https://omarchy.org/) that manages **IKEv2 VPN** tunnels (NetworkManager `strongswan` plugin) with split-tunneling in mind: internet traffic stays local, and only the networks you list go through the VPN.

Plugin ID: `io.github.sky-digger.ikev2vpn`

## Features

- Bar shield icon with clear color states:
  - **Green** — an IKEv2 tunnel is connected.
  - **Red** — a connection attempt is in progress or the last connection attempt failed (stays red until the next attempt or disconnect).
  - **Default bar color (outline shield)** — disconnected.
- Click-to-open popup card (localized in English and Russian):
  - List of IKEv2 (`strongswan`) VPN profiles with live status, inner tunnel IP, and per-profile **Connect / Disconnect** buttons.
  - Explicit profile selection: click a row to edit it, and connecting another profile automatically disconnects the currently active IKEv2 tunnel so routes never overlap.
  - Edit **username**, **VPN subnets** (`remote-ts`), and **password** without losing other profile settings. Passwords are hidden in the UI and never echoed in error output.
  - **New profile wizard**: create a fresh IKEv2 EAP (username/password) split-tunnel profile with server, username, subnets, and optional password. New profiles are created with `ipv4.never-default=yes` so they do not hijack default internet routing.
- Right-click on the bar icon toggles the currently selected profile without opening the popup.
- Event-driven status updates via `nmcli monitor` (no periodic polling timers while idle).

## Dependencies

Required system packages:

- `networkmanager` (provides `nmcli` and libnm introspection) — already installed on Omarchy.
- `networkmanager-strongswan` — NetworkManager IKEv2/strongswan plugin (`org.freedesktop.NetworkManager.strongswan`).
- `python-gobject` (PyGObject, `gi.repository.NM`) and Python 3 — used by the bundled `vpn_ctl.py` helper to read profile settings safely.

No third-party daemons, services, or extra VPN software are required.

On Arch Linux / Omarchy install missing dependencies with:

```bash
sudo pacman -S --needed networkmanager-strongswan python-gobject
```

If you plan to connect to a server you already have (EAP username/password), make sure you have the EAP username and password and the list of CIDR subnets reachable through that server (e.g. `192.168.0.0/24, 10.10.0.0/24`).

## Installation

Via the Omarchy plugin CLI:

```bash
omarchy plugin add https://github.com/Sky-DiGGeR/omarchy-ikev2vpn.git --enable
```

If it is not placed on your bar automatically, add it to the right section:

```bash
omarchy bar put io.github.sky-digger.ikev2vpn --section right
```

Restart the shell if the bar does not refresh immediately:

```bash
omarchy restart shell
```

## Usage

1. Click the shield icon on the bar to open the card.
2. For an existing IKEv2 profile created in `nmcli`, select it in the list and click **Save changes** if you want to adjust username, subnets, or password.
3. Or click **+ New profile**, fill in name, server address, username, subnets (comma or space separated), and password, then click **Create profile**.
4. Click **Connect** on the profile row. All other active IKEv2 profiles are disconnected first, then the selected tunnel comes up with `remote-ts` restricting the tunnel to your listed subnets and `ipv4.never-default=yes` keeping internet local.

Changes to username, subnets, and password are written into the NetworkManager connection profile and take effect on the next tunnel connection. Route changes to an already-connected tunnel apply after disconnecting and reconnecting it.

## Removal

```bash
omarchy plugin remove io.github.sky-digger.ikev2vpn --yes
```

If you prefer to remove the files manually (without the CLI), remove the plugin folder and delete `"io.github.sky-digger.ikev2vpn"` from the bar layout in `~/.config/omarchy/shell.json`, then run `omarchy restart shell`:

```bash
rm -rf ~/.config/omarchy/plugins/io.github.sky-digger.ikev2vpn
omarchy restart shell
```

Removing this plugin does **not** delete your NetworkManager VPN connection profiles or their passwords — they remain available for `nmcli` or NetworkManager. To delete a connection profile itself, use `nmcli connection delete <name>`.

## Security & Privacy

- Runs entirely inside the local `omarchy-shell` process and talks only to local NetworkManager via `nmcli` and `libnm`.
- Never executes shell strings built from user input: all commands use argument lists, and subnet strings are validated with Python's `ipaddress` module.
- Passwords and usernames are never written to logs or returned in error messages.
- All UI strings display untrusted values as plain text, and values forwarded to shell tooltips are stripped of `<` and `>` markup characters.
- Ships regression tests (`python3 tests/test_vpn_ctl.py`) covering subnet/server/name validation, markup sanitization, and secret non-disclosure.

## Описание на русском

Плагин для верхнего бара Omarchy для управления IKEv2 VPN (через плагин `strongswan` в NetworkManager) с поддержкой раздельного туннелирования: интернет-трафик идёт напрямую через вашу обычную сеть, а через VPN-туннель идут только указанные вами подсети.

Идентификатор плагина: `io.github.sky-digger.ikev2vpn`

### Возможности

- **Иконка в баре** меняет цвет в зависимости от состояния:
  - **Зелёный щит** — туннель подключён;
  - **Красный щит** — идёт попытка подключения или последняя попытка завершилась ошибкой (остаётся красным до следующей попытки или отключения);
  - **Стандартный цвет бара (контурный щит)** — туннель отключён.
- **Карточка управления по левому клику** (интерфейс на русском и английском):
  - Список всех IKEv2-профилей с кнопками «Подключить» / «Отключить», отображением статуса и внутреннего IP туннеля. Выбор профиля для редактирования — клик по строке (выбранный профиль выделен рамкой).
  - **Редактирование логина, подсетей VPN (`remote-ts`) и пароля** без потери остальных настроек профиля. Пароль вводится скрыто, пустое поле пароля означает «не менять сохранённый».
  - **Добавление нового профиля** по кнопке «+ Новый профиль»: задаются имя, адрес сервера, логин, подсети и пароль. Новый профиль сразу создаётся с включённым раздельным туннелированием (`ipv4.never-default=yes`), чтобы он не перехватывал обычный интернет.
  - **Переключение между профилями**: при нажатии «Подключить» у другого профиля предыдущий активный IKEv2-туннель автоматически отключается, чтобы маршруты двух туннелей не пересекались.
- **Правый клик по иконке в баре** быстро включает или отключает выбранный профиль без открытия карточки.

### Зависимости

Нужны системные пакеты (плагин сам ничего не устанавливает и не использует `sudo`):

```bash
sudo pacman -S --needed networkmanager-strongswan python-gobject
```

### Установка и удаление

Установка через штатную команду Omarchy:

```bash
omarchy plugin add https://github.com/Sky-DiGGeR/omarchy-ikev2vpn.git --enable
```

Если виджет не появился на баре автоматически:

```bash
omarchy bar put io.github.sky-digger.ikev2vpn --section right
omarchy restart shell
```

Удаление плагина (профили VPN и сохранённые в NetworkManager пароли при этом **не удаляются**):

```bash
omarchy plugin remove io.github.sky-digger.ikev2vpn --yes
```

## License

MIT — see [LICENSE](LICENSE).
