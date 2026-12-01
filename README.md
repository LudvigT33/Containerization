# Your Docker project starter

Application code, tests and version locks are supplied inputs. You implement the
Docker delivery definitions across TD1–TD6. STUDENT-TASK markers and scripts that
exit 64 mean work remains; the initial scaffold is deliberately not deployable.

## Start

Extract the starter into a folder you own and open Bash there. Source
`. scripts/course-env.sh` to load the supplied version pins. This helper creates
no containers, networks, passwords or evidence. Use the course Setup page for
Docker checks and Git initialization. Do not change image or dependency locks
merely to bypass a failure.

## What you complete

- TD1: your repeatable container run file and real lifecycle observations.
- TD2: Dockerfile and .dockerignore; build, test and publish your API image.
- TD3: private connectivity, file secret, persistent data and a verified restore.
- TD4: Compose and proxy configuration; your diagnosis of an observed fault.
- TD5: hardening controls, allowed/denied checks and vulnerability triage.
- TD6: CI, exact-digest deployment and rollback, backed by your own observations.

The supplied API exposes /healthz, /readyz, /version and /items. Read the app and
tests for the request/response contract. Keep actual outputs and a plain-language
OBSERVATIONS.md in evidence/TD01 through evidence/TD06. There is no browser grade.
Record a failed or blocked check honestly; never replace observations with an
expected answer. The optional smoke helper checks HTTP behavior and does not
build or repair your definitions. The submission scanner checks secrets only.

## Test supplied application code

```bash
python3 -m venv .venv
. .venv/bin/activate
python -m pip install --require-hashes --requirement requirements-dev.txt
python -m pytest -q
```

These app tests do not validate your Dockerfile, Compose or release workflow.
Keep credentials, secrets, backups and local environments out of Git. Only the
proxy may publish a host port, on loopback. Use the course SSH tunnel instructions
for your own remote server. Ask on Discord remotely or Badr on campus.

## Run the TD04–TD05 stack

Use Bash on the Docker host. The existing TD03 volumes are external to Compose.
The API and PostgreSQL expect the protected file originally provisioned at
`/run/secrets/postgres_password`. Keep the existing file permissions and both
volumes. Only the proxy publishes a port.

```bash
docker compose --env-file release.env -p docker-delivery config --quiet
docker compose --env-file release.env -p docker-delivery up -d --no-build --wait --wait-timeout 120
bash scripts/smoke.sh
bash scripts/regression.sh
bash scripts/verify_runtime_contract.sh
```

Run the regression on the course deployment with the two saved TD03 records.
It adds a test item, recreates only the API, and verifies the same item and
image after replacement. When operating an initialized TD06 deployment, export
`DELIVERY_API_IMAGE` from `deploy/state/current-image` before direct Compose or
regression commands. That value takes precedence over the TD03 baseline in
`release.env`.

## TD06 release operation

PRs validate the definition and run the API tests. The coursework release branch
can build and publish a candidate, scan that registry digest and export a
checksummed release bundle. The release gate rejects fixed High or Critical
findings. Local fixture builds and smoke tests are recorded in evidence/TD06.

The TD06 delivery validator checks the TD05 secret contract. PostgreSQL and the
API mount the external `docker-delivery_course-secret` volume read-only at
`/run/secrets` and use `/run/secrets/postgres_password.txt`. The API runs as
`10001:10001` with supplementary GID `20001` for secret access.

For an authorized release, save the successful run identity in
`evidence/TD06/ci-run.json` and download its `release` artifact into
`evidence/TD06/ci/`. An independent reviewer must supply the course approval
record at `evidence/TD06/APPROVAL.md` for the exact candidate and previous digest.
Run the credential setup in the official lab privately when package access
requires it.

Once the approved artifacts are present and the previous release is active,
use `bash scripts/deploy.sh --initialize "$previous_image"` to initialize state
once. Use `bash scripts/deploy.sh "$candidate_image"` for promotion and
`bash scripts/rollback.sh` to return to the recorded previous digest. These
commands verify OCI and HTTP revision, item persistence and the runtime contract.
If verification fails after a switch, the runbook attempts one return to the
starting image. An interrupted or failed recovery leaves
`deploy/state/pending-operation`. Compare its coordinates with the active
container and both state records before retrying. Image rollback leaves
PostgreSQL data in place.
