#!/bin/bash
# Bootstrap an Arch (cachyOS) WSL box to parity with the old dev.ctec.internal
# container. Run interactively:  bash setup-wsl.sh
#
# Order matters: paru first (chezmoi's package script builds AUR packages),
# then chezmoi pulls the dotfiles and runs its own install scripts, then the
# bits chezmoi does not manage (repo clones, pipx, krew, flate).
set -euo pipefail

info() { printf '\033[0;32m>>>>> %s <<<<<\033[0m\n' "$*"; }

if ! command -v pacman >/dev/null; then
  echo "This script expects Arch Linux (cachyOS repos)." >&2
  exit 1
fi

# --- 1. paru (AUR helper) --------------------------------------------------
if ! command -v paru >/dev/null; then
  info "installing paru"
  sudo pacman -S --needed --noconfirm git base-devel
  tmp=$(mktemp -d)
  git clone --depth=1 https://github.com/Morganamilo/paru-bin.git "$tmp/paru-bin"
  (cd "$tmp/paru-bin" && makepkg -si --needed --noconfirm)
  rm -rf "$tmp"
fi

# --- 2. chezmoi ------------------------------------------------------------
if ! command -v chezmoi >/dev/null; then
  info "installing chezmoi"
  sudo pacman -S --noconfirm chezmoi
fi

# --- 3. dotfiles: pre-seed data so `chezmoi init` runs unattended ----------
# (the config template prompts for these four keys on a fresh machine; writing
#  them up front makes the whole bootstrap non-interactive)
info "applying cbc02009/dotfiles"
mkdir -p "$HOME/.config/chezmoi"
if [ ! -f "$HOME/.config/chezmoi/chezmoi.toml" ]; then
  cat > "$HOME/.config/chezmoi/chezmoi.toml" <<'EOF'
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
fi
chezmoi init --apply cbc02009/dotfiles

# --- 4. work + reference clones (re-creatable; not chezmoi-managed) --------
info "cloning repos"
mkdir -p "$HOME/git"
clone() {
  local url=$1 dest=$2
  if [ -d "$dest/.git" ]; then
    echo "exists: $dest"
  else
    git clone "$url" "$dest"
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
  pipx install flux-local
fi

# --- 6. krew plugins -------------------------------------------------------
export PATH="$HOME/.krew/bin:$HOME/.local/bin:$PATH"
if command -v kubectl >/dev/null; then
  info "installing krew plugins"
  kubectl krew update >/dev/null
  for p in browse-pvc kopiur; do
    if ! kubectl krew list 2>/dev/null | grep -q "^$p"; then
      kubectl krew install "$p"
    fi
  done
fi

# --- 7. flate (flux validation CLI; CI uses home-operations/flate) ---------
if ! command -v flate >/dev/null; then
  info "installing flate"
  ver=$(curl -fsSL https://api.github.com/repos/home-operations/flate/releases/latest | jq -r .tag_name)
  tmp=$(mktemp -d)
  curl -fsSL "https://github.com/home-operations/flate/releases/download/${ver}/flate_${ver#v}_linux_amd64.tar.gz" -o "$tmp/flate.tar.gz"
  tar -xzf "$tmp/flate.tar.gz" -C "$tmp"
  bin=$(find "$tmp" -type f -name flate | head -1)
  if [ -z "$bin" ]; then
    echo "flate binary not found in release ${ver}" >&2
    rm -rf "$tmp"
    exit 1
  fi
  install -Dm755 "$bin" "$HOME/.local/bin/flate"
  rm -rf "$tmp"
fi

# --- 8. atuin background daemon (history sync to atuin.ctec.run) -----------
systemctl --user enable --now atuin-daemon.service 2>/dev/null \
  || echo "note: could not enable atuin-daemon (systemd user session?)" >&2

info "done — open a new shell to pick up fish/starship/atuin"
