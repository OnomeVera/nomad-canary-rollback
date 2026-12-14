# Nomad Canary Rollback

## Project overview

A small Flask service with a CI/CD pipeline that builds an image tagged by commit SHA, deploys it to HashiCorp Nomad as a canary, and rolls back automatically when health checks fail. Everything runs in a personal lab: a Multipass VM with Nomad, Consul, Docker and a self-hosted GitHub Actions runner.

**What is implemented:**

- A Flask app with `/` and `/health` endpoints (`/health` returns 503 when unhealthy).
- A Dockerfile that runs the app with Gunicorn as a non-root user (uid 10001).
- Automated tests, run in CI.
- A GitHub Actions workflow: build and push on GitHub-hosted runners, deploy on a self-hosted runner.
- A Nomad job with a canary `update` block, `auto_revert = true` and Consul health checks.
- A deploy script that waits for the rollout, fails the CI run if the rollout fails, and verifies the rollback from Nomad's own records.
- A demonstrated automatic rollback using a deliberately broken image, plus a timed manual `nomad job revert`.

> **Lab safety:** Run this project only in your own lab or an approved sandbox. Do not connect it to employer infrastructure, production services or real company secrets.

## Documentation

The full operating guide is in [`docs/RUNBOOK_week1.md`](docs/RUNBOOK_week1.md). It covers:

- Lab and runner setup
- "A deploy went bad: what do I do?"
- Manual rollback, and what to do if the revert fails
- Measured timings
- A checklist for reviewing a job's `update` settings
- Known issues

## How it works

| Stage | Where it runs | What it does |
|---|---|---|
| `build` | GitHub-hosted `ubuntu-latest` | Runs tests, builds the image, pushes `ghcr.io/onomevera/nomad-canary-rollback:<full commit SHA>`. No `:latest` tag. |
| `deploy` | Self-hosted runner `nomad-lab-runner` (label `nomad-lab`) in the Multipass VM | Runs `scripts/deploy.sh`. Only on pushes to `main`, never on pull requests. |

GHCR is the lab registry. The package must be public, because Nomad pulls the image anonymously.

Rollout behaviour (`nomad/demo.nomad.hcl`): `count = 2`, `canary = 1`, `auto_promote = true`, `auto_revert = true`, `healthy_deadline = 2m`, `progress_deadline = 3m`, and a Consul HTTP check on `/health`.

## Repository layout

```text
.
├── .github/workflows/ci.yml   build + deploy workflow
├── app/                       Flask app and requirements.txt
├── tests/                     unit tests
├── nomad/                     Nomad job and dev config
├── scripts/                   deploy.sh and lab helper scripts
├── docs/                      runbook and screenshots
├── Dockerfile
└── README_week1.md
```

## Application behaviour

| Endpoint | Behaviour |
|---|---|
| `/` | Returns a simple JSON response with the app version. |
| `/health` | Returns HTTP `200` when healthy. |
| `/health` | Returns HTTP `503` when `HEALTH_STATUS` is anything other than `healthy`. |

| Variable | Purpose | Example |
|---|---|---|
| `APP_VERSION` | Identifies the running version. | `1.0.0` |
| `HEALTH_STATUS` | Controls `/health`. The `-broken` image is built with `unhealthy`. | `healthy` |

## Run locally

From the repository root, in Ubuntu/WSL:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r app/requirements.txt
cd app && APP_VERSION=1.0.0 HEALTH_STATUS=healthy python app.py
```

In a second terminal:

```bash
curl -i http://localhost:5000/
curl -i http://localhost:5000/health
```

Stop the server with `Ctrl+C`.

## Run the tests

From the repository root, with the virtual environment active:

```bash
python -m unittest discover -s tests -v
```

## Build and run the image

```bash
docker build -t nomad-canary-demo:local --build-arg APP_VERSION=local .
docker run --rm -d --name nomad-canary-demo -p 5000:5000 nomad-canary-demo:local
curl -i http://localhost:5000/health
docker run --rm --entrypoint id nomad-canary-demo:local   # expect uid=10001
docker stop nomad-canary-demo
```

To see the unhealthy behaviour locally, build with `--build-arg HEALTH_STATUS=unhealthy` and confirm `/health` returns `503`.

## CI/CD workflow

Triggers: push to `main`, pull requests to `main`, and manual runs (`workflow_dispatch`).

- **Pull requests:** build and test only. Nothing is pushed and nothing is deployed.
- **Push to `main`:** build, push `<sha>`, then deploy on the self-hosted runner.
- **Manual run with `deploy_broken` ticked:** also builds and pushes `<sha>-broken` (its `/health` returns 503) and deploys it as the canary, to demonstrate rollback.

Security settings:

- The workflow token is read-only by default. Only the build job gets `packages: write`.
- Fork pull request workflows require approval for all outside contributors.
- The deploy job is guarded by `github.event_name != 'pull_request' && github.ref == 'refs/heads/main'`.
- No credentials are stored in the repository. GHCR login uses the built-in `GITHUB_TOKEN`.

## Demonstrating the rollback

1. Push to `main` (or run the workflow with `deploy_broken` off) and wait for a green run. Both copies should be healthy.
2. Actions → Nomad Canary CI/CD → Run workflow, tick `deploy_broken`.
3. The canary fails its health check and Nomad reverts on its own. The deploy job ends red, and the log shows `Canaries 1`, `ROLLBACK VERIFIED` and a `Timing:` line. The stable image differs from the `-broken` image.
4. Confirm with `nomad job history nomad-canary-demo`.

## Measured results

| Path | Result |
|---|---|
| Automatic rollback (submit to both copies healthy) | 206s (failure detected at 183s) |
| Manual `nomad job revert` | about 17s |

See the runbook for how these were measured and the caveats. The manual command is fast, but it only starts after a person notices the failure.

## Troubleshooting

| Problem | What to check |
|---|---|
| Runner shows Offline | After a host sleep the registration can be deleted. Re-run `config.sh --replace` with a fresh token and reinstall the service. |
| Deploy job stays queued | The runner is offline, or another job is using it. |
| Allocations fail with a pull error | The GHCR package must be public, and the image tag must exist. |
| Nomad shows `healthy=false` for running copies | Possible stale flag after a VM pause. Check Consul, then redeploy. |
| `GHCR push returns denied` | Check `packages: write` on the build job and the Actions workflow permissions. |
| `/health` returns `503` | The image was built with `HEALTH_STATUS=unhealthy`, or the wrong tag was deployed. |
| `No new deployment` | The job spec is unchanged, so there is nothing to roll out. |

## Status

| Deliverable | Status |
|---|---|
| Flask app, `/health`, Dockerfile, tests | Done |
| GitHub Actions build and push to GHCR (SHA tags) | Done |
| Self-hosted runner in the lab VM | Done |
| Nomad job with canary, `auto_revert`, Consul checks | Done |
| Deploy step that waits for the rollout and fails CI on failure | Done |
| Automatic rollback demonstrated with a broken image | Done |
| Manual revert timed | Done |
| Runbook and `update` checklist | Done (see `docs/RUNBOOK_week1.md`) |
| One-command VM setup script | Not done |