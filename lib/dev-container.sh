# shellcheck shell=bash disable=SC2034 # globals are read by the sourcing script
# lib/dev-container.sh: shared helpers for the container wrappers in bin/ (dev-lazydocker,
# dev-compose, dev-compose-debug). Sourced, never executed; lives outside
# bin/ because install.sh links every bin/* entry into ~/.bin. Callers find it through their own
# resolved path:
#     SELF=$(readlink -f "$0"); SELF_DIR=${SELF%/*}; REPO=${SELF_DIR%/*}
#     . "$REPO/lib/dev-container.sh"
#
# Globals read:   DC_PREFIX   message prefix (default: the caller's basename)
#                 SELF_DIR    caller's directory (dev-container-engine / dotfiles-doctor looked up
#                             there first, then on PATH)
# Globals set:    DEV_CONTAINER_ENGINE, DOCKER_HOST (podman)    by dc_load_engine
#                 dc_svc_pid  transient `podman system service` started by dc_ensure_podman_socket
#                 DC_COMPOSE  array: compose command (dc_compose_cmd)
#                 DC_COMPOSE_NEEDS_SOCKET  1 if DC_COMPOSE talks to the podman API socket
#
# Functions:
#   dc_pause [MSG]                   wait for a key when on a terminal (keeps popups readable);
#                                    MSG defaults to "Press any key to close..."
#   dc_fail CODE PREFIX MSG [LINE..] print "PREFIX: MSG", indented LINEs, the doctor hint; pause; exit
#   dc_install_traps                 EXIT -> dc_cleanup; HUP/INT/TERM -> exit 129/130/143
#   dc_cleanup                       stop the transient podman service (if any)
#   dc_load_engine                   eval `dev-container-engine --env` (exit 1/2 via dc_fail)
#   dc_ensure_podman_socket          make sure ${DOCKER_HOST#unix://} exists (rc 1 if impossible)
#   dc_require_podman_socket         dc_ensure_podman_socket, else dc_fail 1 with the usual fixes
#   dc_compose_cmd                   pick the compose command for $DEV_CONTAINER_ENGINE (rc 1: none)
#   dc_find_compose_dir [START]      print the first dir from START ($PWD) up to the git toplevel that
#                                    holds a compose file (or a .env with COMPOSE_FILE=); rc 1: none

: "${DC_PREFIX:=${0##*/}}"
dc_svc_pid=""
DC_COMPOSE=()
DC_COMPOSE_NEEDS_SOCKET=0

dc_doctor() {
    if [ -n "${SELF_DIR:-}" ] && [ -x "$SELF_DIR/dotfiles-doctor" ]; then
        printf '%s\n' "$SELF_DIR/dotfiles-doctor"
    else
        printf 'dotfiles-doctor\n'
    fi
}

# Keep messages on screen inside a popup (display-popup -E closes as soon as we exit).
dc_pause() {
    if [ -t 0 ] && [ -t 1 ]; then
        printf '\n%s' "${1:-Press any key to close...}" >&2
        read -rsn1 _ || true
        printf '\n' >&2
    fi
}

dc_fail() {
    local code=$1 prefix=$2 line
    printf '%s: %s\n' "$prefix" "$3" >&2
    shift 3
    for line in "$@"; do printf '  %s\n' "$line" >&2; done
    printf "Run '%s' to check your container setup.\n" "$(dc_doctor)" >&2
    dc_pause
    exit "$code"
}

dc_cleanup() {
    if [ -n "$dc_svc_pid" ]; then
        kill "$dc_svc_pid" 2>/dev/null
        wait "$dc_svc_pid" 2>/dev/null
        dc_svc_pid=""
    fi
}

dc_install_traps() {
    trap dc_cleanup EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
}

# dc_wait_for_socket PATH TENTHS: poll until PATH is a socket (and, if set, $dc_svc_pid is alive).
dc_wait_for_socket() {
    local i=0
    while [ "$i" -lt "$2" ]; do
        [ -S "$1" ] && return 0
        if [ -n "$dc_svc_pid" ] && ! kill -0 "$dc_svc_pid" 2>/dev/null; then return 1; fi
        sleep 0.1
        i=$((i + 1))
    done
    [ -S "$1" ]
}

# Engine choice is dev-container-engine's (DEV_CONTAINER_ENGINE=docker|podman forces it). Exports
# DEV_CONTAINER_ENGINE (+ DOCKER_HOST for podman). Exit 2: invalid DEV_CONTAINER_ENGINE, 1: none.
dc_load_engine() {
    local helper out rc line
    if [ -n "${SELF_DIR:-}" ] && [ -x "$SELF_DIR/dev-container-engine" ]; then
        helper=$SELF_DIR/dev-container-engine
    elif command -v dev-container-engine >/dev/null 2>&1; then
        helper=dev-container-engine
    else
        dc_fail 1 "$DC_PREFIX" "dev-container-engine not found (expected next to this script or on PATH)."
    fi
    out=$("$helper" --env 2>&1)
    rc=$?
    case $rc in
        0) ;;
        2) dc_fail 2 "$DC_PREFIX" "${out#dev-container-engine: }" ;;
        *) dc_fail 1 "$DC_PREFIX" "no container engine available: ${out#dev-container-engine: }" ;;
    esac
    # On success stdout holds only `export NAME=<%q value>` lines; evaluate just those.
    while IFS= read -r line; do
        case $line in "export "*) eval "$line" ;; esac
    done <<<"$out"
    case "${DEV_CONTAINER_ENGINE:-}" in
        docker|podman) ;;
        *) dc_fail 1 "$DC_PREFIX" "unexpected output from $helper --env: $out" ;;
    esac
}

# Make sure the podman API socket behind $DOCKER_HOST exists: `systemctl --user start
# podman.socket` (start, not enable) when a systemd user manager is available, else a transient
# `podman system service` that dc_cleanup stops (call dc_install_traps first).
dc_ensure_podman_socket() {
    local sock=${DOCKER_HOST#unix://}
    [ -S "$sock" ] && return 0
    if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1 &&
        systemctl --user show-environment >/dev/null 2>&1; then
        echo "$DC_PREFIX: starting podman.socket for this login session..." >&2
        if systemctl --user start podman.socket >/dev/null 2>&1 && dc_wait_for_socket "$sock" 30; then
            return 0
        fi
    fi
    echo "$DC_PREFIX: starting a temporary 'podman system service' (stops when this closes)..." >&2
    mkdir -p "${sock%/*}" 2>/dev/null
    # Own session (setsid execs in place, so $! stays its PID): a Ctrl-C in this terminal goes to the
    # whole foreground process group and would stop the service too (podman handles SIGINT even when
    # started ignored), e.g. when ending `compose logs -f` in dev-compose. dc_cleanup stops it.
    if command -v setsid >/dev/null 2>&1; then
        setsid podman system service --time=0 "unix://$sock" </dev/null >/dev/null 2>&1 &
    else
        podman system service --time=0 "unix://$sock" </dev/null >/dev/null 2>&1 &
    fi
    dc_svc_pid=$!
    dc_wait_for_socket "$sock" 50 && return 0
    dc_cleanup
    return 1
}

dc_require_podman_socket() {
    dc_ensure_podman_socket || dc_fail 1 "$DC_PREFIX" \
        "podman API socket ${DOCKER_HOST#unix://} is not available and could not be started." \
        "Fix: systemctl --user enable --now podman.socket" \
        "  or (no systemd): podman system service --time=0 $DOCKER_HOST &"
}

# Compose command for $DEV_CONTAINER_ENGINE; DEV_COMPOSE_CMD (word-split) overrides.
#   docker: `docker compose`, else `docker-compose`
#   podman: `podman compose`, else `podman-compose`
# `podman compose` delegating to the docker-compose provider needs the API socket
# (DC_COMPOSE_NEEDS_SOCKET=1); podman-compose does not.
dc_compose_cmd() {
    local ver
    export PODMAN_COMPOSE_WARNING_LOGS=false
    DC_COMPOSE=()
    DC_COMPOSE_NEEDS_SOCKET=0
    if [ -n "${DEV_COMPOSE_CMD:-}" ]; then
        # shellcheck disable=SC2206 # word splitting is the point
        DC_COMPOSE=($DEV_COMPOSE_CMD)
    elif [ "${DEV_CONTAINER_ENGINE:-}" = docker ]; then
        if timeout 10 docker compose version >/dev/null 2>&1; then
            DC_COMPOSE=(docker compose)
        elif command -v docker-compose >/dev/null 2>&1; then
            DC_COMPOSE=(docker-compose)
        fi
    elif [ "${DEV_CONTAINER_ENGINE:-}" = podman ]; then
        if ver=$(timeout 10 podman compose version 2>/dev/null); then
            DC_COMPOSE=(podman compose)
            case $ver in *"Docker Compose"*) DC_COMPOSE_NEEDS_SOCKET=1 ;; esac
        elif command -v podman-compose >/dev/null 2>&1; then
            DC_COMPOSE=(podman-compose)
        fi
    fi
    if [ "${DC_COMPOSE[0]:-}" = podman ] && [ "${DC_COMPOSE[1]:-}" = compose ] && [ -n "${DEV_COMPOSE_CMD:-}" ]; then
        DC_COMPOSE_NEEDS_SOCKET=1
    fi
    [ "${#DC_COMPOSE[@]}" -gt 0 ]
}

# First directory from START (default $PWD) up to the git toplevel (outside git: START only) that
# holds compose.yaml|compose.yml|docker-compose.yaml|docker-compose.yml or a .env with COMPOSE_FILE=.
dc_find_compose_dir() {
    local dir top f
    dir=$(cd "${1:-$PWD}" 2>/dev/null && pwd -P) || return 1
    top=$(cd "$dir" && git rev-parse --show-toplevel 2>/dev/null) || top=$dir
    top=$(cd "$top" && pwd -P)
    while :; do
        for f in compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
            if [ -f "$dir/$f" ]; then printf '%s\n' "$dir"; return 0; fi
        done
        if [ -f "$dir/.env" ] && grep -qE '^[[:space:]]*(export[[:space:]]+)?COMPOSE_FILE=' "$dir/.env"; then
            printf '%s\n' "$dir"
            return 0
        fi
        if [ "$dir" = "$top" ] || [ "$dir" = / ]; then return 1; fi
        dir=${dir%/*}
        [ -n "$dir" ] || dir=/
    done
}
