# Анализ архитектуры CBSD для модульной интеграции engine'ов

> **Цель документа:** Проанализировать текущую архитектуру CBSD и предложить
> рефакторинг, позволяющий добавлять новые engine'ы (bhyve, jail, qemu, xen, cgroup2)
> как независимые модули, превращая CBSD в связующий интерпретатор.

---

## Часть 1. Текущая архитектура и что мешает модульности

### 1.1. Обзор текущей структуры каталогов

```
/usr/local/cbsd/
├── bhyvectl/          # 60 скриптов (bcreate, bstart, bstop, bls ...)
├── jailctl/           # 48 скриптов (jcreate, jstart, jstop, jls ...)
├── qemuctl/           # 19 скриптов (qcreate, qstart, qstop, qls ...)
├── xenctl/            # 25 скриптов (xcreate, xstart, xstop, xls ...)
├── nodectl/           # управление нодами кластера
├── tools/             # 137 скриптов: общие утилиты (summary, getinfo ...)
├── modules/           # модули 3-й стороны (pkg.d, dhcpd.d, nas.d ...)
├── subr/              # 61 .subr файл: общие библиотеки функций
├── share/             # schema, конфигурации, skel-директории
├── sudoexec/          # скрипты, требующие root (37 шт)
├── securecmd          # ЕДИНЫЙ список ВСЕХ разрешённых команд (265 строк)
├── bin/cbsdsh/        # модифицированный dash (интерпретатор)
└── cbsd.conf          # глобальный конфиг, определяющий PATH
```

### 1.2. Три уровня связности, которые мешают модульности

#### Уровень 1: Единый `securecmd` (жёсткая связка)

Файл `/usr/local/cbsd/securecmd` содержит **полный** список всех разрешённых команд
**всех** engine'ов в одном месте:

```
SECCMD="\
apply \
attachgeli \
...
bcheckpoint \        # ← bhyve
...
jcreate \            # ← jail
...
qcreate \            # ← qemu
...
xcreate \            # ← xen
..."
```

**Проблема:** Добавление нового engine'а (например cgroup2) требует редактирования
этого файла. Удаление engine'а — тоже. Это не модульно.

#### Уровень 2: Единый PATH в `cbsd.conf` (жёсткая связка)

```sh
export PATH=${moduledir}:${bindir}:${sbindir}:${toolsdir}:\
${CIX_DISTDIR}/bhyvectl:${CIX_DISTDIR}/jailctl:${CIX_DISTDIR}/qemuctl:\
${CIX_DISTDIR}/vboxctl:${CIX_DISTDIR}/xenctl:${nodectl}:${systemdir}:...
```

**Проблема:** Каждый engine захардкожен в PATH. Добавление `cgroupctl`
требует ручного редактирования `cbsd.conf`.

#### Уровень 3: Единая SQLite3-база и общие схемы (самая глубокая связь)

Все engine'ы разделяют **общую** базу `${workdir}/var/db/local.sqlite` (ссылка
на `inv.${nodename}.sqlite`). В ней существуют таблицы:

| Таблица           | Принадлежит         | Схема                      |
|-------------------|---------------------|----------------------------|
| `jails`           | **ВСЕ engine'ы** (ключевая!) | `local-jails.schema`  |
| `bhyve`           | bhyve               | `local-bhyve.schema`       |
| `qemu`            | qemu                | `local-qemu.schema`        |
| `xen`             | xen                 | `local-xen.schema`         |
| `bhyvedsk`        | bhyve               | `local-bhyvedsk.schema`    |
| `qemudsk`         | qemu                | `local-qemudsk.schema`     |
| `bhyvenic`        | bhyve               | `local-bhyvenic.schema`    |
| `qemunic`         | qemu                | `local-qemunic.schema`     |
| `local`           | ядро CBSD           | `local-local.schema`       |
| ...               | ...                 | ...                        |

**Критическое наблюдение:** Таблица `jails` — это **суперкласс** для ВСЕХ
сущностей. Каждый bhyve-VM, qemu-VM, xen-VM имеет запись в таблице `jails`
с полем `emulator`, указывающим тип:

```sql
-- bhyve VM существует в обеих таблицах:
INSERT INTO jails (jname, emulator, ...) VALUES ('myvm', 'bhyve', ...);
INSERT INTO bhyve  (jname, vm_cpus, ...) VALUES ('myvm', 4, ...);

-- qemu VM:
INSERT INTO jails (jname, emulator, ...) VALUES ('myvm', 'qemu', ...);
INSERT INTO qemu  (jname, vm_cpus, ...) VALUES ('myvm', 2, ...);
```

Таблица `bhyve` имеет `FOREIGN KEY(jname) REFERENCES jails(jname)` —
без записи в `jails` запись в `bhyve` создать нельзя.

**Проблема:** Новый engine (cgroup2) **обязан**:

1. Иметь запись в таблице `jails` (для `jls`, `summary`, кластерных выборок)
2. Создать свою таблицу в `local.sqlite` (для специфичных полей)
3. Иметь свои `.schema` файлы в `/usr/local/cbsd/share/`
4. Быть прописанным в `sudoexec/initenv` (фаза 5) для создания таблиц при `cbsd initenv`

### 1.3. Общие подпрограммы (subr/) — зона высокого риска

Файлы в `subr/` содержат **смешанный** код:

| Файл                    | Назначение                           | Зависимости               |
|-------------------------|--------------------------------------|---------------------------|
| `virtual.subr`          | Общее для **всех** VM (ISO, disk, NIC) | нет engine-зависимостей  |
| `jcreate.subr`          | Создание jail                        | используется и bhyve     |
| `jfs.subr`              | Файловые системы (ZFS, UFS)          | **общий** для всех        |
| `bhyve.subr` (2021 стр) | Специфика bhyve                      | `virtual.subr`            |
| `qemu.subr` (1610 стр)  | Специфика qemu                       | `virtual.subr`            |
| `xen.subr`              | Специфика xen                        | `virtual.subr`            |
| `tools.subr`            | Общие утилиты (IP, сеть)             | **общий**                 |
| `strings.subr`          | Строковые операции                   | **общий**                 |
| `nc.subr`               | Инициализация (init)                 | **общий**                 |
| `nodes.subr`            | Кластерные ноды                      | **общий**                 |
| `initenv.subr` (1290 стр) | Фазы initenv                      | **смешанный**: NAT, RACCT |

**Проблема:** `jcreate.subr` содержит `postcreate_module_action()` —
хук, который вызывается при создании jail, но он используется всеми
engine'ами для post-action (установка пароля, пакетов, настройка rc.conf).
Нужно разделить на `core.subr` (общее) + `jail.create.subr`, `bhyve.create.subr` и т.д.

### 1.4. Как работает существующая система модулей

Модули CBSD (каталоги в `/usr/local/cbsd/modules/*.d/`) уже реализуют
принцип "при подключении модуля — появляются новые команды":

```
modules/pkg.d/
├── securecmd       # SECCMD="${SECCMD}\npkg \"
├── pkg             # сам скрипт-команда
├── pkg.subr        # подпрограммы модуля
└── metadata.conf   # метаданные
```

**Механизм подключения** (`sudoexec/initenv`, phase8):

```sh
# Читаем modules.conf
for _i in $(cat ${etcdir}/modules.conf); do
    # Загружаем SECCMD из модуля
    . ${distmoduledir}/${_i}/securecmd
    # Создаём symlink для каждой команды
    for _cmd in ${SECCMD}; do
        ln -sfn ${distmoduledir}/${_i}/${_cmd} ${moduledir}/${_cmd}
    done
done
```

**Ограничение:** Этот механизм работает для модулей 3-й стороны (pkg, dhcpd),
но **не используется** для основных engine'ов (bhyve, jail, qemu, xen).
Они зашиты в кодовую базу напрямую.

### 1.5. Встроенный dispatcher в `jexec`

`sudoexec/jexec` (строки 306-336) уже определяет тип окружения:

```sh
if [ -f "${path}/bin/bash" ]; then
    capture OSNAME ${miscdir}/elf_tables --osname ${path}/bin/bash
case "${OSNAME}" in
    freebsd)
        if [ "${emulator}" != "jail" -a -n "${emulator}" ]; then
            . ${subrdir}/emulator.subr
            init_usermode_emul    # qemu user-mode
        fi
        ;;
esac
```

Поле `emulator` уже существует в `local-jails.schema` и используется в `jexec`.
Реализация точечная, не обобщённая — но сам паттерн dispatch'а по `emulator` уже есть.

---

## Часть 2. Предлагаемый рефакторинг: CBSD как связующий интерпретатор

### 2.1. Принцип: "Engine — это каталог с набором скриптов и схем"

Каждый engine должен стать **самодостаточным каталогом** со стандартизированной
структурой:

```
${CIX_DISTDIR}/engines/jailctl/
├── manifest.conf        # метаданные engine'а (версия, зависимости, таблицы)
├── securecmd            # список команд engine'а
├── schemas/             # SQL-схемы engine'а
│   ├── jails.schema     # ОСНОВНАЯ таблица (ядро: ключевая)
│   └── jailnic.schema   # NIC-таблица
├── scripts/             # командные скрипты
│   ├── jcreate
│   ├── jstart
│   ├── jstop
│   ├── jls
│   └── jexec
├── subr/                # подпрограммы engine'а
│   ├── jcreate.subr
│   └── jstart.subr
├── share/               # данные engine'а (skel, profiles)
├── sudoexec/            # привилегированные команды
└── hooks/               # точки расширения (post-create, pre-destroy)
```

### 2.2. Изменение 1: Автоматическое сканирование engine-каталогов (P0)

**Текущий код** (`cbsd.conf`, строки 122-123):

```sh
export PATH=${moduledir}:${bindir}:${sbindir}:${toolsdir}:\
${CIX_DISTDIR}/bhyvectl:${CIX_DISTDIR}/jailctl:${CIX_DISTDIR}/qemuctl:\
${CIX_DISTDIR}/vboxctl:${CIX_DISTDIR}/xenctl}:${nodectl}:${systemdir}:...
```

**Новый подход** — динамическое построение PATH:

```sh
# cbsd.conf (новый вариант)
_engine_path=""
for _engdir in bhyvectl jailctl qemuctl xenctl cgroupctl; do
    [ -d "${CIX_DISTDIR}/${_engdir}" ] && \
        _engine_path="${_engine_path}:${CIX_DISTDIR}/${_engdir}"
done
export PATH=${moduledir}${_engine_path}:${bindir}:${sbindir}:${toolsdir}:${nodectl}:${systemdir}:...
```

**Результат:** При удалении каталога `cgroupctl/` все команды cgroup2
**автоматически** исчезают из PATH и из `securecmd`.

### 2.3. Изменение 2: Разделение `securecmd` на core + per-engine (P0)

**Текущий:** Один файл `securecmd` на 265 строк — ВСЕ команды ВСЕХ engine'ов.

**Новый:** `securecmd` формируется динамически при `cbsd initenv` (фаза 8):

```sh
# securecmd — только ядро CBSD (securecmd.core):
SECCMD="apply attachgeli bases ... help history images initenv ..."

# При initenv дозаписываем команды engine'ов:
for _engdir in ${CIX_DISTDIR}/*/; do
    [ ! -f "${_engdir}/manifest.conf" ] && continue
    [ ! -f "${_engdir}/securecmd" ] && continue
    . ${_engdir}/manifest.conf
    [ -n "${ENGINE_PLATFORM}" ] && [ "${ENGINE_PLATFORM}" != "${platform}" ] && continue
    cat ${_engdir}/securecmd >> ${workdir}/securecmd
done
```

### 2.4. Изменение 3: `manifest.conf` и авто-регистрация таблиц (P0)

Каждый engine декларирует свои схемы:

```sh
# engines/cgroupctl/manifest.conf
ENGINE_NAME="cgroup"
ENGINE_VERSION="1.0"
ENGINE_TABLES="cgroup"
ENGINE_PLATFORM="Linux"
ENGINE_DESCRIPTION="Linux containers via cgroup2 + namespaces"
ENGINE_SUBR="cgroup.subr ccreate.subr"
```

**В `sudoexec/initenv` фаза 5:**

```sh
# Сканируем все engine'ы и создаём их таблицы
for _engdir in ${CIX_DISTDIR}/*/; do
    [ ! -f "${_engdir}/manifest.conf" ] && continue
    . ${_engdir}/manifest.conf
    [ -n "${ENGINE_PLATFORM}" ] && [ "${ENGINE_PLATFORM}" != "${platform}" ] && continue
    for _tbl in ${ENGINE_TABLES}; do
        _schema="${_engdir}/schemas/local-${_tbl}.schema"
        [ ! -f "${_schema}" ] && _schema="${CIX_DISTDIR}/share/local-${_tbl}.schema"
        [ -f "${_schema}" ] && updatesql ${dbdir}/inv.${nodename}.sqlite ${_schema} ${_tbl}
    done
done
```

### 2.5. Изменение 4: Рефакторинг `subr/` — разделение на core и engine-specific (P1)

**Предлагаемая структура:**

```
subr/                              # ЯДРО (остаётся):
├── nc.subr                        # инициализация
├── tools.subr                     # общие утилиты (IP, iptype)
├── strings.subr                   # строковые операции
├── jfs.subr                       # файловые системы (ZFS/UFS/dir)
├── zfs.subr                       # ZFS-операции
├── nodes.subr                     # кластерные ноды
├── virtual.subr                   # ISO/disk/NIC (для VM-like engine'ов)
├── dialog.subr                    # TUI-диалоги
├── forms.subr                     # формы
├── rcconf.subr                    # rc.conf менеджмент
├── rctl.subr                      # rctl/limits (общий)
├── emulator.subr                  # определение emulator'а
├── ansiicolor.subr                # цвета
├── initenv.subr                   # фазы initenv (вынести NAT/RACCT)
│
│  МИГРИРУЮТ в engine-specific (P1-P2):
├── bhyve.subr                     # → engines/bhyvectl/subr/
├── qemu.subr                      # → engines/qemuctl/subr/
├── xen.subr                       # → engines/xenctl/subr/
├── jcreate.subr                   # → engines/jailctl/subr/
└── jstart.subr                    # → engines/jailctl/subr/
```

**Правило:** Все engine-специфичные `.subr` файлы переезжают внутрь каталога engine'а.
Общие остаются в `subr/`.

### 2.6. Архитектура SQLite3: единая база сохраняется

**Вывод:** Единая `local.sqlite` **необходима** и менять это не следует.

Причины:

1. **Кластерные выборки** — `cbsd summary`, `cbsd jls alljails=1` делают
   `SELECT` из `jails` для ВСЕХ engine'ов. Без общей таблицы `jails` это невозможно.
2. **FOREIGN KEY** — `bhyve`, `qemu`, `xen` ссылаются на `jails(jname)`.
   Разделение баз разрушит ссылочную целостность.
3. **Репликация** — `sqlreplica` копирует `local.sqlite` на удалённые ноды.
4. **Per-VM базы** — `${jailsysdir}/<jname>/local.sqlite` хранят per-VM
   настройки и уже разделены по engine'ам.

**Стратегия:** Сохранить единую `local.sqlite`, но **рефакторить** процесс
создания таблиц: ядро создаёт `local`, `unconfigured`, `forms`, `storage_pools`;
каждый engine создаёт **свои** таблицы через `manifest.conf`.

#### 2.6.1. Разделение `local-jails.schema`

Текущая schema — 134 строки, 90+ колонок, смешивающих jail-специфичные поля
(`allow_mount`, `mount_devfs`, `exec_start`) с общими (`jname`, `ip4_addr`, `emulator`).

**Подход A (минимальный, рекомендуется для начала):** Оставить schema как есть.
Новые engine'ы (cgroup2) просто не заполняют jail-специфичные поля (DEFAULT 0).

**Подход B (чистый, перспектива):** Разделить на core + ext:

```sql
-- ЯДРО (local-jails-core.schema) — только общие поля:
CREATE TABLE jails (
    jname         TEXT DEFAULT 0 UNIQUE PRIMARY KEY,
    jid           INTEGER DEFAULT 0,
    path          TEXT DEFAULT 0,
    ip4_addr      TEXT DEFAULT 0,
    emulator      TEXT DEFAULT 'jail',
    status        INTEGER DEFAULT 0,
    astart        INTEGER DEFAULT 0,
    host_hostname TEXT DEFAULT 0,
    protected     INTEGER DEFAULT 0,
    hidden        INTEGER DEFAULT 0,
    maintenance   TEXT DEFAULT 0,
    name          TEXT DEFAULT '',
    tags          TEXT DEFAULT '0',
    b_order       INTEGER DEFAULT 0,
    state_time    TIMESTAMP DEFAULT 0,
    gid           UNSIGNED INTEGER DEFAULT 0,
    boot_delay    INTEGER DEFAULT 0,
    ver           TEXT DEFAULT 0,
    arch          TEXT DEFAULT 0,
    cpuset        TEXT DEFAULT '0'
);

-- ENGINE jail ДОБАВЛЯЕТ свои поля через ALTER TABLE:
-- engines/jailctl/schemas/jails-ext.schema:
ALTER TABLE jails ADD COLUMN mount_devfs BOOLEAN DEFAULT 0;
ALTER TABLE jails ADD COLUMN allow_mount BOOLEAN DEFAULT 0;
ALTER TABLE jails ADD COLUMN vnet BOOLEAN DEFAULT 0;
ALTER TABLE jails ADD COLUMN exec_start TEXT DEFAULT 0;
-- ... 80+ полей, специфичных для jail
```

---

## Часть 3. Интеграция cgroup2-based контейнеров

### 3.1. Вариант A: Отдельный engine `cgroupctl` (РЕКОМЕНДУЕТСЯ)

```
${CIX_DISTDIR}/cgroupctl/                     # рядом с jailctl/, bhyvectl/
├── manifest.conf                             # ENGINE_NAME="cgroup", ENGINE_TABLES="cgroup"
├── securecmd                                 # ccreate, cstart, cstop, cls, cexec, clogin ...
├── schemas/
│   ├── local-cgroup.schema                  # engine-specific поля
│   └── local-cgroupnet.schema               # (будущее) сетевые настройки
├── scripts/                                  # командные скрипты (попадают в PATH)
│   ├── ccreate                              # cbsd ccreate
│   ├── cstart                               # cbsd cstart
│   ├── cstop                                # cbsd cstop
│   ├── cdestroy                             # cbsd cdestroy
│   ├── cls                                  # cbsd cls — список контейнеров
│   ├── cexec                                # cbsd cexec — выполнение в контейнере
│   ├── clogin                               # cbsd clogin — интерактивный вход
│   ├── cget                                 # cbsd cget
│   └── cset                                 # cbsd cset
├── subr/
│   ├── cgroup.subr                          # общие функции cgroup2
│   └── ccreate.subr                         # функции создания контейнера
├── share/
│   └── cgroup-system-default/               # профиль контейнера по умолчанию
├── sudoexec/                                 # привилегированные команды
│   ├── ccreate
│   ├── cstart
│   ├── cstop
│   └── cexec
└── hooks/                                    # точки расширения
    ├── post-create.sh
    └── pre-stop.sh
```

**Преимущества:** Полная независимость, удаление каталога = удаление engine'а,
нет риска сломать существующий код, новые команды не конфликтуют.

**Схема таблицы `cgroup` (FOREIGN KEY → `jails`):**

```sql
-- engines/cgroupctl/schemas/local-cgroup.schema
MYCOL="jname jid astart ip4_addr interface path hostname \
       cgroup_path ns_pid memory_max cpu_max \
       create_method distro rootfs_path \
       protected hidden maintenance"

jname="TEXT DEFAULT 0 UNIQUE"
jid="INTEGER DEFAULT 0"
astart="INTEGER DEFAULT 0"
ip4_addr="TEXT DEFAULT '0'"
interface="TEXT DEFAULT 'auto'"
path="TEXT DEFAULT 0"
hostname="TEXT DEFAULT 0"
cgroup_path="TEXT DEFAULT 0"
ns_pid="INTEGER DEFAULT 0"
memory_max="TEXT DEFAULT '0'"
cpu_max="TEXT DEFAULT '0'"
create_method="TEXT DEFAULT 'debootstrap'"
distro="TEXT DEFAULT 'debian'"
rootfs_path="TEXT DEFAULT 0"
protected="INTEGER DEFAULT 0"
hidden="INTEGER DEFAULT 0"
maintenance="TEXT DEFAULT 0"

CONSTRAINT=", FOREIGN KEY(jname) REFERENCES jails(jname)"
INITDB=""
```

**Примечание к FOREIGN KEY:** Как и `bhyve`, `qemu`, `xen` — запись в `cgroup`
невозможна без записи в таблице `jails`. При `ccreate`:

```sh
# 1. В общий реестр (superclass)
cbsdsqlrw local "INSERT INTO jails (jname, emulator, ip4_addr, host_hostname, path, astart)
    VALUES ('${jname}', 'cgroup2', '${ip4_addr}', '${hostname}', '${rootfs_path}', 0)"

# 2. В engine-specific таблицу
cbsdsqlrw local "INSERT INTO cgroup (jname, distro, memory_max, cpu_max, cgroup_path)
    VALUES ('${jname}', '${distro}', '${memory_max}', '${cpu_max}', '${cgroup_path}')"
```

### 3.2. Вариант B: Интеграция через `emulator` в jail-команды

Идея: переиспользовать существующее поле `emulator`:

```sh
cbsd jcreate emulator=cgroup2 jname=mylinux ip4_addr=10.0.0.50
cbsd jexec  jname=mylinux
```

**Плюсы:** Минимальные изменения, `jls` сразу покажет контейнеры,
переиспользование `jexec`, `jget`, `jset`, `jrename`.

**Минусы:** `subr/jcreate.subr` (545 строк) заточен под FreeBSD jail.
Добавление ветки `cgroup2` — инъекция в чужой код. Поля jail (`allow_mount`,
`mount_devfs`, `allow_nullfs`) не имеют смысла для cgroup2. `jstart`/`jstop`
содержат логику devfs/fstab/rcconf — ветвление `case emulator` хрупко и опасно.

**Вердикт:** Вариант A предпочтительнее.

### 3.3. Общий dispatcher для кросс-engine командов

Некоторые команды должны работать **независимо** от engine'а:

- `cbsd summary` — показывает ВСЕ сущности (уже умеет через `SELECT FROM jails`)
- `cbsd vls` (или `cbsd ls`) — список ВСЕХ сущностей
- `cbsd destroy` — удаление любой сущности (диспетчеризация по `emulator`)

**Архитектура dispatcher'а:**

```sh
# tools/universal-dispatcher — демуксер по emulator
#!/usr/bin/env cbsd
cbsdsqlro_vars local "SELECT emulator FROM jails WHERE jname='${jname}'" emulator
case "${emulator}" in
    jail)    exec jdestroy   jname=${jname} "$@" ;;
    bhyve)   exec bdestroy   jname=${jname} "$@" ;;
    qemu)    exec qdestroy   jname=${jname} "$@" ;;
    xen)     exec xdestroy   jname=${jname} "$@" ;;
    cgroup2) exec cdestroy   jname=${jname} "$@" ;;
    *)       err 1 "Unknown emulator: ${emulator}" ;;
esac
```

### 3.4. MVP: минимальный жизнеспособный план (без рефакторинга ядра)

Для **быстрого** добавления cgroup2 engine'а:

| Шаг | Действие | Файлы CBSD |
|-----|----------|-----------|
| 1 | Создать `${CIX_DISTDIR}/cgroupctl/` рядом с `jailctl/` и `bhyvectl/` | Новый каталог |
| 2 | Добавить `cgroupctl` в PATH в `cbsd.conf` | `cbsd.conf` (1 строка) |
| 3 | Добавить команды в `securecmd` | `securecmd` (8-10 строк) |
| 4 | Schema `local-cgroup.schema` + `updatesql` в фазе 5 initenv | `sudoexec/initenv` (2 строки) |
| 5 | Реализовать ccreate/cstart/cstop/cls/cexec | Скрипты на основе `/opt/linux-jail/*.sh` |
| 6 | При ccreate — INSERT в `jails` с `emulator='cgroup2'` | `ccreate` |

---

## Часть 4. Сводная таблица изменений

| Приоритет | Изменение | Затронутые файлы | Сложность |
|-----------|-----------|-----------------|-----------|
| **P0** | `cgroupctl` в PATH (`cbsd.conf`) | `cbsd.conf` | Низкая |
| **P0** | Команды в `securecmd` | `securecmd` | Низкая |
| **P0** | Schema + `updatesql` в initenv | `sudoexec/initenv` | Низкая |
| **P0** | MVP `cgroupctl` — скрипты ccreate/cls/cexec/cstop | Новый каталог | Средняя |
| **P1** | `manifest.conf` для всех engine'ов | Новые файлы | Низкая |
| **P1** | Динамический PATH/securecmd/initenv | `cbsd.conf`, `initenv` | Средняя |
| **P1** | Разделение `subr/` на core + per-engine | `subr/*.subr` | Высокая |
| **P1** | Разделение `local-jails.schema` на core + ext | `share/local-*.schema` | Высокая |
| **P2** | Universal dispatcher (vls, destroy) | Новый `tools/universal-*` | Средняя |
| **P2** | `tools/summary` — отображение `cgroup2` | `tools/summary` | Низкая |
| **P3** | Перенос bhyve/jail/qemu/xen в `engines/` | Массовый | Очень высокая |
| **P3** | Миграция `sudoexec/` в per-engine | `sudoexec/*` | Высокая |

---

## Часть 5. Риски и ограничения

### 5.1. Обратная совместимость

- Не удалять поля из `jails` — только добавлять новые
- `manifest.conf` делать **опциональным** — без него engine работает как раньше
- Версии schema: `ENGINE_SCHEMA_VERSION` в manifest для миграции

### 5.2. Кросс-platform

cgroup2 engine работает **только** на Linux. Решение:
поле `ENGINE_PLATFORM="Linux"` в manifest — initenv пропускает engine'ы с неподходящей платформой.

### 5.3. Безопасность

- `securecmd` — единственный ограничивающий механизм. Динамический `securecmd`
  должен быть **строже**, не слабее текущего
- `sudoexec` — wildcard `CBSD_CMD = ${sudoexecdir}/*` в sudoers уже покрывает
  все команды. Новые engine'ы — в том же каталоге
- Для cgroupctl не требуется модификация sudoers

### 5.4. Производительность

- Сканирование engine-каталогов — readdir одного уровня (быстро)
- SQL JOIN между `jails`, `bhyve`, `qemu`, `cgroup` — быстро при индексации по `jname`

---

## Заключение

CBSD уже имеет **зачатки** модульной архитектуры (система `modules/*.d/`),
но основные engine'ы (bhyve, jail, qemu, xen) зашиты в кодовую базу.
Глубокая связанность проявляется на трёх уровнях: единый `securecmd`,
единый PATH, единая SQLite3-база.

**Безопасный путь — инкрементальный:**

1. Добавить `cgroupctl` как пятый engine-каталог (MVP, P0)
2. Ввести `manifest.conf` и динамический `initenv` (P1)
3. Постепенно мигрировать существующие engine'ы в формат manifest (P1-P2)
4. В перспективе — объединить в `engines/` с единой структурой (P3)

Это позволит CBSD быть **обратно совместимым** и одновременно открывать путь
для любых новых engine'ов (LXC-совместимые, Firecracker, Kata Containers)
через простое добавление каталога.

---

**Проанализированные файлы:**

- `/usr/local/cbsd/cbsd.conf` — глобальный конфиг, PATH
- `/usr/local/cbsd/securecmd` — единый whitelist команд
- `/usr/local/cbsd/sudoexec/initenv` — фазы 0-9, создание таблиц
- `/usr/local/cbsd/share/local-jails.schema` — schema `jails` (суперкласс)
- `/usr/local/cbsd/share/local-bhyve.schema` — schema `bhyve`
- `/usr/local/cbsd/share/local-qemu.schema` — schema `qemu`
- `/usr/local/cbsd/share/local-xen.schema` — schema `xen`
- `/usr/local/cbsd/share/local-local.schema` — schema `local` (узел)
- `/usr/local/cbsd/share/bhyve.conf` — MYCOL для bhyve
- `/usr/local/cbsd/share/jail-arg` — JARG для jail
- `/usr/local/cbsd/subr/bhyve.subr` — 2021 строк
- `/usr/local/cbsd/subr/qemu.subr` — 1610 строк
- `/usr/local/cbsd/subr/jcreate.subr` — 545 строк
- `/usr/local/cbsd/subr/virtual.subr` — 1049 строк
- `/usr/local/cbsd/subr/initenv.subr` — 1290 строк
- `/usr/local/cbsd/subr/emulator.subr` — определение emulator'а
- `/usr/local/cbsd/subr/new_sudoexec.subr` — wrapper для sudoexec
- `/usr/local/cbsd/modules/pkg.d/securecmd` — пример модуля
- `/usr/local/cbsd/misc/cmdboot` — генерация cmd.subr
- `/usr/local/cbsd/sudoexec/jexec` — 390 строк
- `/usr/local/cbsd/jailctl/jls` — 352 строки
- `/usr/local/cbsd/bhyvectl/bls` — 516 строк
- `/usr/local/cbsd/tools/summary` — 219 строк
- `/opt/linux-jail/README.ru.md` — описание прототипа cgroup2
