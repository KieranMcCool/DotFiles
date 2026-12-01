#!/usr/bin/env bash

# Usage: ./ephemeral-env.sh [distro]
# Supported distros: ubuntu, fedora, manjaro, alpine
# Default: alpine
#
# Engine: docker or podman, picked by dev-container-engine (docker if its daemon answers, else
# podman); force one with DEV_CONTAINER_ENGINE=docker|podman. Each engine keeps its own image.

REPO_ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
SELF_DIR="$REPO_ROOT/bin"
DC_PREFIX=ephemeral-env
# shellcheck source=SCRIPTDIR/../lib/dev-container.sh
. "$REPO_ROOT/lib/dev-container.sh"

# Before `set -e`: dc_load_engine reads the picker's exit status itself and reports failures.
dc_load_engine
ENGINE=$DEV_CONTAINER_ENGINE

set -e

DISTRO=${1:-alpine}
DOCKERFILE="$REPO_ROOT/Dockerfile.$DISTRO"
TAG="dotfiles-$DISTRO-test"

if [ ! -f "$DOCKERFILE" ]; then
    echo "Dockerfile for $DISTRO not found. Falling back to Dockerfile.alpine."
    DOCKERFILE="$REPO_ROOT/Dockerfile.alpine"
    TAG="dotfiles-alpine-test"
fi

INSTANCE_LABEL="$DISTRO-$(date +%Y%m%d-%H%M%S)"
HOST_ENVS_ROOT="$HOME/EphemeralEnvs"
HOST_SHARED_DIR="$HOST_ENVS_ROOT/shared"
HOST_INSTANCE_DIR="$HOST_ENVS_ROOT/$INSTANCE_LABEL"

mkdir -p "$HOST_SHARED_DIR" "$HOST_INSTANCE_DIR"

CONTEXT_HASH=$(find "$REPO_ROOT" -type f ! -path "*/.git/*" | sort | xargs sha256sum 2>/dev/null | sha256sum | awk '{print $1}')
CACHED_HASH=$("$ENGINE" image inspect --format '{{ index .Config.Labels "build-hash" }}' "$TAG" 2>/dev/null || true)

if [ "$CONTEXT_HASH" != "$CACHED_HASH" ]; then
    echo "Building $ENGINE image using $DOCKERFILE..."
    "$ENGINE" build --label "build-hash=$CONTEXT_HASH" -f "$DOCKERFILE" -t "$TAG" "$REPO_ROOT"
else
    echo "$ENGINE image '$TAG' is up to date, skipping build."
fi

ENGINE_RUN_OPTS=()
VOL_OPT=""
if [ "$ENGINE" = podman ]; then
    # SELinux: relabel the bind mounts so the container may use them.
    VOL_OPT=":z"
    # Rootless: map the host user onto testuser, so mounted files stay owned by you on the host.
    read -r -d '' CUID CGID < <("$ENGINE" run --rm "$TAG" sh -c 'id -u; id -g') || true
    if [ -z "$CUID" ] || [ -z "$CGID" ]; then
        echo "$DC_PREFIX: could not read testuser's uid/gid from image '$TAG'." >&2
        exit 1
    fi
    ENGINE_RUN_OPTS+=(--userns="keep-id:uid=$CUID,gid=$CGID")
fi

echo "Running $ENGINE container '$INSTANCE_LABEL'. Home directory is /home/testuser."
"$ENGINE" run --rm -it \
    --hostname "$INSTANCE_LABEL" \
    --label "ephemeral-env=$INSTANCE_LABEL" \
    --cap-drop=NET_RAW \
    --cap-drop=MKNOD \
    --cap-drop=AUDIT_WRITE \
    "${ENGINE_RUN_OPTS[@]}" \
    -v "$HOST_SHARED_DIR:/home/testuser/shared$VOL_OPT" \
    -v "$HOST_INSTANCE_DIR:/home/testuser/instance$VOL_OPT" \
    --workdir /home/testuser/instance \
    "$TAG"

# Clean up instance folder if nothing was written to it
if [ -z "$(ls -A "$HOST_INSTANCE_DIR")" ]; then
    rmdir "$HOST_INSTANCE_DIR"
fi
