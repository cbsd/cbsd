// CBSD Project
// Special version of daemon which execute the process but displays output data
// from it only if they do not start with a dot. This is necessary primarily for
// running on a remote server for cbsd_dot who writes in output except dots fact
// updates lokal.sqlite This is a temporary solution to send any signal when
// inventory of node is update.
#include <stdio.h>
#include <string.h>
#include <err.h>
#include <signal.h>
#include <sys/types.h>
#include <sys/stat.h>

#include <sys/wait.h>
#include <sys/time.h>

#ifndef __linux__
#include "namespace.h"
#endif
#include <errno.h>
#include <fcntl.h>
#include <paths.h>
#include <stdlib.h>
#include <unistd.h>

#include <sys/mman.h>

#ifdef __linux__
#include <bsd/libutil.h>
#include <bsd/unistd.h>
#include <grp.h>
#include <pwd.h>
#define _open open
#define _close close
#define _dup2 dup2
#define _sigaction sigaction
#ifndef __unused
#define __unused __attribute__((unused))
#endif
#ifndef DEFFILEMODE
#define DEFFILEMODE (S_IRUSR | S_IWUSR | S_IRGRP | S_IWGRP | S_IROTH | S_IWOTH)
#endif
#else
#include <libutil.h>
#include <login_cap.h>
#include <pwd.h>
#include <sys/stat.h>
#include "un-namespace.h"
#endif

#ifdef __DragonFly__
// sys/mman.h:
#define MADV_PROTECT 10 /* protect process from pageout kill */
#endif

static void dummy_sighandler(int /*sig*/);
static void restrict_process(const char * /*user*/);
/* Kept for the disabled restart feature, see the goto restart block in main. */
static int wait_child(pid_t pid, sigset_t *mask) __unused;
static void usage(void);
int touch(char * /*mypath*/);
int daemon(int nochdir, int noclose);

int daemon(int nochdir, int noclose)
{
	struct sigaction osa;
	struct sigaction sa;
	int fd;
	pid_t newgrp;
	int oerrno;
	int osa_ok;

	/* A SIGHUP may be thrown when the parent exits below. */
	sigemptyset(&sa.sa_mask);
	sa.sa_handler = SIG_IGN;
	sa.sa_flags = 0;
	osa_ok = _sigaction(SIGHUP, &sa, &osa);

	switch (fork()) {
	case -1:
		return (-1);
	case 0:
		break;
	default:
		/*
		 * A fine point:  _exit(0), not exit(0), to avoid triggering
		 * atexit(3) processing
		 */
		_exit(0);
	}

	newgrp = setsid();
	oerrno = errno;
	if (osa_ok != -1) {
		_sigaction(SIGHUP, &osa, NULL);
	}

	if (newgrp == -1) {
		errno = oerrno;
		return (-1);
	}

	if (!nochdir) {
		(void)chdir("/");
	}

	if (!noclose && (fd = _open(_PATH_DEVNULL, O_RDWR, 0)) != -1) {
		(void)_dup2(fd, STDIN_FILENO);
		//		(void)_dup2(fd, STDOUT_FILENO);
		(void)_dup2(fd, STDERR_FILENO);
		//		if (fd > 2)
		//			(void)_close(fd);
	}
	return (0);
}

int
main(int argc, char *argv[])
{
	struct pidfh *ppfh;
	struct pidfh *pfh;
	sigset_t mask;
	sigset_t oldmask;
	int ch;
	int nochdir;
	int noclose;
	int restart;
	int serrno;
	const char *pidfile;
	const char *ppidfile;
	const char *user;
	pid_t otherpid;
	pid_t pid;
	FILE *fp;
	int i = 0;
	char buffer[1024];
	char line[20];

	char *workdir = NULL;
	char dbfile[] = "/var/db/cbsdtaskd.sqlite";
	char *dbpath = NULL;
	size_t dbpathlen;

	if ((workdir = getenv("workdir")) == NULL) {
		printf("cbsd: No workdir defined\n");
		exit(1);
	}

	dbpathlen = strlen(workdir) + strlen(dbfile) + 1;
	dbpath = malloc(dbpathlen);
	if (dbpath == NULL) {
		err(1, "malloc");
	}
	snprintf(dbpath, dbpathlen, "%s%s", workdir, dbfile);

	ppidfile = pidfile = user = NULL;

	/* POSIX mode ('+'): stop at the first non-option, so that
	 * options of the wrapped command are not eaten by getopt. */
	while ((ch = getopt(argc, argv, "+u:")) != -1) {
		switch (ch) {
		case 'u':
			user = optarg;
			break;
		default:
			usage();
		}
	}

	argc -= optind;
	argv += optind;

	if (argc == 0) {
		usage();
	}

	memset(buffer, 0, sizeof(buffer));

	{
		size_t used = 0;

		for (i = 0; i < argc; i++) {
			size_t arglen = strlen(argv[i]);
			int last = (i + 1 == argc);
			size_t need = arglen + (last ? 0 : 1);

			if (used + need >= sizeof(buffer))
				break;
			memcpy(buffer + used, argv[i], arglen);
			used += arglen;
			if (!last)
				buffer[used++] = ' ';
		}
		buffer[used] = '\0';
	}

	nochdir = 1;
	noclose = 0;
	restart = 0;

	ppfh = pfh = NULL;
	/*
	 * Try to open the pidfile before calling daemon(3),
	 * to be able to report the error intelligently
	 */
	if (pidfile != NULL) {
		pfh = pidfile_open(pidfile, 0600, &otherpid);
		if (pfh == NULL) {
			if (errno == EEXIST) {
				errx(3, "process already running, pid: %d",
				    otherpid);
			}
			err(2, "pidfile ``%s''", pidfile);
		}
	}

	/* Do the same for actual daemon process. */
	if (ppidfile != NULL) {
		ppfh = pidfile_open(ppidfile, 0600, &otherpid);
		if (ppfh == NULL) {
			serrno = errno;
			pidfile_remove(pfh);
			errno = serrno;
			if (errno == EEXIST) {
				errx(3, "process already running, pid: %d",
				    otherpid);
			}
			err(2, "ppidfile ``%s''", ppidfile);
		}
	}

	if (daemon(nochdir, noclose) == -1) {
		warn("daemon");
		goto exit;
	}
	/* Write out parent pidfile if needed. */
	pidfile_write(ppfh);

	/*
	 * If the pidfile or restart option is specified the daemon
	 * executes the command in a forked process and wait on child
	 * exit to remove the pidfile or restart the command. Normally
	 * we don't want the monitoring daemon to be terminated
	 * leaving the running process and the stale pidfile, so we
	 * catch SIGTERM and forward it to the children expecting to
	 * get SIGCHLD eventually.
	 */
	pid = -1;
	if (pidfile != NULL || ppidfile != NULL || restart) {
		/*
		 * Restore default action for SIGTERM in case the
		 * parent process decided to ignore it.
		 */
		if (signal(SIGTERM, SIG_DFL) == SIG_ERR) {
			warn("signal");
			goto exit;
		}
		/*
		 * Because SIGCHLD is ignored by default, setup dummy handler
		 * for it, so we can mask it.
		 */
		if (signal(SIGCHLD, dummy_sighandler) == SIG_ERR) {
			warn("signal");
			goto exit;
		}
		/*
		 * Block interesting signals.
		 */
		sigemptyset(&mask);
		sigaddset(&mask, SIGTERM);
		sigaddset(&mask, SIGCHLD);
		if (sigprocmask(SIG_SETMASK, &mask, &oldmask) == -1) {
			warn("sigprocmask");
			goto exit;
		}
		/*
		 * Try to protect against pageout kill. Ignore the
		 * error, madvise(2) will fail only if a process does
		 * not have superuser privileges.
		 */
#ifdef MADV_PROTECT
		(void)madvise(NULL, 0, MADV_PROTECT);
#endif
		/*
		 * Spawn a child to exec the command, so in the parent
		 * we could wait for it to exit and remove pidfile.
		 */
		pid = fork();
		if (pid == -1) {
			warn("fork");
			goto exit;
		}
	}
	if (pid <= 0) {
		if (pid == 0) {
			/* Restore old sigmask in the child. */
			if (sigprocmask(SIG_SETMASK, &oldmask, NULL) == -1) {
				err(1, "sigprocmask");
			}
		}
		/* Now that we are the child, write out the pid. */
		pidfile_write(pfh);

		if (user != NULL) {
			restrict_process(user);
		}

		(void)fflush(NULL);
		(void)fflush(stdout);

		fp = popen(buffer, "r");

		if (fp) {
			while (!feof(fp)) {
				fgets(line, sizeof(line), fp);
				if (feof(fp)) {
					break;
				}
				if (line[0] != '.') {
					fprintf(stdout, "%s", line);
					fflush(stdout);
					// add something with local.sqlite for
					// sending notify to wakeup in cbsdd
					// todo: just send signal to cbsdd
					touch(dbpath);
				}
			}
			pclose(fp);
		} else {
			err(1, "%s", argv[0]);
		}
	}

	setproctitle("%s[%d]", argv[0], pid);
	/*
	 * Restart support is disabled for now: the child runs once and
	 * the supervisor exits. To re-enable, restore:
	 * if (wait_child(pid, &mask) == 0 && restart) { sleep(1); goto restart; }
	 */
exit:
	pidfile_remove(pfh);
	pidfile_remove(ppfh);
	exit(1); /* If daemon(3) succeeded exit status does not matter. */
}

static void
dummy_sighandler(int sig __unused)
{
	/* Nothing to do. */
}

static void
restrict_process(const char *user)
{
	struct passwd *pw = NULL;

	pw = getpwnam(user);
	if (pw == NULL) {
		errx(1, "unknown user: %s", user);
	}

#ifdef __linux__
	if (setgid(pw->pw_gid) != 0) {
		err(1, "setgid");
	}
	if (initgroups(pw->pw_name, pw->pw_gid) != 0) {
		err(1, "initgroups");
	}
	if (setuid(pw->pw_uid) != 0) {
		err(1, "setuid");
	}
#else
	if (setusercontext(NULL, pw, pw->pw_uid, LOGIN_SETALL) != 0) {
		errx(1, "failed to set user environment");
	}
#endif
}

static int
wait_child(pid_t pid, sigset_t *mask)
{
	int terminate;
	int signo;

	terminate = 0;
	for (;;) {
		if (sigwait(mask, &signo) == -1) {
			warn("sigwaitinfo");
			return (-1);
		}
		switch (signo) {
		case SIGCHLD:
			if (waitpid(pid, NULL, WNOHANG) == -1) {
				warn("waitpid");
				return (-1);
			}
			return (terminate);
		case SIGTERM:
			terminate = 1;
			if (kill(pid, signo) == -1) {
				warn("kill");
				return (-1);
			}
			continue;
		default:
			warnx("sigwaitinfo: invalid signal: %d", signo);
			return (-1);
		}
	}
}

static void
usage(void)
{
	(void)fprintf(stderr,
	    "usage: daemon [-cfr] [-p child_pidfile] [-P supervisor_pidfile] "
	    "[-u user]\n              command arguments ...\n");
	exit(1);
}

int
touch(char *mypath)
{
	struct stat sb;
	struct timeval tv[2];
	int fd;

	if (gettimeofday(&tv[0], NULL) == -1) {
		err(1, "gettimeofday");
	}

	/* Both times default to the same. */
	tv[1] = tv[0];

	/* See if the file exists. */
	if (stat(mypath, &sb) != 0) {
		if (errno != ENOENT) {
			warn("%s", mypath);
			return (1);
		}
		/* Create the file. */
		fd = _open(mypath, O_WRONLY | O_CREAT, DEFFILEMODE);
		if (fd == -1 || fstat(fd, &sb) != 0 || _close(fd) != 0) {
			warn("%s", mypath);
			return (1);
		}
	}

	/*
	 * Try utimes(2) with the saved times, then a NULL argument:
	 * System V and POSIX 1003.1 set the access/modification
	 * times to the current time then, with write-only checks.
	 */
	if (utimes(mypath, tv) != 0 && utimes(mypath, NULL) != 0) {
		warn("%s", mypath);
		return (1);
	}

	return (0);
}
