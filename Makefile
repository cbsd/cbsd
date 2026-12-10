# Experimetal cbsdd C-reimplementation ( persistent SQL connection support )
# Makefile:
#gmake WITH_EXPERIMENTAL_CBSDD=1
## initenv (автоматически при initenv):
#env WITH_EXPERIMENTAL_CBSDD=1 cbsd initenv
PREFIX ?= /usr/local
CC ?= /usr/bin/cc
OSTYPE ?= $(shell uname -s)
CBSD_HOME = $(PREFIX)/cbsd
STRIP = /usr/bin/strip
RM = /bin/rm
CP = /bin/cp
ifeq ($(OSTYPE),Linux)
MAKE ?= make
else
MAKE ?= gmake
endif
INSTALL = /usr/bin/install
MKDIR = /bin/mkdir
# BSD hier keeps man pages in $(PREFIX)/man. Linux (FHS) uses
# $(PREFIX)/share/man, which is what man(1) actually searches, and that
# directory is not created by the base system for an arbitrary PREFIX.
ifeq ($(OSTYPE),Linux)
MANDIR = $(PREFIX)/share/man
else
MANDIR = $(PREFIX)/man
endif
# Own installed files by the cbsd account when it exists. GNU install
# aborts on -o/-g if the account is missing; a Linux build often has
# not created it yet.
CBSD_INSTALL_OWNER := $(shell id cbsd >/dev/null 2>&1 && printf '%s' '-o cbsd -g cbsd')
SIMPLEXMLOBJECT = lib/simplexml/simplexml.o
SIMPLEXMLHEADER = lib/simplexml/simplexml.h
DUMPCPUTOPOLOGYOBJECT = misc/src/dump_cpu_topology.o
DUMPISCSIDISCOVERYOBJECT = misc/src/dump_iscsi_discovery.o

ifeq ($(ARCH),)
ARCH := $(shell uname -p)
endif

VERSION := $(shell grep myversion cbsd.conf | sed s/.*=//)
BUMPVERSION = $(patsubst %a,%,$(VERSION))
#GIT := $(shell which git)
#SED := $(shell which sed)
GIT = echo git
SED = echo sed

.SILENT:

all:	cbsd dump_cpu_topology dump_iscsi_discovery

clean:
	if [ -f bin/cbsdsh/Makefile ]; then $(MAKE) -C bin/cbsdsh clean; fi
	$(MAKE) -C misc/src/sipcalc clean
	$(MAKE) -C misc/src/cbsd_md5 clean
	$(MAKE) -C misc/src/logd clean
	$(MAKE) -C misc/src/bsddialog clean
	$(RM) -f bin/cbsdsh/.depend* misc/src/*.o $(SIMPLEXMLOBJECT) $(DUMPCPUTOPOLOGYOBJECT) $(DUMPISCSIDISCOVERYOBJECT)

distclean:
	if [ -f bin/cbsdsh/Makefile ]; then $(MAKE) -C bin/cbsdsh clean; fi
	$(RM) -f bin/cbsdsh/.depend*
	$(RM) -f misc/chk_arp_byip
	$(RM) -f misc/cbsdlogctl
	$(RM) -f misc/cbsdlogd
	$(RM) -f misc/cbsdtee
	$(RM) -f misc/daemonize
	$(RM) -f misc/pexec
	$(RM) -f bin/cbsdsftp
	$(RM) -f bin/cbsdsftp6
	$(RM) -f bin/cfetch
	$(RM) -f bin/cbsdssh
	$(RM) -f bin/cbsdssh6
	$(RM) -f bin/cbsd
	$(RM) -f misc/efivar
	$(RM) -f sbin/netmask
	$(RM) -f misc/getch
	$(RM) -f misc/jexec_env
	$(RM) -f misc/jail_env
	$(RM) -f misc/sqlcli
	$(RM) -f misc/pwcrypt
	$(RM) -f misc/cbsdlogtail
	$(RM) -f misc/elf_tables
	$(RM) -f misc/fmagic
	$(RM) -f misc/getshell
	$(RM) -f misc/conv2human
	$(RM) -f misc/cbsd_fwatch
	$(RM) -f misc/merge
	$(RM) -f misc/mountpoint
	$(RM) -f misc/updateconf

# x86_64 for DFLY
ifneq ($(filter amd64 i386 x86_64,$(ARCH)),)
	$(RM) -f misc/x86-cpu-cap
endif
	$(RM) -f misc/cbsd_dot
	$(RM) -f misc/daemon
	$(RM) -f misc/resolv
	$(RM) -f misc/ipv6range
ifneq ($(OSTYPE),DragonFly)
	$(RM) -f misc/next-vale-port
	$(RM) -f tools/vale-ctl
endif
	$(RM) -f tools/imghelper
	$(RM) -f tools/xo
	$(RM) -f tools/nic_info
	$(RM) -f tools/bridge
	$(RM) -f tools/racct-jail-statsd
	$(RM) -f tools/racct-bhyve-statsd
	$(RM) -f tools/racct-hoster-statsd
	$(RM) -f tools/select_jail
	$(RM) -f tools/cbsdd-ng
	$(RM) -f misc/sipcalc
	$(RM) -f misc/cbsd_md5
	$(RM) -f misc/bsddialog
	# clean object files
	$(RM) -f misc/dump_cpu_topology
	$(RM) -f misc/dump_iscsi_discovery
	$(RM) -f $(SIMPLEXMLOBJECT)
	$(RM) -f $(DUMPCPUTOPOLOGYOBJECT)
	$(RM) -f $(DUMPISCSIDISCOVERYOBJECT)

dump_cpu_topology:
	$(CC) -g -c -Wall -Ilib/simplexml misc/src/dump_cpu_topology.c -o $(DUMPCPUTOPOLOGYOBJECT)
	$(CC) -g -c -Wall -Ilib/simplexml lib/simplexml/simplexml.c -o $(SIMPLEXMLOBJECT)
	$(CC) -g -o misc/dump_cpu_topology $(DUMPCPUTOPOLOGYOBJECT) $(SIMPLEXMLOBJECT)
	$(STRIP) misc/dump_cpu_topology

dump_iscsi_discovery:
	$(CC) -g -c -Wall -Ilib/simplexml misc/src/dump_iscsi_discovery.c -o $(DUMPISCSIDISCOVERYOBJECT)
	$(CC) -g -c -Wall -Ilib/simplexml lib/simplexml/simplexml.c -o $(SIMPLEXMLOBJECT)
	$(CC) -g -o misc/dump_iscsi_discovery $(DUMPISCSIDISCOVERYOBJECT) $(SIMPLEXMLOBJECT)
	$(STRIP) misc/dump_iscsi_discovery

pkg-config-check:
	@/usr/bin/which pkg-config >/dev/null || \
		(echo "pkg-config must be present on the system to build CBSD from the source. Please install it first: pkg install pkgconf"; /usr/bin/false)

cbsd: pkg-config-check
	$(CC) bin/src/cbsdsftp.c -o bin/cbsdsftp -lssh2 -L/usr/local/lib -L/usr/pkg/lib -I/usr/local/include -I/usr/pkg/include && $(STRIP) bin/cbsdsftp
	$(CC) bin/src/cbsdsftp6.c -o bin/cbsdsftp6 -lssh2 -L/usr/local/lib -L/usr/pkg/lib -I/usr/local/include -I/usr/pkg/include && $(STRIP) bin/cbsdsftp6
	$(CC) bin/src/cbsdssh.c -o bin/cbsdssh -lssh2 -L/usr/local/lib -L/usr/pkg/lib -I/usr/local/include -I/usr/pkg/include && $(STRIP) bin/cbsdssh
	$(CC) bin/src/cbsdssh6.c -o bin/cbsdssh6 -lssh2 -L/usr/local/lib -L/usr/pkg/lib -I/usr/local/include -I/usr/pkg/include && $(STRIP) bin/cbsdssh6
	$(CC) sbin/src/netmask.c -o sbin/netmask && $(STRIP) sbin/netmask
	$(CC) bin/src/cfetch.c -o bin/cfetch -lcurl -L/usr/local/lib -L/usr/pkg/lib -I/usr/local/include -I/usr/pkg/include && $(STRIP) bin/cfetch
	$(CC) misc/src/efivar2.c -o misc/efivar && $(STRIP) misc/efivar
	$(CC) misc/src/merge.c -o misc/merge && $(STRIP) misc/merge
	$(CC) misc/src/getch.c -o misc/getch && $(STRIP) misc/getch
ifeq ($(OSTYPE),FreeBSD)
	$(CC) misc/src/jexec_env.c -ljail -lutil -o misc/jexec_env && $(STRIP) misc/jexec_env
else
	$(CC) misc/src/jexec_env.c -o misc/jexec_env && $(STRIP) misc/jexec_env
endif
	$(CC) misc/src/jail_env.c -o misc/jail_env && $(STRIP) misc/jail_env
	$(CC) misc/src/sqlcli.c `pkg-config sqlite3 --cflags --libs` -lm -o misc/sqlcli && $(STRIP) misc/sqlcli
	$(CC) misc/src/cbsdlogtail.c -o misc/cbsdlogtail && $(STRIP) misc/cbsdlogtail
	$(CC) misc/src/pwcrypt.c -lcrypt -o misc/pwcrypt && $(STRIP) misc/pwcrypt
# FreeBSD routing socket (sys/sockio.h, net/if_dl.h). On Linux, tools/checkip
# reads /proc/net/arp and initenv does not build this binary.
ifneq ($(OSTYPE),Linux)
	$(CC) misc/src/chk_arp_byip.c -o misc/chk_arp_byip && $(STRIP) misc/chk_arp_byip
endif
	$(CC) misc/src/cbsdtee.c -o misc/cbsdtee && $(STRIP) misc/cbsdtee
	$(CC) misc/src/pexec.c -o misc/pexec && $(STRIP) misc/pexec
	$(CC) misc/src/elf_tables.c -I/usr/local/include -I/usr/local/include/libelf -L/usr/local/lib -L/usr/pkg/lib -lelf -o misc/elf_tables && $(STRIP) misc/elf_tables
	$(CC) misc/src/fmagic.c -lmagic -o misc/fmagic && $(STRIP) misc/fmagic
	$(CC) misc/src/getshell.c -o misc/getshell && $(STRIP) misc/getshell
	$(CC) misc/src/conv2human.c -I/usr/local/include -L/usr/local/lib -L/usr/pkg/lib -o misc/conv2human && $(STRIP) misc/conv2human
# kqueue on BSD, inotify on Linux. Same binary name either way.
ifeq ($(OSTYPE),Linux)
	$(CC) misc/src/cbsd_lwatch.c -o misc/cbsd_fwatch && $(STRIP) misc/cbsd_fwatch
else
	$(CC) misc/src/cbsd_fwatch.c -o misc/cbsd_fwatch && $(STRIP) misc/cbsd_fwatch
endif
	$(CC) misc/src/daemonize/daemonize.c misc/src/daemonize/getopt.c -Imisc/src/daemonize -O2 -o misc/daemonize && $(STRIP) misc/daemonize
	$(CC) misc/src/mountpoint.c -o misc/mountpoint && $(STRIP) misc/mountpoint
	$(CC) misc/src/updateconf.c -o misc/updateconf && $(STRIP) misc/updateconf
# x86_64 for DFLY
ifneq ($(filter amd64 i386 x86_64,$(ARCH)),)
	$(CC) misc/src/x86-cpu-cap.c -o misc/x86-cpu-cap -msse4.2 && $(STRIP) misc/x86-cpu-cap > /dev/null 2>&1 || /usr/bin/true
endif
	$(CC) misc/src/cbsd_dot.c -o misc/cbsd_dot && $(STRIP) misc/cbsd_dot
ifeq ($(OSTYPE),Linux)
	$(CC) misc/src/daemon.c -lbsd -o misc/daemon && $(STRIP) misc/daemon
else
	$(CC) misc/src/daemon.c -lutil -o misc/daemon && $(STRIP) misc/daemon
endif
	$(CC) misc/src/resolv.c -o misc/resolv && $(STRIP) misc/resolv
	$(CC) misc/src/ipv6range.c -o misc/ipv6range && $(STRIP) misc/ipv6range
ifeq ($(filter DragonFly Linux NetBSD,$(OSTYPE)),)
	$(CC) misc/src/next-vale-port.c -o misc/next-vale-port && $(STRIP) misc/next-vale-port
	$(CC) tools/src/vale-ctl.c -o tools/vale-ctl && $(STRIP) tools/vale-ctl
	$(CC) tools/src/bridge.c -o tools/bridge && $(STRIP) tools/bridge
endif
	$(CC) tools/src/imghelper.c -o tools/imghelper && $(STRIP) tools/imghelper
	$(CC) tools/src/nic_info.c -o tools/nic_info && $(STRIP) tools/nic_info

ifdef WITH_INFLUX
	EXTRAC = ../../bin/cbsdsh/contrib/ini.c -lcurl -DWITH_INFLUX
endif

ifeq ($(filter DragonFly Linux NetBSD,$(OSTYPE)),)
	$(CC) tools/src/racct-jail-statsd.c lib/beanstalk-client/beanstalk.c $(EXTRAC) -lutil -lpthread -lprocstat -ljail -lsqlite3 -I/usr/local/include -Ilib/beanstalk-client -L/usr/local/lib -o tools/racct-jail-statsd && $(STRIP) tools/racct-jail-statsd
	$(CC) tools/src/racct-bhyve-statsd.c lib/beanstalk-client/beanstalk.c  $(EXTRAC) -lutil -lpthread -lprocstat -ljail -lsqlite3 -I/usr/local/include -Ilib/beanstalk-client -L/usr/local/lib -o tools/racct-bhyve-statsd && $(STRIP) tools/racct-bhyve-statsd
	$(CC) tools/src/racct-hoster-statsd.c lib/beanstalk-client/beanstalk.c $(EXTRAC) -lutil -lprocstat -ljail -lsqlite3 -lpthread -I/usr/local/include -Ilib/beanstalk-client -L/usr/local/lib -o tools/racct-hoster-statsd && $(STRIP) tools/racct-hoster-statsd
endif

ifdef WITH_REDIS
	EXTRAC += ../../bin/cbsdsh/cbsdredis.c ../../bin/cbsdsh/contrib/credis.c -DWITH_REDIS
endif
	$(CC) tools/src/select_jail.c -o tools/select_jail && $(STRIP) tools/select_jail
ifdef WITH_EXPERIMENTAL_CBSDD
	$(CC) -I/usr/local/include -L/usr/local/lib tools/src/cbsdd.c -lsqlite3 -lpthread -o tools/cbsdd-ng && $(STRIP) tools/cbsdd-ng
endif
	bin/cbsdsh/build && $(STRIP) bin/cbsdsh/src/dash && mv bin/cbsdsh/src/dash bin/cbsdsh/cbsd
	$(MAKE) -C misc/src/sipcalc && $(STRIP) misc/src/sipcalc/sipcalc
	$(MAKE) -C misc/src/cbsd_md5 && $(STRIP) misc/src/cbsd_md5/cbsd_md5
	$(MAKE) -C misc/src/logd && $(STRIP) misc/src/logd/cbsdlogd && $(STRIP) misc/src/logd/cbsdlogctl
	$(MAKE) -C misc/src/bsddialog STATIC=1 && $(STRIP) misc/src/bsddialog/utility/bsddialog && mv misc/src/bsddialog/utility/bsddialog misc/bsddialog
	$(MAKE) -C share/bsdconfig/cbsd

# Runtime files. These directories hold scripts, schemas and configs, not
# compiler output. bin/misc/sbin/tools are handled below: their scripts are
# copied, and each program is installed by name.
CBSD_DIRS = .ssh bhyvectl cgroupctl etc jailctl man modules nodectl qemuctl \
	rc.d release share subr sudoexec system upgrade vboxctl xenctl
CBSD_FILES = cbsd.conf securecmd LICENSE ObsoleteFiles

# Built in place: the install path under $(CBSD_HOME) is this relative path.
CBSD_PROGRAMS = \
	bin/cbsdsftp \
	bin/cbsdsftp6 \
	bin/cbsdssh \
	bin/cbsdssh6 \
	bin/cfetch \
	misc/bsddialog \
	misc/cbsd_dot \
	misc/cbsd_fwatch \
	misc/cbsdlogtail \
	misc/cbsdtee \
	misc/conv2human \
	misc/daemon \
	misc/daemonize \
	misc/dump_cpu_topology \
	misc/dump_iscsi_discovery \
	misc/efivar \
	misc/elf_tables \
	misc/fmagic \
	misc/getch \
	misc/getshell \
	misc/ipv6range \
	misc/jail_env \
	misc/jexec_env \
	misc/merge \
	misc/mountpoint \
	misc/pexec \
	misc/pwcrypt \
	misc/resolv \
	misc/sqlcli \
	misc/updateconf \
	sbin/netmask \
	tools/imghelper \
	tools/nic_info \
	tools/select_jail

ifneq ($(OSTYPE),Linux)
CBSD_PROGRAMS += misc/chk_arp_byip
endif

ifeq ($(filter DragonFly Linux NetBSD,$(OSTYPE)),)
CBSD_PROGRAMS += \
	misc/next-vale-port \
	tools/bridge \
	tools/racct-bhyve-statsd \
	tools/racct-hoster-statsd \
	tools/racct-jail-statsd \
	tools/vale-ctl
endif

ifdef WITH_EXPERIMENTAL_CBSDD
CBSD_PROGRAMS += tools/cbsdd-ng
endif

# Names the script copy must leave alone. Includes programs that are not
# built on every OS and programs installed from another source path.
CBSD_SCRIPT_SKIP = $(notdir $(CBSD_PROGRAMS)) \
	sipcalc cbsd_md5 cbsdlogd cbsdlogctl \
	chk_arp_byip next-vale-port x86-cpu-cap \
	vale-ctl bridge \
	racct-bhyve-statsd racct-hoster-statsd racct-jail-statsd \
	cbsdd-ng popcnttest

# $(1) source, relative to the tree
# $(2) destination, relative to $(CBSD_HOME); defaults to $(1)
# A checkout that already is $(CBSD_HOME) is not copied onto itself.
CBSD_INSTALL_ONE = \
	srcf="$(CURDIR)/$(1)"; \
	destf="$(DESTDIR)$(CBSD_HOME)/$(if $(2),$(2),$(1))"; \
	$(MKDIR) -p "$$(dirname "$$destf")"; \
	if [ "$$(cd "$$(dirname "$$srcf")" && pwd -P)/$$(basename "$$srcf")" != "$$(cd "$$(dirname "$$destf")" && pwd -P)/$$(basename "$$destf")" ]; then \
		$(INSTALL) $(CBSD_INSTALL_OWNER) -m 555 "$$srcf" "$$destf"; \
	fi

install:
	$(MKDIR) -p $(DESTDIR)$(MANDIR)/man8
	$(INSTALL) -m 644 man/cbsd.8 $(DESTDIR)$(MANDIR)/man8/cbsd.8
	$(MKDIR) -p $(DESTDIR)$(PREFIX)/bin
	$(INSTALL) -m 555 bin/cbsdsh/cbsd $(DESTDIR)$(PREFIX)/bin/cbsd
	@set -e; \
	src="$(CURDIR)"; dest="$(DESTDIR)$(CBSD_HOME)"; \
	same() { [ -d "$$1" ] && [ -d "$$2" ] && [ "$$(cd "$$1" && pwd -P)" = "$$(cd "$$2" && pwd -P)" ]; }; \
	$(MKDIR) -p "$$dest"; \
	for d in $(CBSD_DIRS); do \
		$(MKDIR) -p "$$dest/$$d"; \
		same "$$src/$$d" "$$dest/$$d" && continue; \
		cp -RP "$$src/$$d/." "$$dest/$$d/"; \
	done; \
	for f in $(CBSD_FILES); do \
		if [ -f "$$dest/$$f" ] && [ "$$(cd "$$src" && pwd -P)/$$f" = "$$(cd "$$dest" && pwd -P)/$$f" ]; then \
			continue; \
		fi; \
		$(INSTALL) -m 644 "$$src/$$f" "$$dest/$$f"; \
	done; \
	skip=" $(CBSD_SCRIPT_SKIP) "; \
	for d in bin misc sbin tools; do \
		$(MKDIR) -p "$$dest/$$d"; \
		same "$$src/$$d" "$$dest/$$d" && continue; \
		for path in "$$src/$$d"/*; do \
			[ -e "$$path" ] || continue; \
			base=$$(basename "$$path"); \
			case "$$base" in src|cbsdsh) continue ;; esac; \
			case "$$skip" in *" $$base "*) continue ;; esac; \
			cp -RP "$$path" "$$dest/$$d/$$base"; \
		done; \
	done
	@$(foreach p,$(CBSD_PROGRAMS),$(call CBSD_INSTALL_ONE,$(p));)
	@$(call CBSD_INSTALL_ONE,misc/src/sipcalc/sipcalc,misc/sipcalc)
	@$(call CBSD_INSTALL_ONE,misc/src/cbsd_md5/cbsd_md5,misc/cbsd_md5)
	@$(call CBSD_INSTALL_ONE,misc/src/logd/cbsdlogd,misc/cbsdlogd)
	@$(call CBSD_INSTALL_ONE,misc/src/logd/cbsdlogctl,misc/cbsdlogctl)
	@if [ -f misc/x86-cpu-cap ]; then $(call CBSD_INSTALL_ONE,misc/x86-cpu-cap); fi
	$(MAKE) -C share/bsdconfig/cbsd install PREFIX=$(PREFIX) DESTDIR=$(DESTDIR)
ifeq ($(OSTYPE),Linux)
	unitdir=/usr/lib/systemd/system; \
	if [ -d /lib/systemd/system ] && [ ! -d /usr/lib/systemd/system ]; then \
		unitdir=/lib/systemd/system; \
	fi; \
	$(MKDIR) -p $(DESTDIR)$$unitdir $(DESTDIR)/etc/default; \
	for u in cbsdd cbsdlogd cbsdrsyncd cbsd-jailsyslog; do \
		$(INSTALL) -m 644 share/examples/systemd/$$u.service $(DESTDIR)$$unitdir/$$u.service; \
	done; \
	if [ ! -e $(DESTDIR)/etc/default/cbsd ]; then \
		$(INSTALL) -m 644 share/examples/systemd/cbsd.default $(DESTDIR)/etc/default/cbsd; \
	fi
endif

bump:
# check if version has "a" postfix
ifneq ($(filter %a,$(VERSION)),)
	# change version in files
	$(SED) -i '' "s/myversion.*/myversion=\"$(BUMPVERSION)\"/" cbsd.conf
	$(SED) -i '' "s/VERSION.*/VERSION \"$(BUMPVERSION)\"/" bin/cbsdsh/about.h
	$(GIT) add cbsd.conf bin/cbsdsh/about.h
	$(GIT) commit -m \"$(BUMPVERSION)\"
	# stuff from https://redmine.convectix.com/projects/cloud/wiki/Cbsd_git_github
	$(GIT) checkout -b \"$(BUMPVERSION)\"
	$(GIT) push --set-upstream origin $(BUMPVERSION)
	$(GIT) tag -a \"v$(BUMPVERSION)\" -m \"$(BUMPVERSION) release\"
	$(GIT) push origin --tags
endif
ifdef NEWVERSION
	$(GIT) checkout develop
	$(SED) -i '' "s/myversion.*/myversion=\"$(NEWVERSION)a\"/" cbsd.conf
	$(SED) -i '' "s/VERSION.*/VERSION \"$(NEWVERSION)a\"/" bin/cbsdsh/about.h
	$(GIT) commit -am \"The Show Must Go On\"
endif

test:
	cd tests && ./runall
