#!/usr/bin/env zsh
#
# bootstrap.zsh - set up a fresh Apple Silicon Mac from nothing.
#
#   curl -fsSL https://raw.githubusercontent.com/indexzero/dotfiles/main/install/bootstrap.zsh | zsh
#
# Runs, in order: Command Line Tools, Homebrew, a dev checkout of this repo,
# the installed clone + symlinks (scripts/dotty), every Brewfile set, mise
# and the runtimes, the per-tool installers, then Nix + the devenv machine
# (install/nix). Every step is idempotent, so re-running after a failure is
# the resume mechanism; a failed step prints the BOOTSTRAP_SKIP line to use.
#
# Knobs (environment):
#   DOTFILES_REF    branch to check out and to clone into the install dir.
#                   Default main. Set to a PR branch to test it in a VM:
#                     curl -fsSL .../<branch>/install/bootstrap.zsh | DOTFILES_REF=<branch> zsh
#   DOTFILES_HOME   dev checkout          (default ~/Git/indexzero/dotfiles)
#   DOTFILES_DIR    installed clone       (default ~/.local/share/dotfiles)
#   BOOTSTRAP_PROFILE  desktop or headless. headless omits the brew sets a
#                   machine without a display has no use for (terminal,
#                   desktop, databases; see install/brew.d/profiles) and the
#                   ghostty settings link. Recorded once in
#                   $XDG_CONFIG_HOME/dotfiles/profile; a re-run defaults to
#                   the recorded value, a blank machine to desktop.
#   BOOTSTRAP_SKIP  space-separated steps to skip (default "editors hammerspoon")
#   BOOTSTRAP_ONLY  space-separated steps to run, and nothing else
#
# The whole script is one function called on the last line. zsh then parses
# everything before running anything, so a child that reads stdin (sudo, gum,
# the go installer's upgrade prompt) cannot swallow the rest of the pipe.

bootstrap_main() {
  set -euo pipefail

  # ── config ──────────────────────────────────────────────────────────────────
  : "${DOTFILES_REF:=main}"
  : "${DOTFILES_HOME:=$HOME/Git/indexzero/dotfiles}"
  : "${DOTFILES_DIR:=$HOME/.local/share/dotfiles}"
  : "${DOTFILES_REMOTE:=https://github.com/indexzero/dotfiles.git}"
  : "${BOOTSTRAP_SKIP:=editors hammerspoon}"
  : "${BOOTSTRAP_ONLY:=}"
  export DOTFILES_HOME DOTFILES_DIR DOTFILES_REMOTE
  export DOTFILES_BRANCH="$DOTFILES_REF"   # scripts/dotty clones this branch

  # The same XDG layout dotfiles/.exports sets for interactive shells. Tools
  # configured during this run (brew trust, mise) write under these paths and
  # must agree with where the shell will look afterwards. .exports itself is
  # not sourced here: it reads unset variables and runs compinit.
  export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/Library/Application Support}"
  export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/Library/Caches}"
  export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/Library/Application Support}"
  export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/Library/Application Support}"

  # The profile is a property of the machine. Once recorded, a re-run keeps
  # it unless BOOTSTRAP_PROFILE says otherwise; only a blank machine defaults
  # to desktop.
  local profile_file="$XDG_CONFIG_HOME/dotfiles/profile"
  if [[ -z "${BOOTSTRAP_PROFILE:-}" && -r "$profile_file" ]]; then
    BOOTSTRAP_PROFILE="$(tr -d '[:space:]' < "$profile_file")"
  fi
  : "${BOOTSTRAP_PROFILE:=desktop}"

  local -a STEPS=(
    preflight clt homebrew checkout dotfiles brew mise runtimes git
    settings editors hammerspoon nix doctor
  )

  # ── output ──────────────────────────────────────────────────────────────────
  local BOLD=$'\e[1m' DIM=$'\e[2m' RED=$'\e[31m' YEL=$'\e[33m' GRN=$'\e[32m' RST=$'\e[0m'
  say()  { print -r -- "$*"; }
  hdr() { print -r -- "${BOLD}==> $*${RST}"; }
  note() { print -r -- "    ${DIM}$*${RST}"; }
  warn() { print -u2 -r -- "${YEL}bootstrap:${RST} $*"; }
  die()  { print -u2 -r -- "${RED}bootstrap:${RST} $*"; bootstrap_resume_hint 1; exit 1; }

  # Prompts (sudo, gum, read) need a terminal. Under `curl | zsh` stdin is the
  # pipe, so hand the children the tty instead.
  if [[ -r /dev/tty ]]; then exec </dev/tty; fi

  # ── activation ──────────────────────────────────────────────────────────────
  # What is already installed gets activated for this process on every run,
  # independent of which steps are skipped. A resume that skipped the
  # homebrew step once ran the Homebrew installer again because brew was
  # not on PATH. The install steps still activate what they just installed.
  activate_present() {
    if [[ -x /opt/homebrew/bin/brew ]]; then
      eval "$(/opt/homebrew/bin/brew shellenv)"
    fi
    export MISE_DATA_DIR="${MISE_DATA_DIR:-$HOME/.local/share/mise}"
    export MISE_STATE_DIR="${MISE_STATE_DIR:-$HOME/.local/state/mise}"
    if command -v mise >/dev/null 2>&1; then
      eval "$(mise activate zsh --shims)"
    fi
    export PATH="$HOME/.local/bin:$PATH"
    local daemon=/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
    if [[ -r "$daemon" ]]; then set +u; source "$daemon"; set -u; fi
  }

  # ── sudo ────────────────────────────────────────────────────────────────────
  # Several steps need root: softwareupdate, `git lfs install --system`, the
  # Nix installer. The Homebrew installer in non-interactive mode only checks
  # `sudo -n`, which passes only while a timestamp is already valid; on a
  # machine where the CLT step had nothing to do, it aborted with
  # "Insufficient permissions". Ask once, up front, and keep the timestamp
  # alive until this process exits.
  sudo_once() {
    say "sudo is needed for the Command Line Tools, git-lfs and Nix; asking once."
    sudo -v || die "sudo is required"
    ( while kill -0 "$$" 2>/dev/null; do sudo -n true 2>/dev/null; sleep 60; done ) &
  }

  # ── steps ───────────────────────────────────────────────────────────────────
  step_preflight() {
    [[ "$(uname -s)" == Darwin ]] || die "macOS only"
    [[ "$(uname -m)" == arm64 ]]  || die "Apple Silicon only (uname -m: $(uname -m))"
    [[ $EUID -ne 0 ]] || die "run as your user, not root; sudo is requested where needed"
    note "ref=$DOTFILES_REF  profile=$BOOTSTRAP_PROFILE  checkout=$DOTFILES_HOME  clone=$DOTFILES_DIR"
    case "$BOOTSTRAP_PROFILE" in desktop|headless) ;; *) die "BOOTSTRAP_PROFILE must be desktop or headless, not '$BOOTSTRAP_PROFILE'" ;; esac
    note "macOS $(sw_vers -productVersion)  $(uname -m)  user=$USER"
    [[ "$DOTFILES_REF" == main ]] || warn "DOTFILES_REF=$DOTFILES_REF: the clone will track that branch; 'dotty doctor clone' reports it until you re-clone from main"
  }

  # Command Line Tools give us git, make, and the SDK. The softwareupdate
  # route is non-interactive; xcode-select --install is the GUI fallback.
  step_clt() {
    if xcode-select -p >/dev/null 2>&1 && /usr/bin/git --version >/dev/null 2>&1; then
      note "present at $(xcode-select -p)"; return 0
    fi
    if xcode-select -p >/dev/null 2>&1; then
      # Developer dir exists but /usr/bin/git refuses: the Xcode license gate.
      # See gotchas/macos.md "/usr/bin/git and the Xcode license".
      die "/usr/bin/git refuses to run (Xcode license?). Fix: sudo xcodebuild -license accept, or sudo xcode-select --switch /Library/Developer/CommandLineTools"
    fi
    say "Installing Command Line Tools"
    # The flag file makes softwareupdate list the CLT package. The label line
    # looks like "* Label: Command Line Tools for Xcode 27.0-27.0" (a space
    # after Xcode, then the version twice); take the whole label, newest last.
    local flag=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress label
    touch "$flag"
    label="$(softwareupdate -l 2>&1 \
      | sed -n 's/^\* Label: \(Command Line Tools for Xcode.*\)$/\1/p' \
      | sort -V | tail -1 || true)"
    if [[ -n "$label" ]]; then
      say "softwareupdate -i \"$label\""
      sudo softwareupdate -i "$label" --verbose
    else
      # The dialog from xcode-select only appears in a window session for
      # this user. Over SSH there is none, so say what to do and poll.
      warn "softwareupdate listed no Command Line Tools package"
      xcode-select --install 2>/dev/null || true
      say "Waiting for the Command Line Tools. If no dialog appeared (SSH session),"
      say "open Terminal in the VM window and run: xcode-select --install"
      local waited=0
      until xcode-select -p >/dev/null 2>&1; do
        sleep 10; (( waited += 10 ))
        (( waited % 60 )) || note "still waiting (${waited}s); xcode-select --install in a window session, or sudo softwareupdate -i <label>"
      done
    fi
    rm -f "$flag"
    xcode-select -p >/dev/null 2>&1 || die "Command Line Tools still missing"
  }

  step_homebrew() {
    if [[ -x /opt/homebrew/bin/brew ]]; then
      note "present"
    else
      say "Installing Homebrew"
      NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    fi
    eval "$(/opt/homebrew/bin/brew shellenv)"
  }

  # The dev checkout: where edits are authored. Nothing in $HOME links here.
  step_checkout() {
    if [[ -d "$DOTFILES_HOME/.git" ]]; then
      note "present at $DOTFILES_HOME; fetching $DOTFILES_REF"
      git -C "$DOTFILES_HOME" fetch -q origin "$DOTFILES_REF"
      git -C "$DOTFILES_HOME" checkout -q "$DOTFILES_REF"
      git -C "$DOTFILES_HOME" merge -q --ff-only "origin/$DOTFILES_REF" || warn "$DOTFILES_HOME has diverged from origin/$DOTFILES_REF; leaving it"
    else
      say "Cloning $DOTFILES_REMOTE ($DOTFILES_REF) into $DOTFILES_HOME"
      mkdir -p "${DOTFILES_HOME:h}"
      git clone -q --branch "$DOTFILES_REF" "$DOTFILES_REMOTE" "$DOTFILES_HOME"
    fi
  }

  # The installed clone + symlinks. This is install/setup.sh minus the
  # `source ~/.zshrc`, which a non-interactive script has no business doing;
  # the shell at the end of this run does that. .zshrc bootstraps zim itself
  # (downloads zimfw.zsh and builds init.zsh), so the separate zim installer
  # the README used to ask for is not needed.
  step_dotfiles() {
    mkdir -p "$HOME/.backup"
    # By path: ~/.scripts is one of the links this step is about to make.
    zsh "$DOTFILES_HOME/scripts/dotty" install
    # On a re-run the clone already exists; fast-forward it so fixes pushed
    # to DOTFILES_REF reach the clone, not just the checkout.
    # --keep: a re-run meets edits the first run made in the clone (the
    # generated devenv.lock, installer appends). Pull around them; status 3
    # means git would not, and nothing was lost.
    zsh "$DOTFILES_HOME/scripts/dotty" pull --keep || {
      (( $? == 3 )) || die "dotty pull failed"
      warn "the clone was not updated; see 'dotty status' after this run"
    }
    [[ -L "$HOME/.zshrc" ]] || die "dotty install did not link ~/.zshrc"
    # Record the profile once; install/brew and dotty doctor read it from here on.
    mkdir -p "$XDG_CONFIG_HOME/dotfiles"
    print -r -- "$BOOTSTRAP_PROFILE" > "$XDG_CONFIG_HOME/dotfiles/profile"
    note "profile $BOOTSTRAP_PROFILE recorded in $XDG_CONFIG_HOME/dotfiles/profile"
  }

  # install/brew reads the recorded profile and omits its headed sets.
  step_brew() {
    zsh "$DOTFILES_HOME/install/brew"
  }

  # Links settings/mise from the clone, installs the runtimes in
  # settings/mise/config.toml (node, python, go, bun, deno, rust). Everything
  # after this step needs those on PATH, so activate shims for this process.
  step_mise() {
    zsh "$DOTFILES_HOME/install/mise"
    export MISE_DATA_DIR="${MISE_DATA_DIR:-$HOME/.local/share/mise}"
    export MISE_STATE_DIR="${MISE_STATE_DIR:-$HOME/.local/state/mise}"
    eval "$(mise activate zsh --shims)"
    export PATH="$HOME/.local/bin:$PATH"
  }

  # Per-ecosystem global tool sets. Each is a runner over a durable list
  # (npm.d/, GO_TOOLS, cargo.d/) and skips what is already installed.
  step_runtimes() {
    zsh "$DOTFILES_HOME/install/npm"
    zsh "$DOTFILES_HOME/install/go"
    zsh "$DOTFILES_HOME/install/cargo"
    zsh "$DOTFILES_HOME/install/gh"
    zsh "$DOTFILES_HOME/install/python"
  }

  # git-lfs, user and system (sudo).
  step_git() {
    zsh "$DOTFILES_HOME/install/git"
  }

  # Each links a settings/ directory from the clone, or installs a tool that
  # keeps its config elsewhere (atuin).
  step_settings() {
    local s
    for s in starship worktrunk vale ssh; do
      zsh "$DOTFILES_HOME/install/$s"
    done
    # ghostty is a terminal: headed only.
    if [[ "$BOOTSTRAP_PROFILE" == headless ]]; then
      note "ghostty settings skipped (headless)"
    else
      zsh "$DOTFILES_HOME/install/ghostty"
    fi
    bash "$DOTFILES_HOME/install/atuin"
  }

  # Skipped by default: hardcodes a Sublime Text path and a sudo ln.
  step_editors() {
    zsh "$DOTFILES_HOME/install/editors"
  }

  # Skipped by default: wants Hammerspoon.app and accessibility permissions.
  step_hammerspoon() {
    zsh "$DOTFILES_HOME/install/hammerspoon"
  }

  # Nix via the Determinate installer (multi-user daemon, APFS volume, survives
  # macOS updates), then the devenv machine from the installed clone. See
  # workstation/README.md. devenv.lock is generated into the clone's
  # workstation/ on first deploy; carry it back with `dotty ingest`.
  step_nix() {
    if command -v nix >/dev/null 2>&1 || [[ -x /nix/var/nix/profiles/default/bin/nix ]]; then
      note "nix present"
    else
      say "Installing Nix (Determinate installer)"
      curl -fsSL https://install.determinate.systems/nix | sh -s -- install --no-confirm
    fi
    local daemon=/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
    [[ -r "$daemon" ]] && { set +u; source "$daemon"; set -u; }
    command -v nix >/dev/null 2>&1 || die "nix installed but not on PATH; open a new shell and re-run with BOOTSTRAP_ONLY=nix"
    if [[ ! -d "$DOTFILES_DIR/workstation" ]]; then
      warn "no workstation/ in the clone ($DOTFILES_REF); skipping the devenv machine"
      return 0
    fi
    zsh "$DOTFILES_HOME/install/nix" --yes
  }

  step_doctor() {
    local dotty="$DOTFILES_DIR/scripts/dotty"
    if [[ -x "$dotty" ]]; then
      zsh "$dotty" doctor || warn "dotty doctor reports drift (see above)"
    fi
    print
    hdr "Done. Next, by hand:"
    note "exec zsh -l   # this shell predates the links; the commands below need the new PATH"
    note "open a new terminal: zim builds its modules on the first .zshrc"
    note "restore the gitignored private files: dotfiles/.private, dotfiles/.ssh, .gitconfig-git*"
    note "git config --show-origin --get user.email   # confirm the identity include"
    note "dotty status                                 # clone on $DOTFILES_REF, links healthy"
    note "dotty ingest                                 # devenv.lock and any installer edits, back to $DOTFILES_HOME"
    [[ "$DOTFILES_REF" == main ]] || note "DOTFILES_DIR=$DOTFILES_DIR tracks $DOTFILES_REF; re-run 'dotty clone' from main after it merges"
  }

  # ── runner ──────────────────────────────────────────────────────────────────
  # Steps run as plain commands, never inside `if !` or `||`: zsh turns
  # ERR_EXIT off for a function called from a condition, and a failing
  # installer would then slide into the next line. A failure trips the ZERR
  # trap (top level), which prints how to resume, and then exits the shell.
  local -a skip=(${=BOOTSTRAP_SKIP}) only=(${=BOOTSTRAP_ONLY})
  local s t0
  # BOOTSTRAP_SKIP and BOOTSTRAP_ONLY name steps, not brew sets or profiles;
  # an unknown name is a mistake, not a no-op.
  for s in $skip $only; do
    (( ${STEPS[(I)$s]} )) || die "'$s' is not a step. Steps: ${STEPS[*]}. Brew sets are chosen by BOOTSTRAP_PROFILE."
  done
  activate_present
  sudo_once
  for s in $STEPS; do
    # (I) yields an index, 0 when absent; (r) yields an empty match, which
    # set -u reports as an unset parameter.
    if (( ${#only} )) && (( ! ${only[(I)$s]} )); then continue; fi
    if (( ${skip[(I)$s]} )); then hdr "$s ${DIM}(skipped)${RST}"; continue; fi
    hdr "$s"
    t0=$SECONDS
    BOOTSTRAP_STEP="$s"
    "step_$s"
    BOOTSTRAP_STEP=''
    note "$s ok ($((SECONDS - t0))s)"
    BOOTSTRAP_FINISHED+=("$s")
  done

  print
  hdr "${GRN}bootstrap complete${RST}"
  note "exec zsh -l   # or open a new terminal"
}

# An ERR_EXIT exit in zsh runs no EXIT trap, but ZERR fires first, on the
# failing command itself. It stays quiet for handled failures: conditions,
# `|| true`, `cond && { }`, loop tests. Defined at top level, with the state
# it reads, so it is in place before bootstrap_main starts.
typeset -g  BOOTSTRAP_STEP=''
typeset -ga BOOTSTRAP_FINISHED=()
# Cheap steps that also carry fixes (checkout fetches, dotfiles pulls the
# clone) are never offered as skips: a resume after a fix must re-run them.
typeset -ga BOOTSTRAP_REFRESH=(preflight checkout dotfiles)
bootstrap_resume_hint() {
  local rc="$1"
  [[ -n "$BOOTSTRAP_STEP" ]] || return 0
  local -a done_skippable=(${BOOTSTRAP_FINISHED:|BOOTSTRAP_REFRESH})
  local skips="${done_skippable[*]} ${BOOTSTRAP_SKIP:-}"
  skips="${${skips## }%% }"
  print -u2 -r -- ""
  print -u2 -r -- "bootstrap: step '$BOOTSTRAP_STEP' failed (exit $rc). Fix it, then resume with:"
  print -u2 -r -- "  BOOTSTRAP_SKIP='$skips' BOOTSTRAP_PROFILE=${BOOTSTRAP_PROFILE:-desktop} DOTFILES_REF=${DOTFILES_REF:-main} zsh ${DOTFILES_HOME:-$HOME/Git/indexzero/dotfiles}/install/bootstrap.zsh"
}
TRAPZERR() { bootstrap_resume_hint $?; }

bootstrap_main "$@"
