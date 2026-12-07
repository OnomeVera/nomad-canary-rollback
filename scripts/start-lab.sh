
#!/usr/bin/env bash

set -Eeuo pipefail

LAB_DIR="$HOME/.nomad-canary-lab"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

mkdir -p "$LAB_DIR"

echo "Checking prerequisites..."

command -v nomad >/dev/null
command -v consul >/dev/null
command -v docker >/dev/null
command -v curl >/dev/null
command -v jq >/dev/null

docker info >/dev/null

if [ ! -S /var/run/docker.sock ]; then
  echo "Docker socket not found: /var/run/docker.sock"
  echo "Check Docker Desktop WSL integration."
  exit 1
fi

echo "Docker Engine is available."

# Start Consul if it is not already running.
if ! curl -fsS http://127.0.0.1:8500/v1/status/leader >/dev/null 2>&1; then
  echo "Starting Consul..."

  nohup consul agent \
    -dev \
    -client=127.0.0.1 \
    > "$LAB_DIR/consul.log" 2>&1 &

  echo $! > "$LAB_DIR/consul.pid"
fi

echo "Waiting for Consul..."

for i in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:8500/v1/status/leader >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

curl -fsS http://127.0.0.1:8500/v1/status/leader >/dev/null

# Start Nomad if it is not already running.
if ! curl -fsS http://127.0.0.1:4646/v1/status/leader >/dev/null 2>&1; then
  echo "Starting Nomad..."

  nohup nomad agent \
    -dev \
    -config="$PROJECT_DIR/nomad/nomad-dev.hcl" \
    > "$LAB_DIR/nomad.log" 2>&1 &

  echo $! > "$LAB_DIR/nomad.pid"
fi

echo "Waiting for Nomad..."

for i in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:4646/v1/status/leader >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

curl -fsS http://127.0.0.1:4646/v1/status/leader >/dev/null

echo ""
echo "=================================="
echo "Nomad and Consul are ready!"
echo "=================================="

nomad node status

echo ""
echo "Nomad UI:  http://127.0.0.1:4646"
echo "Consul UI: http://127.0.0.1:8500"
