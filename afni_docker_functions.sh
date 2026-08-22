#!/usr/bin/env bash
# AFNI-in-Docker helper functions. Works in both bash and zsh.
# Source this file from your ~/.bashrc or ~/.zshrc, e.g.:
#   source /path/to/afni_docker_functions.sh
#
# Prerequisites (per-machine, not handled by this file):
#   - Docker installed and running
#   - macOS: XQuartz installed (the app itself; afni_gui/afni_interactive below
#     handle the XQuartz TCP + xhost configuration automatically, no manual
#     `defaults write` or `xhost` commands needed).
#   afni_python / afni_rscript don't touch X11 at all.
#
# Functions:
#   afni_python <script.py> [args...]   - run a Python script inside the container
#   afni_rscript <script.R> [args...]   - run an R script inside the container
#   afni_gui [args...]                  - launch the afni GUI viewer (X11)
#   afni_suma [args...]                 - launch the suma surface viewer (X11)
#   afni_interactive [command...]       - drop into an interactive shell (X11 enabled);
#                                          pass a command to run instead of the default shell
#
# All four auto-mount $HOME to /opt/home and set the container's working directory
# to match wherever you currently are under $HOME, so relative paths behave the
# same inside the container as outside it. If you're outside $HOME (nothing there
# is mounted), it falls back to /opt/home and prints a warning.
#
# Security note: getting Docker's containers talking to XQuartz over X11
# requires enabling XQuartz's TCP listener, which binds to *all* network
# interfaces on the machine, not just Docker's internal networking - so this
# deliberately scopes `xhost` trust to just the resolved Docker gateway
# address rather than using a blanket `xhost +`, which would otherwise let any
# device on your LAN connect to your X11 display unauthenticated. See
# _afni_ensure_x11 below. Don't replace that with plain `xhost +`.

_AFNI_IMAGE="afni/afni_make_build"
_AFNI_PLATFORM="linux/amd64"   # image is amd64-only; harmless no-op on an amd64 host

_afni_container_workdir() {
    local real_home real_pwd
    real_home=$(cd "$HOME" && pwd -P)
    real_pwd=$(pwd -P)
    case "$real_pwd" in
        "$real_home")
            echo "/opt/home"
            ;;
        "$real_home"/*)
            echo "/opt/home${real_pwd#"$real_home"}"
            ;;
        *)
            echo "afni_docker: current directory is outside \$HOME ($HOME) so it isn't" >&2
            echo "afni_docker: mounted into the container. Falling back to /opt/home." >&2
            echo "/opt/home"
            ;;
    esac
}

_afni_docker_run() {
    local workdir
    workdir=$(_afni_container_workdir)
    docker run --rm -ti \
        --platform "$_AFNI_PLATFORM" \
        --user="$(id -u)" \
        -v "${HOME}:/opt/home" \
        -w "$workdir" \
        "$_AFNI_IMAGE" \
        "$@"
}

# Ensures XQuartz is up, listening on TCP, and accepting connections for this
# session. Safe to call every time: the nolisten_tcp fix only actually does
# anything (and only restarts XQuartz) the first time it's needed on a given
# machine; xhost is cheap and re-asserted every call since it doesn't persist.
_afni_ensure_x11() {
    local needs_restart=0

    if [ "$(defaults read org.xquartz.X11 nolisten_tcp 2>/dev/null)" != "0" ]; then
        echo "afni_docker: enabling XQuartz TCP listening (one-time XQuartz preference)..." >&2
        defaults write org.xquartz.X11 nolisten_tcp -bool false
        needs_restart=1
    fi

    # Belt-and-suspenders: the preference above only takes effect on the next
    # X server start. If XQuartz was already running (e.g. as a login item)
    # before that preference was ever set, the live process won't actually be
    # listening on TCP even though the preference now says it should - check
    # the running process itself, not just the stored preference.
    if pgrep -f X11.bin >/dev/null 2>&1 && ! pgrep -fl X11.bin | grep -q -- '-listen tcp'; then
        needs_restart=1
    fi

    if [ "$needs_restart" = "1" ]; then
        echo "afni_docker: (re)starting XQuartz so TCP listening is active..." >&2
        osascript -e 'quit app "XQuartz"' >/dev/null 2>&1
        sleep 1
    fi

    open -a XQuartz

    # Wait for XQuartz to actually accept TCP connections, not just for its
    # local socket file to exist - the container needs the TCP path
    # (host.docker.internal:0), and the two don't necessarily come up at the
    # same instant during XQuartz startup.
    local waited=0
    until nc -z localhost 6000 >/dev/null 2>&1; do
        waited=$((waited + 1))
        if [ "$waited" -ge 15 ]; then
            echo "afni_docker: XQuartz hasn't started listening on TCP after 15s; the GUI container will likely fail to connect." >&2
            break
        fi
        sleep 1
    done

    # SECURITY: XQuartz's TCP listener binds to *all* network interfaces, not
    # just Docker's internal networking (confirmed via `lsof -iTCP:6000`) - so
    # `xhost +` (trust everyone) would let ANY device on your LAN connect to
    # your X11 display with no authentication: screen capture, keystroke
    # logging, synthetic input, all of it. Instead, resolve the actual Docker
    # Desktop gateway address and trust only that one host. Fails safe: if
    # resolution fails for any reason, access control is left locked down
    # rather than falling back to trusting everyone.
    local docker_gw
    docker_gw=$(docker run --rm --platform "$_AFNI_PLATFORM" "$_AFNI_IMAGE" \
        python3 -c "import socket; print(socket.gethostbyname('host.docker.internal'))" \
        2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$')

    DISPLAY=:0 /opt/X11/bin/xhost - >/dev/null 2>&1
    if [ -n "$docker_gw" ]; then
        DISPLAY=:0 /opt/X11/bin/xhost "+$docker_gw" >/dev/null 2>&1
    else
        echo "afni_docker: couldn't resolve the Docker gateway address (is Docker running?)." >&2
        echo "afni_docker: leaving X11 access control locked down; the GUI container may fail to connect." >&2
    fi
}

_afni_docker_run_gui() {
    _afni_ensure_x11
    local workdir
    workdir=$(_afni_container_workdir)
    docker run --rm -ti \
        --platform "$_AFNI_PLATFORM" \
        --user="$(id -u)" \
        -v /tmp/.X11-unix:/tmp/.X11-unix \
        -e DISPLAY=host.docker.internal:0 \
        -v "${HOME}:/opt/home" \
        -w "$workdir" \
        "$_AFNI_IMAGE" \
        "$@"
}

afni_python() {
    _afni_docker_run python3 "$@"
}

afni_rscript() {
    _afni_docker_run Rscript "$@"
}

afni_gui() {
    _afni_docker_run_gui afni "$@"
}

afni_suma() {
    _afni_docker_run_gui suma "$@"
}

afni_interactive() {
    _afni_docker_run_gui "$@"
}
