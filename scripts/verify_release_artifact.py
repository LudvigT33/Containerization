"""Verify the downloaded CI bundle and its digest-specific review."""

import hashlib
import json
from datetime import datetime
from pathlib import Path
import re
import sys


def fields(path):
    data = {}
    for line in path.read_text().splitlines():
        key, separator, value = line.partition("=")
        if not separator or not key or not value.strip() or key in data:
            raise ValueError(f"invalid or duplicate field in {path.name}")
        data[key] = value.strip()
    return data


def verify(candidate, revision, previous):
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("release source must be a full lowercase Git SHA")
    evidence = Path("evidence/TD06")
    artifact = evidence / "ci"
    release = fields(artifact / "release.env")
    run = json.loads((evidence / "ci-run.json").read_text())
    approval = fields(evidence / "APPROVAL.md")
    if (release.get("image"), release.get("git_sha")) != (candidate, revision):
        raise ValueError("candidate image or source revision differs from the CI artifact")
    url = run.get("url", "")
    match = re.fullmatch(r"https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/actions/runs/([0-9]+)", url)
    if (not match or release.get("run_id") != match[2]
            or not candidate.startswith(f"ghcr.io/{match[1].lower()}/delivery-api@")
            or run.get("headSha") != revision or run.get("conclusion") != "success"
            or run.get("event") not in {"push", "workflow_dispatch"}):
        raise ValueError("CI run identity or conclusion differs from the release")
    checksums = {}
    for line in (artifact / "artifact-checksums.sha256").read_text().splitlines():
        digest, name = line.split(maxsplit=1)
        if name in checksums:
            raise ValueError("duplicate artifact checksum")
        checksums[name] = digest
    if set(checksums) != {"release.env", "sbom.cdx.json", "vulnerabilities.json"}:
        raise ValueError("unexpected artifact checksum inventory")
    for name, expected in checksums.items():
        if hashlib.sha256((artifact / name).read_bytes()).hexdigest() != expected:
            raise ValueError(f"checksum mismatch for {name}")
    sbom = json.loads((artifact / "sbom.cdx.json").read_text())
    scan = json.loads((artifact / "vulnerabilities.json").read_text())
    if sbom.get("bomFormat") != "CycloneDX" or not sbom.get("components"):
        raise ValueError("SBOM must contain CycloneDX components")
    results = scan.get("Results")
    if not isinstance(results, list) or not results or any(r.get("Vulnerabilities") for r in results):
        raise ValueError("release scan is missing or contains fixed High/Critical findings")
    required = {"candidate": candidate, "source_sha": revision, "run_url": url,
                "previous": previous, "decision": "APPROVED"}
    if any(approval.get(key) != value for key, value in required.items()):
        raise ValueError("approval does not match the candidate, previous image and CI run")
    if not {"reviewer", "decided_at_utc", "scan_disposition", "rollback_trigger", "reason"} <= approval.keys():
        raise ValueError("approval is incomplete")
    if not approval["decided_at_utc"].endswith("Z"):
        raise ValueError("approval timestamp must be UTC")
    datetime.fromisoformat(approval["decided_at_utc"].replace("Z", "+00:00"))


def main():
    if sys.argv[1] == "--baseline":
        approval = fields(Path("evidence/TD06/APPROVAL.md"))
        if approval.get("previous") != sys.argv[2]:
            raise ValueError("review does not identify the baseline image")
        verify(approval["candidate"], approval["source_sha"], sys.argv[2])
    elif sys.argv[1] == "--candidate":
        revision = fields(Path("evidence/TD06/ci/release.env"))["git_sha"]
        verify(sys.argv[2], revision, sys.argv[3])
        print(revision)
        return
    else:
        raise ValueError("expected --baseline or --candidate")
    print("PASS: CI artifact and approval match the requested release")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.exit(f"BLOCKED: {error}")
