#!/bin/sh

# Build a Linux basejail: a minimal, container-neutral rootfs in
# ~cbsd/basejail (the CBSD analog of base_amd64_amd64_15.1, but for
# Linux distros). This is ONLY base OS files: no hostname, no IP,
# no machine-id, no resolv.conf - per-container data is written by
# cgroupctl/cstart into the container's RW layer.
#
# Usage: deboot.sh [suite] [distro] [mirror]
#   suite  - debootstrap suite/codename (default: trixie)
#   distro - name slot for the base dir (default: debian)
#   mirror - repository mirror (default: http://deb.debian.org/debian)
#
# Result: /usr/jails/basejail/base_<distro>_<arch>_<suite>/
#   e.g. base_debian_amd64_trixie, base_ubuntu_amd64_noble,
#        base_alpine_amd64_3.21, base_rocky_amd64_9.5

# --- root check ---
if [ "$(id -u)" -ne 0 ]; then
	echo "Ошибка: этот скрипт должен быть запущен от root." >&2
	exit 1
fi

SUITE="${1:-trixie}"
DISTRO="${2:-debian}"
MIRROR="${3:-http://deb.debian.org/debian}"
#MIRROR="${3:-http://ftp.ru.debian.org/debian}"

# basejail dir: prefer CBSD workdir layout
if [ -d /usr/jails/basejail ]; then
	BASEJAIL=/usr/jails/basejail
elif [ -d "${workdir}/basejail" ]; then
	BASEJAIL="${workdir}/basejail"
else
	BASEJAIL=/usr/jails/basejail
	mkdir -p "${BASEJAIL}"
fi

# arch slot in CBSD style (dpkg naming: amd64, arm64...)
case "$( uname -m )" in
	x86_64) ARCH=amd64 ;;
	aarch64) ARCH=arm64 ;;
	*) ARCH=$( uname -m ) ;;
esac

TARGET="${BASEJAIL}/base_${DISTRO}_${ARCH}_${SUITE}"
LOCK="${TARGET}.lock"

# --- lock (same convention as CBSD basejail) ---
if [ -e "${LOCK}" ]; then
	echo "Ошибка: ${LOCK} существует - база уже собирается или сборка упала." >&2
	echo "Удалите lock вручную, если прошлая сборка прервана." >&2
	exit 1
fi
echo $$ > "${LOCK}"
trap 'rm -f "${LOCK}"' EXIT INT TERM

if [ -d "${TARGET}/etc" ]; then
	echo "Ошибка: ${TARGET} уже существует." >&2
	exit 1
fi

# base packages: container-neutral minimum for a systemd-based runtime
# - systemd-sysv: init
# - dbus: systemctl management
# - iproute2: ip(8) inside
# - iputils-ping: connectivity checks
# - strace: used by the systemctl wrapper below (systemd 252 race workaround)
INCLUDE_PACKAGES="systemd-sysv,dbus,iproute2,iputils-ping,strace"

echo "=== basejail: ${TARGET}"
mkdir -p "${TARGET}"

echo "=== debootstrap ${SUITE} (${MIRROR})..."
if ! debootstrap \
	--variant=minbase \
	--include="${INCLUDE_PACKAGES}" \
	"${SUITE}" \
	"${TARGET}" \
	"${MIRROR}"
then
	echo "[-] Ошибка debootstrap." >&2
	exit 1
fi

# --- systemctl wrapper (workaround: systemd 252 race on private socket) ---
# systemctl uses the private /run/systemd/private socket, AUTH EXTERNAL
# gives EPIPE due to nsenter timing; strace adds ptrace overhead which
# makes the D-Bus auth work. Transparent otherwise.
cat > "${TARGET}/usr/local/bin/systemctl" << 'WRAPPER'
#!/bin/bash
exec strace -e trace=none -o /dev/null /usr/bin/systemctl "$@"
WRAPPER
chmod 755 "${TARGET}/usr/local/bin/systemctl"

# --- strip per-jail (per-container) data: base must be neutral ---
# cstart writes hostname, /etc/hosts (#cbsd-cgroup block), machine-id
# and resolv.conf per container at start.
rm -f "${TARGET}/etc/hostname" \
	"${TARGET}/etc/hosts" \
	"${TARGET}/etc/machine-id" \
	"${TARGET}/etc/resolv.conf"
# debootstrap artifacts that reference the build environment
rm -rf "${TARGET}/var/lib/apt/lists/"* 2>/dev/null
rm -rf "${TARGET}/var/cache/apt/archives/"* 2>/dev/null
rm -rf "${TARGET}/debootstrap" 2>/dev/null

echo "=== Готово: ${TARGET}"
echo "Контейнер на этой базе: cbsd ccreate jname=<jname> base=${DISTRO}_${ARCH}_${SUITE}"
exit 0
