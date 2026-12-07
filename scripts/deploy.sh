#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:?usage: deploy.sh IMAGE APP_VERSION HEALTH_STATUS}"
APP_VERSION="${2:?missing APP_VERSION}"
HEALTH_STATUS="${3:-healthy}"

JOB_NAME="nomad-canary-demo"
JOB_FILE="nomad/demo.nomad.hcl"
export NOMAD_ADDR="${NOMAD_ADDR:-http://127.0.0.1:4646}"

case "$IMAGE" in
  *:latest|*:) echo "ERROR: refusing to deploy a non-SHA image: $IMAGE" >&2; exit 2 ;;
  *:*) ;;
  *) echo "ERROR: image has no tag: $IMAGE" >&2; exit 2 ;;
esac

current_image() {
  nomad job inspect -json "$JOB_NAME" 2>/dev/null \
    | jq -r '(.Job // .) | .TaskGroups[0].Tasks[0].Config.image' 2>/dev/null || true
}

PREVIOUS="$(current_image)"
echo "Previous image : ${PREVIOUS:-<none, first deploy>}"
echo "Deploying image: $IMAGE"
echo "Health status  : $HEALTH_STATUS"

set +e
nomad job run \
  -var="image=${IMAGE}" \
  -var="app_version=${APP_VERSION}" \
  -var="health_status=${HEALTH_STATUS}" \
  "$JOB_FILE"
RC=$?
set -e

echo "--- Deployment history ---"
nomad job deployments "$JOB_NAME" || true

AFTER="$(current_image)"
echo "Image now running after rollout: ${AFTER:-<unknown>}"

if [ "$RC" -ne 0 ]; then
  echo "ERROR: Nomad rollout failed (exit $RC)." >&2
  if [ -n "$PREVIOUS" ] && [ "$AFTER" = "$PREVIOUS" ]; then
    echo "Rollback confirmed: job is back on previous image $PREVIOUS" >&2
  fi
  exit 1
fi

if [ "$AFTER" != "$IMAGE" ]; then
  echo "ERROR: rollout reported success but running image is $AFTER, not $IMAGE" >&2
  exit 1
fi
echo "Deployment succeeded: $IMAGE"
