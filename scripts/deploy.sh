#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:?usage: deploy.sh IMAGE APP_VERSION}"
APP_VERSION="${2:?missing APP_VERSION}"
JOB_NAME="nomad-canary-demo"
JOB_FILE="nomad/demo.nomad.hcl"
TIMEOUT="${DEPLOY_TIMEOUT:-420}"
export NOMAD_ADDR="${NOMAD_ADDR:-http://127.0.0.1:4646}"

case "$IMAGE" in
  *:latest|*:) echo "ERROR: refusing non-SHA image: $IMAGE" >&2; exit 2 ;;
  *:*) ;;
  *) echo "ERROR: image has no tag: $IMAGE" >&2; exit 2 ;;
esac

# Pre-pull so a cold pull does not eat healthy_deadline.
# Valid here because the runner and the Nomad client share one VM.
echo "Pre-pulling $IMAGE ..."
docker pull "$IMAGE"

job_version() { nomad job inspect -json "$JOB_NAME" 2>/dev/null | jq -r '(.Job // .) | .Version' 2>/dev/null || echo -1; }
job_image()   { nomad job inspect -json ${1:+-version "$1"} "$JOB_NAME" | jq -r '(.Job // .) | .TaskGroups[0].Tasks[0].Config.image'; }
deployments() { nomad job deployments -json "$JOB_NAME"; }

# One line per allocation: version, status, whether it is the canary, and its health.
show_allocs() {
  nomad job allocs -json "$JOB_NAME" | jq -r '.[] | [.ID[0:8], "v\(.JobVersion)", .ClientStatus,
    "canary=\(.DeploymentStatus.Canary // false)",
    "healthy=\(.DeploymentStatus.Healthy | if . == null then "pending" else tostring end)"] | @tsv' || true
}

# Consul health checks registered for the service.
show_consul() {
  curl -s "http://127.0.0.1:8500/v1/health/checks/nomad-canary-demo" \
    | jq -r '.[] | "consul-check \(.ServiceID[0:30]) \(.Status)"' || true
}

# Deployment table (shows Canaries, Healthy, Unhealthy) plus per-allocation health and Consul checks.
show_state()  { nomad deployment status "$1" || true; show_allocs; show_consul; }

PREV_VERSION="$(job_version)"
PREV_IMAGE=""; [ "$PREV_VERSION" -ge 0 ] && PREV_IMAGE="$(job_image)"
echo "Previous: version=$PREV_VERSION image=${PREV_IMAGE:-none}"
echo "Deploying: $IMAGE"

START=$SECONDS
nomad job run -detach \
  -var="image=${IMAGE}" -var="app_version=${APP_VERSION}" \
  -var="auto_revert=${AUTO_REVERT:-true}" "$JOB_FILE"

# find the deployment created by this submit
DEP_ID=""
for _ in $(seq 1 12); do
  DEP_ID="$(deployments | jq -r --argjson v "$PREV_VERSION" \
    '[.[] | select(.JobVersion > $v)] | sort_by(.CreateIndex) | .[0].ID // empty')"
  [ -n "$DEP_ID" ] && break; sleep 5
done
if [ -z "$DEP_ID" ]; then
  echo "No new deployment: the job spec is unchanged, nothing to roll out."; exit 0
fi
echo "Deployment ID: $DEP_ID"

# poll until the deployment reaches a final state
while :; do
  STATUS="$(nomad deployment status -json "$DEP_ID" | jq -r .Status)"
  echo "--- t+$((SECONDS-START))s deployment status: $STATUS"
  show_state "$DEP_ID"
  [ "$STATUS" != "running" ] && [ "$STATUS" != "pending" ] && break
  [ $((SECONDS-START)) -gt "$TIMEOUT" ] && { echo "ERROR: timeout" >&2; exit 1; }
  sleep 10
done
FAILED_AT=$((SECONDS-START))

if [ "$STATUS" = "successful" ]; then
  [ "$(job_image)" = "$IMAGE" ] || { echo "ERROR: running image differs from $IMAGE" >&2; exit 1; }
  echo "Deployment succeeded in ${FAILED_AT}s: $IMAGE"; exit 0
fi

# ---- failed deployment: verify the rollback from Nomad's records ----
DESC="$(nomad deployment status -json "$DEP_ID" | jq -r .StatusDescription)"
echo "ERROR: deployment $DEP_ID $STATUS: $DESC" >&2
BAD_VERSION="$(nomad deployment status -json "$DEP_ID" | jq -r .JobVersion)"
STABLE_VERSION="$(echo "$DESC" | sed -n 's/.*rolling back to job version \([0-9]*\).*/\1/p')"

if [ -z "$STABLE_VERSION" ]; then
  echo "NO ROLLBACK: Nomad had no stable version to revert to (or auto_revert is off)." >&2
  exit 1
fi

echo "Failure detected after ${FAILED_AT}s. Waiting for revert to version $STABLE_VERSION..."
for _ in $(seq 1 40); do
  REV="$(deployments | jq -c --argjson v "$BAD_VERSION" \
    '[.[] | select(.JobVersion > $v)] | sort_by(.CreateIndex) | .[0] // empty')"
  [ -n "$REV" ] && [ "$(echo "$REV" | jq -r .Status)" = "successful" ] && break
  sleep 10
done
[ -n "${REV:-}" ] && [ "$(echo "$REV" | jq -r .Status)" = "successful" ] \
  || { echo "ERROR: revert deployment did not become healthy" >&2; exit 1; }

echo "--- final state ---"
show_allocs
show_consul
echo "Image now running : $(job_image)"
echo "Stable image (v$STABLE_VERSION): $(job_image "$STABLE_VERSION")"
echo "Failed image      : $IMAGE"
[ "$(job_image)" = "$(job_image "$STABLE_VERSION")" ] && [ "$(job_image)" != "$IMAGE" ] \
  || { echo "ERROR: rollback not verified" >&2; exit 1; }
echo "ROLLBACK VERIFIED: failed deployment $DEP_ID, reverted to v$STABLE_VERSION, copies healthy again."
echo "Timing: failure detected at ${FAILED_AT}s, healthy again at $((SECONDS-START))s."
exit 1   # the CI run must still fail