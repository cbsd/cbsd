# **CBSD** quick start

## Installation

CBSD works on multiple platforms. Follow the relevant instructions:

<details>
  <summary>Installation on DragonflyBSD</summary>

1) Install 'cbsd' package:
```
pkg install -y cbsd
```

or via dports:
```
make -C /usr dports-create
env BATCH=no make -C /usr/dports/sysutils/cbsd install
```
</details>


<details>
  <summary>Installation on FreeBSD</summary>

1) Install 'cbsd' package:
```
pkg install -y cbsd
```

</details>

<details>
  <summary>Installation on Linux</summary>

1) Install dependencies:

Debian/Ubuntu:
```
apt install -y sudo uuid-runtime bridge-utils net-tools gcc ovmf daemon psmisc make pkgconf pax rsync sharutils libsqlite3-dev libssh2-1-dev libssh2-1 libelf-dev libelf1 libbsd0 libbsd-dev qemu-system-x86 tmux dialog libsqlite3-dev sqlite3 curl libcurl4 libcurl4-openssl-dev libmagic-dev xorriso libedit-dev bc bsdmainutils netcat-traditional iputils-ping nftables jq libjq-dev libjq1
```

Manjaro:
```
pacman -S sudo bridge-utils net-tools ovmf psmisc make pkg-config pax rsync sharutils libssh2 libelf libbsd qemu-system-x86 tmux dialog sqlite3 curl file xorriso cpio bind gnu-netcat git yay
```

2) Install the package.

From a git checkout, build the `.deb` (dependencies are the `Build-Depends` in `debian/control`):

```
dpkg-buildpackage -us -uc -b
sudo apt install ../cbsd_*.deb
```

The package creates the `cbsd` user and installs systemd units, but does not start them. `cbsd initenv` writes `/etc/default/cbsd` and can enable `cbsdd` at boot — that is the Ubuntu counterpart of `cbsdd_enable="YES"` in `/etc/rc.conf`.

```
systemctl enable --now cbsdd
systemctl status cbsdd
```

`cbsdlogd` and `cbsdrsyncd` are installed and left disabled, matching their rc.d defaults. See `share/examples/systemd/README.md`.

The published tarball is still the other way to install:

```
useradd cbsd
[ ! -d /usr/local/bin ] && mkdir -p /usr/local/bin
cd /usr/local
wget https://convectix.com/DL/cbsd.tgz
tar xfz cbsd.tgz
mv /usr/local/cbsd/bin/cbsd /usr/local/bin/
```




</details>

<details>
  <summary>Installation on NetBSD</summary>

1) Install dependencies:
```
export PKG_PATH="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/`uname -p`/`uname -r`/All"
pkg_add -v sqlite3 git curl gmake automake autoconf jq coreutils psmisc rsync sudo pkgconf dialog libssh2
```

Create symlink from truncate to gtruncate:
```
ln -s /usr/pkg/bin/gtruncate /usr/pkg/bin/truncate
```

Install QEMU or Xen, depending on which hypervisor you intend to use:
```
pkg_add -v qemu
```
or:
```
pkg_add -v  xenkernel420 xentools420
```

2) CBSD hasn't been added to the pkgsrc repository yet. Install it from source code.
```
[ ! -d /usr/local ] && mkdir /usr/local
git clone https://github.com/cbsd/cbsd.git /usr/local/cbsd
```

</details>

<details>
  <summary>Installation on XigmaNAS</summary>

<br>

Please follow the relevant instructions on the extension page: [xigmajail](https://github.com/cbsd/xigmajail), [xigmabhyve](https://github.com/cbsd/xigmabhyve)

<br>

</details>


## Initialization

Initialize the default working directory (/usr/jails) with bridge-based virtual switch enabled (recommended for new users):
```
/usr/local/cbsd/sudoexec/initenv /usr/local/cbsd/share/initenv.conf default_vs=1
```

_Hint: for interactive initialization (advanced users), please read [CBSD init](initenv.md)_

_Hint: `default_vs=1` Forces cbsd to create a bridge on your system at startup. If you want to manage the interfaces themselves, do not use this parameter._

If initialization was successful, the following command should return the version:
```
cbsd version
```

:bangbang: | :information_source: For Linux users: When working with CBSD on Linux, you need to specify the workdir environment variable. 
:---: | :---
<details>
  <summary>For example:</summary>

```
env workdir=/usr/jails cbsd summary
```
Alternatively, you can define it in /etc/rc.conf (similar to how it's done on FreeBSD):
```
cbsd_workdir="/usr/jails"
```
Another option is to use the global environment file, /etc/environment:
```
workdir="/usr/jails"
```
(Note: You will need to re-login for changes in this file to take effect.)

</details>

<br>

If you want to change the `initenv` parameter after initialization, use `cbsd initenv-tui` command.

Depending on your capabilities (type on CLI: `cbsd summary`), follow the instruction:

- [first jail container](../jail/cbsd_jail_quickstart.md) (platform: FreeBSD, DragonFlyBSD, HardenedBSD, XigmaNAS);

- [first bhyve VM](../bhyve/handbook.md) (platform: FreeBSD, XigmaNAS);

- [first XEN VM](../xen/cbsd_xen_quickstart.md) (platform: FreeBSD, Linux);

- [first QEMU VM (+NVMM, +KVM)](../qemu/cbsd_qemu_quickstart.md) (platform: FreeBSD, DragonFlyBSD, HardenedBSD, XigmaNAS, Linux);

## Help

Most of the documentation is embedded directly into the scripts. You can access it using the help argument:

```
cbsd <cmd> --help
```

To get a list of all commands or for a specific module:

```
cbsd help
cbsd help module=bhyve
```

There is also a community chat on Telegram:

* English: [@cbsdofficial](https://t.me/cbsdofficial)

* Russian: [@cbsdofficial_ru](https://t.me/cbsdofficial_ru)
