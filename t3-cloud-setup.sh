#!/usr/bin/env bash
# t3-cloud-setup.sh - set up T3 Code as a private cloud dev environment:
# a dedicated, non-sudo AI user running T3 as a persistent systemd user service.
#
# Usage: sudo bash t3-cloud-setup.sh [options]     (see --help)
# Undo (run as the AI user, no sudo): sudo -iu NAME bash -s -- --uninstall < t3-cloud-setup.sh
# Project, issues, docs: https://github.com/aoe-lab/t3-cloud-setup
#
# Memory-protection drop-ins mirror T3 Code 0.1.14
# (apps/server/src/cloud/serviceProtection.ts). Re-check them when T3 updates.
set -euo pipefail

# ---------------------------------------------------------------- defaults
AI_USER="aidev"
AGENTS=()
LAN=0
CONNECT=0
PROTECT=1
PROTECT_SSHD=1
COPY_KEYS=1
KEYS_FROM="${SUDO_USER:-}"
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

AI_UID="<uid>"
AI_HOME=""
REMOTE_UNITS=()
SUMMARY_MEMORY="not checked"
SUMMARY_SUDO="not checked"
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
  cat <<'EOF'
Usage: sudo bash t3-cloud-setup.sh [options]

Sets up T3 Code as a persistent service under a dedicated AI user without sudo.

Options:
  --user NAME                  AI user name (default: aidev)
  --agents LIST                Install AI coding agents for the AI user (login is never done).
                               LIST is comma-separated, or "none" (default: none). Names are the
                               T3 Code providers: claude, codex, pi, antigravity (agy), grok,
                               opencode, kiro (kiro-cli), muse, fx
  --claude                     Same as --agents claude
  --lan                        Run "t3 up --lan" (LAN/tailnet access, pairing code is the only lock)
  --connect                    Run "t3 up --connect" interactively (T3 Connect; needs a tty)
  --no-protect                 Skip memory protection
  --no-protect-sshd            Protect the AI user's services only, not sshd/tailscaled
  --authorized-keys-from USER  Copy USER's ~/.ssh/authorized_keys to the AI user
                               (default: $SUDO_USER)
  --no-copy-keys               Do not copy SSH keys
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

Default access is local only: connect from your Mac over SSH.
Try "sudo bash t3-cloud-setup.sh --dry-run" first: it prints the plan and changes nothing.

Project and docs: https://github.com/aoe-lab/t3-cloud-setup
Issues:           https://github.com/aoe-lab/t3-cloud-setup/issues
EOF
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
      --user)                 INSTALL_ONLY+=("--user"); need_value "$1" $#; AI_USER=$2; shift 2 ;;
      --user=*)               INSTALL_ONLY+=("--user"); AI_USER=${1#*=}; shift ;;
      --authorized-keys-from) INSTALL_ONLY+=("--authorized-keys-from"); need_value "$1" $#; KEYS_FROM=$2; shift 2 ;;
      --authorized-keys-from=*) INSTALL_ONLY+=("--authorized-keys-from"); KEYS_FROM=${1#*=}; shift ;;
      --agents)               INSTALL_ONLY+=("--agents"); need_value "$1" $#; add_agents "$2"; shift 2 ;;
      --agents=*)             INSTALL_ONLY+=("--agents"); add_agents "${1#*=}"; shift ;;
      --claude)               INSTALL_ONLY+=("--claude"); add_agents claude; shift ;;
      --lan)                  INSTALL_ONLY+=("--lan"); LAN=1; shift ;;
      --connect)              INSTALL_ONLY+=("--connect"); CONNECT=1; shift ;;
      --no-protect)           INSTALL_ONLY+=("--no-protect"); PROTECT=0; shift ;;
      --no-protect-sshd)      INSTALL_ONLY+=("--no-protect-sshd"); PROTECT_SSHD=0; shift ;;
      --no-copy-keys)         INSTALL_ONLY+=("--no-copy-keys"); COPY_KEYS=0; shift ;;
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
  [[ $AI_USER =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || die "Invalid user name: $AI_USER"
  [ "$QUIET" = 0 ] || [ "$VERBOSE" = 0 ] || die "--quiet and --verbose cannot be used together"
  init_colors
  [ "$AI_USER" != root ] || die "Refusing to use root as the AI user"
  if [ "$UNINSTALL" = 1 ] && [ ${#INSTALL_ONLY[@]} -gt 0 ]; then
    die "Install-only options cannot be combined with --uninstall: ${INSTALL_ONLY[*]}"
  fi
  [ -z "$PORT" ] || { [[ $PORT =~ ^[0-9]{4,5}$ ]] && [ "$PORT" -ge 1024 ] && [ "$PORT" -le 65535 ]; } \
    || die "Invalid port: $PORT (use 1024-65535)"
}

# ---------------------------------------------------------------- helpers
# Run a root command, or just print it in dry-run mode.
run() {
  if [ "$DRY_RUN" = 1 ]; then cmd_echo "$*"; elif [ "$VERBOSE" = 1 ]; then vcmd "$*"; fi
  if [ "$DRY_RUN" != 1 ]; then "$@"; fi
}

# Run a shell snippet as the AI user with a working systemd user session.
as_user() {
  if [ "$DRY_RUN" = 1 ]; then cmd_echo "[as $AI_USER] $1"; elif [ "$VERBOSE" = 1 ]; then vcmd "[as $AI_USER] $1"; fi
  if [ "$DRY_RUN" = 1 ]; then return 0; fi
  local cmd=(runuser -u "$AI_USER" -- env
    "XDG_RUNTIME_DIR=/run/user/$AI_UID"
    "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$AI_UID/bus"
    "HOME=$AI_HOME" "USER=$AI_USER" "LOGNAME=$AI_USER"
    bash -lc "cd \"\$HOME\" && export PATH=\"\$HOME/.local/bin:\$PATH\" && $1")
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

# as_user for third-party installers: never interactive. No controlling terminal (setsid, so
# scripts cannot open /dev/tty to ask "Start X now?"), stdin from /dev/null, and the
# installers' own switches: CODEX_NON_INTERACTIVE (openai/codex install.sh --help), CI=1.
as_user_batch() {
  DETACH=1 as_user "export CODEX_NON_INTERACTIVE=1 CI=1; $1" </dev/null
}

# as_user, but never fails the script; prints output (used for read-only checks).
as_user_try() { as_user "$1" || true; }

# shellcheck disable=SC2001  # per-line prefix, not a plain substitution
show_content() { sed "s/^/${O_DIM}    | /;s/\$/${O_RESET}/" <<<"$1"; }

# write_root_file PATH CONTENT: write a root-owned file (mode 644).
write_root_file() {
  local path=$1 content=$2
  if [ "$DRY_RUN" = 1 ]; then
    cmd_echo "write $path"; show_content "$content"; return 0
  fi
  if [ "$VERBOSE" = 1 ]; then vcmd "write $path"; fi
  mkdir -p "$(dirname "$path")"
  printf '%s\n' "$content" >"$path"
  chmod 644 "$path"
}

# write_user_file PATH CONTENT: write a file owned by the AI user.
write_user_file() {
  local path=$1 content=$2 q
  if [ "$DRY_RUN" = 1 ]; then
    cmd_echo "write $path (owner $AI_USER)"; show_content "$content"; return 0
  fi
  if [ "$VERBOSE" = 1 ]; then vcmd "write $path (owner $AI_USER)"; fi
  q=$(printf '%q' "$path")
  printf '%s\n' "$content" | as_user "mkdir -p \"\$(dirname $q)\" && cat >$q"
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
    [ "$EUID" -eq 0 ] || die "Run as root: sudo bash $0"
    [ -d /run/systemd/system ] || die "systemd is required (not running as PID 1)"
    command -v runuser >/dev/null || die "runuser not found (util-linux)"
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
  for g in $(id -nG "$AI_USER"); do
    case "$g" in sudo|wheel|admin) printf '%s' "$g"; return 0 ;; esac
  done
  return 1
}

step_user() {
  log "Step 2: AI user '$AI_USER'"
  if id "$AI_USER" >/dev/null 2>&1; then
    info "User exists, reusing"
    local g
    if g=$(user_in_privileged_group); then
      die "User '$AI_USER' is in the '$g' group. Remove it yourself (gpasswd -d $AI_USER $g) or pick another --user"
    fi
    AI_UID=$(id -u "$AI_USER")
    AI_HOME=$(getent passwd "$AI_USER" | cut -d: -f6)
  else
    run useradd -m -s /bin/bash "$AI_USER"
    if [ "$DRY_RUN" = 1 ]; then
      AI_HOME="/home/$AI_USER"
    else
      AI_UID=$(id -u "$AI_USER")
      AI_HOME=$(getent passwd "$AI_USER" | cut -d: -f6)
    fi
  fi
  [ "$AI_UID" != 0 ] || die "User '$AI_USER' has uid 0; refusing"
  if command -v sudo >/dev/null 2>&1 && [ "$DRY_RUN" != 1 ]; then
    local sudo_out line
    sudo_out=$(sudo -l -U "$AI_USER" 2>&1 || true)
    info "sudo -l -U $AI_USER:"
    while IFS= read -r line; do info "  $line"; done <<<"$sudo_out"
    if grep -Eqi 'not allowed|may not run' <<<"$sudo_out"; then
      ok "$AI_USER cannot use sudo"
      SUMMARY_SUDO="none"
    else
      warn "Could not confirm that $AI_USER has no sudo. Check: sudo -l -U $AI_USER"
      SUMMARY_SUDO="NOT confirmed"
    fi
  else
    info "Check later: sudo -l -U $AI_USER (must say the user may not run sudo)"
  fi
}

# ---------------------------------------------------------------- step 3
step_session() {
  log "Step 3: lingering and systemd user manager"
  run loginctl enable-linger "$AI_USER"
  run systemctl start "user@${AI_UID}.service"
  if [ "$DRY_RUN" = 1 ]; then
    info "(would wait up to 30s for /run/user/$AI_UID/bus)"
    return 0
  fi
  for _ in $(seq 1 30); do
    [ -S "/run/user/$AI_UID/bus" ] && return 0
    sleep 1
  done
  die "/run/user/$AI_UID/bus did not appear. On Debian/Ubuntu try: apt install dbus-user-session"
}

# ---------------------------------------------------------------- step 4
add_path_line() {
  local file=$1 q
  q=$(printf '%q' "$file")
  # Not expanded here on purpose: the line is evaluated by the user's shell.
  # shellcheck disable=SC2016
  as_user "touch $q && grep -qF '$PATH_MARKER' $q || printf '%s\n' '$PATH_MARKER' 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> $q"
}

step_path() {
  log "Step 4: ~/.local/bin on PATH for non-interactive login shells"
  add_path_line "$AI_HOME/.profile"
  add_path_line "$AI_HOME/.bashrc"
}

# ---------------------------------------------------------------- step 5
step_t3() {
  log "Step 5: install T3 Code CLI and background service"
  as_user 'curl -fsSL https://t3.codes/install.sh | sh'
  if [ -n "$PORT" ]; then
    # T3 reads KEY=VALUE lines from ~/.t3/service.env (https://t3.codes/docs/background-service).
    as_user "mkdir -p ~/.t3 && touch ~/.t3/service.env && chmod 600 ~/.t3/service.env && sed -i '/^T3CODE_PORT=/d' ~/.t3/service.env && printf 'T3CODE_PORT=%s\\n' '$PORT' >> ~/.t3/service.env"
  fi
  as_user 't3 service install'
  as_user_try 't3 service status'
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
    cmd_echo "[as $AI_USER] reuse Node.js >= 22.19 + npm if present; otherwise:"
    plan "download https://nodejs.org/dist/latest-v${NODE_MAJOR}.x/SHASUMS256.txt and node-v*-linux-<x64|arm64>.tar.xz"
    plan "verify with sha256sum -c, unpack into ~/.local (--strip-components=1)"
    as_user 'npm config set prefix ~/.local'
    return 0
  fi
  node_setup_script | as_user 'bash -s'
}

install_agent() {
  case "$1" in
    # https://code.claude.com/docs/en/setup (native install, Linux)
    claude) as_user_batch 'curl -fsSL https://claude.ai/install.sh | bash' ;;
    # https://github.com/openai/codex README (installs to ~/.local/bin)
    codex)  as_user_batch 'curl -fsSL https://chatgpt.com/codex/install.sh | sh' ;;
    # https://github.com/earendil-works/pi (packages/coding-agent README) and https://t3.codes/docs/providers-pi
    pi)     as_user_batch 'npm install -g --ignore-scripts @earendil-works/pi-coding-agent' ;;
    # https://antigravity.google/docs/getting-started (CLI tab; installs ~/.local/bin/agy)
    antigravity) as_user_batch 'curl -fsSL https://antigravity.google/cli/install.sh | bash' ;;
    # https://github.com/xai-org/grok-build README (binary: grok)
    grok)   as_user_batch 'curl -fsSL https://x.ai/cli/install.sh | bash' ;;
    # https://opencode.ai/docs/ (npm route; the curl installer puts the binary in ~/.opencode/bin instead)
    opencode) as_user_batch 'npm install -g @opencode/cli' ;;
    # https://kiro.dev/docs/cli/installation/ (non-root install goes to ~/.local/bin);
    # --force: replace an existing install without asking (the script's own switch, see its --help)
    kiro)   as_user_batch 'curl -fsSL https://cli.kiro.dev/install | bash -s -- --force' ;;
    # https://dev.meta.ai/docs/muse-code
    muse)   as_user_batch 'curl -fsSL https://dev.meta.ai/install.sh | bash' ;;
    # https://fx.sh/docs/getting-started/installation
    fx)     as_user_batch 'curl -fsSL https://fx.sh/setup.sh | bash' ;;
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
    as_user "sh -lc 'command -v $c'   # self-check, WARN if missing"
    AGENTS_OK+=("$a")
  elif as_user "sh -lc 'command -v $c'" >/dev/null 2>&1; then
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

system_dropin() {  # system_dropin UNIT SECTION PROPERTY...
  local unit=$1 section=$2; shift 2
  local body="[$section]" p
  for p in "$@"; do body+=$'\n'"$p"; done
  write_root_file "$SYSTEM_UNIT_DIR/$unit.d/$PROTECT_FILE" "$body"
}

# 7b: root-side drop-ins, reload, apply scores to running processes.
protect_system() {
  local u
  system_dropin user.slice Slice MemoryLow=2G
  system_dropin "user-${AI_UID}.slice" Slice MemoryLow=2G
  system_dropin "user@${AI_UID}.service" Service MemoryLow=2G OOMScoreAdjust=-900
  if [ ${#REMOTE_UNITS[@]} -gt 0 ]; then
    system_dropin system.slice Slice MemoryLow=512M
    for u in "${REMOTE_UNITS[@]}"; do
      system_dropin "$u" Service MemoryLow=256M OOMScoreAdjust=-900
    done
  fi
  run systemctl daemon-reload
  # OOMScoreAdjust applies at exec; give running main processes the score now.
  for u in "user@${AI_UID}.service" ${REMOTE_UNITS[@]+"${REMOTE_UNITS[@]}"}; do
    if [ "$DRY_RUN" = 1 ]; then
      cmd_echo "write oom_score_adj of $u main PID from \"systemctl show -p OOMScoreAdjust\""
      continue
    fi
    local pid; pid=$(systemctl show --property=MainPID --value "$u")
    if [ "${pid:-0}" -gt 0 ]; then
      systemctl show --property=OOMScoreAdjust --value "$u" >"/proc/$pid/oom_score_adj" || true
    fi
  done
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
    cmd_echo "[as $AI_USER] sh -s   # restore systemd-oomd watch (best effort)"
    return 0
  fi
  restore_oomd_script | as_user 'sh -s' || true
}

# 7c: user-side drop-ins, reload, restart T3.
protect_user() {
  local d="$AI_HOME/.config/systemd/user"
  write_user_file "$d/app.slice.d/$PROTECT_FILE" $'[Slice]\nMemoryLow=1536M'
  write_user_file "$d/init.scope.d/$PROTECT_FILE" $'[Scope]\nMemoryLow=256M'
  write_user_file "$d/t3code.service.d/$PROTECT_FILE" $'[Service]\nOOMScoreAdjust=-900'
  as_user 'systemctl --user daemon-reload'
  restore_oomd_watch
  as_user 't3 service restart'
}

step_protect() {
  log "Step 7: memory protection (mirrors T3 Code 0.1.14)"
  if [ "$DRY_RUN" != 1 ] && ! grep -qw memory /sys/fs/cgroup/cgroup.controllers 2>/dev/null; then
    warn "Kernel memory cgroup controller not available: only OOM scores will apply"
  fi
  detect_remote_units
  info "Protected remote-access units: ${REMOTE_UNITS[*]:-none}"
  protect_manager_defaults
  protect_system
  protect_user
  # 7d: verify
  if [ "$DRY_RUN" = 1 ]; then
    as_user "t3 service status   # expect: Memory protection: on"
    SUMMARY_MEMORY="would be enabled"
    return 0
  fi
  # Right after the restart the service may still be starting: retry for ~20s.
  local out="" i
  for i in $(seq 1 10); do
    out=$(as_user 't3 service status' 2>&1 || true)
    grep -qi 'memory protection: *on' <<<"$out" && break
    [ "$i" -eq 10 ] || sleep 2
  done
  if grep -qi 'memory protection: *on' <<<"$out"; then
    ok "Memory protection: on"
    SUMMARY_MEMORY="on"
  else
    SUMMARY_MEMORY="NOT confirmed"
    warn "'t3 service status' does not show 'Memory protection: on'. Check with: sudo -iu $AI_USER t3 service status"
  fi
}

# ---------------------------------------------------------------- step 8
copy_authorized_keys() {
  local src_home src dst="$AI_HOME/.ssh/authorized_keys"
  if [ -z "$KEYS_FROM" ]; then
    warn "No source user for SSH keys (not run through sudo). Use --authorized-keys-from USER or add keys yourself"
    return 0
  fi
  if [ "$DRY_RUN" = 1 ]; then
    cmd_echo "append keys from ~$KEYS_FROM/.ssh/authorized_keys to $dst (skip duplicates; 700/600; owner $AI_USER)"
    return 0
  fi
  src_home=$(getent passwd "$KEYS_FROM" | cut -d: -f6) || true
  [ -n "$src_home" ] || die "User '$KEYS_FROM' not found (--authorized-keys-from)"
  src="$src_home/.ssh/authorized_keys"
  if [ ! -s "$src" ]; then warn "$src is missing or empty; no keys copied"; return 0; fi
  install -d -m 700 -o "$AI_USER" -g "$AI_USER" "$AI_HOME/.ssh"
  touch "$dst"
  local line n=0
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    if ! grep -qxF -- "$line" "$dst"; then printf '%s\n' "$line" >>"$dst"; n=$((n + 1)); fi
  done <"$src"
  chown "$AI_USER:$(id -gn "$AI_USER")" "$dst"
  chmod 600 "$dst"
  # SELinux (RHEL/Rocky): files written by root need the ssh_home_t label or sshd ignores them.
  if command -v restorecon >/dev/null 2>&1; then restorecon -R "$AI_HOME/.ssh" || warn "restorecon failed on $AI_HOME/.ssh"; fi
  info "Added $n new key line(s) from $KEYS_FROM"
}

# Print the Allow* line to add when sshd restricts logins and excludes the AI user.
check_sshd_allow() {
  [ "$DRY_RUN" != 1 ] || { info "(would check sshd AllowUsers/AllowGroups)"; return 0; }
  local cfg
  if command -v sshd >/dev/null 2>&1 || [ -x /usr/sbin/sshd ]; then
    cfg=$("$(command -v sshd || echo /usr/sbin/sshd)" -T 2>/dev/null || true)
  else
    cfg=$(cat /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)
  fi
  local users groups
  users=$(grep -i '^allowusers ' <<<"$cfg" | head -n1 || true)
  groups=$(grep -i '^allowgroups ' <<<"$cfg" | head -n1 || true)
  if [ -n "$users" ] && ! grep -qw -- "$AI_USER" <<<"$users"; then
    warn "sshd has AllowUsers without '$AI_USER'. Add this line to sshd_config and reload sshd:"
    info "AllowUsers ${users#* } $AI_USER"
  fi
  if [ -n "$groups" ]; then
    local g ok=0
    for g in $(id -nG "$AI_USER"); do grep -qw -- "$g" <<<"$groups" && ok=1; done
    [ "$ok" = 1 ] || warn "sshd has AllowGroups and '$AI_USER' is in none of them. Add one of its groups, or: $groups -> add a group of $AI_USER"
  fi
}

step_ssh() {
  log "Step 8: SSH login for $AI_USER"
  if [ "$COPY_KEYS" = 1 ]; then copy_authorized_keys; else info "Skipping key copy (--no-copy-keys)"; fi
  check_sshd_allow
}

# ---------------------------------------------------------------- step 9
step_access() {
  log "Step 9: access"
  if [ "$LAN" = 1 ]; then
    warn "--lan: anyone on the LAN/tailnet can reach the port; the pairing code is the only lock. Use it only on a private network that holds just your own devices (WireGuard, Tailscale)"
    as_user 't3 up --lan'
    SUMMARY_ACCESS="LAN/tailnet (pairing code required)"
  fi
  if [ "$CONNECT" = 1 ]; then
    if [ "$DRY_RUN" = 1 ]; then
      as_user 't3 up --connect   # interactive, needs a tty'
    elif [ -t 0 ] && [ -t 1 ]; then
      info "Starting T3 Connect sign-in; follow the link T3 prints in your browser"
      as_user 't3 up --connect'
      SUMMARY_ACCESS="$SUMMARY_ACCESS + T3 Connect"
    else
      warn "No tty: skipping --connect. Run later: sudo -iu $AI_USER t3 up --connect"
    fi
  fi
  [ "$LAN" = 1 ] || [ "$CONNECT" = 1 ] || info "Default: local only. Connect over SSH (see summary)"
}

# ---------------------------------------------------------------- step 10
step_summary() {
  log "Step 10: summary"
  local ver="(unknown)" status="(unknown)"
  if [ "$DRY_RUN" != 1 ]; then
    ver=$(as_user 't3 --version' 2>/dev/null | tail -n1 || true)
    status=$(as_user 't3 service status' 2>&1 | head -n1 || true)
  fi
  local mem_color="" sudo_color=""
  case "$SUMMARY_MEMORY" in on) mem_color=$O_GREEN ;; "NOT confirmed") mem_color=$O_YELLOW ;; esac
  case "$SUMMARY_SUDO" in none) sudo_color=$O_GREEN ;; "NOT confirmed") sudo_color=$O_YELLOW ;; esac
  printf '    User:              %s (uid %s, sudo: %s)\n' "$AI_USER" "$AI_UID" "$(paint "$sudo_color" "$SUMMARY_SUDO")"
  printf '    T3 version:        %s\n' "$ver"
  printf '    Service:           %s\n' "$status"
  printf '    Memory protection: %s\n' "$(paint "$mem_color" "$SUMMARY_MEMORY")"
  printf '    Access:            %s\n' "$SUMMARY_ACCESS"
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
    printf '\nInstalled agents are not logged in. Log in once per agent:\n  sudo -iu %s\n' "$AI_USER"
    local a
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
  if [ "$uid" -eq 0 ]; then
    die "Do not run --uninstall as root. Switch to the AI user first, e.g.: sudo -iu NAME bash -s -- --uninstall < t3-cloud-setup.sh"
  fi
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
    if [ "$state" = active ]; then
      warn "Service t3code is still active. Check: systemctl --user status t3code"
      return 1
    fi
    ok "Service t3code: ${state:-not found}"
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
  if [ "$UNINSTALL" = 1 ]; then uninstall_main; return 0; fi
  step_preflight
  step_user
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
