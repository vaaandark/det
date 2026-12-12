#!/usr/bin/env bash
# Starts an ephemeral local Matrix Synapse homeserver in Docker configured for
# automated CI interoperability tests (open registration, disabled rate limits,
# native MSC4186 Simplified Sliding Sync).
set -euo pipefail

CONTAINER_NAME="${SYNAPSE_CONTAINER_NAME:-det-interop-synapse}"
PORT="${SYNAPSE_PORT:-8008}"
SERVER_NAME="${SYNAPSE_SERVER_NAME:-interop.local}"
# Pin an exact verified Synapse digest so upstream tag moves never destabilize
# the release gate. Override via SYNAPSE_IMAGE when intentionally upgrading.
IMAGE="${SYNAPSE_IMAGE:-matrixdotorg/synapse@sha256:e2fe2a5087ace65923dee10611996212f56219bccc56888e3585b95426dd0044}"
DATA_DIR="${SYNAPSE_DATA_DIR:-$(mktemp -d)}"

chmod 0777 "$DATA_DIR"

HOST_UID="$(id -u)"
HOST_GID="$(id -g)"

echo "Generating Synapse config in $DATA_DIR for $SERVER_NAME..."
docker run --rm \
  -v "$DATA_DIR:/data" \
  -e "UID=$HOST_UID" \
  -e "GID=$HOST_GID" \
  -e "SYNAPSE_SERVER_NAME=$SERVER_NAME" \
  -e "SYNAPSE_REPORT_STATS=no" \
  "$IMAGE" generate

cat >> "$DATA_DIR/homeserver.yaml" <<'YAML'

# Interop CI overrides
enable_registration: true
enable_registration_without_verification: true
suppress_key_server_warning: true

# Disable rate limits so automated interop tests never hit 429
rc_message:
  per_second: 1000
  burst_count: 1000
rc_registration:
  per_second: 1000
  burst_count: 1000
rc_login:
  address:
    per_second: 1000
    burst_count: 1000
  account:
    per_second: 1000
    burst_count: 1000
  failed_attempts:
    per_second: 1000
    burst_count: 1000
rc_joins:
  local:
    per_second: 1000
    burst_count: 1000
  remote:
    per_second: 1000
    burst_count: 1000
YAML

docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
docker run -d \
  --name "$CONTAINER_NAME" \
  -p "127.0.0.1:${PORT}:8008" \
  -e "UID=$HOST_UID" \
  -e "GID=$HOST_GID" \
  -v "$DATA_DIR:/data" \
  "$IMAGE"

echo "Waiting for Synapse on http://127.0.0.1:${PORT}/_matrix/client/versions..."
for i in $(seq 1 60); do
  if curl -fsS "http://127.0.0.1:${PORT}/_matrix/client/versions" >/dev/null 2>&1; then
    echo "Synapse is ready after ${i}s:"
    curl -fsS "http://127.0.0.1:${PORT}/_matrix/client/versions"
    echo ""
    exit 0
  fi
  sleep 1
done

echo "error: Synapse failed to become ready in 60s" >&2
docker logs "$CONTAINER_NAME" >&2 || true
exit 1
