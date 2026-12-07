# 贡献指南

欢迎提 PR。这个仓随缘维护，[Issue](https://github.com/aoe-lab/t3-cloud-setup/issues) 不保证回复，直接提 PR 最有效。

流程：在 GitHub 上 fork [aoe-lab/t3-cloud-setup](https://github.com/aoe-lab/t3-cloud-setup)，在自己的分支上改，向 `main` 提 [PR](https://github.com/aoe-lab/t3-cloud-setup/pulls)。`main` 受保护，必须走 PR 并通过检查。

## 本地检查

不需要 Linux 服务器，`--dry-run` 只打印命令，在 Mac 上也能跑：

```bash
bash -n t3-cloud-setup.sh                       # 语法
shellcheck t3-cloud-setup.sh .github/scripts/*.sh   # 静态检查，要求干净
bash .github/scripts/check-readme-options.sh    # README.md 和 README.zh-CN.md 的选项表都和 --help 一致
bash t3-cloud-setup.sh --dry-run                # 看计划（以普通用户运行，不要 sudo；以 root 运行会被拒绝）
bash t3-cloud-setup.sh --dry-run --agents claude,codex
```

改了某个选项或某家 agent 的安装命令，就跑对应的 `--dry-run` 组合，并同步更新 `--help` 和两份 README（`README.md` 英文、`README.zh-CN.md` 中文，内容一一对应）的表。安装命令必须来自该工具的官方文档，PR 里写出处。

## PR 要求

PR 描述（模板里有三栏）必须写明：

- **在哪个发行版、哪个 T3 Code 版本上实测过**（例如 Rocky Linux 10.2 + T3 0.1.14）。没有实测就明说，我们会按未实测对待。
- 改了什么、为什么。
- 相关的 `--dry-run` 输出，去掉真实主机名、IP、用户名。

内存保护那一段跟着 T3 的实现走，T3 升级后最可能要改的是它。

## CI 各项检查的含义

| job | 做什么 | 必须通过 |
|---|---|---|
| `lint` | `bash -n`、shellcheck、两份 README 的选项和 `--help` 一致 | 是 |
| `dry-run` | 在 Ubuntu 上以普通用户跑多组 `--dry-run`（含 `--uninstall --dry-run`）；`--agents bogus` 和以 sudo（root）运行都必须失败 | 是 |
| `dry-run-rocky` | 在 `rockylinux:9` 容器里建一个普通用户，以它跑 `--dry-run` | 是 |
| `install` | 在 GitHub 的 Ubuntu runner 上用 sudo 建 `aidev` 并开 linger，把脚本拷到 `/tmp`，以 `aidev` 身份（带 `XDG_RUNTIME_DIR` 和 DBUS 地址）真装一遍：确认 `aidev` 没有 sudo、`t3` 找得到、服务在跑、再跑一遍不出错，最后 `--uninstall`，确认服务不在了、端口没在监听 | 否 |

`install` 依赖 runner 上的 systemd 用户服务和外网，“AI 用户自己运行”的新流程还没有在 CI 上跑过一遍，失败不一定是你的 PR 的问题。它标了 `continue-on-error`，所以失败时检查整体仍显示通过，请点开 job 看日志。

## 安全

CI 只用 `pull_request` 触发、只读令牌、不用任何密钥。提交里不要有令牌、配对码、私钥、真实主机名或 IP。
