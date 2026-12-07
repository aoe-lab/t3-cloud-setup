#!/usr/bin/env bash
# t3-cloud-setup.sh - set up T3 Code as a private cloud dev environment:
# a dedicated, non-sudo AI user running T3 as a persistent systemd user service.
#
# Run it AS the AI user, never as root and never with sudo. An administrator creates the
# user first (README: "Quick start"), then: sudo -iu NAME, and:
#   bash t3-cloud-setup.sh [options]     (see --help; try --dry-run first)
# Undo (as the AI user, no sudo): sudo -iu NAME bash -s -- --uninstall < t3-cloud-setup.sh
# Project, issues, docs: https://github.com/aoe-lab/t3-cloud-setup
#
# Memory-protection drop-ins mirror T3 Code 0.1.14
# (apps/server/src/cloud/serviceProtection.ts). Re-check them when T3 updates.
set -euo pipefail

# ---------------------------------------------------------------- defaults
AGENTS=()
LAN=0
CONNECT=0
PROTECT=1
PROTECT_SSHD=1
DRY_RUN=0
PORT=""
COLOR=auto             # auto | always | never
QUIET=0
UNINSTALL=0
INSTALL_ONLY=()        # install-only options given (rejected with --uninstall)
VERBOSE=0
NODE_MAJOR=26          # Node.js LTS line to fetch when a needed agent requires Node
NODE_READY=0
KNOWN_AGENTS="claude codex pi antigravity grok opencode kiro muse fx"

# The AI user is whoever runs the script.
AI_USER=$(id -un)
AI_UID=$(id -u)
AI_HOME=${HOME:-}
REMOTE_UNITS=()
SUMMARY_MEMORY="not checked"
SUMMARY_SUDO="not checked"
LINGER_OK=0            # 1 once linger is confirmed
SYSTEM_PROTECT=none    # none (--no-protect) | pending (admin must run the block) | finished
SSH_KEYS=missing       # ok | missing
AGENTS_OK=()
AGENTS_FAILED=()
SUMMARY_ACCESS="local only (use SSH from your Mac)"

PROTECT_FILE="90-t3code-protect.conf"
SYSTEM_UNIT_DIR="/etc/systemd/system"
PATH_MARKER="# t3-cloud-setup: add ~/.local/bin to PATH"

# ---------------------------------------------------------------- logging
# Colors are plain ANSI escapes (no tput/terminfo, so nothing can fail under set -e).
# stdout and stderr are judged separately: O_* for stdout, E_* for stderr.
O_RESET="" O_BOLD="" O_DIM="" O_GREEN="" O_YELLOW="" O_BLUE="" O_CYAN=""
E_RESET="" E_RED="" E_YELLOW="" E_CYAN=""

init_colors() {
  local out=0 err=0
  O_RESET="" O_BOLD="" O_DIM="" O_GREEN="" O_YELLOW="" O_BLUE="" O_CYAN=""
  E_RESET="" E_RED="" E_YELLOW="" E_CYAN=""
  case "$COLOR" in
    always) out=1; err=1 ;;
    never) ;;
    *)  # auto: honour NO_COLOR (https://no-color.org) and dumb terminals
      if [ -z "${NO_COLOR:-}" ] && [ -n "${TERM:-}" ] && [ "${TERM:-}" != dumb ]; then
        if [ -t 1 ]; then out=1; fi
        if [ -t 2 ]; then err=1; fi
      fi ;;
  esac
  if [ "$out" = 1 ]; then
    O_RESET=$'\033[0m' O_BOLD=$'\033[1m' O_DIM=$'\033[2m'
    O_GREEN=$'\033[32m' O_YELLOW=$'\033[33m' O_BLUE=$'\033[34m' O_CYAN=$'\033[36m'
  fi
  if [ "$err" = 1 ]; then
    E_RESET=$'\033[0m' E_RED=$'\033[31m' E_YELLOW=$'\033[33m' E_CYAN=$'\033[36m'
  fi
}
init_colors

# Levels: log (step title), info, ok, warn, die, plus cmd_echo/plan for command lines.
# --quiet hides info and ok; titles, warnings, errors and the summary always print.
log()  { printf '\n%s==> %s%s\n' "${O_BOLD}${O_BLUE}" "$*" "$O_RESET"; }
info() { if [ "$QUIET" = 1 ]; then return 0; fi; printf '    %s\n' "$*"; }
ok()   { if [ "$QUIET" = 1 ]; then return 0; fi; printf '    %sOK:%s %s\n' "$O_GREEN" "$O_RESET" "$*"; }
warn() { printf '%sWARN:%s %s\n' "$E_YELLOW" "$E_RESET" "$*" >&2; }
die()  { printf '%sERROR:%s %s\n' "$E_RED" "$E_RESET" "$*" >&2; exit 1; }
# A command that is about to run (--verbose) or would run (--dry-run).
cmd_echo() { printf '%s+ %s%s\n' "$O_CYAN" "$*" "$O_RESET"; }
# paint COLOR TEXT: TEXT in COLOR (plain when COLOR is empty).
paint() { if [ -n "$1" ]; then printf '%s%s%s' "$1" "$2" "$O_RESET"; else printf '%s' "$2"; fi; }
# --verbose echo of a command about to run: stderr, so $(...) captures stay clean.
vcmd() { printf '%s+ %s%s\n' "$E_CYAN" "$*" "$E_RESET" >&2; }
# A continuation line of a dry-run plan.
plan() { printf '%s    %s%s\n' "$O_DIM" "$*" "$O_RESET"; }

usage() {
  cat <<'EOT'
Usage: bash t3-cloud-setup.sh [options]

Run as the AI user (a normal user with no sudo that an administrator created first),
never as root and never with sudo. See the README "Quick start".
Sets up T3 Code as a persistent systemd user service for that user.

Options:
  --agents LIST                Install AI coding agents for the AI user (login is never done).
                               LIST is comma-separated, or "none" (default: none). Names are the
                               T3 Code providers: claude, codex, pi, antigravity (agy), grok,
                               opencode, kiro (kiro-cli), muse, fx
  --claude                     Same as --agents claude
  --lan                        Run "t3 up --lan" (LAN/tailnet access, pairing code is the only lock)
  --connect                    Run "t3 up --connect" interactively (T3 Connect; needs a tty)
  --no-protect                 Skip memory protection (neither the user part nor the admin commands)
  --no-protect-sshd            Protect the AI user's services only, not sshd/tailscaled
  --port N                     Port for this T3 service (default: T3's own, 3773). Use another
                               port when a second T3 user runs on the same machine
  --uninstall, --undo          Run as the AI user, without sudo:
                               sudo -iu NAME bash -s -- --uninstall < t3-cloud-setup.sh
                               Stops and removes the T3 user service. Keeps the T3 program,
                               agents, Node.js, memory protection and the user itself
  --dry-run                    Print commands and file contents; change nothing
  --quiet                      Print only step titles, warnings, errors and the summary
  --verbose                    Also print every command before it runs (like --dry-run's "+" lines)
  --no-color                   No colors (also: NO_COLOR=1 in the environment)
  --color=always               Colors even when output is not a terminal (CI logs)
  --help, -h                   Show this help

The script refuses to run as root, and refuses a user that can use sudo.
It needs lingering for the user (admin: sudo loginctl enable-linger NAME) and prints
the admin commands it cannot run itself (system memory protection, SSH keys).
Default access is local only: connect from your Mac over SSH.
Try "bash t3-cloud-setup.sh --dry-run" first: it prints the plan and changes nothing.

Project and docs: https://github.com/aoe-lab/t3-cloud-setup
Issues:           https://github.com/aoe-lab/t3-cloud-setup/issues
EOT
}

# ---------------------------------------------------------------- arguments
# add_agents LIST: validate a comma-separated list and append to AGENTS (no duplicates).
add_agents() {
  local item a
  local IFS=,
  for item in $1; do
    case "$item" in
      none|"") continue ;;
      gemini) die "Agent 'gemini': Gemini CLI is not a T3 Code provider. Google's agent in T3 is 'antigravity'. Supported: $KNOWN_AGENTS" ;;
      claude|codex|pi|antigravity|grok|opencode|kiro|muse|fx) ;;
      *) die "Unknown agent: $item (supported: $KNOWN_AGENTS, none)" ;;
    esac
    for a in ${AGENTS[@]+"${AGENTS[@]}"}; do [ "$a" != "$item" ] || continue 2; done
    AGENTS+=("$item")
  done
}

need_value() { [ "$2" -ge 2 ] || die "Option $1 needs a value"; }

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --user|--user=*|--authorized-keys-from|--authorized-keys-from=*|--no-copy-keys)
        die "$1 was removed: run the script as the AI user itself (see the README Quick start)" ;;
      --agents)               INSTALL_ONLY+=("--agents"); need_value "$1" $#; add_agents "$2"; shift 2 ;;
      --agents=*)             INSTALL_ONLY+=("--agents"); add_agents "${1#*=}"; shift ;;
      --claude)               INSTALL_ONLY+=("--claude"); add_agents claude; shift ;;
      --lan)                  INSTALL_ONLY+=("--lan"); LAN=1; shift ;;
      --connect)              INSTALL_ONLY+=("--connect"); CONNECT=1; shift ;;
      --no-protect)           INSTALL_ONLY+=("--no-protect"); PROTECT=0; shift ;;
      --no-protect-sshd)      INSTALL_ONLY+=("--no-protect-sshd"); PROTECT_SSHD=0; shift ;;
      --port)                 INSTALL_ONLY+=("--port"); need_value "$1" $#; PORT=$2; shift 2 ;;
      --port=*)               INSTALL_ONLY+=("--port"); PORT=${1#*=}; shift ;;
      --dry-run)              DRY_RUN=1; shift ;;
      --uninstall|--undo)     UNINSTALL=1; shift ;;
      --quiet)                QUIET=1; shift ;;
      --verbose)              VERBOSE=1; shift ;;
      --no-color)             COLOR=never; shift ;;
      --color=always)         COLOR=always; shift ;;
      --help|-h)              usage; exit 0 ;;
      *)                      usage >&2; die "Unknown option: $1" ;;
    esac
  done
  [ "$QUIET" = 0 ] || [ "$VERBOSE" = 0 ] || die "--quiet and --verbose cannot be used together"
  init_colors
  if [ "$UNINSTALL" = 1 ] && [ ${#INSTALL_ONLY[@]} -gt 0 ]; then
    die "Install-only options cannot be combined with --uninstall: ${INSTALL_ONLY[*]}"
  fi
  [ -z "$PORT" ] || { [[ $PORT =~ ^[0-9]{4,5}$ ]] && [ "$PORT" -ge 1024 ] && [ "$PORT" -le 65535 ]; } \
    || die "Invalid port: $PORT (use 1024-65535)"
}

# ---------------------------------------------------------------- helpers
# Run a command, or just print it in dry-run mode.
run() {
  if [ "$DRY_RUN" = 1 ]; then cmd_echo "$*"; elif [ "$VERBOSE" = 1 ]; then vcmd "$*"; fi
  if [ "$DRY_RUN" != 1 ]; then "$@"; fi
}

# True when this is a dry run on a machine that cannot answer the Linux/systemd checks.
dry_off_linux() { [ "$DRY_RUN" = 1 ] && [ "$(uname -s)" != Linux ]; }

# A failed safety check: stop, or only warn in a dry run (so the plan still prints).
soft_die() {
  if [ "$DRY_RUN" = 1 ]; then warn "$* (a real run would stop here)"; else die "$*"; fi
}

# Run a shell snippet from $HOME (~/.local/bin is on PATH, see main).
run_sh() {
  if [ "$DRY_RUN" = 1 ]; then cmd_echo "$1"; elif [ "$VERBOSE" = 1 ]; then vcmd "$1"; fi
  if [ "$DRY_RUN" = 1 ]; then return 0; fi
  local cmd=(bash -c "cd \"\$HOME\" && $1")
  if [ "${DETACH:-0}" = 1 ] && command -v setsid >/dev/null 2>&1; then
    run_detached "${cmd[@]}"
  else
    "${cmd[@]}"
  fi
}

# run_detached CMD...: run CMD in its own session (no controlling terminal), in the background.
# Ctrl+C on the terminal never reaches a separate session, so forward INT/TERM to the
# child's whole process group ourselves; otherwise the script could not be stopped.
run_detached() {
  local pid rc=0
  setsid "$@" &
  pid=$!
  # shellcheck disable=SC2064  # expand $pid now
  trap "stop_detached $pid" INT TERM
  wait "$pid" || rc=$?
  trap - INT TERM
  return "$rc"
}

stop_detached() {
  local pid=$1 i
  printf '\n' >&2
  warn "Interrupted: stopping the running installer (process group $pid)"
  kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
  for i in 1 2 3 4 5; do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  kill -KILL -- "-$pid" 2>/dev/null || true
  die "Stopped by user"
}


# run_sh for third-party installers: never interactive. No controlling terminal (setsid, so
# scripts cannot open /dev/tty to ask "Start X now?"), stdin from /dev/null, and the
# installers' own switches: CODEX_NON_INTERACTIVE (openai/codex install.sh --help), CI=1.
run_batch() {
  DETACH=1 run_sh "export CODEX_NON_INTERACTIVE=1 CI=1; $1" </dev/null
}

# run_sh, but never fails the script; prints output (used for read-only checks).
run_try() { run_sh "$1" || true; }

# shellcheck disable=SC2001  # per-line prefix, not a plain substitution
show_content() { sed "s/^/${O_DIM}    | /;s/\$/${O_RESET}/" <<<"$1"; }

# write_user_file PATH CONTENT: write a file in the AI user's own home.
write_user_file() {
  local path=$1 content=$2
  if [ "$DRY_RUN" = 1 ]; then
    cmd_echo "write $path"; show_content "$content"; return 0
  fi
  if [ "$VERBOSE" = 1 ]; then vcmd "write $path"; fi
  mkdir -p "$(dirname "$path")"
  printf '%s\n' "$content" >"$path"
}

# ---------------------------------------------------------------- step 1
step_preflight() {
  log "Step 1: preflight checks"
  local os; os=$(uname -s)
  if [ "$os" != Linux ]; then
    [ "$DRY_RUN" = 1 ] || die "This script only supports Linux (found $os)"
    warn "Not Linux ($os): printing the plan only"
  fi
  if [ "$DRY_RUN" != 1 ]; then
    { [ -n "$AI_HOME" ] && [ -d "$AI_HOME" ]; } || die "Home directory not found (HOME=$AI_HOME)"
    [ -d /run/systemd/system ] || die "systemd is required (not running as PID 1)"
    command -v systemctl >/dev/null || die "systemctl not found"
    command -v curl >/dev/null || die "curl not found"
    command -v tar >/dev/null || die "tar not found"
    command -v sha256sum >/dev/null || command -v shasum >/dev/null \
      || die "sha256sum or shasum not found"
    if agent_selected_node; then command -v xz >/dev/null || warn "xz not found: installing Node.js (needed by pi, grok, opencode) will fail unless Node.js 22.19+ and npm already exist"; fi
  fi
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    info "Distribution: $(. /etc/os-release && printf '%s' "${PRETTY_NAME:-unknown}")"
  fi
}

# ---------------------------------------------------------------- step 2
user_in_privileged_group() {
  local g
  for g in $(id -nG); do
    case "$g" in sudo|wheel|admin) printf '%s' "$g"; return 0 ;; esac
  done
  return 1
}

# The AI user must not be able to use sudo. There is deliberately no switch to skip this.
step_account() {
  log "Step 2: account checks for '$AI_USER'"
  info "Running as $AI_USER (uid $AI_UID), home $AI_HOME"
  if dry_off_linux; then
    info "(would check: not in sudo/wheel/admin, and 'sudo -n true' fails)"
    SUMMARY_SUDO="not checked (dry run)"
    return 0
  fi
  local g
  if g=$(user_in_privileged_group); then
    SUMMARY_SUDO="YES (group $g)"
    soft_die "User '$AI_USER' is in the '$g' group, which gives sudo. Create a separate user for the AI that has no sudo (README Quick start), then run this script as that user."
    return 0
  fi
  if command -v sudo >/dev/null 2>&1; then
    if sudo -n true >/dev/null 2>&1 </dev/null || sudo -n -l >/dev/null 2>&1 </dev/null; then
      SUMMARY_SUDO="YES (sudo -n works)"
      soft_die "'sudo -n' succeeds for '$AI_USER': it has a sudo rule without a password. Create a separate user for the AI that has no sudo (README Quick start), then run this script as that user."
      return 0
    fi
  fi
  ok "$AI_USER is in no sudo/wheel/admin group, and 'sudo -n true' and 'sudo -n -l' fail"
  SUMMARY_SUDO="none found"   # a sudoers rule that asks for a password cannot be seen from here
  # These groups are not sudo, but each one is equal to root on most systems. Warn only.
  for g in $(id -nG); do
    case "$g" in docker|lxd|libvirt|disk)
      warn "'$AI_USER' is in the '$g' group, which is equal to root access on most systems. Remove it from that group unless you really need it" ;;
    esac
  done
}

# ---------------------------------------------------------------- step 3
linger_enabled() {
  local v
  v=$(loginctl show-user "$AI_USER" -p Linger --value 2>/dev/null || true)
  [ "$v" = yes ] && return 0
  [ -e "/var/lib/systemd/linger/$AI_USER" ]
}

step_session() {
  log "Step 3: lingering and systemd user manager"
  if dry_off_linux; then
    info "(would check: loginctl show-user $AI_USER -p Linger is yes)"
    info "(would set XDG_RUNTIME_DIR=/run/user/$AI_UID and DBUS_SESSION_BUS_ADDRESS, and check 'systemctl --user')"
    return 0
  fi
  if linger_enabled; then
    LINGER_OK=1
    ok "Linger is enabled for $AI_USER"
  else
    soft_die "Linger is not enabled for $AI_USER, so its services would stop when the last login ends. An administrator must run: sudo loginctl enable-linger $AI_USER"
  fi
  # sudo -iu does not set these; systemctl --user needs them.
  export XDG_RUNTIME_DIR="/run/user/$AI_UID"
  export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -S "$XDG_RUNTIME_DIR/bus" ] && break
    [ "$DRY_RUN" = 1 ] || [ "$LINGER_OK" = 0 ] || sleep 1
  done
  if [ -S "$XDG_RUNTIME_DIR/bus" ] && systemctl --user show-environment >/dev/null 2>&1; then
    ok "systemctl --user works (bus: $XDG_RUNTIME_DIR/bus)"
  else
    soft_die "Cannot reach your systemd user manager (bus $XDG_RUNTIME_DIR/bus). Usual causes: linger is not enabled; the user manager has not started (admin: sudo systemctl start user@${AI_UID}.service); on Debian/Ubuntu the package dbus-user-session is missing."
  fi
}

# ---------------------------------------------------------------- step 4
add_path_line() {
  local file=$1 q
  q=$(printf '%q' "$file")
  # Not expanded here on purpose: the line is evaluated by the user's shell.
  # shellcheck disable=SC2016
  run_sh "touch $q && grep -qF '$PATH_MARKER' $q || printf '%s\n' '$PATH_MARKER' 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> $q"
}

step_path() {
  log "Step 4: ~/.local/bin on PATH for non-interactive login shells"
  add_path_line "$AI_HOME/.profile"
  add_path_line "$AI_HOME/.bashrc"
}

# ---------------------------------------------------------------- step 5
step_t3() {
  log "Step 5: install T3 Code CLI and background service"
  run_sh 'curl -fsSL https://t3.codes/install.sh | sh'
  if [ -n "$PORT" ]; then
    # T3 reads KEY=VALUE lines from ~/.t3/service.env (https://t3.codes/docs/background-service).
    run_sh "mkdir -p ~/.t3 && touch ~/.t3/service.env && chmod 600 ~/.t3/service.env && sed -i '/^T3CODE_PORT=/d' ~/.t3/service.env && printf 'T3CODE_PORT=%s\\n' '$PORT' >> ~/.t3/service.env"
  fi
  run_sh 't3 service install'
  run_try 't3 service status'
}

# ---------------------------------------------------------------- step 6
agent_selected_node() {
  local a
  for a in ${AGENTS[@]+"${AGENTS[@]}"}; do ! agent_needs_node "$a" || return 0; done
  return 1
}

agent_selected() {
  local a
  for a in ${AGENTS[@]+"${AGENTS[@]}"}; do [ "$a" != "$1" ] || return 0; done
  return 1
}

agent_command() {  # binary name checked after install
  case "$1" in
    antigravity) echo agy ;;
    kiro)        echo kiro-cli ;;
    *)           echo "$1" ;;
  esac
}

# Agents that need Node.js (and npm) on the AI user's PATH.
agent_needs_node() {
  case "$1" in pi|grok|opencode) return 0 ;; *) return 1 ;; esac
}

agent_login_hint() {
  case "$1" in
    claude) echo "claude auth login" ;;
    codex)  echo "codex login" ;;
    pi)     echo "pi    # then type /login inside pi" ;;
    antigravity) echo "agy   # prints a URL; open it on your computer and paste the code back" ;;
    grok)   echo "grok login --device-auth" ;;
    opencode) echo "opencode   # then type /connect inside opencode" ;;
    kiro)   echo "kiro-cli login" ;;
    muse)   echo "muse   # sign in when prompted (or: muse login)" ;;
    fx)     echo "fx login" ;;
  esac
}

# Runs as the AI user (bash -s). Reuses Node.js >= 22.19 with npm, else unpacks the
# official nodejs.org binary into ~/.local after checking SHASUMS256.txt.
# Then points npm's global prefix at ~/.local so "npm i -g" needs no root.
node_setup_script() {
  cat <<EOF
set -euo pipefail
NODE_MAJOR=$NODE_MAJOR
EOF
  cat <<'EOF'
node_ok() {
  command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1 && node -e '
    const [a, b] = process.versions.node.split(".").map(Number);
    process.exit(a > 22 || (a === 22 && b >= 19) ? 0 : 1)'
}
if node_ok; then
  echo "Reusing Node.js $(node --version)"
else
  case "$(uname -m)" in
    x86_64) arch=x64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) echo "Unsupported CPU for the Node.js binary: $(uname -m)" >&2; exit 1 ;;
  esac
  base="https://nodejs.org/dist/latest-v${NODE_MAJOR}.x"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL "$base/SHASUMS256.txt" -o "$tmp/SHASUMS256.txt"
  file=$(awk -v suffix="-linux-$arch.tar.xz" '{ n = length($2) - length(suffix) + 1; if (n > 0 && substr($2, n) == suffix) { print $2; exit } }' "$tmp/SHASUMS256.txt")
  [ -n "$file" ] || { echo "No Node.js linux-$arch tarball listed in SHASUMS256.txt" >&2; exit 1; }
  curl -fsSL "$base/$file" -o "$tmp/$file"
  ( cd "$tmp" && grep " $file\$" SHASUMS256.txt >check.txt \
    && if command -v sha256sum >/dev/null; then sha256sum -c check.txt; else shasum -a 256 -c check.txt; fi )
  mkdir -p "$HOME/.local"
  tar -xJf "$tmp/$file" -C "$HOME/.local" --strip-components=1 \
    --exclude='*/CHANGELOG.md' --exclude='*/LICENSE' --exclude='*/README.md'
  export PATH="$HOME/.local/bin:$PATH"
  echo "Installed Node.js $(node --version) to ~/.local"
fi
npm config set prefix "$HOME/.local"
EOF
}

step_node() {
  log "Step 6a: Node.js and npm prefix (needed by: $(node_agents))"
  if [ "$DRY_RUN" = 1 ]; then
    cmd_echo "reuse Node.js >= 22.19 + npm if present; otherwise:"
    plan "download https://nodejs.org/dist/latest-v${NODE_MAJOR}.x/SHASUMS256.txt and node-v*-linux-<x64|arm64>.tar.xz"
    plan "verify with sha256sum -c, unpack into ~/.local (--strip-components=1)"
    run_sh 'npm config set prefix ~/.local'
    return 0
  fi
  node_setup_script | run_sh 'bash -s'
}

install_agent() {
  case "$1" in
    # https://code.claude.com/docs/en/setup (native install, Linux)
    claude) run_batch 'curl -fsSL https://claude.ai/install.sh | bash' ;;
    # https://github.com/openai/codex README (installs to ~/.local/bin)
    codex)  run_batch 'curl -fsSL https://chatgpt.com/codex/install.sh | sh' ;;
    # https://github.com/earendil-works/pi (packages/coding-agent README) and https://t3.codes/docs/providers-pi
    pi)     run_batch 'npm install -g --ignore-scripts @earendil-works/pi-coding-agent' ;;
    # https://antigravity.google/docs/getting-started (CLI tab; installs ~/.local/bin/agy)
    antigravity) run_batch 'curl -fsSL https://antigravity.google/cli/install.sh | bash' ;;
    # https://github.com/xai-org/grok-build README (binary: grok)
    grok)   run_batch 'curl -fsSL https://x.ai/cli/install.sh | bash' ;;
    # https://opencode.ai/docs/ (npm route; the curl installer puts the binary in ~/.opencode/bin instead)
    opencode) run_batch 'npm install -g @opencode/cli' ;;
    # https://kiro.dev/docs/cli/installation/ (non-root install goes to ~/.local/bin);
    # --force: replace an existing install without asking (the script's own switch, see its --help)
    kiro)   run_batch 'curl -fsSL https://cli.kiro.dev/install | bash -s -- --force' ;;
    # https://dev.meta.ai/docs/muse-code
    muse)   run_batch 'curl -fsSL https://dev.meta.ai/install.sh | bash' ;;
    # https://fx.sh/docs/getting-started/installation
    fx)     run_batch 'curl -fsSL https://fx.sh/setup.sh | bash' ;;
  esac
}

# Selected agents that need Node.js, space separated.
node_agents() {
  local a out=""
  for a in ${AGENTS[@]+"${AGENTS[@]}"}; do
    if agent_needs_node "$a"; then out+="${out:+, }$a"; fi
  done
  printf '%s' "$out"
}

# One agent: install, then self-check. A failure is recorded and never stops the script.
setup_one_agent() {
  local a=$1 c
  c=$(agent_command "$a")
  info "Installing $a"
  if agent_needs_node "$a" && [ "$NODE_READY" != 1 ]; then
    warn "$a: skipped because Node.js setup failed"
    AGENTS_FAILED+=("$a")
    return 0
  fi
  if ! install_agent "$a"; then
    warn "$a: install failed. Install it by hand later; the other agents continue"
    AGENTS_FAILED+=("$a")
    return 0
  fi
  if [ "$DRY_RUN" = 1 ]; then
    run_sh "sh -lc 'command -v $c'   # self-check, WARN if missing"
    AGENTS_OK+=("$a")
  elif run_sh "sh -lc 'command -v $c'" >/dev/null 2>&1; then
    ok "$c: found"
    AGENTS_OK+=("$a")
  else
    warn "'$c' not found by a login shell of $AI_USER. Check the install output above"
    AGENTS_FAILED+=("$a")
  fi
}

step_agents() {
  if [ ${#AGENTS[@]} -eq 0 ]; then
    log "Step 6: AI coding agents: none selected (use --agents claude,codex,pi,...)"
    return 0
  fi
  log "Step 6: install AI coding agents: ${AGENTS[*]}"
  plan "installers run non-interactively: no terminal, stdin from /dev/null, CODEX_NON_INTERACTIVE=1 CI=1"
  local a
  if [ -n "$(node_agents)" ]; then
    if step_node; then NODE_READY=1; else warn "Node.js setup failed; agents needing it will be skipped"; fi
  fi
  for a in "${AGENTS[@]}"; do setup_one_agent "$a"; done
  if [ ${#AGENTS_FAILED[@]} -gt 0 ]; then warn "Agents that failed: ${AGENTS_FAILED[*]}"; fi
}
# ---------------------------------------------------------------- step 7
# Loaded remote-access units by canonical name (alias such as sshd counts once).
detect_remote_units() {
  REMOTE_UNITS=()
  [ "$PROTECT_SSHD" = 1 ] || return 0
  if ! command -v systemctl >/dev/null 2>&1; then
    REMOTE_UNITS=(ssh.service tailscaled.service)   # dry-run guess on non-systemd hosts
    return 0
  fi
  local u id load
  for u in tailscaled.service ssh.service sshd.service; do
    load=$(systemctl show --property=LoadState --value "$u" 2>/dev/null || true)
    [ "$load" = loaded ] || continue
    id=$(systemctl show --property=Id --value "$u")
    case " ${REMOTE_UNITS[*]:-} " in *" $id "*) ;; *) REMOTE_UNITS+=("$id") ;; esac
  done
}

# 7a: written first, or the manager's services inherit its score plus 100.
protect_manager_defaults() {
  write_user_file "$AI_HOME/.config/systemd/user.conf.d/$PROTECT_FILE" \
$'[Manager]\nDefaultOOMScoreAdjust=200'
}

# Units that get a root-owned drop-in (written by an administrator, not by this script).
system_units() {
  printf '%s\n' user.slice "user-${AI_UID}.slice" "user@${AI_UID}.service"
  if [ ${#REMOTE_UNITS[@]} -gt 0 ]; then printf '%s\n' system.slice "${REMOTE_UNITS[@]}"; fi
}

system_protect_done() {
  local u
  while IFS= read -r u; do
    [ -f "$SYSTEM_UNIT_DIR/$u.d/$PROTECT_FILE" ] || return 1
  done < <(system_units)
  return 0
}

# The admin block for the system part of memory protection (uid filled in).
admin_protect_block() {
  local u units=""
  printf 'uid=%s\n' "$AI_UID"
  printf "sudo env uid=\"\$uid\" bash -s <<'ADMIN_EOF'\n"
  cat <<'ADMIN_EOF'
set -e
case "$uid" in ''|*[!0-9]*) echo "bad uid: '$uid'" >&2; exit 1 ;; esac
w() { mkdir -p "/etc/systemd/system/$1.d"; printf '%s\n' "${@:2}" >"/etc/systemd/system/$1.d/90-t3code-protect.conf"; }
w user.slice '[Slice]' MemoryLow=2G
w "user-$uid.slice" '[Slice]' MemoryLow=2G
w "user@$uid.service" '[Service]' MemoryLow=2G OOMScoreAdjust=-900
ADMIN_EOF
  if [ ${#REMOTE_UNITS[@]} -gt 0 ]; then
    printf "w system.slice '[Slice]' MemoryLow=512M\n"
    for u in "${REMOTE_UNITS[@]}"; do
      printf "w %s '[Service]' MemoryLow=256M OOMScoreAdjust=-900\n" "$u"
      units+=" $u"
    done
  fi
  printf 'systemctl daemon-reload\n'
  # shellcheck disable=SC2016  # $uid is expanded by the administrator's shell
  printf 'for u in "user@$uid.service"%s; do\n' "$units"
  cat <<'ADMIN_EOF'
  pid=$(systemctl show --property=MainPID --value "$u")
  if [ "${pid:-0}" -gt 0 ]; then systemctl show --property=OOMScoreAdjust --value "$u" >"/proc/$pid/oom_score_adj" || true; fi
done
ADMIN_EOF
  printf 'ADMIN_EOF\n'
}

# Mirror the user manager's systemd-oomd policy onto -.slice after a reload
# (best effort; same script T3 runs, systemd/systemd#43174).
restore_oomd_script() {
  cat <<'EOF'
unit=$(systemctl --user show --property=ControlGroup --value -- -.slice) || exit 0
unit=${unit##*/}
case $unit in user@*.service) ;; *) exit 0 ;; esac
show() { systemctl show --property="$1" --value "$unit"; }
[ "$(show ManagedOOMMemoryPressure)" = kill ] || exit 0
limit=$(show ManagedOOMMemoryPressureLimit)
case $limit in '' | *[!0-9]*) exit 0 ;; esac
p=$(( (limit * 10000 + 2147483648) / 4294967296 ))
set -- ManagedOOMMemoryPressure=kill "ManagedOOMMemoryPressureLimit=$((p / 100)).$(printf %02d $((p % 100)))%"
duration=$(show ManagedOOMMemoryPressureDurationUSec)
case $duration in "" | infinity | "[not set]") ;; *) set -- "$@" "ManagedOOMMemoryPressureDurationSec=$duration" ;; esac
exec systemctl --user set-property --runtime -- -.slice "$@"
EOF
}

restore_oomd_watch() {
  if [ "$DRY_RUN" = 1 ]; then
    cmd_echo "sh -s   # restore systemd-oomd watch (best effort)"
    return 0
  fi
  restore_oomd_script | run_sh 'sh -s' || true
}

# 7b: user-side drop-ins, reload, restart T3.
protect_user() {
  local d="$AI_HOME/.config/systemd/user"
  write_user_file "$d/app.slice.d/$PROTECT_FILE" $'[Slice]\nMemoryLow=1536M'
  write_user_file "$d/init.scope.d/$PROTECT_FILE" $'[Scope]\nMemoryLow=256M'
  write_user_file "$d/t3code.service.d/$PROTECT_FILE" $'[Service]\nOOMScoreAdjust=-900'
  run_sh 'systemctl --user daemon-reload'
  restore_oomd_watch
  run_sh 't3 service restart'
}

# The drop-in only takes effect when T3 starts after the user manager got its own -900
# (the admin block). A T3 started earlier keeps the old score until it is restarted.
check_t3_oom() {
  local pid adj
  pid=$(systemctl --user show --property=MainPID --value t3code 2>/dev/null || true)
  case "$pid" in ''|0|*[!0-9]*) return 0 ;; esac
  adj=$(cat "/proc/$pid/oom_score_adj" 2>/dev/null || true)
  if [ "$adj" = -900 ]; then ok "T3 process $pid: oom_score_adj -900"; return 0; fi
  warn "T3 process $pid has oom_score_adj '${adj:-unknown}', expected -900. Restart it as $AI_USER: t3 service restart; then check: cat /proc/\$(systemctl --user show -p MainPID --value t3code)/oom_score_adj"
}

step_protect() {
  log "Step 7: memory protection (mirrors T3 Code 0.1.14)"
  if [ "$DRY_RUN" != 1 ] && ! grep -qw memory /sys/fs/cgroup/cgroup.controllers 2>/dev/null; then
    warn "Kernel memory cgroup controller not available: only OOM scores will apply"
  fi
  detect_remote_units
  info "Protected remote-access units: ${REMOTE_UNITS[*]:-none}"
  info "User part: written by this script. System part (root-owned drop-ins): an administrator runs the commands printed in the summary"
  protect_manager_defaults
  protect_user
  SYSTEM_PROTECT=pending
  if system_protect_done; then SYSTEM_PROTECT=finished; fi
  # 7c: verify
  if [ "$DRY_RUN" = 1 ]; then
    run_sh "t3 service status   # expect: Memory protection: on once the system part is in place"
    SUMMARY_MEMORY="would be enabled: user part written, system part $SYSTEM_PROTECT"
    return 0
  fi
  if [ "$SYSTEM_PROTECT" = pending ]; then
    SUMMARY_MEMORY="user part written; system part waits for an administrator"
    warn "System part of memory protection is not in place yet: ask an administrator to run the commands in the summary"
    return 0
  fi
  # Right after the restart the service may still be starting: retry for ~20s.
  local out="" i
  for i in $(seq 1 10); do
    out=$(run_sh 't3 service status' 2>&1 || true)
    grep -qi 'memory protection: *on' <<<"$out" && break
    [ "$i" -eq 10 ] || sleep 2
  done
  if grep -qi 'memory protection: *on' <<<"$out"; then
    ok "Memory protection: on"
    SUMMARY_MEMORY="on"
  else
    SUMMARY_MEMORY="NOT confirmed"
    warn "'t3 service status' does not show 'Memory protection: on'. Check with: t3 service status"
  fi
  check_t3_oom
}

# ---------------------------------------------------------------- step 8
# Print the Allow* line to add when sshd restricts logins and excludes the AI user.
check_sshd_allow() {
  local cfg="" users groups f unreadable=""
  [ -e /etc/ssh/sshd_config ] || return 0   # no sshd installed: nothing to check
  # Read what this user can read; name every file it cannot, instead of skipping it silently.
  for f in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
    [ -e "$f" ] || continue
    if [ -r "$f" ]; then cfg+=$(tr '[:upper:]' '[:lower:]' <"$f")$'\n'; else unreadable+=" $f"; fi
  done
  if [ -n "$unreadable" ]; then
    warn "Cannot read$unreadable, so sshd AllowUsers/AllowGroups were not fully checked. An administrator can check with: sudo sshd -T | grep -i '^allow'"
  fi
  users=$(grep -i '^allowusers ' <<<"$cfg" | head -n1 || true)
  groups=$(grep -i '^allowgroups ' <<<"$cfg" | head -n1 || true)
  if [ -n "$users" ] && ! grep -qw -- "$AI_USER" <<<"$users"; then
    warn "sshd has AllowUsers without '$AI_USER'. An administrator should add this line to sshd_config and reload sshd:"
    info "AllowUsers ${users#* } $AI_USER"
  fi
  if [ -n "$groups" ]; then
    local g ok=0
    for g in $(id -nG); do grep -qw -- "$g" <<<"$groups" && ok=1; done
    [ "$ok" = 1 ] || warn "sshd has AllowGroups and '$AI_USER' is in none of them. An administrator should add one of its groups: $groups"
  fi
}

step_ssh() {
  log "Step 8: SSH login for $AI_USER"
  if [ -s "$AI_HOME/.ssh/authorized_keys" ]; then
    SSH_KEYS=ok
    ok "$AI_HOME/.ssh/authorized_keys has keys"
  else
    info "No SSH public key for $AI_USER yet (the summary prints the admin commands)"
  fi
  check_sshd_allow
}

# ---------------------------------------------------------------- step 9
step_access() {
  log "Step 9: access"
  if [ "$LAN" = 1 ]; then
    warn "--lan: anyone on the LAN/tailnet can reach the port; the pairing code is the only lock. Use it only on a private network that holds just your own devices (WireGuard, Tailscale)"
    run_sh 't3 up --lan'
    SUMMARY_ACCESS="LAN/tailnet (pairing code required)"
  fi
  if [ "$CONNECT" = 1 ]; then
    if [ "$DRY_RUN" = 1 ]; then
      run_sh 't3 up --connect   # interactive, needs a tty'
    elif [ -t 0 ] && [ -t 1 ]; then
      info "Starting T3 Connect sign-in; follow the link T3 prints in your browser"
      run_sh 't3 up --connect'
      SUMMARY_ACCESS="$SUMMARY_ACCESS + T3 Connect"
    else
      warn "No tty: skipping --connect. Run later as $AI_USER: t3 up --connect"
    fi
  fi
  [ "$LAN" = 1 ] || [ "$CONNECT" = 1 ] || info "Default: local only. Connect over SSH (see summary)"
}

# ---------------------------------------------------------------- step 10
admin_ssh_block() {
  cat <<EOT
home=\$(getent passwd $AI_USER | cut -d: -f6)
sudo -H -u $AI_USER sh -c 'umask 077; mkdir -p ~/.ssh; cat >> ~/.ssh/authorized_keys' < ~/.ssh/authorized_keys   # run once; running again appends duplicates
command -v restorecon >/dev/null && sudo restorecon -R "\$home/.ssh"   # SELinux (RHEL/Rocky)
EOT
}

print_admin_todo() {
  local any=0
  [ "$LINGER_OK" = 1 ] || any=1
  [ "$SYSTEM_PROTECT" != pending ] || any=1
  [ "$SSH_KEYS" = ok ] || any=1
  if [ "$any" = 0 ]; then
    printf '\nNothing is left for an administrator.\n'
    return 0
  fi
  printf '\n%s\n' "$(paint "$O_YELLOW" "Still needs an administrator (run these in an account with sudo, not as $AI_USER):")"
  if [ "$LINGER_OK" != 1 ]; then
    printf '\n[linger] services stop when the last login ends without this:\n  sudo loginctl enable-linger %s\n' "$AI_USER"
  fi
  if [ "$SYSTEM_PROTECT" = pending ]; then
    printf '\n[memory protection, system part]:\n'
    admin_protect_block
    printf 'Then, as %s: restart T3 so the running process gets its OOM score, and check it:\n' "$AI_USER"
    printf '  t3 service restart && t3 service status   # or run this script again; expect "Memory protection: on"\n'
  fi
  if [ "$SSH_KEYS" != ok ]; then
    printf '\n[SSH public key for %s] (copies the admin account'"'"'s keys; skip if you log in another way):\n' "$AI_USER"
    admin_ssh_block
  fi
}

step_summary() {
  log "Step 10: summary"
  local ver="(unknown)" status="(unknown)"
  if [ "$DRY_RUN" != 1 ]; then
    ver=$(run_sh 't3 --version' 2>/dev/null | tail -n1 || true)
    status=$(run_sh 't3 service status' 2>&1 | head -n1 || true)
  fi
  local mem_color="" sudo_color="" ling="no"
  case "$SUMMARY_MEMORY" in on) mem_color=$O_GREEN ;; "NOT confirmed"|*waits*) mem_color=$O_YELLOW ;; esac
  case "$SUMMARY_SUDO" in "none found") sudo_color=$O_GREEN ;; YES*) sudo_color=$O_YELLOW ;; esac
  [ "$LINGER_OK" = 0 ] || ling=yes
  printf '    User:              %s (uid %s, sudo: %s)\n' "$AI_USER" "$AI_UID" "$(paint "$sudo_color" "$SUMMARY_SUDO")"
  printf '    T3 version:        %s\n' "$ver"
  printf '    Service:           %s\n' "$status"
  printf '    Linger:            %s\n' "$ling"
  if [ "$PROTECT" = 1 ]; then printf '    Memory protection: %s\n' "$(paint "$mem_color" "$SUMMARY_MEMORY")"; fi
  printf '    SSH public key:    %s\n' "$SSH_KEYS"
  printf '    Access:            %s\n' "$SUMMARY_ACCESS"
  print_admin_todo
  cat <<EOF

Next steps on your Mac:
  1. brew install --cask t3-code
  2. Add to ~/.ssh/config:
       Host mycloud
         HostName <server address>
         User $AI_USER
  3. In T3 Code: Settings -> Environments -> Add environment -> SSH, enter: mycloud
EOF
  if [ ${#AGENTS[@]} -gt 0 ]; then
    printf '\nAgents:\n'
    [ ${#AGENTS_OK[@]} -eq 0 ] || printf '    %s\n' "$(paint "$O_GREEN" "installed: ${AGENTS_OK[*]}")"
    [ ${#AGENTS_FAILED[@]} -eq 0 ] || printf '    %s\n' "$(paint "$O_YELLOW" "FAILED:    ${AGENTS_FAILED[*]} (install by hand, see https://github.com/aoe-lab/t3-cloud-setup#readme)")"
  fi
  if [ ${#AGENTS_OK[@]} -gt 0 ]; then
    printf '\nInstalled agents are not logged in. Log in once per agent (in this session, or after ssh as %s):\n' "$AI_USER"
    local a
    # The shell that started this script may predate the PATH line added in step 4.
    # shellcheck disable=SC2016  # printed for the user to run
    printf '  export PATH="$HOME/.local/bin:$PATH"   # only needed in this session; new logins have it\n'
    for a in "${AGENTS_OK[@]}"; do printf '  %s\n' "$(agent_login_hint "$a")"; done
    printf 'Logging in on a server prints a link: open it in the browser on your own computer to finish.\n'
  fi
  [ "$DRY_RUN" = 1 ] && printf '\n(dry run: nothing was changed)\n'
  return 0
}

# ---------------------------------------------------------------- uninstall
# Run by the AI user itself, without sudo: removes only the T3 user service.
find_t3() {
  local c
  if command -v t3 >/dev/null 2>&1; then command -v t3; return 0; fi
  for c in "$HOME/.local/bin/t3" "$HOME/.t3/bin/t3"; do
    if [ -x "$c" ]; then printf '%s' "$c"; return 0; fi
  done
  return 1
}

t3_port() {
  local port=3773 f="$HOME/.t3/service.env"
  if [ -r "$f" ] && grep -q '^T3CODE_PORT=' "$f"; then
    port=$(grep '^T3CODE_PORT=' "$f" | tail -n1 | cut -d= -f2)
  fi
  printf '%s' "$port"
}

uninstall_main() {
  local me uid t3bin port=""
  me=$(id -un); uid=$(id -u)
  export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$uid}"
  if [ "$DRY_RUN" != 1 ]; then
    if [ "$(uname -s)" != Linux ] || ! command -v systemctl >/dev/null 2>&1; then
      die "--uninstall needs Linux with systemd (systemctl --user)"
    fi
  fi
  log "Uninstall: T3 user service of $me"
  if ! t3bin=$(find_t3); then
    if [ "$DRY_RUN" = 1 ]; then
      t3bin=t3
      warn "t3 not found here; printing the plan as if it were on PATH"
    else
      info "t3 not found (PATH, ~/.local/bin, ~/.t3/bin): nothing to uninstall"
      return 0
    fi
  fi
  port=$(t3_port)
  run "$t3bin" service uninstall || warn "'t3 service uninstall' failed"

  log "Uninstall: check"
  if [ "$DRY_RUN" = 1 ]; then
    cmd_echo "systemctl --user is-active t3code   # expect: inactive or unknown"
    cmd_echo "ss -ltn | grep ':$port '            # expect: nothing listening"
  else
    local state
    state=$(systemctl --user is-active t3code 2>&1 || true)
    case "$state" in
      inactive|failed|unknown) ok "Service t3code: $state" ;;
      active)
        warn "Service t3code is still active. Check: systemctl --user status t3code"
        return 1 ;;
      *)
        warn "Cannot tell whether service t3code is stopped (systemctl --user said: $state). Check: systemctl --user status t3code"
        return 1 ;;
    esac
    if command -v ss >/dev/null 2>&1; then
      if ss -ltn 2>/dev/null | grep -qE ":${port}[[:space:]]"; then
        warn "Port $port is still listening (another process?). Check: ss -ltnp | grep :$port"
        return 1
      fi
      ok "Port $port is not listening"
    else
      info "ss not found: port $port not checked"
    fi
  fi

  log "Uninstall summary"
  printf '    %s\n' "$(paint "$O_GREEN" "Removed: the T3 user service (t3code), stopped and removed from start-up")"
  printf '    %s\n' "$(paint "$O_YELLOW" "Kept: the T3 program, agents, Node.js, memory protection settings, and the user $me")"
  printf '\nTo remove everything, ask an admin to run:\n'
  printf '  sudo loginctl disable-linger %s; sudo loginctl terminate-user %s\n' "$me" "$me"
  printf '  sudo userdel -r %s\n' "$me"
  printf '  sudo rm -f %s/user-%s.slice.d/%s %s/user@%s.service.d/%s\n' \
    "$SYSTEM_UNIT_DIR" "$uid" "$PROTECT_FILE" "$SYSTEM_UNIT_DIR" "$uid" "$PROTECT_FILE"
  printf '  sudo systemctl daemon-reload\n'
  [ "$DRY_RUN" = 1 ] && printf '\n(dry run: nothing was changed)\n'
  return 0
}

# ---------------------------------------------------------------- main
main() {
  parse_args "$@"
  if [ "$AI_UID" -eq 0 ]; then
    if [ "$UNINSTALL" = 1 ]; then
      die "Do not run --uninstall as root. Switch to the AI user first, e.g.: sudo -iu NAME bash -s -- --uninstall < t3-cloud-setup.sh"
    fi
    die "Do not run this script as root or with sudo. Ask an administrator to create the AI user first (README Quick start), then run it as that user: sudo -iu NAME"
  fi
  if [ "$UNINSTALL" = 1 ]; then uninstall_main; return 0; fi
  export PATH="$AI_HOME/.local/bin:$PATH"
  step_preflight
  step_account
  step_session
  step_path
  step_t3
  step_agents
  if [ "$PROTECT" = 1 ]; then step_protect; else log "Step 7: memory protection skipped (--no-protect)"; fi
  step_ssh
  step_access
  step_summary
}

main "$@"
