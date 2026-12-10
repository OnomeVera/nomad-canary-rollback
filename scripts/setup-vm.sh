#!/usr/bin/env bash
# One-command lab setup for a fresh Ubuntu 22.04 VM:
# Docker + jq + Nomad + Consul (dev mode, as systemd services).
# Lab use only: dev mode has no ACLs and no persistence.
# Usage: ./scripts/setup-vm.sh
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then SUDO=""; else SUDO="sudo"; fi
LAB_USER="${SUDO_USER:-$(id -un)}"

echo "==> Installing prerequisites"
$SUDO apt-get update -y
$SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y \
  wget gpg lsb-release curl unzip jq git ca-certificates docker.io

echo "==> Adding the HashiCorp apt repository"
if [ ! -f /usr/share/keyrings/hashicorp-archive-keyring.gpg ]; then
  wget -qO- https://apt.releases.hashicorp.com/gpg \
    | $SUDO gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
fi
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" \
  | $SUDO tee /etc/apt/sources.list.d/hashicorp.list >/dev/null
$SUDO apt-get update -y
$SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y nomad consul

# The packages ship their own (non-dev) services. Keep them off so ports are free.
$SUDO systemctl disable --now consul nomad >/dev/null 2>&1 || true

echo "==> Enabling Docker for user $LAB_USER"
$SUDO systemctl enable --now docker
$SUDO usermod -aG docker "$LAB_USER"

IFACE="$(ip route show default | awk '{print $5; exit}')"
[ -n "$IFACE" ] || { echo "ERROR: could not detect the network interface" >&2; exit 1; }
echo "==> Using network interface: $IFACE"

echo "==> Installing systemd services"
$SUDO tee /etc/systemd/system/nomad-lab-consul.service >/dev/null <<EOF
[Unit]
Description=Consul dev agent (lab)
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/bin/consul agent -dev -client=127.0.0.1
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

$SUDO tee /etc/systemd/system/nomad-lab-nomad.service >/dev/null <<EOF
[Unit]
Description=Nomad dev agent (lab)
After=network-online.target docker.service nomad-lab-consul.service
Wants=network-online.target nomad-lab-consul.service
Requires=docker.service

[Service]
ExecStart=/usr/bin/nomad agent -dev -bind=0.0.0.0 -network-interface=${IFACE}
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

$SUDO systemctl daemon-reload
$SUDO systemctl enable --now nomad-lab-consul nomad-lab-nomad

echo "==> Waiting for Consul and Nomad"
for _ in $(seq 1 30); do
  curl -fsS http://127.0.0.1:8500/v1/status/leader >/dev/null 2>&1 \
    && curl -fsS http://127.0.0.1:4646/v1/status/leader >/dev/null 2>&1 && break
  sleep 2
done
curl -fsS http://127.0.0.1:8500/v1/status/leader >/dev/null || { echo "ERROR: Consul not ready" >&2; exit 1; }
curl -fsS http://127.0.0.1:4646/v1/status/leader >/dev/null || { echo "ERROR: Nomad not ready" >&2; exit 1; }

echo "==> Waiting for the Nomad node to become ready"
for _ in $(seq 1 30); do
  nomad node status -json 2>/dev/null | jq -e '.[0].Status == "ready"' >/dev/null 2>&1 && break
  sleep 2
done
nomad node status -json | jq -e '.[0].Status == "ready"' >/dev/null \
  || { echo "ERROR: Nomad node is not ready" >&2; exit 1; }

echo "==> Checking Docker"
$SUDO docker run --rm hello-world >/dev/null && echo "Docker OK"

echo
echo "Lab is ready."
nomad version 2>/dev/null | sed -n 1p || true
consul version 2>/dev/null | sed -n 1p || true
nomad node status || true
echo
echo "Log out and back in (or run: newgrp docker) so $LAB_USER can use Docker without sudo."
echo "Next: register the self-hosted runner (see the README, 'Register the runner')."