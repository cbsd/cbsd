// Part of the CBSD Project
// Enter a jail and exec a command with a clean environment.
//
// jexec_env [-l] [-U user] [-d dir] [-e envfile] [-s no|auto|/path] jname [cmd arg ...]
// Flags, then the jail name, then the command. -s selects the shell:
//   no    exec the command as given
//   auto  if the first argument (the script, cmd) contains metacharacters,
//         run /bin/sh -c <script> /bin/sh <params...>; otherwise exec the arguments
//   /path /path -c <script> /path <params...> when a command is present
// Arguments are not joined. The first is the script, the rest are its
// parameters ($1, $2, ...). The shell path is passed as $0, which sh -c
// would otherwise take from the first parameter. No command runs the shell
// so it can read stdin.
// -l is an interactive login:
// a shell exit is reported as 0, an exec failure is not.
//
// Environment files live on the host and are read before jail_attach.
// The directory (-d) is a path inside the jail, so chdir happens after
// attach, while the process is still root. -U is looked up after attach,
// in the jail's passwd.
#ifndef __FreeBSD__
#define _GNU_SOURCE	/* setns(2) on Linux */
#endif
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

/* DragonFly's compiler also defines __FreeBSD__ (as 4). It has no libjail
 * and no login_cap, and the Makefile therefore does not link -ljail -lutil. */
#if defined(__linux__)
#include <dirent.h>
#include <fcntl.h>
#include <grp.h>
#include <pwd.h>
#include <sched.h>
#include <sys/stat.h>
#define JEXEC_NS_AVAIL 1
#elif defined(__FreeBSD__) && !defined(__DragonFly__)
#include <sys/param.h>
#include <sys/jail.h>
#include <jail.h>
#include <pwd.h>
#include <login_cap.h>
#define JEXEC_NS_AVAIL 1
#endif

#define ENV_PATH_LEN	512

// Sentinel: distinguish exec failure from a shell exit.
// With -l, a shell exit is reported as 0 and this code is not.
#define JEXEC_EXECV_FAIL_CODE	2

static void
jname_putenv(const char *path)
{
	FILE *fp;
	char *line = NULL;
	size_t cap = 0;
	ssize_t n;

	if (path == NULL || path[0] == '\0')
		return;
	fp = fopen(path, "r");
	if (fp == NULL)
		return;

	while ((n = getline(&line, &cap, fp)) != -1) {
		while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r'))
			line[--n] = '\0';
		if (line[0] == '\0' || line[0] == '#')
			continue;
		if (strncmp(line, "export ", 7) == 0)
			memmove(line, line + 7, strlen(line + 7) + 1);
		char *eq = strchr(line, '=');
		if (eq == NULL || eq == line)
			continue;
		*eq = '\0';
		setenv(line, eq + 1, 1);
	}
	free(line);
	fclose(fp);
}

#if defined(__FreeBSD__) && !defined(__DragonFly__)
/* Attach, then chdir. -d is a path inside the jail, so it is resolved here. */
static int
enter_jail(const char *jname, const char *dir)
{
	int jid;

	jid = jail_getid(jname);
	if (jid < 0) {
		fprintf(stderr, "jexec_env: %s\n", jail_errmsg);
		return -1;
	}
	if (jail_attach(jid) < 0) {
		perror("jexec_env: jail_attach");
		return -1;
	}
	/* Attach sets cwd to the jail root. A relative -d starts from there. */
	if (chdir("/") != 0) {
		perror("jexec_env: chdir: /");
		return -1;
	}
	if (dir != NULL && dir[0] != '\0' && chdir(dir) != 0) {
		fprintf(stderr, "jexec_env: chdir: %s: %s\n",
		    dir, strerror(errno));
		return -1;
	}
	return 0;
}

/*
 * Switch to the jail user. Called after attach, so passwd and login.conf
 * are the jail's. Login class supplies limits, umask and priority.
 * LOGIN_SETENV and LOGIN_SETPATH are omitted: they would replace the
 * environment loaded on the host before attach.
 */
static int
drop_privs(const char *user)
{
	struct passwd *pwd;
	login_cap_t *lcap;
	uid_t uid;
	gid_t gid;
	char name[64];
	unsigned int flags;

	pwd = getpwnam(user);
	if (pwd == NULL) {
		fprintf(stderr, "jexec_env: %s: no such user\n", user);
		return -1;
	}
	uid = pwd->pw_uid;
	gid = pwd->pw_gid;
	strlcpy(name, pwd->pw_name, sizeof(name));

	lcap = login_getpwclass(pwd);
	if (lcap != NULL) {
		flags = LOGIN_SETALL & ~LOGIN_SETGROUP & ~LOGIN_SETLOGIN &
		    ~LOGIN_SETUSER & ~LOGIN_SETENV & ~LOGIN_SETPATH;
		if (setusercontext(lcap, pwd, uid, flags) != 0) {
			perror("jexec_env: setusercontext");
			login_close(lcap);
			endpwent();
			return -1;
		}
		login_close(lcap);
	}
	if (initgroups(name, gid) != 0) {
		perror("jexec_env: initgroups");
		endpwent();
		return -1;
	}
	if (setgid(gid) != 0) {
		perror("jexec_env: setgid");
		endpwent();
		return -1;
	}
	if (setuid(uid) != 0) {
		perror("jexec_env: setuid");
		endpwent();
		return -1;
	}
	endpwent();
	return 0;
}
#elif defined(__linux__)
/* Linux cgroup containers: find the container init pid ( a process in a
 * non-host pid namespace under the container cgroup ), then setns(2) into
 * its mount/uts/ipc/net/pid namespaces - the setns(2) equivalent of
 * jail_attach(2). All namespace fds are opened before the first setns:
 * after the mount namespace switch, /proc belongs to the container. */
#define JEXEC_CG_SLICE	"/sys/fs/cgroup/cbsd.slice"
#define JEXEC_NS_ORDER	{ "mnt", "uts", "ipc", "net", "pid" }

static int
read_pidns_id(pid_t pid, char *buf, size_t len)
{
	char path[64];
	ssize_t n;

	snprintf(path, sizeof(path), "/proc/%d/ns/pid", (int)pid);
	n = readlink(path, buf, len - 1);
	if (n < 0)
		return -1;
	buf[n] = '\0';
	return 0;
}

/* Depth-first scan of the container cgroup subtree. The init pid may sit
 * in a sub-cgroup ( systemd init.scope ), so plain cgroup.procs is not
 * always enough. */
static int
scan_cgroup_procs(const char *cgpath, const char *hostns, pid_t *out)
{
	char procs[PATH_MAX];
	char line[64];
	FILE *fp;
	DIR *d;
	struct dirent *de;
	struct stat st;
	char sub[PATH_MAX];
	pid_t pid;

	snprintf(procs, sizeof(procs), "%s/cgroup.procs", cgpath);
	fp = fopen(procs, "r");
	if (fp != NULL) {
		while (fgets(line, sizeof(line), fp) != NULL) {
			char nsid[64];
			pid = (pid_t)strtol(line, NULL, 10);
			if (pid <= 0)
				continue;
			if (read_pidns_id(pid, nsid, sizeof(nsid)) != 0)
				continue;
			if (strcmp(nsid, hostns) != 0) {
				fclose(fp);
				*out = pid;
				return 0;
			}
		}
		fclose(fp);
	}

	d = opendir(cgpath);
	if (d == NULL)
		return -1;
	while ((de = readdir(d)) != NULL) {
		if (de->d_name[0] == '.')
			continue;
		snprintf(sub, sizeof(sub), "%s/%s", cgpath, de->d_name);
		if (stat(sub, &st) != 0 || !S_ISDIR(st.st_mode))
			continue;
		if (scan_cgroup_procs(sub, hostns, out) == 0) {
			closedir(d);
			return 0;
		}
	}
	closedir(d);
	return -1;
}

static int
enter_jail(const char *jname, const char *dir)
{
	char cgpath[PATH_MAX];
	char hostns[64];
	char nspath[5][64];
	const char *nsname[] = JEXEC_NS_ORDER;
	int nsfd[5];
	size_t i;
	pid_t pid;

	if (jname == NULL || jname[0] == '\0' ||
	    strchr(jname, '/') != NULL) {
		fprintf(stderr, "jexec_env: invalid container name\n");
		return -1;
	}
	snprintf(cgpath, sizeof(cgpath), JEXEC_CG_SLICE "/%s.scope", jname);
	if (read_pidns_id(getpid(), hostns, sizeof(hostns)) != 0) {
		perror("jexec_env: readlink /proc/self/ns/pid");
		return -1;
	}
	if (scan_cgroup_procs(cgpath, hostns, &pid) != 0) {
		fprintf(stderr, "jexec_env: %s: no running container process\n",
		    jname);
		return -1;
	}

	for (i = 0; i < 5; i++) {
		snprintf(nspath[i], sizeof(nspath[i]), "/proc/%d/ns/%s",
		    (int)pid, nsname[i]);
		nsfd[i] = open(nspath[i], O_RDONLY | O_CLOEXEC);
		if (nsfd[i] < 0) {
			fprintf(stderr, "jexec_env: open %s: %s\n", nspath[i],
			    strerror(errno));
			while (i-- > 0)
				close(nsfd[i]);
			return -1;
		}
	}
	for (i = 0; i < 5; i++) {
		if (setns(nsfd[i], 0) != 0) {
			fprintf(stderr, "jexec_env: setns %s: %s\n", nsname[i],
			    strerror(errno));
			while (i < 5)
				close(nsfd[i++]);
			return -1;
		}
		close(nsfd[i]);
	}
	/* setns(mnt) invalidates the old cwd; the container root is "/" */
	if (chdir("/") != 0) {
		perror("jexec_env: chdir: /");
		return -1;
	}
	if (dir != NULL && dir[0] != '\0' && chdir(dir) != 0) {
		fprintf(stderr, "jexec_env: chdir: %s: %s\n", dir,
		    strerror(errno));
		return -1;
	}
	return 0;
}

static int
drop_privs(const char *user)
{
	struct passwd *pwd;
	gid_t gid;

	pwd = getpwnam(user);
	if (pwd == NULL) {
		fprintf(stderr, "jexec_env: %s: no such user\n", user);
		return -1;
	}
	gid = pwd->pw_gid;
	if (initgroups(pwd->pw_name, gid) != 0) {
		perror("jexec_env: initgroups");
		endpwent();
		return -1;
	}
	if (setgid(gid) != 0) {
		perror("jexec_env: setgid");
		endpwent();
		return -1;
	}
	if (setuid(pwd->pw_uid) != 0) {
		perror("jexec_env: setuid");
		endpwent();
		return -1;
	}
	endpwent();
	return 0;
}
#else
static int
enter_jail(const char *jname, const char *dir)
{
	(void)jname;
	(void)dir;
	fprintf(stderr, "jexec_env: jail entry is not supported on this platform\n");
	return -1;
}

static int
drop_privs(const char *user)
{
	(void)user;
	fprintf(stderr, "jexec_env: jail entry is not supported on this platform\n");
	return -1;
}
#endif

enum {
	SH_NO = 0,
	SH_AUTO,
	SH_BIN
};

struct jopt {
	char *jname;
	char *user;
	char *dir;
	char *envfile;
	char **cmd;
	char *shell_bin;
	int shell_mode;
	int login;
};

static int
shell_meta(const char *s)
{
	/* '=' is not a metacharacter: it stays inside an argument. */
	return s != NULL && strpbrk(s,
	    " \t\n|&;<>()$`\\\"'*?[]{}!~") != NULL;
}

/* 1: run as shell -c. The script is cmd[0]; later arguments are its parameters. */
static int
want_shell(int mode, char **cmd)
{
	if (cmd == NULL || cmd[0] == NULL)
		return 0;
	if (mode == SH_NO)
		return 0;
	if (mode == SH_BIN)
		return 1;
	return shell_meta(cmd[0]);
}

/* Execvp-style PATH search report: where the command was looked up. */
static void
report_path_scan(const char *cmd, const char *path)
{
	char *dup;
	char *p;
	char *save = NULL;

	dup = strdup(path);
	if (dup == NULL)
		return;
	for (p = strtok_r(dup, ":", &save); p != NULL;
	    p = strtok_r(NULL, ":", &save)) {
		char cand[PATH_MAX];
		const char *dir = (p[0] == '\0') ? "." : p;

		snprintf(cand, sizeof(cand), "%s/%s", dir, cmd);
		if (access(cand, X_OK) == 0)
			fprintf(stderr, "jexec_env: PATH scan: %s: found and "
			    "executable\n", cand);
		else if (errno == EACCES)
			fprintf(stderr, "jexec_env: PATH scan: %s: exists but "
			    "not executable\n", cand);
		else if (errno == ENOENT)
			fprintf(stderr, "jexec_env: PATH scan: %s: not found\n",
			    cand);
		else
			fprintf(stderr, "jexec_env: PATH scan: %s: %s\n", cand,
			    strerror(errno));
	}
	free(dup);
}

/* Verbose execvp failure report: what was run, where, as whom, with what PATH. */
static void
report_exec_failure(char **run)
{
	int e = errno;
	char cwd[PATH_MAX];
	char *path = getenv("PATH");
	int i;

	fprintf(stderr, "jexec_env: execvp: %s: %s\n", run[0], strerror(e));
	fprintf(stderr, "jexec_env: argv:");
	for (i = 0; run[i] != NULL; i++)
		fprintf(stderr, " '%s'", run[i]);
	fprintf(stderr, "\n");
	if (getcwd(cwd, sizeof(cwd)) != NULL)
		fprintf(stderr, "jexec_env: cwd: %s\n", cwd);
	fprintf(stderr, "jexec_env: uid=%d euid=%d gid=%d\n", (int)getuid(),
	    (int)geteuid(), (int)getgid());
	fprintf(stderr, "jexec_env: PATH: %s\n", path != NULL ? path : "<unset>");
	if (strchr(run[0], '/') != NULL) {
		if (access(run[0], F_OK) != 0)
			fprintf(stderr, "jexec_env: %s: does not exist (in the "
			    "jail)\n", run[0]);
		else if (access(run[0], X_OK) != 0)
			fprintf(stderr, "jexec_env: %s: exists but is not "
			    "executable\n", run[0]);
	} else if (e == ENOENT && path != NULL)
		report_path_scan(run[0], path);
}

static int
execute_cmd(struct jopt *o)
{
	const char *workdir = getenv("workdir");
	int status = 0;
	int use_user;

	if (workdir == NULL) {
		fprintf(stderr, "jexec_env: 'workdir' is not set\n");
		exit(1);
	}
	if (o->jname == NULL || o->jname[0] == '\0') {
		fprintf(stderr, "jexec_env: jail name is required\n");
		exit(1);
	}

	const char *term = getenv("TERM");
	const char *blocksize = getenv("BLOCKSIZE");

	use_user = (o->user != NULL && strcmp(o->user, "root") != 0);

	pid_t pid = fork();

	if (pid == 0) {
		extern char **environ;
		char *cleanenv[1] = { NULL };
		char *sh_only[2];
		char **run;

		environ = cleanenv;

		if (term != NULL)
			setenv("TERM", term, 1);
		if (blocksize != NULL)
			setenv("BLOCKSIZE", blocksize, 1);
		if (o->dir != NULL && o->dir[0] != '\0')
			setenv("HOME", o->dir, 1);

		char env_path[ENV_PATH_LEN];
		snprintf(env_path, sizeof(env_path),
		    "%s/jails-system/%s/environment", workdir, o->jname);
		jname_putenv(env_path);

		snprintf(env_path, sizeof(env_path),
		    "%s/jails-system/%s/environment.local", workdir, o->jname);
		jname_putenv(env_path);
		jname_putenv(o->envfile);

		if (o->cmd == NULL || o->cmd[0] == NULL) {
			sh_only[0] = o->shell_bin;
			sh_only[1] = NULL;
			run = sh_only;
		} else if (!want_shell(o->shell_mode, o->cmd)) {
			run = o->cmd;
		} else {
			int ncmd = 0;
			int i;

			while (o->cmd[ncmd] != NULL)
				ncmd++;
			/* shell -c script $0 $1... — $0 is the shell, so cmd[1] is $1. */
			run = malloc(sizeof(char *) * (size_t)(ncmd + 4));
			if (run == NULL)
				_exit(1);
			run[0] = o->shell_bin;
			run[1] = "-c";
			run[2] = o->cmd[0];
			run[3] = o->shell_bin;
			for (i = 1; i < ncmd; i++)
				run[i + 3] = o->cmd[i];
			run[ncmd + 3] = NULL;
		}

		/* Env files are host paths. Attach only after they are loaded. */
		if (enter_jail(o->jname, o->dir) != 0)
			_exit(1);
		if (use_user && drop_privs(o->user) != 0)
			_exit(1);

		execvp(run[0], run);
		report_exec_failure(run);
		_exit(JEXEC_EXECV_FAIL_CODE);
	} else if (pid > 0) {
		waitpid(pid, &status, 0);

		if (WIFEXITED(status)) {
			int exit_code = WEXITSTATUS(status);

			if (o->login && exit_code != JEXEC_EXECV_FAIL_CODE)
				return 0;
			return exit_code;
		} else if (WIFSIGNALED(status)) {
			return 128 + WTERMSIG(status);
		}
		return 1;
	} else {
		perror("jexec_env: fork failed");
		exit(1);
	}

	return 0;
}

static void
usage(void)
{
	fprintf(stderr,
	    "Usage: jexec_env [-l] [-U user] [-d dir] [-e envfile] [-s no|auto|/path] jname [cmd ...]\n");
}

int
main(int argc, char **argv)
{
	struct jopt o;
	int ch;

	memset(&o, 0, sizeof(o));
	o.user = "root";
	o.shell_mode = SH_AUTO;
	o.shell_bin = "/bin/sh";

	while ((ch = getopt(argc, argv, "U:d:e:s:l")) != -1) {
		switch (ch) {
		case 'U':
			o.user = optarg;
			break;
		case 'd':
			o.dir = optarg;
			break;
		case 'e':
			o.envfile = optarg;
			break;
		case 's':
			if (strcmp(optarg, "no") == 0) {
				o.shell_mode = SH_NO;
				o.shell_bin = "/bin/sh";
			} else if (strcmp(optarg, "auto") == 0) {
				o.shell_mode = SH_AUTO;
				o.shell_bin = "/bin/sh";
			} else if (optarg[0] == '/') {
				o.shell_mode = SH_BIN;
				o.shell_bin = optarg;
			} else {
				fprintf(stderr,
				    "jexec_env: -s must be no, auto, or /path/to/shell\n");
				usage();
				return 1;
			}
			break;
		case 'l':
			o.login = 1;
			break;
		default:
			usage();
			return 1;
		}
	}

	argc -= optind;
	argv += optind;
	if (argc >= 1 && strcmp(argv[0], "--") == 0) {
		argc--;
		argv++;
	}
	if (argc < 1) {
		fprintf(stderr, "jexec_env: jail name is required\n");
		usage();
		return 1;
	}

	o.jname = argv[0];
	if (argc > 1 && strcmp(argv[1], "--") == 0)
		o.cmd = argv + 2;
	else
		o.cmd = argv + 1;
	return execute_cmd(&o);
}
