#!/bin/bash
# Start the Windows VM, connect via RDP, and stop the VM when the session ends.
#
# While the VM starts, a progress window is shown. Cancel or closing that
# window aborts the start-up and stops the VM. Only one instance runs at a time.
# Output is logged to ~/.local/state/windows-vm-connect.log.

set -u

TITLE="Windows VM"
WEB_VIEWER_URL="http://127.0.0.1:8006"
BOOT_WAIT=300        # seconds to wait for RDP on a normal boot
INSTALL_WAIT=10800   # seconds to wait for RDP while Windows is being installed

LOG_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/windows-vm-connect.log"
mkdir -p "$(dirname "$LOG_FILE")"
exec >>"$LOG_FILE" 2>&1
echo "=== $(date -Is) launcher started"

notify() {
    notify-send -i computer "$TITLE" "$1" 2>/dev/null
}

error() {
    echo "ERROR: $1"
    close_progress
    zenity --error --title="$TITLE" --width=420 --text="$1" 2>/dev/null || notify "$1"
}

# --- Locate the repository -------------------------------------------------
# The installed launcher is a symlink into the repo, so resolve the real path.
# VM_COMPOSE_DIR overrides this.
SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
VM_COMPOSE_DIR="${VM_COMPOSE_DIR:-$(dirname "$SCRIPT_DIR")}"

if [ ! -f "$VM_COMPOSE_DIR/compose.yml" ] || [ ! -f "$VM_COMPOSE_DIR/.env" ]; then
    error "Cannot find compose.yml and .env in:\n$VM_COMPOSE_DIR\n\nRun desktop/install.sh from the repository again."
    exit 1
fi
cd "$VM_COMPOSE_DIR" || exit 1

set -a
# shellcheck source=../.env
source .env
set +a
STORAGE_DIR="${VM_STORAGE_DIR:-$HOME/.windows}"

# --- Single instance -------------------------------------------------------
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/windows-vm-connect.lock"
if ! flock -n 9; then
    echo "Another instance is running, exiting."
    notify "Windows VM is already starting or running."
    exit 0
fi

# --- Progress window -------------------------------------------------------
PROGRESS_PID=""

open_progress() {
    local fifo
    fifo="$(mktemp -u "${XDG_RUNTIME_DIR:-/tmp}/windows-vm.XXXXXX")"
    mkfifo "$fifo" || return 1
    zenity --progress --pulsate --title="$TITLE" --width=420 \
        --text="$1" --cancel-label="Cancel" <"$fifo" 2>/dev/null 9>&- &
    PROGRESS_PID=$!
    exec 3>"$fifo"
    rm -f "$fifo"
}

# Update the progress window text. The subshell absorbs SIGPIPE if the
# window was closed in the meantime.
status() {
    echo "$1"
    [ -n "$PROGRESS_PID" ] && ( echo "# $1" >&3 ) 2>/dev/null
    return 0
}

close_progress() {
    [ -z "$PROGRESS_PID" ] && return
    local pid="$PROGRESS_PID"
    PROGRESS_PID=""
    exec 3>&-
    kill "$pid" 2>/dev/null
}

# True when the user pressed Cancel or closed the progress window.
cancelled() {
    [ -n "$PROGRESS_PID" ] && ! kill -0 "$PROGRESS_PID" 2>/dev/null
}

# Wait for a background PID; kill it and abort when the user cancels.
# Returns the exit code of the PID.
wait_or_cancel() {
    local pid="$1"
    while kill -0 "$pid" 2>/dev/null; do
        if cancelled; then
            kill "$pid" 2>/dev/null
            abort
        fi
        sleep 0.5
    done
    wait "$pid"
}

# Sleep for N seconds, but abort as soon as the user cancels.
sleep_or_cancel() {
    local i
    for ((i = 0; i < $1 * 2; i++)); do
        cancelled && abort
        sleep 0.5
    done
}

abort() {
    echo "Start-up cancelled by user."
    notify "Start-up cancelled."
    exit 0
}

# --- Cleanup: always stop the VM once we tried to start it -----------------
VM_STARTED=0

# shellcheck disable=SC2329  # invoked via trap
cleanup() {
    close_progress
    if [ "$VM_STARTED" -eq 1 ]; then
        echo "Stopping VM..."
        # Keep the container log: "down" removes the container and its log.
        docker compose logs --no-color >"${LOG_FILE%.log}-container.log" 2>&1
        notify "Stopping Windows VM..."
        docker compose down
        notify "Windows VM stopped."
    fi
    echo "=== $(date -Is) launcher finished"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

# --- Display arguments -----------------------------------------------------
# Determine xfreerdp display arguments based on connected monitors.
#
# Configurable via RDP_MONITOR env var (set in .env):
#   auto     — (default) laptop monitor when multi-monitor, workarea when single
#   workarea — always use borderless workarea mode (original behavior)
#   <number> — fullscreen on that xfreerdp monitor ID (see: xfreerdp /list:monitor)
get_display_args() {
    local rdp_monitor="${RDP_MONITOR:-auto}"

    # Explicit workarea override — skip detection entirely
    if [ "$rdp_monitor" = "workarea" ]; then
        echo "+workarea -decorations"
        return
    fi

    # Explicit monitor ID — fullscreen on that monitor
    if [[ "$rdp_monitor" =~ ^[0-9]+$ ]]; then
        echo "/f /monitors:${rdp_monitor}"
        return
    fi

    # Auto mode: detect monitors
    local monitor_list
    monitor_list=$(xfreerdp /list:monitor 2>/dev/null)
    local monitor_count
    monitor_count=$(echo "$monitor_list" | grep -cP '^\s*[\*\s]*\[\d+\]')

    if [ "$monitor_count" -le 1 ]; then
        echo "+workarea -decorations"
        return
    fi

    # Multiple monitors — find the laptop (eDP) screen
    local laptop_res
    laptop_res=$(xrandr --listmonitors 2>/dev/null \
        | grep -i 'eDP' \
        | grep -oP '\d+(?=/\d+x)' | head -1)
    local laptop_height
    laptop_height=$(xrandr --listmonitors 2>/dev/null \
        | grep -i 'eDP' \
        | grep -oP '(?<=x)\d+(?=/)')

    local target_id=""
    if [ -n "$laptop_res" ] && [ -n "$laptop_height" ]; then
        local match_res="${laptop_res}x${laptop_height}"
        target_id=$(echo "$monitor_list" \
            | grep -P "\[\d+\]\s+${match_res}\b" \
            | grep -oP '\[\K\d+' | head -1)
    fi

    # Fallback: primary monitor (marked with *)
    if [ -z "$target_id" ]; then
        target_id=$(echo "$monitor_list" \
            | grep '^\s*\*' \
            | grep -oP '\[\K\d+' | head -1)
    fi

    # Final fallback: monitor 0
    target_id="${target_id:-0}"

    echo "/f /monitors:${target_id}"
}

read -ra DISPLAY_ARGS <<<"$(get_display_args)"
RDP_ARGS=("/v:${RDP_HOST}:${RDP_PORT}" "/u:${USERNAME}" "/p:${PASSWORD}" /cert:ignore)

vm_running() {
    [ -n "$(docker compose ps -q --status running 2>/dev/null)" ]
}

# --- Start the VM ----------------------------------------------------------
open_progress "Starting Windows VM..."

VM_STARTED=1
docker compose up -d &
if ! wait_or_cancel $!; then
    error "Could not start the container (docker compose up failed).\n\nSee $LOG_FILE"
    exit 1
fi

# A missing boot marker means Windows has not finished installing yet.
if [ -f "$STORAGE_DIR/windows.boot" ]; then
    MAX_WAIT=$BOOT_WAIT
    status "Waiting for Windows to boot..."
else
    MAX_WAIT=$INSTALL_WAIT
    status "Windows is being installed. This can take 30 minutes or more.\nProgress is shown in the web viewer: $WEB_VIEWER_URL"
    # Close the lock/progress fds: the browser may outlive this script.
    xdg-open "$WEB_VIEWER_URL" >/dev/null 2>&1 3>&- 9>&- &
fi

# --- Wait until Windows accepts the RDP login --------------------------------
# The RDP port opens as soon as the container exists (docker-proxy), so test
# a real login with +auth-only instead of an open TCP port.
# Returns 0 when Windows accepts a login, 1 when the container has stopped.
wait_for_rdp() {
    local deadline=$((SECONDS + $1))
    while :; do
        timeout 30 xfreerdp +auth-only "${RDP_ARGS[@]}" /log-level:OFF >/dev/null 2>&1 &
        wait_or_cancel $! && return 0
        vm_running || return 1
        if [ "$SECONDS" -ge "$deadline" ]; then
            error "Windows did not accept an RDP login after $(($1 / 60)) minutes. Stopping the VM.\n\nSee $LOG_FILE"
            exit 1
        fi
        sleep_or_cancel 3
    done
}

crashed() {
    error "Windows stopped unexpectedly. It may have crashed.\n\nContainer log: ${LOG_FILE%.log}-container.log"
    exit 1
}

wait_for_rdp "$MAX_WAIT" || crashed
close_progress

# --- RDP session -----------------------------------------------------------
# xfreerdp exit codes:
#   1      Windows ended the session itself: restart or shut down
#   >= 128 the connection could not be made or was lost
#   other  the user closed the window or logged off
notify "Connecting..."
failures=0
while :; do
    started=$SECONDS
    xfreerdp "${RDP_ARGS[@]}" "${DISPLAY_ARGS[@]}" -grab-keyboard
    RC=$?
    echo "xfreerdp exited with code $RC"

    if [ "$RC" -eq 1 ]; then
        # Shut down: the container stops. Restart: RDP comes back.
        open_progress "Windows is restarting..."
        sleep_or_cancel 15
        wait_for_rdp "$BOOT_WAIT" || exit 0
        close_progress
        failures=0
        continue
    fi
    [ "$RC" -lt 128 ] && exit 0

    sleep 3
    vm_running || crashed
    # A session that ran for a while was lost (e.g. Windows rebooted after a
    # crash); only repeated quick failures mean RDP itself is broken.
    [ $((SECONDS - started)) -ge 60 ] && failures=0
    failures=$((failures + 1))
    if [ "$failures" -ge 3 ]; then
        error "Could not open the RDP session (xfreerdp exit code $RC). Stopping the VM.\n\nSee $LOG_FILE"
        exit 1
    fi
    open_progress "Reconnecting to Windows..."
    wait_for_rdp "$BOOT_WAIT" || crashed
    close_progress
done
