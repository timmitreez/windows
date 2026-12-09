#!/bin/bash
# Install the "Windows VM" desktop launcher (Fedora/GNOME).
#
# Usage: desktop/install.sh
#
# 1. Checks the required tools and KVM / docker group access.
# 2. Creates .env interactively when it does not exist yet.
# 3. Links the launcher into ~/.local/bin (a symlink, so repo edits apply directly).
# 4. Installs the .desktop entry with absolute paths.
# 5. Pre-pulls the Docker image so the first start does not wait for a download.
#
# Safe to run again, e.g. after moving the repository.

set -euo pipefail

REPO_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
BIN_DIR="$HOME/.local/bin"
APP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
LAUNCHER="$BIN_DIR/windows-vm-connect.sh"

info() { printf '\033[1;34m==>\033[0m %s\n' "$1"; }
warn() { printf '\033[1;33mWARNING:\033[0m %s\n' "$1" >&2; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$1" >&2; exit 1; }

ask() {
    local reply
    read -rp "$1 [$2]: " reply
    echo "${reply:-$2}"
}

# --- 1. Dependencies -------------------------------------------------------
info "Checking dependencies"
declare -A PACKAGE=(
    [docker]=docker-ce [xfreerdp]=freerdp [zenity]=zenity
    [flock]=util-linux [notify-send]=libnotify [xrandr]=xrandr [xdg-open]=xdg-utils
)
missing=()
for cmd in "${!PACKAGE[@]}"; do
    command -v "$cmd" >/dev/null || missing+=("${PACKAGE[$cmd]}")
done
[ "${#missing[@]}" -eq 0 ] || die "Missing tools. Install them with: sudo dnf install ${missing[*]}"
docker compose version >/dev/null 2>&1 || die "The docker compose plugin is missing (sudo dnf install docker-compose-plugin)."

[ -e /dev/kvm ] || warn "/dev/kvm does not exist. Enable virtualization (VT-x/AMD-V) in the BIOS."
id -nG | grep -qw docker \
    || warn "$USER is not in the docker group. Run: sudo usermod -aG docker $USER  (then log out and in)"

# --- 2. .env ---------------------------------------------------------------
if [ -f "$REPO_DIR/.env" ]; then
    info "Using existing $REPO_DIR/.env"
else
    info "Creating $REPO_DIR/.env"
    ram=$(ask "RAM for Windows in GB" 8)
    cores=$(ask "CPU cores" "$(( $(nproc) / 2 ))")
    disk=$(ask "Disk size in GB" 64)
    user=$(ask "Windows username" "$USER")
    while :; do
        read -rsp "Windows password: " password; echo
        read -rsp "Repeat password: " password2; echo
        [ -n "$password" ] && [ "$password" = "$password2" ] && [[ "$password" != *"'"* ]] && break
        warn "Passwords are empty, do not match, or contain a single quote ('). Try again."
    done
    monitor=$(ask "RDP monitor (auto / workarea / monitor number)" auto)

    umask 077
    cat >"$REPO_DIR/.env" <<EOF
SELECTED_RAM=${ram}G
SELECTED_CORES=${cores}
SELECTED_DISK=${disk}G
USERNAME=${user}
PASSWORD='${password}'
RDP_HOST=127.0.0.1
RDP_PORT=3389
RDP_MONITOR=${monitor}
EOF
    umask 022
fi

# --- 3. Launcher -----------------------------------------------------------
info "Linking $LAUNCHER"
mkdir -p "$BIN_DIR"
chmod +x "$REPO_DIR/desktop/windows-vm-connect.sh"
ln -sfn "$REPO_DIR/desktop/windows-vm-connect.sh" "$LAUNCHER"

# --- 4. Desktop entry ------------------------------------------------------
info "Installing desktop entry in $APP_DIR"
mkdir -p "$APP_DIR"
sed "s|^Exec=.*|Exec=$LAUNCHER|" "$REPO_DIR/desktop/windows-vm-connect.desktop" \
    >"$APP_DIR/windows-vm-connect.desktop"
command -v update-desktop-database >/dev/null && update-desktop-database "$APP_DIR"

# --- 5. Docker image -------------------------------------------------------
info "Pulling the Docker image"
(cd "$REPO_DIR" && docker compose pull) || warn "Could not pull the image now. The first start will download it."

info "Done. Start \"Windows VM\" from the app grid."
if [ ! -f "$HOME/.windows/windows.boot" ]; then
    echo "    The first start installs Windows (30+ minutes). The launcher opens the"
    echo "    web viewer at http://127.0.0.1:8006 so you can follow the progress."
fi
echo "    Logs: ~/.local/state/windows-vm-connect.log"
