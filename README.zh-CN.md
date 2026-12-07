<h1 align="center">t3-cloud-setup</h1>
<p align="center"><a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a></p>
<p align="center">把一台全新的 Linux 服务器变成 T3 Code 的私有云开发环境，配一个没有 sudo 的专用 AI 用户。</p>

**让 AI agent 帮你装。** 先用管理员账号登录到服务器，在上面打开一个编程 agent（Claude Code、Codex 等）；或者用一个已经通过你自己配好的免密 SSH 连到服务器的 agent。再把下面这段 prompt 贴给它。prompt 里不写服务器地址和账号，这些信息不要放进 prompt。

```text
用 https://github.com/aoe-lab/t3-cloud-setup 把这台服务器配成 T3 Code 云开发机。
AI 用户名：aidev。
1. 先读这个仓库的 README.zh-CN.md 和 t3-cloud-setup.sh。
2. 把“快速开始”里的管理员命令（建用户、开 linger、内存保护，可选的 SSH 公钥）
   列给我看，由我自己在终端里执行；你不要自己执行这些命令。
3. 用 "sudo -iu aidev" 切到 AI 用户。你只可以执行这一条带 sudo 的命令；
   它要密码时停下来，让我来执行。切过去以后按“快速开始”第 4 步下载脚本，
   先用 --dry-run 运行，把计划给我看，再正式运行。
4. 报告摘要，以及还需要管理员做的事。
不要给 AI 用户 sudo，也不要以 root 运行脚本。
```

一个脚本，把一台全新的 Linux 服务器变成 [T3 Code](https://t3.codes) 的私有云开发环境：一个**没有 sudo** 的专用 AI 用户，T3 作为 systemd 用户服务常驻运行，内存保护让失控的 agent 拖不垮 SSH，可选安装 AI 编程 agent（T3 Code 支持的 provider：Claude Code、Codex、pi、Antigravity、Grok Build、OpenCode、Kiro、Muse Code、fx），再从你的 Mac 用 SSH 连上来。管理员先建好 AI 用户，脚本再**以这个用户运行，不用 sudo，也不用 root**。先用 `--dry-run` 看计划。

<p align="center"><img src="docs/images/install-run.jpg" alt="在 Rocky Linux 10.2 上真实运行：T3 Code 装好、内存保护开启、没有留给管理员的事" width="760"></p>

仓库：<https://github.com/aoe-lab/t3-cloud-setup> · 问题反馈：<https://github.com/aoe-lab/t3-cloud-setup/issues> · 许可：MIT（见 [LICENSE](LICENSE)）

## 做了什么，为什么

管理员先在服务器上用 `sudo` 建一个专门给 AI 用的普通用户（示例 `aidev`），再切到这个用户跑一次脚本。脚本全程不用 sudo、不以 root 运行：它以这个用户装好 T3 Code 并让它一直在后台运行，你在自己电脑上的 T3 Code 通过 SSH 连上来用。需要 root 的几件事（建用户、开 linger、系统级内存保护、拷公钥）写成命令放在“快速开始”里，由管理员自己执行。

**关键防护：AI 用户没有 sudo。** AI 在服务器上跑命令、改文件，只能动这个用户自己的目录，动不了系统，也碰不到你的管理员账号。脚本以这个用户运行；当前用户属于 sudo / wheel / admin 组，或 `sudo -n true`、`sudo -n -l` 有一个能成功，脚本就报错停下，没有绕过开关。

脚本按顺序做这些事（每步打印进度，重复跑不会出错）：

1. 检查：Linux、systemd、不是 root、有 curl / tar / sha256sum（或 shasum）。
2. 确认当前用户没有 sudo（不在 sudo / wheel / admin 组，`sudo -n true` 和 `sudo -n -l` 都失败）。
3. 确认管理员已开 `loginctl enable-linger`，自己设好 `XDG_RUNTIME_DIR` 和 `DBUS_SESSION_BUS_ADDRESS`，确认 `systemctl --user` 能用。
4. 把 `~/.local/bin` 写进该用户的 `~/.profile` 和 `~/.bashrc`，非交互登录 shell 也能找到 `t3`、`claude` 等命令。
5. 以该用户安装 T3 命令行，运行 `t3 service install` 装成常驻服务。
6. （可选 `--agents`）安装 AI 编程 agent。只装不登录。
7. 内存保护（默认开）：写用户级部分；系统级部分要 root，脚本只在摘要里打印管理员要跑的命令。
8. 检查 AI 用户有没有 SSH 公钥、sshd 的 `AllowUsers` / `AllowGroups`；公钥没有就在摘要里打印管理员命令。
9. 访问方式：默认只听本机，用 SSH 连；可选 `--lan`、`--connect`。
10. 打印摘要：装好了什么、还需要管理员做什么。

永远不用 root 跑 T3，也不用 root 跑这个脚本（以 root 运行直接报错）。脚本不打印令牌、配对码、私钥。

## 前置条件

- Linux + systemd。Rocky / RHEL 系和 Ubuntu / Debian 系都可以。（Debian / Ubuntu 最小安装可能缺 `dbus-user-session`，脚本等不到用户总线时会提示。）
- 一个有 sudo 的管理员账号（建用户用），且已经能用 SSH 公钥登录。
- 服务器能访问 `t3.codes`；装 agent 时还要能访问对应的下载地址（见下表）。
- 服务器上有 `curl`、`tar`；选了 `pi`、`grok`、`opencode` 且服务器没有可用的 Node.js 时，还需要 `xz`。

## 快速开始

管理员三步，再由 AI 用户自己跑脚本。下面用户名用 `aidev`，换成你的。

**1. 管理员：建用户、开 linger**（在有 sudo 的账号里执行）

```bash
sudo useradd -m -s /bin/bash aidev     # 不加 wheel / sudo 组，不设密码
sudo loginctl enable-linger aidev      # 不开的话，退出登录服务就停
```

Rocky / RHEL 系和 Debian / Ubuntu 系这两条命令写法相同（两边的 `useradd` 默认都会建同名用户组）。Debian / Ubuntu 最小安装需要 `sudo apt install dbus-user-session`，否则用户总线起不来，脚本会报错。

**2. 管理员（可选）：给 AI 用户放 SSH 公钥**（把自己账号里已有的公钥拷过去）

```bash
home=$(getent passwd aidev | cut -d: -f6)
sudo -H -u aidev sh -c 'umask 077; mkdir -p ~/.ssh; cat >> ~/.ssh/authorized_keys' < ~/.ssh/authorized_keys   # 只执行一次，重复执行会追加重复行
command -v restorecon >/dev/null && sudo restorecon -R "$home/.ssh"                                          # SELinux（RHEL / Rocky）需要
```

文件由 `aidev` 自己写，不是 root 写，所以 `aidev` 家目录里的符号链接骗不了 root 写到别处。`restorecon` 以 root 运行，它不跟随链接。

不放公钥也行，你可以用别的方式登录这个用户。脚本只提示 sshd 的 `AllowUsers` / `AllowGroups`，不会改 sshd 配置；`/etc/ssh/sshd_config` 或 `/etc/ssh/sshd_config.d/` 下的文件读不了时（RHEL 系权限是 600）它查不全，会打印警告并列出读不了的文件，你可以自己用 `sudo sshd -T | grep -i '^allow'` 查。

**3. 管理员：内存保护的系统部分**（要 root 的几份 drop-in；不想要内存保护，跳过这步并给脚本加 `--no-protect`）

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
for u in tailscaled.service ssh.service sshd.service; do   # 存在的才写；sshd 是别名时只写一次
  [ "$(systemctl show --property=LoadState --value "$u")" = loaded ] || continue
  id=$(systemctl show --property=Id --value "$u")
  case " ${units[*]:-} " in *" $id "*) ;; *) units+=("$id"); w "$id" '[Service]' MemoryLow=256M OOMScoreAdjust=-900 ;; esac
done
systemctl daemon-reload
# OOMScoreAdjust 只在进程启动时生效；给正在跑的主进程立即设上
for u in "user@$uid.service" ${units[@]+"${units[@]}"}; do
  pid=$(systemctl show --property=MainPID --value "$u")
  if [ "${pid:-0}" -gt 0 ]; then systemctl show --property=OOMScoreAdjust --value "$u" >"/proc/$pid/oom_score_adj" || true; fi
done
EOF
```

这一步请在第 4 步之前做，这样 T3 启动时就能拿到它的 OOM 分数。也可以先跑第 4 步：脚本摘要会把这一段连同你的 uid 和这台机器上实际存在的 sshd / tailscaled 单元一起打印出来。按这个顺序做，T3 已经带着旧分数在跑，所以之后要以 AI 用户身份重启它（`t3 service restart`，或再跑一遍脚本），并确认 `t3 service status` 显示 `Memory protection: on`。系统部分做好后，脚本还会读 T3 进程的 `/proc/<pid>/oom_score_adj`，不是 -900 就打印警告。

**4. AI 用户：下载脚本、先 dry-run、再真跑**

```bash
sudo -iu aidev                                       # 切到 AI 用户（它没有 sudo）
curl -fsSLO https://raw.githubusercontent.com/aoe-lab/t3-cloud-setup/main/t3-cloud-setup.sh
less t3-cloud-setup.sh                               # 先看一遍脚本内容
bash t3-cloud-setup.sh --dry-run                     # 再看计划，不改系统
bash t3-cloud-setup.sh                               # 确认没问题再真跑
```

脚本全程不用 sudo。以 root 运行、或当前用户有 sudo，都会报错退出；linger 没开也报错并打印管理员要跑的那条命令（`--dry-run` 下只警告）。跑完后看摘要里“Still needs an administrator”一段：还没做的管理员步骤（系统级内存保护、SSH 公钥）会连命令一起打印出来。

也可以克隆整个仓库（方便切到某个版本、看提交记录），再切到 AI 用户时把脚本放在它读得到的地方，例如 `/tmp`。不建议 `curl ... | bash` 这种不看内容就运行的写法。

输出分级：步骤标题（蓝色粗体）、`OK`（绿）、`WARN`（黄）、`ERROR`（红）、将执行的命令（青色，`+` 开头）。只有在终端里才上色；被管道或重定向时是纯文本，可以放心 `grep`。

**推荐先跑 `--dry-run`。** 它只打印将执行的命令和要写的文件内容，什么都不改。`--dry-run` 和 `--help` 在 macOS 上也能跑（没有 loginctl / systemctl 的检查会跳过，只打印计划）；真正执行只支持 Linux。

## 选项

| 选项 | 作用 |
|---|---|
| `--agents LIST` | 给 AI 用户安装 AI 编程 agent，逗号分隔：`claude`、`codex`、`pi`、`antigravity`、`grok`、`opencode`、`kiro`、`muse`、`fx`，或 `none`（各家详情见下表）。默认 `none`（一个都不装）。可以多选，例如 `--agents claude,codex`。只装不登录 |
| `--claude` | 等同于 `--agents claude`（旧写法，保留兼容） |
| `--lan` | 运行 `t3 up --lan`，允许内网和 tailnet 连接 |
| `--connect` | 最后一步交互运行 `t3 up --connect`（T3 Connect，要在浏览器里登录）。没有 tty 就跳过并打印命令 |
| `--no-protect` | 不做内存保护：不写用户级部分，也不打印管理员要跑的系统级命令 |
| `--no-protect-sshd` | 只保护 AI 用户的服务，不保护 sshd / tailscaled（摘要里管理员命令不含它们） |
| `--port N` | 这个 T3 服务用的端口，默认是 T3 自己的 3773。**同一台机器上要给第二个人（第二个 T3 用户）再跑一遍时，必须换一个端口**（例如 `--port 3774`），否则两个服务抢同一个端口。写在该用户的 `~/.t3/service.env` 里 |
| `--uninstall`, `--undo` | 由 AI 用户自己跑（不要 sudo）：停掉并删掉 T3 用户级服务，其余都留着。见“卸载 / 还原”。不能和安装类选项同用 |
| `--dry-run` | 只打印将执行的命令和要写的文件内容 |
| `--quiet` | 只打印步骤标题、警告、错误和最后的摘要（`--dry-run` 下仍会打印将执行的命令） |
| `--verbose` | 额外打印每条真正执行的命令（带 `+` 前缀，写到 stderr）。不能和 `--quiet` 同用 |
| `--no-color` | 不上色。设了环境变量 `NO_COLOR`（[no-color.org](https://no-color.org)）或 `TERM=dumb` 也不上色 |
| `--color=always` | 输出不是终端时也上色，方便在 CI 日志里看 |
| `--help`, `-h` | 列出所有选项 |

### 可选的 AI 编程 agent

`--agents` 的名字就是 T3 Code 的 provider（见 [T3 文档](https://t3.codes/docs/install)）。九家都能自动安装，都装进 AI 用户自己的目录（`~/.local/bin` 等），不需要 root。只装不登录。

| 选项名 | 命令 | 脚本自动装 | 要 Node.js | 登录命令 | 出处 |
|---|---|---|---|---|---|
| `claude` | `claude` | 是：`curl -fsSL https://claude.ai/install.sh \| bash` | 否 | `claude auth login` | [官方文档](https://code.claude.com/docs/en/setup) |
| `codex` | `codex` | 是：`curl -fsSL https://chatgpt.com/codex/install.sh \| sh` | 否 | `codex login` | [openai/codex](https://github.com/openai/codex)、[T3 Codex 页](https://t3.codes/docs/providers-codex) |
| `pi` | `pi` | 是：`npm install -g --ignore-scripts @earendil-works/pi-coding-agent` | 是，22.19+ | 运行 `pi`，再输入 `/login` | [earendil-works/pi](https://github.com/earendil-works/pi/tree/main/packages/coding-agent)、[T3 Pi 页](https://t3.codes/docs/providers-pi) |
| `antigravity` | `agy` | 是：`curl -fsSL https://antigravity.google/cli/install.sh \| bash` | 否 | 运行 `agy`，它打印一个链接，在你电脑的浏览器里登录，再把页面给的授权码粘贴回终端 | [Antigravity 文档](https://antigravity.google/docs/getting-started)、[登录说明](https://antigravity.google/docs/install)、[T3 Antigravity 页](https://t3.codes/docs/providers-antigravity) |
| `grok`（Grok Build） | `grok` | 是：`curl -fsSL https://x.ai/cli/install.sh \| bash` | 是，22.13+（T3 的 Grok Build 页要求） | `grok login --device-auth`（无浏览器的服务器用） | [xai-org/grok-build](https://github.com/xai-org/grok-build)、[T3 Grok 页](https://t3.codes/docs/providers-grok) |
| `opencode` | `opencode` | 是：`npm install -g @opencode/cli` | 是（走 npm）。官方没写版本，脚本用同一套 22.19+ | 运行 `opencode`，再输入 `/connect` | [OpenCode 文档](https://opencode.ai/docs/)、[T3 OpenCode 页](https://t3.codes/docs/providers-opencode) |
| `kiro` | `kiro-cli` | 是：`curl -fsSL https://cli.kiro.dev/install \| bash` | 否 | `kiro-cli login`（服务器上走设备码，在任意浏览器输入码） | [Kiro 文档](https://kiro.dev/docs/cli/installation/)、[登录说明](https://kiro.dev/docs/getting-started/authentication/)、[T3 Kiro 页](https://t3.codes/docs/providers-kiro) |
| `muse`（Muse Code） | `muse` | 是：`curl -fsSL https://dev.meta.ai/install.sh \| bash` | 否 | 运行 `muse`，首次启动按提示登录（T3 文档写的是 `muse login`） | [Muse Code 文档](https://dev.meta.ai/docs/muse-code)、[T3 Muse 页](https://t3.codes/docs/providers-muse) |
| `fx` | `fx` | 是：`curl -fsSL https://fx.sh/setup.sh \| bash` | 否 | `fx login` | [fx 文档](https://fx.sh/docs/getting-started/installation)、[登录](https://fx.sh/docs/getting-started/authentication)、[T3 fx 页](https://t3.codes/docs/providers-fx) |

说明：

- **Node.js 只在选了 `pi`、`grok`、`opencode` 时才装。** AI 用户没有 sudo，不能用系统包管理器，所以脚本会：服务器上已有 22.19 以上的 Node.js 和 npm 就直接用；没有就从 nodejs.org 下载官方 LTS 二进制包，核对 `SHASUMS256.txt` 里的校验值，解压到该用户的 `~/.local`。然后执行 `npm config set prefix ~/.local`，之后 `npm i -g` 不需要 root。
- 第三方安装脚本一律非交互运行：不给终端（`setsid`）、stdin 接 `/dev/null`，并设 `CODEX_NON_INTERACTIVE=1`、`CI=1`，所以不会再问“要不要现在启动”。`kiro` 带 `--force`（官方脚本的开关，已装过时直接替换，不再询问）。
- 某一家装失败，只打印 WARN 并继续装下一家；摘要里分开列出“installed”和“FAILED”，只给装成功的打印登录命令。
- 装完用 `sh -lc "command -v <命令>"` 逐个自查，找不到只打印 WARN，不退出。
- **登录不由脚本做。** 摘要最后按你选的每一家打印登录命令。在服务器上登录会打印链接，在你电脑的浏览器里完成。
- OpenCode 官方也有 `curl -fsSL https://opencode.ai/v2/install | bash`，但它把程序装在 `~/.opencode/bin`，不在脚本配好的 PATH 里，所以脚本用 npm 那条。
- `fx` 官方文档写明支持 Linux；T3 的 fx 页对 macOS 版本有要求，Linux 上较新版本的表现没有核实。
- **Gemini CLI 没有提供**：T3 的 provider 列表里没有它（Google 的 agent 在 T3 里是 `antigravity`）。
- **ACP agent**：T3 能接任何 ACP agent（GitHub Copilot 等），在 Settings → Providers → Add provider 里加，见 [T3 的 ACP 页](https://t3.codes/docs/providers-acp)。这不是 `--agents` 的选项，脚本不装。

## 典型用法

**最小安装，不装任何 agent**（之后自己装，或只用 T3 自带的方式登录）：

```bash
bash t3-cloud-setup.sh
```

**装 Claude 和 Codex，让两家互相审查**：

```bash
bash t3-cloud-setup.sh --agents claude,codex
# 然后分别登录（已经在 aidev 下，不用再切）
export PATH="$HOME/.local/bin:$PATH"   # 只有当前这个会话需要：它在脚本写入 PATH 那一行之前就启动了
claude auth login
codex login
```

**第二个人用同一台机器**（管理员另建一个用户 `aidev2`，第二个用户换端口）：

```bash
sudo -iu aidev2
bash t3-cloud-setup.sh --port 3774 --agents claude
```

**装好后用 SSH 连**：见下一节。

**只在只有自己设备的内网里用 `--lan`**：

```bash
bash t3-cloud-setup.sh --lan
```

`--lan` 的风险：按 T3 官方说明，内网里谁都能连这个端口，只有配对码挡人。只在 WireGuard、Tailscale 这类只有你自己设备的内网里用。

## 跑完以后，Mac 端怎么连

1. `brew install --cask t3-code`
2. 在 `~/.ssh/config` 加：
   ```
   Host mycloud
     HostName <服务器地址>
     User aidev
   ```
3. 打开 T3 Code：Settings → Environments → Add environment → SSH，填 `mycloud`。

用了 `--agents`，先登录一次：`ssh mycloud`，再运行对应的登录命令（见上表）。

## 在 Rocky Linux 10.2 上的实测

现行流程（管理员先建用户，AI 用户 `sudo -iu` 切过去自己运行脚本，不用 sudo）在一台 Rocky Linux 10.2 上真跑过，参数是 `--port 3774 --agents claude,codex,antigravity,pi`，结果正常：

- 账号检查通过。
- linger 和 `systemctl --user` 正常。
- T3 0.1.14 装成服务，监听 `127.0.0.1:3774`。
- Claude Code、Codex、Antigravity（`agy`）、pi 都装好了。
- 内存保护显示 `on`。
- 重复运行脚本是安全的。
- `--dry-run` 不改任何东西。

CI 的 `install` 任务还没有通过过，所以 CI 没有验证真实安装；CI 跑的是 lint 和 dry-run。

下面是更早的结果，来自旧流程（管理员用 `sudo` 以 root 运行脚本；同一台机器，再用 `--uninstall` 卸载）。现行流程没有重测这些，只有 `--uninstall` 没变：

- `sudo -l -U` 显示 AI 用户不能用 sudo。
- `--port 3774` 生效：第二个 T3 服务只听 `127.0.0.1:3774`，和同机已有的 3773 不冲突。
- SELinux 为 Enforcing 时，`~/.ssh/authorized_keys` 的标签是 `ssh_home_t`，公钥登录正常。
- `sh -lc "command -v t3 claude"` 两个命令都能找到。
- T3 0.1.14 正常；Claude Code 2.1.337、Codex CLI 0.174.0、Antigravity CLI（`agy`）、pi 四个 agent 都装上了，装的过程中没有弹出任何提问。
- 由 AI 用户自己跑 `--uninstall`（不用 sudo）：服务删掉，3774 不再监听，同机 3773 上的另一个 T3 服务不受影响。
- 安装过程中按 Ctrl+C 能停下来：脚本会转发中断信号，停掉正在运行的第三方安装脚本，再退出。
- 重启服务后马上查 `t3 service status`，有时还看不到 `Memory protection: on`，过几秒才出现。脚本现在每 2 秒查一次，最多等约 20 秒，超时才警告。

grok、opencode、kiro、muse、fx 的安装分支还没有在真机上跑过；这次 Node.js 是复用机器上已有的 v26。

## 内存保护写了什么

照抄 T3 0.1.14 的 `serviceProtection.ts`，T3 版本变了要复核。

| 谁写 | 位置 | 文件（都叫 `90-t3code-protect.conf`） | 内容 |
|---|---|---|---|
| AI 用户（脚本） | `~/.config/systemd/user.conf.d/` | | `DefaultOOMScoreAdjust=200`（最先写） |
| 管理员 | `/etc/systemd/system/user.slice.d/` | | `MemoryLow=2G` |
| 管理员 | `user-<uid>.slice.d/` | | `MemoryLow=2G` |
| 管理员 | `user@<uid>.service.d/` | | `MemoryLow=2G`、`OOMScoreAdjust=-900` |
| 管理员（保护 sshd 时） | `system.slice.d/` | | `MemoryLow=512M` |
| 管理员（保护 sshd 时） | `sshd.service.d/`、`ssh.service.d/`、`tailscaled.service.d/`（存在的才写） | | `MemoryLow=256M`、`OOMScoreAdjust=-900` |
| AI 用户（脚本） | `~/.config/systemd/user/app.slice.d/` | | `MemoryLow=1536M` |
| AI 用户（脚本） | `init.scope.d/` | | `MemoryLow=256M` |
| AI 用户（脚本） | `t3code.service.d/` | | `OOMScoreAdjust=-900` |

脚本没有 root，只写“AI 用户”那几份：写完后 `systemctl --user daemon-reload`，恢复 systemd-oomd 的监控设置，再 `t3 service restart`。“管理员”那几份由管理员按“快速开始”第 3 步执行，也可以看脚本摘要里打印的同一段命令（uid 和实际存在的 sshd / tailscaled 单元已填好）。脚本通过看 `/etc/systemd/system/.../90-t3code-protect.conf` 在不在，判断管理员那部分做了没有：没做，摘要写“user part written; system part waits for an administrator”；做了，再检查 `t3 service status` 里有没有 `Memory protection: on`，约 20 秒内没有就打印警告（不退出）。`--no-protect` 两部分都不做、也不打印命令。

**撤销**：停掉服务用 `--uninstall`；只撤销内存保护、保留用户的做法见“卸载 / 还原”一节末尾。

## 卸载 / 还原

`--uninstall`（别名 `--undo`）由 **AI 用户自己**跑，**不要 sudo**。它只停掉并删掉 T3 的用户级服务，用户本身留着：

```bash
# 在管理员账号的目录里（脚本文件在那儿），用标准输入把脚本交给 aidev 跑：
sudo -iu aidev bash -s -- --uninstall --dry-run < t3-cloud-setup.sh   # 先看
sudo -iu aidev bash -s -- --uninstall < t3-cloud-setup.sh
```

`sudo -iu` 会先切到 aidev 的家目录，aidev 读不到管理员目录里的文件，所以脚本用 `< t3-cloud-setup.sh` 从标准输入交过去；不想保存文件，也可以 `curl -fsSL https://raw.githubusercontent.com/aoe-lab/t3-cloud-setup/main/t3-cloud-setup.sh | sudo -iu aidev bash -s -- --uninstall`。已经在 aidev 账号下、脚本也在手边，直接 `bash t3-cloud-setup.sh --uninstall` 即可。

以 root 运行会报错退出，提示切到 AI 用户再跑。脚本做的事：

1. 找到 `t3`（PATH、`~/.local/bin`、`~/.t3/bin`），运行 `t3 service uninstall`。找不到 `t3`，或服务本来就不在，只打印提示，正常退出。
2. 用 `systemctl --user is-active t3code` 确认服务已停，用 `ss` 确认端口不再监听，打印结果。

**删了**：T3 的用户级服务。**没删**：T3 程序、各家 agent、Node.js、内存保护配置、用户本身。不能和安装类选项（`--agents`、`--lan`、`--port` 等）一起用。

**要全部清掉**，让管理员执行（`aidev` 换成实际用户名）：

```bash
uid=$(id -u aidev)
sudo loginctl disable-linger aidev; sudo loginctl terminate-user aidev   # 先停掉它的进程，否则 userdel 报错
sudo userdel -r aidev        # 删除家目录里的全部文件，先确认
sudo rm -f /etc/systemd/system/user-"$uid".slice.d/90-t3code-protect.conf \
           /etc/systemd/system/user@"$uid".service.d/90-t3code-protect.conf
sudo systemctl daemon-reload
```

要先在 `userdel` 之前取 uid。删 `user-<uid>.slice.d` 和 `user@<uid>.service.d` 两处，是因为以后可能有新用户拿到同一个 uid，留着会被继承。

整台机器共用的几份（`user.slice.d`、`system.slice.d`、`sshd.service.d`、`ssh.service.d`、`tailscaled.service.d` 下的 `90-t3code-protect.conf`）无害，也可能有别的 T3 用户在用；确认没有别人后再手动删：

```bash
sudo rm -f /etc/systemd/system/{user.slice,system.slice,sshd.service,ssh.service,tailscaled.service}.d/90-t3code-protect.conf
sudo systemctl daemon-reload
```

只想撤销内存保护、保留用户：删掉上面“内存保护写了什么”表里的所有 `90-t3code-protect.conf`，再 `daemon-reload`；用户侧再执行 `systemctl --user daemon-reload` 并 `t3 service restart`。

## 已知限制

- 现行流程只在一台 Rocky Linux 10.2 上真跑过（见上）。CI 的 `install` 任务还没有通过过，所以 CI 没有验证它。Ubuntu / Debian，以及 grok、opencode、kiro、muse、fx 的安装分支没有真机实测。请先用 `--dry-run` 看计划，再在可丢弃的新主机上试。
- 内存保护照抄 T3 0.1.14；T3 升级后实现可能变化，请对照 `t3 service protect` 复核。
- 用户的 `~/.bashrc` 在 Ubuntu 默认模板里对非交互 shell 会提前返回，所以真正起作用的是 `~/.profile`；RHEL 系的 `~/.bash_profile` 会读 `~/.bashrc`。
- 新建的用户没有密码，靠 SSH 公钥登录。个别发行版会拒绝登录被锁定的账号（需要 `UsePAM yes`）。
- “没有 sudo”的检查看用户组（sudo / wheel / admin）、`sudo -n true` 和 `sudo -n -l`。用户不在这些组、sudoers 里却单独给它配了需要密码的规则，脚本发现不了。`docker`、`lxd`、`libvirt`、`disk` 组在多数系统上等同于 root，脚本只警告，不拒绝。
- 脚本不能替管理员做 root 的事：linger 没开它直接报错；系统级内存保护和 SSH 公钥只打印命令。管理员那部分是否已做，靠看 `/etc/systemd/system/.../90-t3code-protect.conf` 在不在和 `~/.ssh/authorized_keys` 是否有内容判断。
- 脚本只提示 `AllowUsers` / `AllowGroups`，不会改 sshd 配置；`Match` 块里的限制检查不到。AI 用户读不了 `/etc/ssh/sshd_config` 或 `/etc/ssh/sshd_config.d/` 下的文件时查不全：脚本列出读不了的文件，打印警告和 `sudo sshd -T | grep -i '^allow'`。
- 内核没有 memory cgroup 控制器时（例如树莓派默认），只有 OOM 分数生效。
- Node.js 二进制包只支持 x86_64 和 arm64 的 Linux（glibc）。
- 只支持 Linux + systemd；不处理防火墙。
- CI 里的 `install` 任务在 GitHub 的 Ubuntu runner 上，先用 sudo 建 `aidev` 并开 linger，再以 `aidev` 身份真装一遍（安装、重复安装、卸载）。它还没有通过过。它依赖 runner 的 systemd 用户服务和外网，runner 镜像或网络变化都可能让它失败，所以不要求它通过才能合并（见 [CONTRIBUTING.md](CONTRIBUTING.md)）。

## 维护和贡献

这个仓随缘维护：

- [Issues](https://github.com/aoe-lab/t3-cloud-setup/issues) 不保证回复。遇到问题，最好直接提 [PR](https://github.com/aoe-lab/t3-cloud-setup/pulls)。
- 本地怎么检查、PR 要写什么、CI 各项检查的含义，见 [CONTRIBUTING.md](CONTRIBUTING.md)。`main` 受保护，改动都要走 PR。
- 提 PR 时请写明在哪个发行版、哪个 T3 Code 版本上实测过。内存保护那一段跟着 T3 的实现走，T3 升级后最可能要改的是它。
- 欢迎 fork 按自己的需要改。改好的地方，欢迎提 PR 交回本仓，让后来的人也能用上。

## License

MIT. 随便用、随便改、可以商用，保留版权声明即可。
