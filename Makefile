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
	$(MAKE) -C bin/cbsdsh clean
	$(MAKE) -C misc/src/sipcalc clean
	$(MAKE) -C misc/src/cbsd_md5 clean
	$(MAKE) -C misc/src/logd clean
	$(MAKE) -C misc/src/bsddialog clean
	$(RM) -f bin/cbsdsh/.depend* misc/src/*.o $(SIMPLEXMLOBJECT) $(DUMPCPUTOPOLOGYOBJECT) $(DUMPISCSIDISCOVERYOBJECT)

distclean:
	$(MAKE) -C bin/cbsdsh clean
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

install:
	$(MKDIR) -p $(DESTDIR)$(MANDIR)/man8
	$(INSTALL) -m 644 man/cbsd.8 $(DESTDIR)$(MANDIR)/man8/cbsd.8
	$(MKDIR) -p $(DESTDIR)$(CBSD_HOME)/misc
	$(INSTALL) $(CBSD_INSTALL_OWNER) -m 555 misc/src/sipcalc/sipcalc $(DESTDIR)$(CBSD_HOME)/misc/sipcalc
	$(INSTALL) $(CBSD_INSTALL_OWNER) -m 555 misc/src/cbsd_md5/cbsd_md5 $(DESTDIR)$(CBSD_HOME)/misc/cbsd_md5
	$(INSTALL) $(CBSD_INSTALL_OWNER) -m 555 misc/src/logd/cbsdlogd $(DESTDIR)$(CBSD_HOME)/misc/cbsdlogd
	$(INSTALL) $(CBSD_INSTALL_OWNER) -m 555 misc/src/logd/cbsdlogctl $(DESTDIR)$(CBSD_HOME)/misc/cbsdlogctl
	$(INSTALL) $(CBSD_INSTALL_OWNER) -m 555 misc/bsddialog $(DESTDIR)$(CBSD_HOME)/misc/bsddialog
	$(MAKE) -C bin/cbsdsh install prefix=$(PREFIX) DESTDIR=$(DESTDIR)
	$(MAKE) -C share/bsdconfig/cbsd install PREFIX=$(PREFIX) DESTDIR=$(DESTDIR)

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
