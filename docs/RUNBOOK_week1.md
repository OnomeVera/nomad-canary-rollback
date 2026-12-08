# Week 1 Runbook: Nomad Canary Deployment with Automatic Rollback

## Architecture
- **Build job:** GitHub-hosted `ubuntu-latest`. Tests, builds and pushes `ghcr.io/onomevera/nomad-canary-rollback:<full commit SHA>`. No `:latest` tag.
- **Deploy job:** self-hosted runner `nomad-lab-runner` (labels `self-hosted, linux, x64, nomad-lab`) inside the Multipass VM `nomad-lab`, next to Nomad, Consul and Docker. Runs only on `main`, never on pull requests.
- **Rollout:** Nomad canary (`canary = 1`, `auto_revert = true`, health check on `/health`).

## Prerequisites
Windows with Multipass, a GitHub account, and a public repo with the GHCR package set to public.

## Lab setup
1. `multipass launch 22.04 --name nomad-lab --cpus 2 --memory 4G --disk 20G`
2. In the VM, install Nomad, Consul (HashiCorp apt repo), Docker (`docker.io`) and `jq`.
3. Add the `ubuntu` user to the `docker` group and re-login.
4. Start the dev-mode agents (rerun after every VM or host restart):
   ```bash
   nohup consul agent -dev -client=0.0.0.0 > ~/lab-logs/consul.log 2>&1 &
   sudo nohup nomad agent -dev -bind=0.0.0.0 -network-interface=eth0 > ~/lab-logs/nomad.log 2>&1 &
   ```
5. Verify: `consul members`, `nomad node status` (node must be `ready`).

## Self-hosted runner
1. GitHub: Settings → Actions → Runners → New self-hosted runner (Linux, x64).
2. Run the download and `config.sh` commands from that page in the VM. Name `nomad-lab-runner`, extra label `nomad-lab`. Never commit or share the registration token.
3. `sudo ./svc.sh install ubuntu && sudo ./svc.sh start`
4. Security: fork PR workflows require approval for all outside contributors, default token is read-only, and the deploy job is guarded by `github.event_name != 'pull_request' && github.ref == 'refs/heads/main'`.

## Deploy by commit SHA
`scripts/deploy.sh IMAGE APP_VERSION HEALTH_STATUS` refuses `:latest` or untagged images, records the previous image, runs `nomad job run`, prints deployment history, and exits non-zero if the rollout fails. Nomad variables: `image`, `app_version`, `health_status`.

## Diagnostics
```bash
nomad job status nomad-canary-demo
nomad job history nomad-canary-demo
nomad deployment status
nomad alloc status <ALLOC_ID>
nomad alloc logs <ALLOC_ID>
nomad job inspect -json nomad-canary-demo | jq -r '(.Job // .) | .TaskGroups[0].Tasks[0].Config.image'
```
The last command shows the image currently deployed (the previous working image is the one in the last stable version of `job history`).

## Prove rollback
1. Baseline: Actions → Nomad Canary CI/CD → Run workflow, `health_status = healthy`. Expect green.
2. Break it: run again with `health_status = unhealthy`. The canary fails its `/health` check.
3. Expect the deploy job to fail with `ERROR: Nomad rollout failed` and `Rollback confirmed: job is back on previous image ...`.
4. Confirm with `nomad job history` (failed version "rolling back to job version N", then a new stable version) and `nomad deployment status` (latest deployment successful, 2 healthy).

## Known issues
- **Host sleep or reboot** wipes the dev-mode agents (restart them) and can invalidate the runner. If the runner log says "registration has been deleted", re-run `config.sh --replace` with a fresh token, then reinstall the service.
- **First deploy** has no stable version to revert to, so a failure shows "no stable job version to auto revert to".
- **Private GHCR package:** Nomad pulls anonymously, so the package must be public.