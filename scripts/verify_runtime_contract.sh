#!/usr/bin/env bash
set -Eeuo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/course-env.sh"
cd "$APP_ROOT"
compose=(docker compose --env-file release.env -p "$COURSE_COMPOSE_PROJECT")
export DELIVERY_API_IMAGE="${DELIVERY_API_IMAGE:-$(sed -n 's/^DELIVERY_API_IMAGE=//p' release.env)}"
api=$("${compose[@]}" ps -q delivery-api)
proxy=$("${compose[@]}" ps -q proxy)
db=$("${compose[@]}" ps -q postgres)
python3 - "$api" "$proxy" "$db" <<'PY'
import json
import os
import subprocess
import sys

def inspect(*args):
    return json.loads(subprocess.check_output(["docker", *args]))

def require(condition, message):
    if not condition:
        sys.exit("FAIL: " + message)

project = os.environ["COURSE_COMPOSE_PROJECT"]
data = project + "_data"
edge = project + "_edge"
api, proxy, db = inspect("inspect", *sys.argv[1:])
require(api["Config"]["Image"] == os.environ["DELIVERY_API_IMAGE"], "active image identity")
require(inspect("network", "inspect", data)[0]["Internal"], "private data network")
for container, networks in [(api, {edge, data}), (proxy, {edge}), (db, {data})]:
    host = container["HostConfig"]
    name = container["Name"]
    require(set(container["NetworkSettings"]["Networks"]) == networks, f"{name} network membership")
    bindings = {"8080/tcp": [{"HostIp": "127.0.0.1", "HostPort": "8080"}]} if container is proxy else {}
    require((host["PortBindings"] or {}) == bindings, f"{name} port publication")
    require(not (host["Privileged"] or host["Devices"] or host["DeviceRequests"] or host["CapAdd"]
                 or host["PidMode"] or host["IpcMode"] == "host"), f"{name} host privileges")
    require(0 < host["Memory"] <= 512 * 1024**2 and 0 < host["NanoCpus"] <= 10**9
            and 0 < host["PidsLimit"] <= 128, f"{name} bounded resources")
    require(container["State"]["Health"]["Status"] == "healthy", f"{name} readiness")
    mounts = {m["Destination"]: m for m in container["Mounts"]}
    expected = {"/etc/nginx/nginx.conf"} if container is proxy else {"/run/secrets"}
    if container is db:
        expected |= {"/docker-entrypoint-initdb.d/001-schema.sql", "/var/lib/postgresql/data"}
    # The pinned PostgreSQL image may declare its own shared socket path.
    require(set(mounts) == expected, f"{name} mount destinations")
    for path, mount in mounts.items():
        require(mount["RW"] == (path == "/var/lib/postgresql/data"), f"{name} mount access {path}")
    env = {e.partition("=")[0]: e.partition("=")[2] for e in container["Config"]["Env"]}
    require("POSTGRES_PASSWORD" not in env and "DATABASE_PASSWORD" not in env, f"{name} password environment")
    if container is not proxy:
        require(env.get("POSTGRES_PASSWORD_FILE") == "/run/secrets/postgres_password.txt"
                and mounts["/run/secrets"].get("Name") == "docker-delivery_course-secret", f"{name} file-backed secret")
    if container is db:
        require(mounts["/var/lib/postgresql/data"].get("Name") == "docker-delivery_pgdata", "database volume identity")
    else:
        require(host["ReadonlyRootfs"] and host["CapDrop"] == ["ALL"]
                and "no-new-privileges:true" in host["SecurityOpt"], f"{name} least privilege")
        tmpfs = host["Tmpfs"] or {}
        require(set(tmpfs) == {"/tmp"} and {"nosuid", "nodev", "noexec", "size=16m"} <= set(tmpfs["/tmp"].split(",")),
                f"{name} narrow temporary filesystem")
PY
for container in "$api" "$proxy"; do
  docker exec "$container" sh -ec '
    test "$(id -u)" != 0
    grep -Eq "^CapEff:[[:space:]]+0{16}$" /proc/1/status
    grep -Eq "^NoNewPrivs:[[:space:]]+1$" /proc/1/status
  '
done
docker exec "$api" sh -ec '
  test "$(id -u):$(id -g)" = 10001:10001
  id -G | grep -qw 20001
  test -r /run/secrets/postgres_password.txt
  test "$(stat -c "%a:%u:%g" /run/secrets/postgres_password.txt)" = 640:70:20001
'
docker exec -u postgres "$db" sh -ec '
  test -r /run/secrets/postgres_password.txt
  test -w "$PGDATA"
  test "$(awk "\$1 == \"Uid:\" { print \$2 }" /proc/1/status)" = "$(id -u)"
'
echo 'PASS: release identity, network isolation, file secrets, resources and runtime hardening'
