"""Check MariaDB and Redis before Seafile starts.

Exit 0: both answer with the configured credentials.
Exit 2: a setting is wrong (message on stdout); retrying won't help.
Exit 3: something didn't answer within the wait (message on stdout); worth retrying.

Usage: railway-check.py first|later WAIT_SECONDS
  first: the volume holds no Seafile yet, so the setup logs in as MariaDB root to create
         the seafile user and its three databases.
  later: Seafile is installed; log in as the seafile user to its databases.
"""
import os
import socket
import sys
import time

import pymysql

mode, wait = sys.argv[1], int(sys.argv[2])
env = os.environ.get
host, port = env("SEAFILE_MYSQL_DB_HOST", ""), int(env("SEAFILE_MYSQL_DB_PORT", "3306") or 3306)
dbs = [env("SEAFILE_MYSQL_DB_CCNET_DB_NAME", "ccnet_db"), env("SEAFILE_MYSQL_DB_SEAFILE_DB_NAME", "seafile_db"),
       env("SEAFILE_MYSQL_DB_SEAHUB_DB_NAME", "seahub_db")]
if mode == "first":
    user, pw, var = "root", env("INIT_SEAFILE_MYSQL_ROOT_PASSWORD", ""), "INIT_SEAFILE_MYSQL_ROOT_PASSWORD"
    ref = "${{MariaDB.MARIADB_ROOT_PASSWORD}}"
else:
    user, pw, var = env("SEAFILE_MYSQL_DB_USER", "seafile"), env("SEAFILE_MYSQL_DB_PASSWORD", ""), "SEAFILE_MYSQL_DB_PASSWORD"
    ref = "the value it had when Seafile was first installed"


def out(code, msg):
    print(msg, flush=True)
    sys.exit(code)


deadline = time.time() + wait
last = ""
while True:
    try:
        conn = pymysql.connect(host=host, port=port, user=user, password=pw, connect_timeout=5)
        break
    except pymysql.err.OperationalError as e:
        code = e.args[0] if e.args else 0
        last = str(e.args[1] if len(e.args) > 1 else e)
        if code == 1045:
            out(2, f"MariaDB refused the login for \"{user}\": {var} doesn't match the MariaDB service. "
                   f"Set it back to {ref}.")
    if time.time() > deadline:
        out(3, f"Can't reach MariaDB at {host}:{port} after {wait} s ({last}). Check that the MariaDB service is running.")
    time.sleep(3)

if mode == "later":
    cur = conn.cursor()
    for db in dbs:
        try:
            cur.execute(f"SELECT 1 FROM `{db}`.`EmailUser` LIMIT 1" if db == dbs[0] else f"USE `{db}`")
        except pymysql.err.MySQLError as e:
            out(2, f"Seafile is installed on the volume, but MariaDB has no usable database \"{db}\" "
                   f"({e.args[-1]}). The MariaDB service's data was probably replaced; restore it from a backup, "
                   f"or empty the Seafile volume to start over.")
conn.close()

# Redis: plain RESP over a socket, so no client library is needed.
if env("CACHE_PROVIDER", "redis") == "redis":
    rhost, rport, rpw = env("REDIS_HOST", ""), int(env("REDIS_PORT", "6379") or 6379), env("REDIS_PASSWORD", "")
    deadline = time.time() + wait
    while True:
        try:
            with socket.create_connection((rhost, rport), timeout=5) as s:
                cmd = [b"PING"] if not rpw else [b"AUTH", rpw.encode()]
                s.sendall(b"*%d\r\n" % len(cmd) + b"".join(b"$%d\r\n%s\r\n" % (len(a), a) for a in cmd))
                reply = s.recv(256)
            if reply.startswith((b"+OK", b"+PONG")):
                break
            if b"WRONGPASS" in reply or b"invalid password" in reply or b"NOAUTH" in reply or b"no password" in reply:
                out(2, "Redis refused REDIS_PASSWORD. Set it back to ${{Redis.REDIS_PASSWORD}}.")
            last = reply.decode(errors="replace").strip()
        except OSError as e:
            last = str(e)
        if time.time() > deadline:
            out(3, f"Can't reach Redis at {rhost}:{rport} after {wait} s ({last}). Check that the Redis service is running.")
        time.sleep(3)
