
#!/usr/bin/env bash

set -euo pipefail

LAB_DIR="$HOME/.nomad-canary-lab"

for service in nomad consul; do
  PID_FILE="$LAB_DIR/$service.pid"

  if [ -f "$PID_FILE" ]; then
    PID="$(cat "$PID_FILE")"

    if kill -0 "$PID" 2>/dev/null; then
      echo "Stopping $service..."
      kill "$PID"
    fi

    rm -f "$PID_FILE"
  fi
done

echo "Lab shutdown requested."
