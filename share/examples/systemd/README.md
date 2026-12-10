# CBSD on systemd (Ubuntu and other Linux)

These units are the Linux counterpart of `rc.d/`. FreeBSD turns a service on
with `cbsdd_enable="YES"` in `/etc/rc.conf`. Ubuntu turns the same service on
with `systemctl enable --now cbsdd`.

| rc.d script | unit | enabled by initenv |
| --- | --- | --- |
| `rc.d/cbsdd` | `cbsdd.service` | yes, when you accept the startup question |
| `rc.d/cbsdlogd` | `cbsdlogd.service` | yes, on every `initenv` |
| `rc.d/cbsdrsyncd` | `cbsdrsyncd.service` | no |

`/etc/default/cbsd` is the unit environment file. It holds `cbsd_workdir` and
`workdir`. `cbsd initenv` writes the same directory there and into
`/etc/rc.conf`.

`rc.d/` stays the FreeBSD rc scripts. These units do not call them.
`cbsdlogd.service` runs `misc/cbsdlogd` directly. `cbsdd.service` runs:

- `cbsdd-prestart` — the `cbsdd_prestart` body (sysinv, netinv, NAT, `jails-astart`)
- `tools/cbsdd` — the task daemon, in the foreground
- `cbsdd-poststop` — `natoff` when NAT is configured

Container shutdown is the `TERM` trap inside `tools/cbsdd`, which runs
`jails-astart stop` before the process exits. `TimeoutStopSec` is 120 seconds
so that wait can finish.

Install paths, from the `.deb` or from `make install` on Linux:

```
/usr/lib/systemd/system/cbsdd.service
/usr/lib/systemd/system/cbsdlogd.service
/usr/lib/systemd/system/cbsdrsyncd.service
/etc/default/cbsd
```

`cbsdd.service` has `Requires=cbsdlogd.service` and `After=cbsdlogd.service`, so
`jails-astart` in `ExecStartPre` does not run until `cbsdlogd` has started.

`initenv` copies a unit into place only when that file is missing, when it
still contains the old `%%CBSD_WORKDIR%%` placeholder, or when `cbsdd.service`
has no `Requires=cbsdlogd.service`.

## Jail syslogd on Linux

`rc.d/cbsdlogd` on FreeBSD also starts the dedicated jail syslogd
(`/usr/sbin/syslogd -ss -H -f cbsdlog.conf`). Linux has no native
`syslogd` with this config format, so `cbsd-jailsyslog.service` runs an
rsyslog instance on `${cbsd_workdir}/var/run/jail-syslog.sock` instead
(`cbsdlog-rsyslog.conf`, one file per jail under
`${cbsd_workdir}/var/log/jails/`). The unit is installed by `initenv`
together with `cbsdlogd.service` and skips itself via `ExecCondition=`
when a native `syslogd` or no rsyslog is present. Inside containers use
util-linux `logger(1)`: datagrams without an RFC3164/RFC5424 timestamp
header are dropped by `cbsdlogd` (see `rewrite_syslog` in
`misc/src/logd/cbsdlogd.c`).
