#!/bin/bash
# Railway wrapper for seafileltd/seafile-mc: checks the variables, MariaDB and Redis
# before handing over to the image's own init (my_init -> /scripts/enterpoint.sh).
# Upstream starts Seafile in the background and keeps the container alive whatever
# happens, so a bad setting means a deploy that never turns healthy, or a setup that
# fails halfway. Every problem we can see up front becomes a page saying what to fix.
set -u
HERE=/usr/local/share/railway

notice() {
	echo "railway: $1" >&2
	exec python3 "$HERE/railway-notice.py" "$1"
}

# --- memory --------------------------------------------------------------------------
# seaf-server, the Go file server, seafevents and Seahub's gunicorn together; under
# this the first setup or the first uploads get OOM-killed.
MIN_MB=${MEMORY_MIN_MB:-400}
if [ -r /sys/fs/cgroup/memory.max ]; then
	max=$(cat /sys/fs/cgroup/memory.max)
	if [ "$max" != max ] && [ "$max" -lt $((MIN_MB * 1000 * 1000)) ]; then
		notice "This service has $((max / 1024 / 1024)) MB of memory; Seafile needs at least $MIN_MB MB. Raise it in the service's Settings > Resources (or set MEMORY_MIN_MB lower to try anyway)."
	fi
fi

# --- variables -----------------------------------------------------------------------
[ "${PORT:-80}" = 80 ] || notice "PORT must be 80 (nginx in this image listens there); got \"${PORT}\"."

if [ -z "${SEAFILE_SERVER_HOSTNAME:-}" ] && [ -n "${RAILWAY_PUBLIC_DOMAIN:-}" ]; then
	export SEAFILE_SERVER_HOSTNAME="$RAILWAY_PUBLIC_DOMAIN"
fi
h="${SEAFILE_SERVER_HOSTNAME:-}"
[[ "$h" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?$ ]] \
	|| notice "SEAFILE_SERVER_HOSTNAME must be the public domain alone, like files.example.com, with no https:// or path (got \"$h\"). Leave it as \${{RAILWAY_PUBLIC_DOMAIN}} unless you add a custom domain; if that is empty, generate a domain under Settings > Networking first."
case "${SEAFILE_SERVER_PROTOCOL:-https}" in
	http|https) export SEAFILE_SERVER_PROTOCOL="${SEAFILE_SERVER_PROTOCOL:-https}" ;;
	*) notice "SEAFILE_SERVER_PROTOCOL must be https (Railway serves your domain over TLS) or http (got \"${SEAFILE_SERVER_PROTOCOL}\")." ;;
esac
# Django refuses form posts whose Origin it can't match: behind Railway's TLS edge the
# request reaches Seahub as plain http, so the public https origin has to be trusted.
if [ -z "${CSRF_TRUSTED_ORIGINS:-}" ]; then
	export CSRF_TRUSTED_ORIGINS="[\"${SEAFILE_SERVER_PROTOCOL}://${h}\"]"
fi
jwt="${JWT_PRIVATE_KEY:-}"
[ "${#jwt}" -ge 32 ] || notice "JWT_PRIVATE_KEY must be at least 32 characters (Seafile signs internal tokens with it). The template generates one; restore it."
tz="${TIME_ZONE:-Etc/UTC}"
[ -f "/usr/share/zoneinfo/$tz" ] || notice "TIME_ZONE must be a time zone name like Europe/Berlin or Etc/UTC (got \"$tz\")."
# Seahub workers: each is a full Django process (~100 MB). "auto" gives one under 1.5 GB
# (Free and Trial plans) and two above. memory.max is the plan's ceiling on paid plans,
# so never scale up from it.
w="${SEAHUB_WORKERS:-auto}"
if [ "$w" = auto ]; then
	w=2
	if [ -r /sys/fs/cgroup/memory.max ] && [ "$(cat /sys/fs/cgroup/memory.max)" != max ] \
		&& [ "$(cat /sys/fs/cgroup/memory.max)" -lt 1500000000 ]; then w=1; fi
fi
[[ "$w" =~ ^([1-9]|1[0-6])$ ]] || notice "SEAHUB_WORKERS must be auto or a number from 1 to 16 (got \"${SEAHUB_WORKERS}\")."
export SEAHUB_WORKERS="$w"
# The Go file server's heap grows to ~150 MB under parallel transfers and Go doesn't see the
# cgroup limit; on small plans make its garbage collector work harder instead.
if [ "$w" = 1 ] && [ -z "${GOMEMLIMIT:-}" ]; then export GOMEMLIMIT=96MiB; fi
# The image has no defaults for these (upstream's compose file always passes them).
export SEAFILE_MYSQL_DB_CCNET_DB_NAME="${SEAFILE_MYSQL_DB_CCNET_DB_NAME:-ccnet_db}"
export SEAFILE_MYSQL_DB_SEAFILE_DB_NAME="${SEAFILE_MYSQL_DB_SEAFILE_DB_NAME:-seafile_db}"
export SEAFILE_MYSQL_DB_SEAHUB_DB_NAME="${SEAFILE_MYSQL_DB_SEAHUB_DB_NAME:-seahub_db}"
for v in SEAFILE_MYSQL_DB_CCNET_DB_NAME SEAFILE_MYSQL_DB_SEAFILE_DB_NAME SEAFILE_MYSQL_DB_SEAHUB_DB_NAME; do
	[[ "${!v}" =~ ^[A-Za-z0-9_]{1,64}$ ]] || notice "$v must be a database name of letters, digits and _ (got \"${!v}\")."
done
for v in SEAFILE_MYSQL_DB_HOST SEAFILE_MYSQL_DB_USER SEAFILE_MYSQL_DB_PASSWORD; do
	[ -n "${!v:-}" ] || notice "$v is empty. Restore it from the template."
done
case "${SEAFILE_MYSQL_DB_PASSWORD}" in *"'"*|*'"'*|*"\\"*|*" "*) notice "SEAFILE_MYSQL_DB_PASSWORD must not contain quotes, backslashes or spaces (Seafile writes it into its config files)." ;; esac
if [ "${CACHE_PROVIDER:-redis}" = redis ]; then
	[ -n "${REDIS_HOST:-}" ] || notice "REDIS_HOST is empty. Restore it from the template (\${{Redis.RAILWAY_PRIVATE_DOMAIN}})."
fi

first=false
if [ ! -d /shared/seafile/seafile-data ]; then
	first=true
	# The image falls back to me@example.com / asecret when these are missing.
	e="${INIT_SEAFILE_ADMIN_EMAIL:-}"; p="${INIT_SEAFILE_ADMIN_PASSWORD:-}"
	[[ "$e" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]] \
		|| notice "INIT_SEAFILE_ADMIN_EMAIL must be an email address; it is the admin's login (got \"$e\")."
	[ "${#p}" -ge 8 ] && [ "$p" != asecret ] \
		|| notice "INIT_SEAFILE_ADMIN_PASSWORD must be at least 8 characters. The template generates one; it is used on the first boot only."
	[ -n "${INIT_SEAFILE_MYSQL_ROOT_PASSWORD:-}" ] \
		|| notice "INIT_SEAFILE_MYSQL_ROOT_PASSWORD is empty. The first boot needs it to create Seafile's databases; restore it from the template (\${{MariaDB.MARIADB_ROOT_PASSWORD}})."
	echo "railway: no Seafile on the volume yet, installing with admin $e" >&2
fi

# --- MariaDB and Redis ---------------------------------------------------------------
mode=later; $first && mode=first
wait_s=${DB_WAIT_SEC:-180}
msg=$(python3 -I "$HERE/railway-check.py" "$mode" "$wait_s"); rc=$?
if [ "$rc" = 2 ]; then
	notice "$msg"
elif [ "$rc" != 0 ]; then
	# Serve the reason, keep trying, and start Seafile as soon as both answer.
	echo "railway: $msg Retrying every 15 s." >&2
	python3 "$HERE/railway-notice.py" "$msg This page retries every 15 s and starts Seafile by itself when they answer." &
	srv=$!
	trap 'kill $srv 2>/dev/null; exit 0' TERM INT
	while :; do
		sleep 15 & wait $!
		msg=$(python3 -I "$HERE/railway-check.py" "$mode" 5); rc=$?
		[ "$rc" = 0 ] && break
		[ "$rc" = 2 ] && { kill "$srv"; wait "$srv" 2>/dev/null; notice "$msg"; }
	done
	kill "$srv"; wait "$srv" 2>/dev/null
	trap - TERM INT
	echo "railway: MariaDB and Redis answer now, starting." >&2
fi

# --- Seahub workers ------------------------------------------------------------------
# Volumes set up by the stock image have "workers = 5" baked in; read SEAHUB_WORKERS instead.
g=/shared/seafile/conf/gunicorn.conf.py
if [ -f "$g" ]; then
	sed -i "s/^workers = .*/workers = int(os.environ.get('SEAHUB_WORKERS', '1'))/" "$g"
fi
echo "railway: Seahub with $SEAHUB_WORKERS worker(s), public URL ${SEAFILE_SERVER_PROTOCOL}://${h}" >&2

# Say so in the deploy log when the kernel kills a process for memory: Seahub's workers
# are restarted quietly and the only other sign is a 502 in the browser.
if [ -r /sys/fs/cgroup/memory.events ]; then
	(
		seen=$(awk '$1=="oom_kill"{print $2}' /sys/fs/cgroup/memory.events)
		while sleep 30; do
			n=$(awk '$1=="oom_kill"{print $2}' /sys/fs/cgroup/memory.events)
			if [ "${n:-0}" -gt "${seen:-0}" ]; then
				echo "railway: out of memory: the kernel killed $((n - seen)) process(es) (total $n). Give the Seafile service more memory in Settings > Resources, or lower SEAHUB_WORKERS." >&2
				seen=$n
			fi
		done
	) &
fi

exec "$@"
