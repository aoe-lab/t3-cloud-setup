<h1 align="center">t3-cloud-setup</h1>
<p align="center"><a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a></p>
<p align="center">Turn a fresh Linux server into a private cloud dev environment for T3 Code, with a dedicated AI user that has no sudo.</p>

**Let an AI agent install it.** Log in to the server with your administrator account and start a coding agent there (Claude Code, Codex, ...), or use an agent that already reaches the server through your own key-based SSH setup. Then paste this prompt. It contains no server address or account: keep those out of prompts.

```text
Set up this server as a T3 Code cloud dev box with https://github.com/aoe-lab/t3-cloud-setup.
AI user name: aidev.
1. Read README.md and t3-cloud-setup.sh in that repo first.
2. Show me the administrator commands from the Quick start (create the user,
   enable linger, memory protection, optionally the SSH key) and let me run
   them myself in a terminal. Do not run them yourself.
3. Switch to the AI user with "sudo -iu aidev". This is the only sudo command
   you may run; if it asks for a password, stop and ask me to do it. As that
   user, download the script as in Quick start step 4, run it with --dry-run,
   show me the plan, then run it for real.
4. Report the summary and anything still left for an administrator.
Never give the AI user sudo, and never run the script as root.
```

A script that turns a fresh Linux server into a private cloud dev environment for [T3 Code](https://t3.codes): a dedicated AI user with **no sudo**, T3 running as a persistent systemd user service, memory protection so a runaway agent cannot take down SSH, optional AI coding agents (any T3 Code provider: Claude Code, Codex, pi, Antigravity, Grok Build, OpenCode, Kiro, Muse Code, fx), and SSH login from your Mac. The administrator creates the AI user first; the script then runs **as that user, with no sudo and never as root**. Run it with `--dry-run` first to see the plan.

<p align="center"><img src="docs/images/install-run.jpg" alt="A real run on Rocky Linux 10.2: T3 Code installed, memory protection on, nothing left for an administrator" width="760"></p>

Repo: <https://github.com/aoe-lab/t3-cloud-setup> · Issues: <https://github.com/aoe-lab/t3-cloud-setup/issues> · License: MIT (see [LICENSE](LICENSE))

## What it does, and why

An administrator first uses `sudo` to create an ordinary user just for the AI (the examples use `aidev`). Then you switch to that user and run the script once. The script never uses sudo and never runs as root. As that user it installs T3 Code and keeps it running in the background. The T3 Code app on your own computer connects over SSH.

The steps that need root (create the user, enable linger, system-level memory protection, copy the public key) are written as commands in the Quick start. The administrator runs them.

**The key safeguard: the AI user has no sudo.** When the AI runs commands or edits files on the server, it can only touch that user's own directories. It cannot change the system or reach your administrator account. The script runs as that user. It stops with an error if the current user is in the sudo / wheel / admin group, or if `sudo -n true` or `sudo -n -l` succeeds. There is no switch to skip this check.

The script does these steps in order (each prints progress, and running it again is safe):

1. Check: Linux, systemd, not root, `curl` / `tar` / `sha256sum` (or `shasum`) present.
2. Check that the current user has no sudo (not in a sudo / wheel / admin group, and both `sudo -n true` and `sudo -n -l` fail).
3. Check that the administrator enabled `loginctl enable-linger`. Set `XDG_RUNTIME_DIR` and `DBUS_SESSION_BUS_ADDRESS` itself. Check that `systemctl --user` works.
4. Add `~/.local/bin` to the user's `~/.profile` and `~/.bashrc`, so non-interactive login shells find `t3`, `claude` and the like.
5. Install the T3 command line as this user and run `t3 service install` to make it a persistent service.
6. (Optional `--agents`) Install AI coding agents. Install only, no login.
7. Memory protection (on by default): write the user-level part. The system-level part needs root, so the script only prints the commands for the administrator in the summary.
8. Check whether the AI user has an SSH public key, and check sshd `AllowUsers` / `AllowGroups`. If there is no key, print the administrator commands in the summary.
9. Access: by default T3 listens on this machine only and you connect over SSH. Optional `--lan` and `--connect`.
10. Print a summary: what was installed, and what an administrator still has to do.

T3 never runs as root, and neither does this script (running it as root is an error). The script does not print tokens, pairing codes or private keys.

## Requirements

- Linux with systemd. Rocky / RHEL and Ubuntu / Debian families both work. (A minimal Debian / Ubuntu install may lack `dbus-user-session`. The script says so when the user bus does not appear.)
- An administrator account with sudo (used to create the user) that can already log in with an SSH public key.
- The server can reach `t3.codes`. When you install agents, it also needs their download addresses (see the table below).
- `curl` and `tar` on the server. If you pick `pi`, `grok` or `opencode` and the server has no usable Node.js, `xz` is needed too.

## Quick start

Three administrator steps, then the AI user runs the script. The examples use the user name `aidev`. Change it to yours.

**1. Administrator: create the user and enable linger** (run in an account with sudo)

```bash
sudo useradd -m -s /bin/bash aidev     # no wheel / sudo group, no password
sudo loginctl enable-linger aidev      # without it, services stop when the last login ends
```

These two commands are the same on Rocky / RHEL and on Debian / Ubuntu (on both, `useradd` creates a group with the same name by default). A minimal Debian / Ubuntu install needs `sudo apt install dbus-user-session`. Without it the user bus does not start and the script stops with an error.

**2. Administrator (optional): give the AI user an SSH public key** (copies the keys from your own account)

```bash
home=$(getent passwd aidev | cut -d: -f6)
sudo -H -u aidev sh -c 'umask 077; mkdir -p ~/.ssh; cat >> ~/.ssh/authorized_keys' < ~/.ssh/authorized_keys   # run once; running again appends duplicate lines
command -v restorecon >/dev/null && sudo restorecon -R "$home/.ssh"                                          # needed with SELinux (RHEL / Rocky)
```

The file is written by `aidev` itself, not by root, so a symbolic link in `aidev`'s home cannot make root write somewhere else. `restorecon` runs as root; it does not follow links.

You can skip the key and log in to this user another way. The script only warns about sshd `AllowUsers` / `AllowGroups`, and it cannot read them when `/etc/ssh/sshd_config` or a file under `/etc/ssh/sshd_config.d/` is not readable (mode 600 on RHEL family). In that case it names the files it could not read, warns, and you can check with `sudo sshd -T | grep -i '^allow'`. It does not change the sshd configuration.

**3. Administrator: the system part of memory protection** (the drop-ins that need root. If you do not want memory protection, skip this step and add `--no-protect` to the script)

```bash
uid=$(id -u aidev)
sudo env uid="$uid" bash -s <<'EOF'
set -e
case "$uid" in ''|*[!0-9]*) echo "bad uid: '$uid'" >&2; exit 1 ;; esac
w() { mkdir -p "/etc/systemd/system/$1.d"; printf '%s\n' "${@:2}" >"/etc/systemd/system/$1.d/90-t3code-protect.conf"; }
w user.slice '[Slice]' MemoryLow=2G
w "user-$uid.slice" '[Slice]' MemoryLow=2G
w "user@$uid.service" '[Service]' MemoryLow=2G OOMScoreAdjust=-900
w system.slice '[Slice]' MemoryLow=512M
units=()
for u in tailscaled.service ssh.service sshd.service; do   # only those that exist; if sshd is an alias, write it once
  [ "$(systemctl show --property=LoadState --value "$u")" = loaded ] || continue
  id=$(systemctl show --property=Id --value "$u")
  case " ${units[*]:-} " in *" $id "*) ;; *) units+=("$id"); w "$id" '[Service]' MemoryLow=256M OOMScoreAdjust=-900 ;; esac
done
systemctl daemon-reload
# OOMScoreAdjust only applies when a process starts; set it now on the running main processes
for u in "user@$uid.service" ${units[@]+"${units[@]}"}; do
  pid=$(systemctl show --property=MainPID --value "$u")
  if [ "${pid:-0}" -gt 0 ]; then systemctl show --property=OOMScoreAdjust --value "$u" >"/proc/$pid/oom_score_adj" || true; fi
done
EOF
```

Do this step before step 4, so T3 starts with its OOM score already allowed. You can also do step 4 first: the script's summary prints this same block, with your uid filled in and only the sshd / tailscaled units that exist on this machine. In that order T3 is already running with the old score, so afterwards restart it as the AI user (`t3 service restart`, or run the script again) and check that `t3 service status` shows `Memory protection: on`. When the system part is in place, the script also reads the T3 process's `/proc/<pid>/oom_score_adj` and warns if it is not -900.

**4. AI user: download the script, dry-run first, then run it**

```bash
sudo -iu aidev                                       # switch to the AI user (it has no sudo)
curl -fsSLO https://raw.githubusercontent.com/aoe-lab/t3-cloud-setup/main/t3-cloud-setup.sh
less t3-cloud-setup.sh                               # read the script first
bash t3-cloud-setup.sh --dry-run                     # then look at the plan; changes nothing
bash t3-cloud-setup.sh                               # run it for real once it looks right
```

The script never uses sudo. It exits with an error if it runs as root or if the current user has sudo. It also errors if linger is not enabled, and prints the one command the administrator must run (in `--dry-run` it only warns). When it finishes, read the "Still needs an administrator" part of the summary. Any administrator step not done yet (system-level memory protection, SSH public key) is printed there together with its commands.

You can also clone the whole repo (handy for checking out a version or reading the history). Then put the script somewhere the AI user can read, for example `/tmp`. Do not use `curl ... | bash`, which runs a script you have not read.

Output is graded: step titles (bold blue), `OK` (green), `WARN` (yellow), `ERROR` (red), and commands about to run (cyan, starting with `+`). Colors only show in a terminal. When piped or redirected the output is plain text, so you can `grep` it.

**Run `--dry-run` first.** It only prints the commands that would run and the contents of the files it would write. Nothing changes. `--dry-run` and `--help` also work on macOS (checks that need loginctl / systemctl are skipped and only the plan is printed). A real run supports Linux only.

## Options

| Option | What it does |
|---|---|
| `--agents LIST` | Install AI coding agents for the AI user, comma separated: `claude`, `codex`, `pi`, `antigravity`, `grok`, `opencode`, `kiro`, `muse`, `fx`, or `none` (details in the table below). Default `none` (install none). You can pick several, for example `--agents claude,codex`. Install only, no login |
| `--claude` | Same as `--agents claude` (old spelling, kept for compatibility) |
| `--lan` | Run `t3 up --lan`, which allows LAN and tailnet connections |
| `--connect` | As the last step, run `t3 up --connect` interactively (T3 Connect; you sign in in a browser). Without a tty it is skipped and the command is printed |
| `--no-protect` | No memory protection: the user-level part is not written, and the administrator commands for the system part are not printed |
| `--no-protect-sshd` | Protect only the AI user's services, not sshd / tailscaled (the administrator commands in the summary leave them out) |
| `--port N` | Port for this T3 service. Default is T3's own 3773. **When a second person (a second T3 user) runs the script on the same machine, you must pick another port** (for example `--port 3774`), or the two services fight over one port. It is written to the user's `~/.t3/service.env` |
| `--uninstall`, `--undo` | Run by the AI user itself (no sudo): stop and remove the T3 user service and keep everything else. See "Uninstall / undo". Cannot be combined with install options |
| `--dry-run` | Only print the commands that would run and the contents of the files it would write |
| `--quiet` | Print only step titles, warnings, errors and the final summary (`--dry-run` still prints the commands) |
| `--verbose` | Also print every command that really runs (with a `+` prefix, to stderr). Cannot be combined with `--quiet` |
| `--no-color` | No colors. Setting the `NO_COLOR` environment variable ([no-color.org](https://no-color.org)) or `TERM=dumb` also turns them off |
| `--color=always` | Colors even when the output is not a terminal, handy in CI logs |
| `--help`, `-h` | List all options |

### Optional AI coding agents

The names for `--agents` are the T3 Code providers (see the [T3 docs](https://t3.codes/docs/install)). All nine can be installed automatically. Each goes into the AI user's own directories (`~/.local/bin` and so on), so no root is needed. Install only, no login.

| Option name | Command | Auto-install by the script | Needs Node.js | Login command | Source |
|---|---|---|---|---|---|
| `claude` | `claude` | Yes: `curl -fsSL https://claude.ai/install.sh \| bash` | No | `claude auth login` | [Official docs](https://code.claude.com/docs/en/setup) |
| `codex` | `codex` | Yes: `curl -fsSL https://chatgpt.com/codex/install.sh \| sh` | No | `codex login` | [openai/codex](https://github.com/openai/codex), [T3 Codex page](https://t3.codes/docs/providers-codex) |
| `pi` | `pi` | Yes: `npm install -g --ignore-scripts @earendil-works/pi-coding-agent` | Yes, 22.19+ | Run `pi`, then type `/login` | [earendil-works/pi](https://github.com/earendil-works/pi/tree/main/packages/coding-agent), [T3 Pi page](https://t3.codes/docs/providers-pi) |
| `antigravity` | `agy` | Yes: `curl -fsSL https://antigravity.google/cli/install.sh \| bash` | No | Run `agy`. It prints a link. Sign in in your computer's browser, then paste the code the page gives back into the terminal | [Antigravity docs](https://antigravity.google/docs/getting-started), [login notes](https://antigravity.google/docs/install), [T3 Antigravity page](https://t3.codes/docs/providers-antigravity) |
| `grok` (Grok Build) | `grok` | Yes: `curl -fsSL https://x.ai/cli/install.sh \| bash` | Yes, 22.13+ (T3's Grok Build page requires it) | `grok login --device-auth` (for servers without a browser) | [xai-org/grok-build](https://github.com/xai-org/grok-build), [T3 Grok page](https://t3.codes/docs/providers-grok) |
| `opencode` | `opencode` | Yes: `npm install -g @opencode/cli` | Yes (via npm). The official docs give no version, so the script uses the same 22.19+ | Run `opencode`, then type `/connect` | [OpenCode docs](https://opencode.ai/docs/), [T3 OpenCode page](https://t3.codes/docs/providers-opencode) |
| `kiro` | `kiro-cli` | Yes: `curl -fsSL https://cli.kiro.dev/install \| bash` | No | `kiro-cli login` (on a server it uses a device code you enter in any browser) | [Kiro docs](https://kiro.dev/docs/cli/installation/), [login notes](https://kiro.dev/docs/getting-started/authentication/), [T3 Kiro page](https://t3.codes/docs/providers-kiro) |
| `muse` (Muse Code) | `muse` | Yes: `curl -fsSL https://dev.meta.ai/install.sh \| bash` | No | Run `muse` and sign in when prompted (the T3 docs say `muse login`) | [Muse Code docs](https://dev.meta.ai/docs/muse-code), [T3 Muse page](https://t3.codes/docs/providers-muse) |
| `fx` | `fx` | Yes: `curl -fsSL https://fx.sh/setup.sh \| bash` | No | `fx login` | [fx docs](https://fx.sh/docs/getting-started/installation), [login](https://fx.sh/docs/getting-started/authentication), [T3 fx page](https://t3.codes/docs/providers-fx) |

Notes:

- **Node.js is installed only when you pick `pi`, `grok` or `opencode`.** The AI user has no sudo and cannot use the system package manager, so the script does this. If the server already has Node.js 22.19 or newer with npm, it uses that. Otherwise it downloads the official LTS binary from nodejs.org, checks it against `SHASUMS256.txt`, and unpacks it into the user's `~/.local`. Then it runs `npm config set prefix ~/.local`, so `npm i -g` needs no root afterwards.
- Third-party install scripts always run non-interactively: no terminal (`setsid`), stdin from `/dev/null`, and `CODEX_NON_INTERACTIVE=1`, `CI=1` set. So they never ask "start it now?". `kiro` gets `--force` (a switch of its official script: replace an existing install without asking).
- If one agent fails to install, the script prints a WARN and goes on to the next. The summary lists "installed" and "FAILED" separately and prints login commands only for the ones that worked.
- After installing, the script checks each agent with `sh -lc "command -v <command>"`. If it is not found, it prints a WARN and does not exit.
- **The script does not log in.** At the end the summary prints the login command for each agent you chose. Logging in on a server prints a link. Finish it in your computer's browser.
- OpenCode also has an official `curl -fsSL https://opencode.ai/v2/install | bash`. It puts the program in `~/.opencode/bin`, which is not on the PATH the script sets up, so the script uses the npm route.
- The official `fx` docs say Linux is supported. T3's fx page sets requirements for macOS versions. How newer versions behave on Linux was not checked.
- **Gemini CLI is not offered.** It is not in T3's provider list (Google's agent in T3 is `antigravity`).
- **ACP agents**: T3 can connect to any ACP agent (GitHub Copilot and others). Add them in Settings → Providers → Add provider, see [T3's ACP page](https://t3.codes/docs/providers-acp). This is not an `--agents` option and the script does not install them.

## Typical use

**Minimal install, no agents** (install them later yourself, or log in the way T3 provides):

```bash
bash t3-cloud-setup.sh
```

**Install Claude and Codex so they can review each other**:

```bash
bash t3-cloud-setup.sh --agents claude,codex
# then log in to each (you are already aidev, no need to switch)
export PATH="$HOME/.local/bin:$PATH"   # only in this session: it started before the script added the PATH line
claude auth login
codex login
```

**A second person on the same machine** (the administrator creates another user, `aidev2`; the second user takes another port):

```bash
sudo -iu aidev2
bash t3-cloud-setup.sh --port 3774 --agents claude
```

**After installing, connect over SSH**: see the next section.

**`--lan`, only on a private network that holds just your own devices**:

```bash
bash t3-cloud-setup.sh --lan
```

The risk of `--lan`: as T3's own docs say, anyone on the network can reach the port and only the pairing code stops them. Use it only on WireGuard, Tailscale or a similar network that holds only your own devices.

## After it finishes: connect from your Mac

1. `brew install --cask t3-code`
2. Add to `~/.ssh/config`:
   ```
   Host mycloud
     HostName <server address>
     User aidev
   ```
3. Open T3 Code: Settings → Environments → Add environment → SSH, and enter `mycloud`.

If you used `--agents`, log in once first: `ssh mycloud`, then run the login command for each agent (see the table above).

## Test results on Rocky Linux 10.2

The current flow (the administrator creates the user, then the AI user runs the script after `sudo -iu`, with no sudo) was run for real on one Rocky Linux 10.2 machine, with `--port 3774 --agents claude,codex,antigravity,pi`. It worked:

- The account checks passed.
- Linger and `systemctl --user` worked.
- T3 0.1.14 was installed as a service and listened on `127.0.0.1:3774`.
- Claude Code, Codex, Antigravity (`agy`) and pi were installed.
- Memory protection showed `on`.
- Running the script again was safe.
- `--dry-run` changed nothing.

CI's `install` job has not passed yet, so CI does not verify a real install. CI runs lint and the dry-runs.

Earlier results, from the previous flow (an administrator ran the script as root with `sudo`; the same machine, then uninstalled with `--uninstall`). These were not repeated for the current flow, except that `--uninstall` is unchanged:

- `sudo -l -U` showed that the AI user cannot use sudo.
- `--port 3774` worked: the second T3 service listened only on `127.0.0.1:3774` and did not clash with the existing 3773 on the same machine.
- With SELinux Enforcing, `~/.ssh/authorized_keys` had the label `ssh_home_t` and public-key login worked.
- `sh -lc "command -v t3 claude"` found both commands.
- T3 0.1.14 worked. Claude Code 2.1.337, Codex CLI 0.174.0, Antigravity CLI (`agy`) and pi were all installed, with no prompt appearing during the installs.
- `--uninstall` run by the AI user itself (no sudo): the service was removed, 3774 stopped listening, and the other T3 service on 3773 on the same machine was not affected.
- Ctrl+C during the install stopped it: the script forwards the interrupt, stops the running third-party installer, then exits.
- Right after a service restart, `t3 service status` sometimes did not show `Memory protection: on` yet, and it appeared a few seconds later. The script now checks every 2 seconds for up to about 20 seconds, and warns only on timeout.

The install branches for grok, opencode, kiro, muse and fx have not been run on a real machine. In this run, Node.js was the v26 already on the machine.

## What memory protection writes

It copies T3 0.1.14's `serviceProtection.ts`. Re-check it when the T3 version changes.

| Written by | Location | File (all named `90-t3code-protect.conf`) | Content |
|---|---|---|---|
| AI user (script) | `~/.config/systemd/user.conf.d/` | | `DefaultOOMScoreAdjust=200` (written first) |
| Administrator | `/etc/systemd/system/user.slice.d/` | | `MemoryLow=2G` |
| Administrator | `user-<uid>.slice.d/` | | `MemoryLow=2G` |
| Administrator | `user@<uid>.service.d/` | | `MemoryLow=2G`, `OOMScoreAdjust=-900` |
| Administrator (when protecting sshd) | `system.slice.d/` | | `MemoryLow=512M` |
| Administrator (when protecting sshd) | `sshd.service.d/`, `ssh.service.d/`, `tailscaled.service.d/` (only those that exist) | | `MemoryLow=256M`, `OOMScoreAdjust=-900` |
| AI user (script) | `~/.config/systemd/user/app.slice.d/` | | `MemoryLow=1536M` |
| AI user (script) | `init.scope.d/` | | `MemoryLow=256M` |
| AI user (script) | `t3code.service.d/` | | `OOMScoreAdjust=-900` |

The script has no root, so it writes only the "AI user" files. After writing them it runs `systemctl --user daemon-reload`, restores the systemd-oomd watch settings, and runs `t3 service restart`. The administrator writes the "Administrator" files with step 3 of the Quick start. The summary prints the same commands. The script tells whether the administrator part is done by checking whether `/etc/systemd/system/.../90-t3code-protect.conf` exists. If not, the summary says "user part written; system part waits for an administrator". If it exists, the script checks `t3 service status` for `Memory protection: on`, and warns (without exiting) if it is not there within about 20 seconds. `--no-protect` skips both parts and prints no commands.

**Undo**: to stop the service use `--uninstall`. To undo only memory protection and keep the user, see the end of "Uninstall / undo".

## Uninstall / undo

`--uninstall` (alias `--undo`) is run by **the AI user itself**, **without sudo**. It only stops and removes T3's user service. The user stays:

```bash
# In the administrator's directory (where the script file is), hand the script to aidev on standard input:
sudo -iu aidev bash -s -- --uninstall --dry-run < t3-cloud-setup.sh   # look first
sudo -iu aidev bash -s -- --uninstall < t3-cloud-setup.sh
```

`sudo -iu` first moves to aidev's home directory, and aidev cannot read files in the administrator's directory. That is why the script is passed on standard input with `< t3-cloud-setup.sh`. If you would rather not keep the file, you can use `curl -fsSL https://raw.githubusercontent.com/aoe-lab/t3-cloud-setup/main/t3-cloud-setup.sh | sudo -iu aidev bash -s -- --uninstall`. If you are already in the aidev account and have the script at hand, just run `bash t3-cloud-setup.sh --uninstall`.

Running as root is an error and tells you to switch to the AI user. What the script does:

1. Find `t3` (PATH, `~/.local/bin`, `~/.t3/bin`) and run `t3 service uninstall`. If `t3` is not found, or the service is already gone, it only prints a note and exits normally.
2. Confirm with `systemctl --user is-active t3code` that the service is stopped, confirm with `ss` that the port is no longer listening, and print the results.

**Removed**: T3's user service. **Kept**: the T3 program, every agent, Node.js, the memory protection files, and the user itself. It cannot be combined with install options (`--agents`, `--lan`, `--port` and so on).

**To remove everything**, ask the administrator to run this (replace `aidev` with the real user name):

```bash
uid=$(id -u aidev)
sudo loginctl disable-linger aidev; sudo loginctl terminate-user aidev   # stop its processes first, or userdel fails
sudo userdel -r aidev        # deletes everything in its home directory; check first
sudo rm -f /etc/systemd/system/user-"$uid".slice.d/90-t3code-protect.conf \
           /etc/systemd/system/user@"$uid".service.d/90-t3code-protect.conf
sudo systemctl daemon-reload
```

Get the uid before `userdel`. The `user-<uid>.slice.d` and `user@<uid>.service.d` files are removed because a new user may get the same uid later and would inherit them.

The machine-wide files (`90-t3code-protect.conf` under `user.slice.d`, `system.slice.d`, `sshd.service.d`, `ssh.service.d`, `tailscaled.service.d`) are harmless, and another T3 user may be using them. Delete them by hand only after you are sure nobody else needs them:

```bash
sudo rm -f /etc/systemd/system/{user.slice,system.slice,sshd.service,ssh.service,tailscaled.service}.d/90-t3code-protect.conf
sudo systemctl daemon-reload
```

To undo only memory protection and keep the user: delete every `90-t3code-protect.conf` listed in the table in "What memory protection writes", then run `daemon-reload`. For the user part, also run `systemctl --user daemon-reload` and `t3 service restart`.

## Known limitations

- The current flow was run for real only on one Rocky Linux 10.2 machine (see above). CI's `install` job has not passed yet, so CI does not verify it. Ubuntu / Debian and the install branches for grok, opencode, kiro, muse and fx have not been tested on real machines. Use `--dry-run` to see the plan first, then try it on a fresh machine you can throw away.
- Memory protection copies T3 0.1.14. The implementation may change when T3 is upgraded. Compare with `t3 service protect`.
- In the default Ubuntu `~/.bashrc` template, non-interactive shells return early, so the line that really works is in `~/.profile`. On RHEL-family systems `~/.bash_profile` reads `~/.bashrc`.
- A newly created user has no password and logs in with an SSH public key. Some distributions refuse to log in a locked account (this needs `UsePAM yes`).
- The "no sudo" check looks at the groups (sudo / wheel / admin), `sudo -n true` and `sudo -n -l`. A sudo rule that asks for a password, for a user in none of those groups, cannot be seen. Membership of the `docker`, `lxd`, `libvirt` or `disk` group is equal to root access on most systems. The script only warns about it and does not refuse.
- The script cannot do root work for the administrator. If linger is off it stops with an error. For the system-level memory protection and the SSH public key it only prints commands. It judges whether the administrator part is done by whether `/etc/systemd/system/.../90-t3code-protect.conf` exists and whether `~/.ssh/authorized_keys` has content.
- The script only warns about `AllowUsers` / `AllowGroups`. It does not change the sshd configuration, and it cannot see restrictions inside `Match` blocks. When `/etc/ssh/sshd_config` or a file under `/etc/ssh/sshd_config.d/` is not readable by the AI user, the check is incomplete: it names those files and prints a warning with `sudo sshd -T | grep -i '^allow'`.
- Without the memory cgroup controller in the kernel (for example the default on a Raspberry Pi), only the OOM scores apply.
- The Node.js binary supports only x86_64 and arm64 Linux (glibc).
- Linux with systemd only. It does not touch the firewall.
- CI's `install` job runs on a GitHub Ubuntu runner. It first uses sudo to create `aidev` and enable linger, then runs the real install as `aidev` (install, repeat install, uninstall). It has not passed yet. It depends on the runner's systemd user services and the internet, and a runner image or network change can make it fail, so it is not required for merging (see [CONTRIBUTING.md](CONTRIBUTING.md)).

## Maintenance and contributing

This repo is maintained on a best-effort basis:

- [Issues](https://github.com/aoe-lab/t3-cloud-setup/issues) may not get a reply. If you hit a problem, the best thing is to open a [PR](https://github.com/aoe-lab/t3-cloud-setup/pulls).
- For how to check changes locally, what a PR must say, and what each CI check means, see [CONTRIBUTING.md](CONTRIBUTING.md). `main` is protected, so every change goes through a PR.
- When you open a PR, say which distribution and which T3 Code version you tested on. The memory protection part follows T3's implementation, and it is the part most likely to need changes after a T3 upgrade.
- You are welcome to fork and change it for your own needs. If you improve something, please send it back as a PR so the next person gets it too.

## License

MIT. Use it, change it, use it commercially. Keep the copyright notice.
