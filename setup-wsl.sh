#!/bin/bash
# Bootstrap an Arch (cachyOS) WSL box to parity with the old dev.ctec.internal
# container.
#
# Usage:  bash setup-wsl.sh [--dry-run] [--yes]
#         DRY_RUN=1 bash setup-wsl.sh
#         DRY_RUN=1 bash setup-wsl.sh --yes
#
#   --dry-run / DRY_RUN=1   Print every action that would be taken without
#                           changing the system (no installs, clones, writes).
#   --yes                  Skip the final confirmation prompt (useful in CI).
#
# Order matters: paru first (chezmoi's package script builds AUR packages),
# then chezmoi pulls the dotfiles and runs its own install scripts, then the
# bits chezmoi does not manage (repo clones, pipx, krew, flate).
set -euo pipefail

# --- argument parsing --------------------------------------------------------
DRY="${DRY_RUN:-0}"
ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    --yes|-y)  ASSUME_YES=1 ;;
    --help|-h)
      sed -n '1,24p' "$0"; exit 0 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

info() { printf '\033[0;32m>>>>> %s <<<<<\033[0m\n' "$*"; }
run()  { if [ "$DRY" = "1" ]; then printf '  [dry-run] %s\n' "$*"; else eval "$*"; fi; }

if ! command -v pacman >/dev/null; then
  if [ "$DRY" = "1" ]; then
    echo "WARNING: pacman not found — dry-run continuing anyway (commands will be printed, not executed)" >&2
  else
    echo "This script expects Arch Linux (cachyOS repos)." >&2
    exit 1
  fi
fi

if [ "$DRY" = "1" ]; then
  info "DRY RUN — no changes will be made"
else
  if [ "$ASSUME_YES" != "1" ]; then
    printf 'This will install packages, apply dotfiles, and clone repos on this machine. Continue? [y/N] '
    read -r reply
    case "$reply" in [yY]|[yY][eE][sS]) ;; *) echo "aborted"; exit 0 ;; esac
  fi
fi

# --- 1. paru (AUR helper) --------------------------------------------------
if ! command -v paru >/dev/null; then
  info "installing paru"
  run "sudo pacman -S --needed --noconfirm git base-devel"
  run "tmp=\$(mktemp -d); git clone --depth=1 https://github.com/Morganamilo/paru-bin.git \"\$tmp/paru-bin\"; (cd \"\$tmp/paru-bin\" && makepkg -si --needed --noconfirm); rm -rf \"\$tmp\""
fi

# --- 2. chezmoi ------------------------------------------------------------
if ! command -v chezmoi >/dev/null; then
  info "installing chezmoi"
  run "sudo pacman -S --noconfirm chezmoi"
fi

# --- 3. dotfiles: pre-seed data so `chezmoi init` runs unattended ----------
info "applying cbc02009/dotfiles"
run "mkdir -p \"\$HOME/.config/chezmoi\""
run "if [ ! -f \"\$HOME/.config/chezmoi/chezmoi.toml\" ]; then cat > \"\$HOME/.config/chezmoi/chezmoi.toml\" <<'EOF'
[data]
  headless = false
  kubernetes = true
  minimal = false
  coder = false

[git]
  autoAdd = true
  autoCommit = true
  autoPush = true
EOF
fi"
run "chezmoi init --apply cbc02009/dotfiles"

# --- 4. work + reference clones (re-creatable; not chezmoi-managed) --------
info "cloning repos"
run "mkdir -p \"\$HOME/git\""
clone() {
  local url=$1 dest=$2
  if [ -d "$dest/.git" ]; then
    echo "exists: $dest"
  else
    run "git clone \"$url\" \"$dest\""
  fi
}
clone git@github.com:cbc02009/k8s-home-ops.git        "$HOME/k8s-home-ops"
clone ssh://git@ssh.git.ctec.run/cbc02009/nas-ops.git  "$HOME/nas-ops"
clone https://github.com/bjw-s-labs/home-ops.git       "$HOME/git/bjws-home-ops"
clone https://github.com/ishioni/homelab-ops.git       "$HOME/git/ishioni-home-ops"
clone git@github.com:joryirving/home-ops.git           "$HOME/git/joryirving-home-ops"
clone https://github.com/onedr0p/home-ops.git          "$HOME/git/onedr0p-home-ops"
clone git@github.com:cbc02009/container-images.git    "$HOME/git/container-images"
clone git@github.com:cbc02009/dotfiles.git            "$HOME/git/dotfiles"

# --- 5. python: flux-local -------------------------------------------------
if ! command -v flux-local >/dev/null; then
  info "installing flux-local (pipx)"
  run "pipx install flux-local"
fi

# --- 6. krew plugins -------------------------------------------------------
export PATH="$HOME/.krew/bin:$HOME/.local/bin:$PATH"
if command -v kubectl >/dev/null; then
  info "installing krew plugins"
  run "kubectl krew update >/dev/null"
  for p in browse-pvc kopiur; do
    if ! kubectl krew list 2>/dev/null | grep -q "^$p"; then
      run "kubectl krew install \"$p\""
    fi
  done
fi

# --- 7. flate (flux validation CLI; CI uses home-operations/flate) ---------
if ! command -v flate >/dev/null; then
  info "installing flate"
  run "ver=\$(curl -fsSL https://api.github.com/repos/home-operations/flate/releases/latest | jq -r .tag_name); tmp=\$(mktemp -d); curl -fsSL \"https://github.com/home-operations/flate/releases/download/\${ver}/flate_\${ver#v}_linux_amd64.tar.gz\" -o \"\$tmp/flate.tar.gz\"; tar -xzf \"\$tmp/flate.tar.gz\" -C \"\$tmp\"; bin=\$(find \"\$tmp\" -type f -name flate | head -1); test -n \"\$bin\" || { echo 'flate binary not found' >&2; rm -rf \"\$tmp\"; exit 1; }; install -Dm755 \"\$bin\" \"\$HOME/.local/bin/flate\"; rm -rf \"\$tmp\""
fi

# --- 8. atuin background daemon (history sync to atuin.ctec.run) -----------
run "if [ \"$(stat -f -c %T /)\" = \"zfs\" ]; then systemctl --user enable --now atuin-daemon.service 2>/dev/null || echo 'note: could not enable atuin-daemon (systemd user session?)' >&2; fi"

info "done — open a new shell to pick up fish/starship/atuin"
