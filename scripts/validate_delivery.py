"""Check the resolved Compose definition against the course runtime contract."""

import json
from pathlib import Path
import re
import sys


def require(condition, message):
    if not condition:
        sys.exit(f"FAIL: {message}")


def check(config):
    root = Path(__file__).resolve().parents[1]
    services = config["services"]
    require(set(services) == {"proxy", "delivery-api", "postgres"}, "expected three services")
    require(config["networks"]["data"].get("internal") is True, "database network must be internal")
    require(config["volumes"]["pgdata"] == {"external": True, "name": "docker-delivery_pgdata"},
            "persistent volume must be external and use the TD03 name")
    require(config["volumes"]["course-secret"] == {
        "external": True, "name": "docker-delivery_course-secret",
    }, "secret volume must be external and named docker-delivery_course-secret")

    for name, networks, mounts, predecessor in [
        ("postgres", {"data"}, {"/run/secrets", "/var/lib/postgresql/data",
                                "/docker-entrypoint-initdb.d/001-schema.sql"}, None),
        ("delivery-api", {"data", "edge"}, {"/run/secrets"}, "postgres"),
        ("proxy", {"edge"}, {"/etc/nginx/nginx.conf"}, "delivery-api"),
    ]:
        service = services[name]
        forbidden = {"build", "cap_add", "devices", "device_cgroup_rules", "volumes_from",
                     "network_mode", "pid", "ipc", "cgroup", "userns_mode", "provider",
                     "post_start", "pre_stop", "deploy", "gpus", "env_file", "configs", "secrets"}
        require(not (forbidden & service.keys()) and not service.get("privileged"),
                f"{name} has a forbidden build, privilege, device or namespace setting")
        require(re.search(r"@sha256:[0-9a-f]{64}$", service["image"]), f"{name} image must be pinned")
        require(set(service["networks"]) == networks, f"{name} network membership")
        ports = service.get("ports", [])
        if name == "proxy":
            require(len(ports) == 1 and ports[0].get("host_ip") == "127.0.0.1"
                    and ports[0].get("target") == 8080 and str(ports[0].get("published")) == "8080"
                    and ports[0].get("protocol") == "tcp", "proxy publication must be 127.0.0.1:8080")
        else:
            require(not ports, f"{name} must have no host port publication")

        environment = service.get("environment", {})
        require(set(environment) & {"POSTGRES_PASSWORD", "DATABASE_PASSWORD"} == set(),
                f"{name} has a plaintext password variable")
        if name != "proxy":
            require(environment.get("POSTGRES_PASSWORD_FILE") == "/run/secrets/postgres_password.txt",
                    f"{name} must load the protected password file")
        volumes = service["volumes"]
        require(len(volumes) == len(mounts) and {v["target"] for v in volumes} == mounts,
                f"{name} has unexpected mounts")
        for volume in volumes:
            target = volume["target"]
            if target in {"/run/secrets", "/var/lib/postgresql/data"}:
                expected = "course-secret" if target == "/run/secrets" else "pgdata"
                require(volume["type"] == "volume" and volume["source"] == expected
                        and bool(volume.get("read_only")) == (expected == "course-secret"),
                        f"{name} has an incorrect {expected} mount")
            else:
                source = {"proxy": "nginx/nginx.conf",
                          "postgres": "db/init/001-schema.sql"}[name]
                require(volume["type"] == "bind" and Path(volume["source"]).resolve() == root / source
                        and volume.get("read_only"), f"{name} config must be mounted read-only")

        require(0 < float(service["cpus"]) <= 1 and 0 < int(service["pids_limit"]) <= 128
                and 0 < int(service["mem_limit"]) <= 512 * 1024**2,
                f"{name} has missing or excessive resource limits")
        require(service.get("restart") == "unless-stopped" and service.get("stop_grace_period")
                and service.get("healthcheck", {}).get("test", [None])[0] in {"CMD", "CMD-SHELL"},
                f"{name} requires health, restart and shutdown settings")
        if predecessor:
            require(service["depends_on"][predecessor]["condition"] == "service_healthy",
                    f"{name} must wait for {predecessor} readiness")
            require(service["user"] == {"proxy": "101:101", "delivery-api": "10001:10001"}[name],
                    f"{name} must run as its non-root identity")
            require(service.get("read_only") and service.get("cap_drop") == ["ALL"]
                    and service.get("security_opt") == ["no-new-privileges:true"],
                    f"{name} requires read-only root, dropped capabilities and no-new-privileges")
            require(service.get("tmpfs") == ["/tmp:rw,nosuid,nodev,noexec,size=16m,mode=1777"],
                    f"{name} must use the bounded /tmp mount")
        if name == "delivery-api":
            require([str(group) for group in service.get("group_add", [])] == ["20001"],
                    "delivery-api must use supplementary GID 20001 for the secret")


if __name__ == "__main__":
    try:
        check(json.load(sys.stdin))
    except (KeyError, TypeError, ValueError) as error:
        sys.exit(f"FAIL: malformed Compose model: {error}")
    print("PASS: resolved Compose definition meets the course safety requirements")
