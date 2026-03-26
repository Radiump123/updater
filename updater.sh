#!/bin/bash
# update-all.sh
# Universal system and application updater script
# Supports: Debian/Ubuntu (apt), Fedora (dnf), Arch (pacman), openSUSE (zypper)
#          App stores: Snap, Flatpak
# Usage: ./update-all.sh [--dry-run] [--quiet]
#   --dry-run : Show what would be done without executing updates
#   --quiet   : Suppress non-error terminal output (logs still written)

set -euo pipefail

# --- Configuration ---
LOG_DIR="${HOME}/.cache/update-all"
LOG_FILE="${LOG_DIR}/update-all-$(date +%Y%m%d-%H%M%S).log"
# Ensure log directory exists
mkdir -p "$LOG_DIR"

# Colors for terminal output (disabled in quiet mode or non-TTY)
if [[ -t 1 && "${QUIET:-}" != "1" ]]; then
  RED='\033[0;31m'
  GREEN='\033[0;32m'
  YELLOW='\033[1;33m'
  BLUE='\033[0;34m'
  NC='\033[0m' # No Color
else
  RED=''
  GREEN=''
  YELLOW=''
  BLUE=''
  NC=''
fi

# --- Logging function ---
log() {
  local level="$1"
  shift
  local msg="$*"
  local timestamp
  timestamp=$(date '+%Y-%m-%d %H:%M:%S')

  # Log to file
  echo "[$timestamp] [$level] $msg" >> "$LOG_FILE"

  # Print to terminal unless quiet or error level (we print errors in RED)
  if [[ -t 1 && "${QUIET:-}" != "1" && "$level" != "ERROR" ]]; then
    case "$level" in
      ACTION)  echo -e "${BLUE}[ACTION]${NC} $msg" ;;
      SUCCESS) echo -e "${GREEN}[SUCCESS]${NC} $msg" ;;
      WARNING) echo -e "${YELLOW}[WARNING]${NC} $msg" ;;
      INFO)    echo -e "${YELLOW}[INFO]${NC} $msg" ;;
    esac
  elif [[ "$level" == "ERROR" ]]; then
    echo -e "${RED}[ERROR]${NC} $msg" >&2
  fi
}

# --- Dry-run handler ---
DRY_RUN=false
if [[ "${1:-}" == "--dry-run" ]]; then
  DRY_RUN=true
  shift
  log "INFO" "Dry-run mode enabled — no commands will be executed"
fi

QUIET=false
if [[ "${1:-}" == "--quiet" ]]; then
  QUIET=true
  # Suppress terminal color output
  RED='' GREEN='' YELLOW='' BLUE='' NC=''
  shift
fi

# --- Helper functions ---

# Check if command exists
have_command() {
  command -v "$1" >/dev/null 2>&1
}

# Run command (if not dry-run)
safe_run() {
  local cmd=("$@")
  if [[ "$DRY_RUN" == "true" ]]; then
    log "ACTION" "Would execute: ${cmd[*]}"
  else
    log "ACTION" "Executing: ${cmd[*]}"
    if ! "${cmd[@]}"; then
      log "ERROR" "Command failed: ${cmd[*]}"
      return 1
    fi
  fi
}

# Detect Linux distribution
detect_dist() {
  if [[ -f /etc/os-release ]]; then
    source /etc/os-release
    echo "$ID"
  elif have_command lsb_release; then
    lsb_release -si
  else
    echo "unknown"
  fi
}

# --- Update functions ---

update_apt() {
  local pkgs=("apt" "apt-get")
  local found=""
  for p in "${pkgs[@]}"; do
    if have_command "$p"; then
      found="$p"
      break
    fi
  done

  if [[ -z "$found" ]]; then
    log "WARNING" "apt package manager not found"
    return 0
  fi

  log "INFO" "Updating via APT-based system"

  safe_run "$found" update -qq
  safe_run "$found" upgrade -y -o DPkg::Options::="--force-confold"
  safe_run "$found" autoremove -y
}

update_dnf() {
  if ! have_command dnf; then
    log "WARNING" "dnf not found"
    return 0
  fi

  log "INFO" "Updating via DNF (Fedora/RHEL-based)"

  safe_run dnf check-update -q || true  # Check for updates first (non-fatal)
  safe_run dnf upgrade -y
  safe_run dnf autoremove -y
}

update_pacman() {
  if ! have_command pacman; then
    log "WARNING" "pacman not found"
    return 0
  fi

  log "INFO" "Updating via pacman (Arch-based)"

  safe_run pacman -Syu --noconfirm --quiet
}

update_zypper() {
  if ! have_command zypper; then
    log "WARNING" "zypper not found"
    return 0
  fi

  log "INFO" "Updating via zypper (openSUSE)"

  safe_run zypper --non-interactive refresh
  safe_run zypper --non-interactive update --auto-agree-with-licenses
}

update_snaps() {
  if ! have_command snap; then
    log "INFO" "snap command not found — skipping snap updates"
    return 0
  fi

  log "INFO" "Updating snaps"

  if [[ "$DRY_RUN" == "true" ]]; then
    log "ACTION" "Would run: snap list --all"
    log "ACTION" "Would run: snap refresh"
  else
    # List snaps for logging/debugging
    snap list --all &>/dev/null || true
    if ! snap refresh; then
      log "WARNING" "Snap refresh returned non-zero — some snaps may have been skipped"
    fi
  fi
}

update_flatpaks() {
  if ! have_command flatpak; then
    log "INFO" "flatpak command not found — skipping flatpak updates"
    return 0
  fi

  log "INFO" "Updating Flatpak apps"

  if [[ "$DRY_RUN" == "true" ]]; then
    log "ACTION" "Would run: flatpak update"
  else
    # Try to auto-install missing runtimes if needed
    if ! flatpak update --assumeno; then
      log "WARNING" "Flatpak update had issues — attempting with --assumeyes"
      if ! flatpak update -y; then
        log "ERROR" "Flatpak update failed"
        return 1
      fi
    fi
  fi
}

# --- Main execution ---

log "INFO" "Starting system update"
log "INFO" "Detected distribution: $(detect_dist)"

# --- Distribution-specific updates ---
case "$(detect_dist)" in
  debian|ubuntu|pop|linuxmint|elementary)
    update_apt
    ;;
  fedora)
    update_dnf
    ;;
  arch|manjaro|artix)
    update_pacman
    ;;
  opensuse|suse)
    update_zypper
    ;;
  *)
    log "WARNING" "Distribution '$(detect_dist)' not explicitly supported"
    log "INFO" "Attempting generic APT or DNF fallback"
    # Try common package managers in order
    if have_command apt; then
      update_apt
    elif have_command dnf; then
      update_dnf
    elif have_command pacman; then
      update_pacman
    elif have_command zypper; then
      update_zypper
    else
      log "ERROR" "No suitable package manager found — aborting"
      exit 1
    fi
    ;;
esac

# --- App store updates (universal) ---
update_snaps || true
update_flatpaks || true

log "SUCCESS" "Update process completed successfully"

# Log summary
if [[ "$DRY_RUN" == "true" ]]; then
  log "INFO" "Dry run complete. No changes were made to the system."
else
  log "INFO" "Log file saved to: $LOG_FILE"
fi

exit 0
