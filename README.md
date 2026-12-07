# Nomad Canary Deployment and Automatic Rollback

A lab project demonstrating how to build, test, package, and deploy a small Flask service with **Docker, GitHub Actions, HashiCorp Nomad, and Consul**. The Nomad job is configured for canary deployments and automatic reversion when the deployment does not become healthy.

> **Lab safety:** Run this project only in your own local lab or an explicitly approved sandbox. Do not connect it to employer infrastructure, production services, or real company secrets.

## Table of contents

- [Project overview](#project-overview)
- [Architecture and deployment flow](#architecture-and-deployment-flow)
- [Repository structure](#repository-structure)
- [Technology stack](#technology-stack)
- [Application endpoints and configuration](#application-endpoints-and-configuration)
- [Prerequisites](#prerequisites)
- [Run locally](#run-locally)
- [Run the automated tests](#run-the-automated-tests)
- [Build and run with Docker](#build-and-run-with-docker)
- [Nomad and Consul configuration](#nomad-and-consul-configuration)
- [GitHub Actions pipeline](#github-actions-pipeline)
- [Deploy to the Nomad lab](#deploy-to-the-nomad-lab)
- [Healthy and unhealthy deployment exercises](#healthy-and-unhealthy-deployment-exercises)
- [Screenshots and evidence](#screenshots-and-evidence)
- [Troubleshooting](#troubleshooting)
- [Security and operational notes](#security-and-operational-notes)
- [Project status](#project-status)

## Project overview

The project packages a small Flask API as a Docker image and uses a GitHub Actions workflow to test and build that image. On pushes to `main`, the workflow publishes a commit-SHA-tagged image to GitHub Container Registry (GHCR). A deployment job can then run on a Linux self-hosted GitHub Actions runner connected to the Nomad lab.

The Nomad job describes a service group with two allocations and a canary update strategy. Consul performs an HTTP health check against the application's `/health` endpoint. Nomad's update configuration enables automatic reversion if the rollout fails its health requirements.

The application supports a deliberate unhealthy mode so the rollback path can be exercised in a controlled lab.

### Goals

- Provide a small, testable Flask service.
- Return a successful health response when healthy and HTTP `503` when unhealthy.
- Build a reproducible Docker image.
- Run unit tests and image builds in GitHub Actions.
- Publish images using immutable Git commit SHA tags rather than `latest`.
- Deploy to a Nomad lab through a guarded self-hosted runner.
- Use Consul service checks and Nomad canary/automatic-revert settings.
- Keep deployment evidence and operating instructions in the repository.

## Architecture and deployment flow

```text
Developer pushes to main
        |
        v
GitHub Actions: build job
        |
        +--> Install Python dependencies
        |
        +--> Run unittest suite
        |
        +--> Build Docker image
        |
        +--> Publish SHA-tagged image to GHCR
        |
        v
Guarded deploy job
(runs only for main on the nomad-lab self-hosted runner)
        |
        v
Nomad job: nomad-canary-demo
        |
        +--> Start canary allocation
        |
        +--> Consul checks GET /health
        |
        +--> Nomad evaluates canary health
        |
        +--> Promote healthy deployment automatically
        |
        +--> Revert failed deployment when auto_revert is enabled
```

Pull-request runs execute the build/test job but do not publish the image or run the deployment job. Deployment is restricted to pushes on `main` in the intended repository.

## Repository structure

```text
.
├── .github/
│   └── workflows/
│       └── ci.yml              # Test, build, publish, and guarded deploy workflow
├── app/
│   ├── app.py                  # Flask application and HTTP endpoints
│   └── requirements.txt        # Pinned Python dependencies
├── docs/
│   └── screenshots/
│       └── week 1/             # Lab setup and runner evidence
├── nomad/
│   └── demo.nomad.hcl          # Nomad service job and canary strategy
├── scripts/
│   └── deploy.sh               # Deployment and rollout verification script
├── tests/
│   └── test_app.py             # Flask endpoint unit tests
├── .dockerignore
├── .gitignore
├── Dockerfile
└── README.md
```

## Technology stack

| Component | Purpose |
|---|---|
| Python 3.11 | Application runtime and CI test environment |
| Flask 3.1.3 | HTTP application |
| Gunicorn 26.2.0 | Production-style WSGI server in the container |
| Docker | Application container image |
| GitHub Actions | Continuous integration and deployment workflow |
| GitHub Container Registry | Container image storage |
| HashiCorp Nomad | Scheduling, canary rollout, and automatic reversion |
| HashiCorp Consul | Service registration and HTTP health checks |
| Bash and `jq` | Deployment automation and job inspection |

## Application endpoints and configuration

The Flask application is in `app/app.py` and listens on port `5000`.

| Endpoint | Healthy behaviour | Unhealthy behaviour |
|---|---|---|
| `GET /` | HTTP `200`; returns application name, version, and running status | The home endpoint remains an informational endpoint |
| `GET /health` | HTTP `200`; returns `status: healthy` | HTTP `503`; returns `status: unhealthy` |

### Environment variables

| Variable | Purpose | Default |
|---|---|---|
| `APP_VERSION` | Identifies the running application version | `1.0.0` |
| `HEALTH_STATUS` | Controls the health endpoint response | `healthy` |

Use `HEALTH_STATUS=healthy` for normal operation. Set it to `unhealthy` only for the controlled rollback exercise.

## Prerequisites

### For local development

- Git
- Python 3.11
- Docker Engine or Docker Desktop with the Docker CLI
- A Bash-compatible terminal (Ubuntu/WSL is suitable)

### For Nomad deployment

In addition to the local requirements:

- A working Nomad lab agent/cluster.
- Consul available to Nomad as the service provider.
- Docker available to the Nomad client that runs the task.
- `jq` installed on the machine running `scripts/deploy.sh`.
- A Linux x64 GitHub Actions self-hosted runner with the labels `self-hosted`, `linux`, `x64`, and `nomad-lab`.
- The runner must be able to reach the Nomad HTTP API at `http://127.0.0.1:4646` (the workflow's configured `NOMAD_ADDR`).

The repository does not install or provision Nomad, Consul, Docker, or the self-hosted runner automatically. Prepare and verify the lab separately before enabling deployment.

## Run locally

Run the following commands from the repository root.

### 1. Create and activate a virtual environment

```bash
python3.11 -m venv .venv
source .venv/bin/activate
```

If Ubuntu reports that `venv` or `ensurepip` is unavailable:

```bash
sudo apt update
sudo apt install -y python3.11-venv
```

### 2. Install dependencies

```bash
python -m pip install --upgrade pip
pip install -r app/requirements.txt
```

### 3. Start the Flask application

Healthy mode:

```bash
APP_VERSION=1.0.0 HEALTH_STATUS=healthy python app/app.py
```

The application listens on `http://localhost:5000`.

In a second terminal, check the endpoints:

```bash
curl -i http://localhost:5000/
curl -i http://localhost:5000/health
```

The healthy `/health` request should return HTTP `200`.

Stop the application with `Ctrl+C`.

To start the application in unhealthy test mode:

```bash
APP_VERSION=rollback-test HEALTH_STATUS=unhealthy python app/app.py
```

Then check:

```bash
curl -i http://localhost:5000/health
```

The expected response is HTTP `503`. Stop the test application with `Ctrl+C` when finished.

## Run the automated tests

From the repository root, with the virtual environment active:

```bash
python -m unittest discover -s tests -v
```

The test suite checks:

- The home endpoint returns HTTP `200`.
- The health endpoint returns HTTP `200` in healthy mode.
- The health endpoint returns HTTP `503` in unhealthy mode.

The recorded local test run for this project passed all **3 tests**.

## Build and run with Docker

Build the image from the repository root:

```bash
docker build -t nomad-canary-demo:local .
```

Run a healthy container:

```bash
docker run --rm -d \
  --name nomad-canary-demo \
  -p 5000:5000 \
  -e APP_VERSION=local \
  -e HEALTH_STATUS=healthy \
  nomad-canary-demo:local
```

Verify the service:

```bash
curl -i http://localhost:5000/
curl -i http://localhost:5000/health
docker ps
```

The healthy `/health` endpoint should return HTTP `200`.

Stop the container:

```bash
docker stop nomad-canary-demo
```

To check the unhealthy response in a separate container, use a different container name and host port:

```bash
docker run --rm -d \
  --name nomad-canary-unhealthy \
  -p 5001:5000 \
  -e APP_VERSION=rollback-test \
  -e HEALTH_STATUS=unhealthy \
  nomad-canary-demo:local
```

Check the response:

```bash
curl -i http://localhost:5001/health
```

The expected status is HTTP `503`. Stop the container:

```bash
docker stop nomad-canary-unhealthy
```

## Nomad and Consul configuration

The Nomad job is defined in `nomad/demo.nomad.hcl`.

### Important job settings

| Setting | Configured value | Meaning |
|---|---:|---|
| Job type | `service` | Runs a long-lived service |
| Task group count | `2` | Desired number of service allocations |
| Canary count | `1` | Starts one canary allocation during an update |
| Maximum parallel updates | `1` | Limits simultaneous allocation updates |
| Automatic promotion | `true` | Promotes the canary automatically after Nomad's health requirements are met |
| Automatic reversion | `true` | Enables Nomad to revert a failed deployment |
| Minimum healthy time | `15s` | Time an allocation must remain healthy |
| Healthy deadline | `2m` | Maximum time to reach healthy status |
| Progress deadline | `3m` | Maximum time allowed for deployment progress |
| Consul check | HTTP `GET /health` | Health check registered for the service |
| Check interval | `5s` | Frequency of the Consul health check |
| Check timeout | `2s` | Timeout for an individual health check |

The job uses the Docker task driver and exposes the application's container port `5000` through a Nomad dynamic port.

### Job variables

The job accepts:

- `image`: Full container image reference. The deployment script rejects an untagged image and a `:latest` image.
- `app_version`: Version value passed into the application.
- `health_status`: `healthy` or `unhealthy`.
- `auto_revert`: Defaults to `true`.

## GitHub Actions pipeline

Workflow file: `.github/workflows/ci.yml`

### Triggers

- Push to `main`.
- Pull requests targeting `main`.
- Manual `workflow_dispatch` from GitHub Actions.

The manual trigger provides a `health_status` choice with `healthy` and `unhealthy` options. Use the unhealthy option only when deliberately running the rollback exercise against the isolated lab.

### Build job

The build job:

1. Checks out the repository.
2. Sets up Python 3.11.
3. Installs `app/requirements.txt`.
4. Runs `python -m unittest discover -s tests -v`.
5. Builds the Docker image.
6. On non-pull-request events, logs in to GHCR with the GitHub-provided `GITHUB_TOKEN` and publishes the image.

The image name is based on the repository:

```text
ghcr.io/onomevera/nomad-canary-rollback:<commit-sha>
```

The actual tag is the full commit SHA for the workflow run. The workflow does not publish a mutable `latest` tag.

The build job has `packages: write` permission for GHCR publication. Pull-request runs build the image but do not push it.

### Deploy job

The deploy job:

- Depends on the build job.
- Runs only for a push to `main` in `OnomeVera/nomad-canary-rollback`.
- Uses the self-hosted runner labels `self-hosted`, `linux`, `x64`, and `nomad-lab`.
- Uses `NOMAD_ADDR=http://127.0.0.1:4646`.
- Calls `scripts/deploy.sh` with the image reference, application version, and health status.

The deploy job is intentionally not run for pull requests. This prevents unreviewed pull-request code from deploying to the lab.

## Deploy to the Nomad lab

Before deploying, confirm that the Nomad lab is running and the self-hosted runner can access it.

On the runner machine, verify the required commands and Nomad API:

```bash
docker version
nomad status
consul members
jq --version
curl -sS http://127.0.0.1:4646/v1/agent/self
```

The exact Nomad and Consul startup commands depend on how the lab VM was provisioned; they are not started by this repository's workflow.

### Deployment script

`scripts/deploy.sh` performs these safeguards and checks:

1. Requires an image reference and application version.
2. Refuses an untagged image or a `:latest` image.
3. Reads the currently configured image from the Nomad job, when one exists.
4. Submits the Nomad job with the requested image, version, and health status.
5. Displays Nomad deployment history.
6. Inspects the configured image after the rollout.
7. Returns a failure if Nomad reports a failed rollout or the expected image is not configured.
8. When a previous image exists and remains configured after a failed rollout, reports that the previous image is back in use.

Nomad's `auto_revert` job setting is responsible for automatic reversion of a failed deployment. The script provides additional deployment-result checks; it does not replace Nomad's rollback mechanism.

### Manual deployment from the lab runner

Use a commit-SHA-tagged image that has already been published to GHCR. From the repository root on the lab runner:

```bash
export NOMAD_ADDR=http://127.0.0.1:4646

IMAGE="ghcr.io/onomevera/nomad-canary-rollback:<COMMIT_SHA>"
APP_VERSION="<COMMIT_SHA>"
HEALTH_STATUS="healthy"

chmod +x scripts/deploy.sh
./scripts/deploy.sh "$IMAGE" "$APP_VERSION" "$HEALTH_STATUS"
```

Replace `<COMMIT_SHA>` with the actual image tag. Do not type the angle brackets.

## Healthy and unhealthy deployment exercises

Perform these exercises only in the isolated lab. Do not use the unhealthy setting for a production service.

### Healthy deployment

1. Open the repository's **Actions** tab.
2. Select **Nomad Canary CI/CD**.
3. Select **Run workflow**.
4. Choose the `main` branch.
5. Set `health_status` to `healthy`.
6. Start the workflow.
7. Inspect the build and deploy job logs.
8. Confirm that the Nomad deployment reaches a healthy state and the expected SHA-tagged image is configured.

### Unhealthy deployment / rollback exercise

Only perform this after a healthy baseline deployment exists, so Nomad has a previous job version to revert to.

1. Open **Actions** and select **Nomad Canary CI/CD**.
2. Select **Run workflow** on `main`.
3. Set `health_status` to `unhealthy`.
4. Start the workflow in the isolated lab.
5. Inspect the deployment job logs and Nomad deployment history.
6. Confirm that the canary fails its Consul `/health` check and Nomad marks the deployment unsuccessful.
7. Confirm that Nomad automatically reverts to the previous healthy job version.
8. Verify the previous image is configured again and the service is healthy.

Useful Nomad inspection commands:

```bash
nomad job status nomad-canary-demo
nomad job deployments nomad-canary-demo
nomad job inspect nomad-canary-demo
```

Check the service health through the service's allocated address/port or the lab's approved service-discovery path. Do not assume that a deployment has rolled back solely because a CI step failed: inspect Nomad's deployment history and verify the previous healthy version.

**Evidence requirement:** Save the workflow run URL, relevant deployment logs, Nomad deployment history, and the post-rollback health response. Do not mark the rollback demonstration as verified until these observations have been captured.

## Screenshots and evidence

Week 1 lab setup screenshots are stored under:

```text
docs/screenshots/week 1/
```

The committed evidence includes screenshots relating to:

- Multipass VM creation and launch.
- Access to the Multipass lab VM.
- Docker installation in the VM.
- Nomad and Consul startup.
- Self-hosted runner configuration and connection to GitHub.

For the final rollback evidence, also capture:

- A successful healthy deployment.
- The unhealthy deployment attempt.
- Nomad's failed deployment/automatic-reversion history.
- Confirmation that the previous healthy image is running again.

Use genuine screenshots and logs from the lab. Do not add placeholder evidence or claim a test passed unless it was actually observed.

## Troubleshooting

| Symptom | What to check |
|---|---|
| `python: command not found` | Install Python 3.11 and confirm `python3.11 --version`. |
| `venv` or `ensurepip` unavailable | Install the matching Ubuntu `python3.11-venv` package. |
| Flask import error | Run commands from the repository root and confirm the virtual environment is active. |
| Port `5000` already in use | Stop the other process or map a different host port, for example `-p 5001:5000`. |
| Docker build cannot find a file | Run `docker build` from the repository root and check `Dockerfile` and `app/requirements.txt`. |
| GHCR push denied | Check the build job's `packages: write` permission and repository Actions settings. |
| Deploy job remains queued | Confirm the self-hosted runner is online and has all four required labels. |
| Nomad API connection refused | Confirm Nomad is running and `NOMAD_ADDR` points to the correct lab API address. |
| `jq: command not found` | Install `jq` on the machine executing `scripts/deploy.sh`. |
| Image pull fails in Nomad | Confirm the image exists in GHCR and the Nomad client can authenticate/pull it if the package is private. |
| Health check returns `503` | Confirm `HEALTH_STATUS=healthy` for a normal deployment. |
| Rollback is not observed | Confirm a previous healthy deployment exists, `auto_revert` is enabled, and inspect Nomad's deployment status and history. |

## Security and operational notes

- Use only an isolated lab or approved sandbox.
- Do not commit Nomad ACL tokens, Consul tokens, passwords, personal access tokens, or other secrets.
- Use GitHub's provided `GITHUB_TOKEN` for the workflow's GHCR login.
- Keep the deploy job restricted to the intended repository and `main` branch.
- Use commit-SHA image tags for traceability; avoid deploying `latest`.
- Do not expose the Nomad or Consul management interfaces publicly.
- Keep the self-hosted runner on a trusted lab machine and do not use it for untrusted pull-request code.
- Review the workflow and job configuration before adapting it to another environment.

## Project status

The following status reflects evidence available in the project record at the time this README was prepared.

| Deliverable | Status |
|---|---|
| Flask application and `/` and `/health` endpoints | Implemented |
| Unit tests | 3 tests passed in the recorded local run |
| Dockerfile and container build configuration | Committed |
| GitHub Actions build/test workflow | Committed; successful workflow runs were reported |
| GHCR image publication | Configured in the workflow; verify the package and image tag in GHCR |
| Nomad canary job configuration | Committed |
| Consul HTTP health check configuration | Committed |
| `auto_revert` enabled in Nomad job | Configured |
| Self-hosted runner lab setup | Screenshots committed |
| Pull Request #1 | Merged into `main` |
| Live unhealthy-deployment rollback demonstration | **Not yet confirmed by the evidence available for this README** |

### Submission references

- Repository: https://github.com/OnomeVera/nomad-canary-rollback
- Week 1 Pull Request: https://github.com/OnomeVera/nomad-canary-rollback/pull/1
- GitHub Actions: https://github.com/OnomeVera/nomad-canary-rollback/actions

---

**Maintainer:** [OnomeVera](https://github.com/OnomeVera)  
**Project:** `nomad-canary-rollback`
