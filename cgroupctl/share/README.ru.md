# linux-jail — FreeBSD Jails на Linux через cgroups v2

**Краткое описание:**
Набор Bash-скриптов для создания и управления изолированными контейнерами («тюрьмами») на Linux,
максимально приближёнными к классическим **FreeBSD jail** по модели использования.
Проект **не использует** готовые обёртки: systemd-nspawn, LXC, LXD, OpenVZ, Podman, Docker.
Изоляция реализована «с нуля» через стандартные примитивы ядра Linux.

---

## Ключевые концепции

| Концепция | Реализация | Аналогия FreeBSD |
|---|---|---|
| **PID + mount + UTS + IPC namespace** | `unshare --mount --pid --fork --uts --ipc` | `jail` |
| **Контроль ресурсов** | cgroups v2 (`/sys/fs/cgroup/user.slice/myjail.service`) | `rctl` |
| **rootfs** | `chroot` в корень, созданный `debootstrap` | ZFS-датасет |
| **Сеть (этап 1)** | IP-алиас на host-интерфейсе (без veth, без netns) | `ip4.addr` в `jail.conf` |
| **Вход** | `nsenter --mount --pid --uts --ipc → chroot` | `jexec` |
| **Список** | чтение `cgroup.procs` + `/proc/$pid/comm` | `jls` |
| **Остановка** | `echo 1 > cgroup.kill` (ядро ≥ 5.14) | `jail -r` |

---

## Архитектура изоляции

**Принцип: хост не получает ни одного mount-а.**

```
 HOST (Linux)
 ├─ ip addr add 10.0.0.50/24 dev cbsdbr0     ← сеть (на хосте)
 ├─ mkdir /sys/fs/cgroup/.../myjail.service    ← cgroup (на хосте)
 └─ bash -c '&': регистрирует себя в cgroup, запускает unshare
     └─ unshare --mount --pid --fork --uts --ipc
         └─ bash -c:                           ← ВСЁ ДАЛЬШЕ В CHILD NAMESPACE
             ├─ mount --make-rprivate /         ← ТОЛЬКО в child, НЕ на хосте!
             ├─ mount --bind /sys jail/sys      ← sysfs от хоста
             ├─ mount --bind cgroup jail/sys/fs/cgroup  ← subtree jail
             ├─ mount -t tmpfs jail/dev         ← свой /dev (null, zero, random, pts)
             ├─ mount -t tmpfs jail/run         ← tmpfs /run (systemd)
             ├─ mount -t tmpfs jail/tmp         ← tmpfs /tmp
             ├─ hostname myjail                 ← UTS namespace
             ├─ export container=systemd
             ├─ mount -t proc proc jail/proc    ← ПОСЛЕДНИЙ!
             │   └─ см. «Почему /proc монтируется последним» ниже
             └─ exec chroot jail → systemd --system ← PID 1 в PID namespace
```

### Почему `/proc` монтируется ПОСЛЕДНИМ

> ⚠️ **НЕ ПЕРЕМЕЩАТЬ** строку `mount -t proc proc /proc` выше tmpfs-mount-ов.
>
> `procfs` при монтировании читает **текущее состояние** mount-namespace.
> Всё, что смонтировано **после** `/proc`, в `/proc/mounts` уже не появится
> (семантика ядра ≥ 2.6: snapshot, а не live view для новых mount-ов).
>
> Если `/proc` смонтировать до `/tmp`, `/dev`, `/run` — то `/proc/mounts`
> будет **пустым** для jail-процессов и приведёт к трём багам:
>
> | Симптом | Причина |
> |---|---|
> | `systemctl` → "Transport endpoint is not connected" | D-Bus читает `/proc/self/mountinfo` → пусто → D-Bus socket не найден |
> | `mc` → "Cannot create temporary directory" | mkdtemp создаёт `/tmp/mc-XXX`, но unlink() не видит tmpfs на `/tmp` |
> | `mc` → "already running on this terminal" | mc не видит PTY через `/proc` → считает терминал занятым |
>
> **Решение:** монтировать `/proc` **последним**, когда все остальные mount-ы уже на месте.

---

## Скрипты

### `deboot.sh` — создание rootfs (один раз)

```
sudo ./deboot.sh
```

Утилита: `debootstrap --variant=minbase`. Дистрибутив: Debian 13 (trixie).
Пакеты: `systemd-sysv`, `dbus`, `iproute2`, `mc`, `iputils-ping`.
Путь: `/var/lib/machines/myjail` (≈300 МБ).

---

### `run-jail.sh` — запуск (detached)

```
sudo ./run-jail.sh
```

Запускает jail в фоне. Показывает boot-log systemd через `tail -f LOG_FILE`.
`Ctrl+C` — отсоединиться от лога (jail продолжит работать).

Конфигурация в начале скрипта: `JAIL_PATH`, `JAIL_IP`, `INTERFACE`.

---

### `jls.sh` — список процессов

```
./jls.sh                    # не требует root
```

Выводит таблицу: JID, IP, hostname, PID, PPID, статус, команда.

---

### `jexec.sh` — вход в контейнер

```
sudo ./jexec.sh
```

Находит PID systemd через `ps --ppid`, входит через `nsenter --mount --pid --uts --ipc`,
затем `chroot /bin/bash -l`. Внутри: `systemctl list-units`, `journalctl -b`.

> **`SYSTEMD_IGNORE_CHROOT=1`** — обязательно для `systemctl` внутри jail:
> systemd обнаруживает chroot (сравнивает inode `/` и `/proc/1/root`) и
> отказывается отвечать: *"Running in chroot, ignoring command"*.
> Переменная отключает эту проверку.

> **`systemctl` wrapper** (`/usr/local/bin/systemctl`):
> systemd 252 race condition: приватный `/run/systemd/private` отдаёт EPIPE
> при AUTH EXTERNAL из nsenter-процесса (timing), D-Bus fallback тоже
> падает. Обёртка через `strace -e trace=none` добавляет ptrace overhead,
> делая auth рабочим. Создаётся автоматически в `deboot.sh`.

---

### `kill-jail.sh` — остановка

```
sudo ./kill-jail.sh
```

1. `cgroup.kill` — мгновенное завершение всех процессов (fallback: `kill -9`)
2. Ядро уничтожает child namespace и все его mount-ы автоматически
3. Рекурсивная очистка cgroup-дерева (systemd создаёт init.scope, system.slice и т.д.)

---

### `password-root.sh` — смена пароля root

```
sudo ./password-root.sh     # chroot → passwd root
```

---

## Модель сети (этап 1)

Классическая FreeBSD jail без VNET:
- Jail **не имеет** сетевого namespace (`--net` не передаётся)
- На host-интерфейсе создаётся **IP-алиас** — jail слушает напрямую
- Внутри jail: общий сокетный стек с хостом
- Серверы должны привязываться к `JAIL_IP`, а не `0.0.0.0`

**Планируется (этап 2):** `unshare --net` + veth + bridge + nftables (VNET jail)

---

## Запуск

Все скрипты требуют прав root (кроме `jls.sh`):

```
sudo ./deboot.sh        # создание rootfs (один раз)
sudo ./run-jail.sh      # запуск (detached)
sudo ./jls.sh           # список процессов (без root)
sudo ./jexec.sh         # вход в jail
sudo ./kill-jail.sh     # остановка
```

---

## Требования к хосту

- Ядро Linux ≥ 5.2 (`cgroup.kill` ≥ 5.14)
- cgroups v2 в `/sys/fs/cgroup` (unified hierarchy)
- Пакеты: `debootstrap`, `iproute2`, `bash`
- Права root

---

## Изоляция от хоста

| Операция | Где выполняется | Влияние на хост |
|---|---|---|
| `ip addr add` | хост | только сеть (безопасно) |
| `mkdir cgroup` | хост | только cgroup (безопасно) |
| `mount --make-rprivate /` | **child namespace** | нет |
| `mount -t proc/sysfs/tmpfs` | **child namespace** | нет |
| `hostname myjail` | **UTS namespace** | нет |
| `cgroup.kill` | хост (cgroup) | убивает ТОЛЬКО процессы в cgroup jail |

---

## Планируемое развитие

- [ ] Этап 2: VNET jail (`unshare --net` + veth + bridge)
- [ ] Этап 3: ограничение ресурсов (memory.max, cpu.max)
- [ ] Этап 4: множественные jail с уникальными именами и IP
- [ ] Этап 5: утилита управления (jail-create, jail-start, jail-stop, jail-list)
- [ ] Этап 6: firewall-правила (nftables per jail)
- [ ] Этап 7: проброс /dev/tty для getty-консоли в jail

---

## Терминология

- **jail** — изолированное окружение с PID/mount/UTS/IPC namespace + cgroup + chroot
- **cgroup** — механизм ядра для ограничения и учёта ресурсов (ЦПУ, память, ввод-вывод)
- **cgroup.subtree_control** — файл, задающий делегируемые контроллеры
- **cgroup.procs** — список PID в группе
- **cgroup.kill** — запись `1` убивает все процессы группы (ядро ≥ 5.14)
- **unshare** — создание нового namespace (PID, mount, net, UTS, IPC, user)
- **chroot** — смена корневой директории (в комбинации с namespace — полноценная изоляция)
- **nsenter** — вход в namespace существующего процесса
- **debootstrap** — создание минимальной Debian-системы
- **IP-алиас** — дополнительный IP на существующем интерфейсе (без отдельного netns)
