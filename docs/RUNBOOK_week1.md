# Nomad Canary Deployment Runbook

## Architecture
- **Build job:** GitHub-hosted `ubuntu-latest`. Tests, builds and pushes `ghcr.io/onomevera/nomad-canary-rollback:<full commit SHA>`. No `:latest` tag. GHCR is the lab registry.
- **Deploy job:** self-hosted runner `nomad-lab-runner` (labels `self-hosted, linux, x64, nomad-lab`) inside the Multipass VM `nomad-lab`, next to Nomad, Consul and Docker. It runs only on `main`, never on pull requests.
- **Rollout:** Nomad canary (`canary = 1`, `auto_revert = true`, Consul health check on `/health`).

## Prerequisites
Windows with Multipass, a GitHub account, and a public repo with the GHCR package set to public (Nomad pulls anonymously).

## Lab setup
1. `multipass launch 22.04 --name nomad-lab --cpus 2 --memory 4G --disk 20G`
2. In the VM, install Nomad, Consul (HashiCorp apt repo), Docker (`docker.io`) and `jq`.
3. Add the `ubuntu` user to the `docker` group and log in again.
4. Start the dev-mode agents (rerun after every VM or host restart):
   ```bash
   mkdir -p ~/lab-logs
   nohup consul agent -dev -client=0.0.0.0 > ~/lab-logs/consul.log 2>&1 &
   sudo nohup nomad agent -dev -bind=0.0.0.0 -network-interface=eth0 > ~/lab-logs/nomad.log 2>&1 &
   ```
5. Verify: `consul members` and `nomad node status` (the node must be `ready`).

## Self-hosted runner
1. GitHub: Settings → Actions → Runners → New self-hosted runner (Linux, x64).
2. Run the download and `config.sh` commands from that page in the VM. Runner name `nomad-lab-runner`, extra label `nomad-lab`. Never commit or share the registration token.
3. `sudo ./svc.sh install ubuntu && sudo ./svc.sh start`
4. Security: fork PR workflows require approval for all outside contributors, the default token is read-only, and the deploy job is guarded by `github.event_name != 'pull_request' && github.ref == 'refs/heads/main'`.

## Deploy by commit SHA
`scripts/deploy.sh IMAGE APP_VERSION` refuses `:latest` or untagged images, records the previous version, submits with `nomad job run -detach`, then polls the deployment (Canaries, per-allocation health) until it is `successful` or `failed`.

If the deployment failed, the script checks Nomad's own records. The deployment description must say "rolling back to job version N", the revert deployment must be `successful`, and the running image must equal version N's image and differ from the failed image. Only then does it print `ROLLBACK VERIFIED`. A failed rollout always exits non-zero, so the CI run fails.

Nomad variables: `image`, `app_version`, `auto_revert`.

## Diagnostics
```bash
nomad job status nomad-canary-demo
nomad job history nomad-canary-demo
nomad job deployments -latest nomad-canary-demo
nomad deployment status <DEPLOYMENT_ID>
nomad alloc status <ALLOC_ID>
nomad alloc logs <ALLOC_ID>
nomad job inspect -json nomad-canary-demo | jq -r '(.Job // .) | .TaskGroups[0].Tasks[0].Config.image'
```
The last command shows the image currently deployed. The previous working image is the one in the newest `Stable = true` version of `job history`.

## Prove rollback
1. Baseline: push to `main` (or run the workflow with `deploy_broken` off). Expect green. Check that both copies show `healthy=true`.
2. Break it: Actions → Nomad Canary CI/CD → Run workflow, tick `deploy_broken`. This builds and pushes `<sha>-broken` (its `/health` returns 503) and deploys it as the canary.
3. Expect the deploy job to fail, with `Canaries 1`, the canary `healthy=false`, then `ROLLBACK VERIFIED` and a `Timing:` line. The stable image shown differs from the `-broken` image.
4. Confirm with `nomad job history nomad-canary-demo` (failed version "rolling back to job version N", then a new stable version) and `nomad job allocs -json nomad-canary-demo` (two copies `healthy=true`).

## A deploy went bad: what do I do?
1. Get the deployment ID: `nomad job deployments -latest nomad-canary-demo` (also shown under "Latest Deployment" in `nomad job status nomad-canary-demo`).
2. Inspect it: `nomad deployment status <ID>` (Canaries, Healthy, Unhealthy, description).
3. If the description says "rolling back to job version N", auto-revert fired. Wait for the new deployment to be `successful`, then verify using step 4 of Manual rollback below.
4. If it did not fire (no "rolling back" text, or `auto_revert` is off), do the manual rollback.

## Manual rollback
1. List versions: `nomad job history nomad-canary-demo`. Pick the newest version with `Stable = true` that is older than the bad one.
2. Check what it runs: `nomad job inspect -json -version <N> nomad-canary-demo | jq -r '(.Job // .) | .TaskGroups[0].Tasks[0].Config.image'`
3. Revert: `nomad job revert nomad-canary-demo <N>`
4. Verify: `nomad job deployments -latest nomad-canary-demo` shows `successful`, `nomad job status nomad-canary-demo` shows 2 running allocations on the new version, and the running image equals the one from step 2.

## If the revert fails or the old image is gone from GHCR
- Symptoms: allocations fail with a pull error; `nomad alloc status <ID>` shows the event.
- Rebuild the image from the old commit: run the workflow on that SHA, or check out the SHA, push the image tag again, then redeploy it.
- Never delete package versions of images that a deployed job version refers to.
- Tell: Nyoman (mentor) via the Glync task app (in production: the on-call engineer). Include the job name, the failed deployment ID and the version you tried to revert to.

## Timing (measured until both copies are healthy again)
| Path | How measured | Result |
|---|---|---|
| Automatic rollback | `deploy.sh` prints "healthy again at Ns" | 206s (failure detected at 183s, healthy again at 206s) |
| Manual revert | `time nomad job revert nomad-canary-demo <N>` (blocks until the deployment finishes) | about 17s (real 0m17.253s; 17.75s in the first run) |

To measure the manual path, set the SHA yourself. Do not derive it from the running image, which may already end in `-broken`:
```bash
SHA=<full commit sha>
nomad job run -detach -var image=ghcr.io/onomevera/nomad-canary-rollback:${SHA}-broken -var app_version=x -var auto_revert=false nomad/demo.nomad.hcl
```
Wait until the deployment shows `failed` (about 3 minutes), then run `time nomad job revert nomad-canary-demo <N>`.

### Notes on the timings
- The manual revert only starts after someone notices the failure and acts. Auto-revert removes that human delay.
- The manual figure was measured while a failed, unpromoted canary was running, so the two old copies were never stopped. If a bad version had been promoted to all copies, a revert would take longer, because every copy would have to be replaced and become healthy again.
- The automatic figure is dominated by the wait for the progress deadline (183s). Shortening `healthy_deadline` and `progress_deadline` would speed it up, but too short a value causes false rollbacks on slow starts, such as the `logmon` timeout seen in this lab.

## update block checklist
Use this when reviewing any Nomad job's `update` settings.

| Setting | Recommended | Why |
|---|---|---|
| `auto_revert` | `true` | The default is `false`, so a failed deploy stays failed unless you set it. |
| `canary` | `1` (never more than `count`) | A canary takes real health checks before the old copies are touched. |
| `auto_promote` | `true` for the demo; `false` where a human should gate | Decide it on purpose, since `true` promotes with no human check. |
| `max_parallel` | `1` | Replaces copies one at a time, so a bad version never takes them all down. |
| `health_check` | `"checks"` | Judges health by real checks, not just "the process started". |
| `min_healthy_time` | `15s` or more | The copy must stay healthy this long, which filters out flapping. |
| `healthy_deadline` | Longer than a cold image pull plus startup plus `min_healthy_time` | Too short and healthy releases are rolled back on a slow pull. |
| `progress_deadline` | Longer than `healthy_deadline` (`0` turns the timer off) | With `0`, a stuck deploy never fails. |
| group-level `update` | Review it as well as the job-level block | A group-level block overrides the job-level one, so a safe job-level value can be undone silently. |
| image | Pinned tag or SHA, never `latest` | Revert needs the exact previous image. |
| `/health` endpoint | Tests something real | A constant "ok" hides broken releases. |

Current values in `nomad/demo.nomad.hcl`: `canary = 1`, `auto_promote = true`, `auto_revert = true`, `max_parallel = 1`, `health_check = "checks"`, `min_healthy_time = 15s`, `healthy_deadline = 2m`, `progress_deadline = 3m`.

## Known issues
- **Cold image pull exceeds `healthy_deadline`:** on a slow link a new image can take longer than 2 minutes to pull, and Nomad rolls back a healthy release. `deploy.sh` pre-pulls the image on the runner, which works because the runner and the Nomad client share a VM. On a multi-node cluster, size `healthy_deadline` for the slowest pull instead.
- **Host sleep or reboot** wipes the dev-mode agents (restart them) and can invalidate the runner. If the runner log says "registration has been deleted", re-run `config.sh --replace` with a fresh token, then reinstall the service.
- **First deploy** has no stable version to revert to, so a failure shows "no stable job version to auto revert to".
- **Private GHCR package:** Nomad pulls anonymously, so the package must be public.
- **Stale health flag:** after a VM pause or overload, Nomad can mark running allocations unhealthy (`logmon: timeout`, `Alloc Unhealthy ... healthy_deadline`). Check Consul with `curl localhost:8500/v1/health/checks/nomad-canary-demo`. If the checks pass, redeploy to reset the flag.
- **Same commit, same spec:** re-running a deploy for an unchanged spec prints "No new deployment" and exits 0.