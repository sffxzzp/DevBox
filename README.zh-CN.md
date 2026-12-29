# devbox —— 在 VPS 上跑 AI 编程助手，用手机远程操作

[English →](README.md)

**devbox** 是一个 Docker 镜像。它把你要用的 AI 编程助手 CLI 装到 VPS 上，并在前面加一层**远程控制层**——于是聊天、审批工具权限、新建会话都能在手机或浏览器上完成，**全程不需要开放任何公网端口**。

支持的 agent：**Claude Code · Codex · OpenCode · Grok · Cursor · Kimi · Copilot · Antigravity · Pi**

- 📱 **手机 / 浏览器即用**——HAPI Web UI（可加为手机主屏 PWA）：远程聊天、审批工具权限、远程新建会话
- 🔀 **控制层可选**——`CONTROL=hapi`（默认）或 `CONTROL=mindfs`
- 🔒 **Tailscale 直连（推荐）**——端到端加密的私有隧道，流量不经过任何第三方
- 🧩 **agent 按需安装**——镜像里不预装，体积小
- 💾 **数据持久化**——认证、配置、代码都落在宿主机目录，重启 / 重装不丢

---

## 快速开始

### 1. 准备配置

```bash
cp .env.example .env
```

编辑 `.env`，至少配好一份 agent 的凭证（以 Claude Code 为例）：

```env
ANTHROPIC_BASE_URL=https://api.anthropic.com      # 也可以填中转站地址
ANTHROPIC_API_KEY=sk-xxx
```

再推荐配一下 Tailscale，手机就能直连 VPS、不经过任何第三方：

```env
TS_AUTHKEY=tskey-auth-xxxx      # 在 https://login.tailscale.com/admin/settings/keys 生成
TS_HOSTNAME=devbox-vps
```

国内网络建议加一行，加速下载：

```env
NPM_REGISTRY=https://registry.npmmirror.com
```

### 2. 启动

```bash
docker compose up -d --build
docker compose logs -f
```

首次启动会自动安装 `AGENT` 里列出的 CLI（默认 `claude`）、初始化数据目录并拉起控制层。之后每次启动都会把 `AGENT` 里的都重装一遍，所以固定为 `latest` 的会自己跟上上游。想跳过安装就设 `AGENT=none`。

### 3. 打开入口

**方式一：Tailscale（推荐）**——在登录同一 tailnet 的设备上打开 `http://<容器tailnet-IP>:3006`：

```bash
docker compose logs | grep 'Tailscale connected'   # 或：
docker exec -u devbox devbox tailscale ip -4
```

**方式二：公共中继**——没设 `TS_AUTHKEY` 时自动启用。日志开头就是访问 URL、二维码和 token；也可以直接打开 <https://app.hapi.run>，用那个 token 登录。

> ⚠️ 如果设了 `HAPI_NO_RELAY=true` 但 Tailscale 没连上，hub 只会监听 `127.0.0.1`，远程就访问不到了。命中这种组合时 entrypoint 会在日志里告警。

### 首次使用（各一次）

HAPI Web UI 首次打开时要输入日志里的 token。token 会持久化保存，之后不用再输，忘了随时查：

```bash
docker exec -u devbox devbox cat /home/devbox/.hapi/settings.json    # 找 cliApiToken
```

每个 agent 还要认领一次你的 key 或完成登录，以 Claude Code 为例：

```bash
docker exec -it -u devbox devbox bash
cd /workspace && claude
```

---

## 支持的 agent

`AGENT` 决定启动时装哪些（逗号分隔，如 `AGENT=claude,codex`）：

| Agent | `AGENT=` 取值 | 需要设置的变量 | 认证方式（一次性） |
|---|---|---|---|
| Claude Code | `claude`（或 `cc`） | `ANTHROPIC_BASE_URL` + `ANTHROPIC_API_KEY` | 首次运行 `claude` 确认一次 |
| Codex | `codex` | `OPENAI_API_KEY`，或中转 `CODEX_BASE_URL` + `CODEX_API_KEY` | `codex login --with-api-key`；配了网关则自动生效 |
| OpenCode | `opencode` | `OPENAI_API_KEY`，或中转 `OPENCODE_BASE_URL` + `OPENCODE_API_KEY` | 自动；或 `opencode auth login` |
| Grok | `grok` | `XAI_API_KEY`（官方），或中转 `GROK_BASE_URL` + `GROK_API_KEY` | 自动 |
| Cursor | `cursor` | Cursor 账号 / 订阅 | `agent login` |
| Kimi Code | `kimi` | `KIMI_API_KEY` | 自动 |
| Copilot | `copilot` | GitHub 账号 | `copilot login` |
| Antigravity | `agy`（或 `antigravity`） | Google 账号 | `agy` |
| Pi | `pi` | `PI_BASE_URL` + `PI_API_KEY`（纯第三方，必须自配 provider） | 自动 |
| —— | `none` | —— | 跳过安装 |

登录 / 认证类命令请在 devbox 用户下执行：先 `docker exec -it -u devbox devbox bash`，再运行。

CLI 一律在运行时装到 `~/.local/bin`，不烘进镜像。它们每次启动都会刷新（见 `AGENT_UPDATE`）；要锁版本就设对应的 `*_VERSION`（默认 `latest`），见[附录的环境变量参考](#附录环境变量参考)。

### 第三方网关（中转站）

Codex、OpenCode、Grok、Pi 都可以不走官方端点，改接任意 OpenAI 兼容网关。设好 `*_BASE_URL` + `*_API_KEY`，启动时自动生成配置文件，无需手动改：

| Agent | 生成的文件 | 需要知道的 |
|---|---|---|
| Codex | `~/.codex/config.toml` | `wire_api = "responses"` 是 Codex 目前唯一合法值，网关必须兼容 OpenAI Responses API |
| Grok | `~/.grok/config.toml` | `GROK_MODEL` 里每个 ID 生成一张 `[model.<id>]` 表；`GROK_API_BACKEND` 可选 `chat_completions` / `responses` / `messages` |
| Pi | `~/.pi/agent/models.json` | `PI_MODEL` 的每个 ID 只写 `{ id, reasoning }`；key 写的是环境变量引用，不落盘 |
| OpenCode | `~/.config/opencode/opencode.json` | `OPENCODE_MODEL` 的第一个 ID 作为默认模型；key 用 `{env:...}` 引用，不落盘 |

四种 agent 共同的规则：

- **两个变量都要设**。还没有配置文件时，只设一个 devbox 会打警告并且不生成任何文件。
- **默认已有文件优先**。目标文件已存在时（比如你自己挂载了一份）devbox 完全不碰它——生成器覆盖不到的东西，就靠这种方式手工微调。改了 `.env` 重建后想按环境变量重新生成，有两种办法：在 `.env` 里设 `CONFIG_FORCE_OVERWRITE=true`（以后每次启动都会覆盖），或者删掉该文件再重启容器（只重新生成一次）。
- `*_MODEL` 都支持逗号分隔多个模型 ID（Codex 例外，它只有一个默认模型）。
- 现成的示例文件在 [`examples/`](examples/)；其中 `claude-settings.example.json` 演示了怎么把 Claude Code 的网关配置放进 `~/.claude/settings.json`。

---

## 控制层：HAPI 或 MindFS

镜像里内置两个可互换的控制层，用 `CONTROL` 二选一（互斥，同时只运行一个）：

| | `CONTROL=hapi`（默认） | `CONTROL=mindfs` |
|---|---|---|
| 服务 | HAPI hub + runner | MindFS 单二进制 |
| 端口 | 3006 | 7331 |
| agent | [上表](#支持的-agent)里的全部 | 自动检测它认识的那些 agent CLI¹ |
| 远程接入 | Tailscale，或 HAPI 公共中继（全自动） | Tailscale，或 a9gent 中继（首次需手动配对） |
| 额外能力 | Telegram Mini App、本地↔手机无缝接力 | 任务看板、文件浏览、插件、会话导入 / 同步 |

¹ MindFS 用的是它自己打包的适配器清单，和 devbox 的清单并不完全一致。两个要点：**Antigravity 不在它的清单里**；**Pi** 它是靠 `pi-acp` 这个 ACP 桥检测的，而不是 `pi` 本身。只要 `CONTROL=mindfs` 且装过 `pi`，devbox 会替你把这个桥装上（用 `PI_ACP_VERSION` 锁版本）。

改 `.env` 后重建容器即可切换：

```bash
# .env
CONTROL=mindfs

docker compose up -d --build
```

**MindFS 提示**

- 走 Tailscale 时全自动，和 HAPI 完全一致。没有 Tailscale 时会回落到 a9gent.com 中继，需要**首次手动配对一次**：打开本地 UI（宿主 `http://127.0.0.1:7331`，或经 Tailscale），点左下角绑定按钮登录 a9gent.com。这点和 HAPI 的自动中继不同，无法无人值守。
- 若使用第三方网关（自配 `*_BASE_URL`），建议在 MindFS 下实测一次：Claude / Codex 走的是原生 SDK 路径，而不是普通 CLI 包装。
- 相关变量：`MINDFS_LISTEN_PORT`、`MINDFS_NO_RELAYER`、`MINDFS_E2EE`。

---

## 日常使用

- **手机 / 浏览器**——打开 Web UI（建议「添加到主屏幕」用 PWA），新建会话时选 agent，之后的聊天、权限审批、远程接管都在这里。
- **命令行**（偶尔用）：

```bash
docker exec -it -u devbox devbox bash
cd /workspace && hapi            # Claude Code
cd /workspace && hapi codex      # 或 hapi grok / hapi opencode ...
```

改了 `AGENT`（或 `.env` 里任何变量）后，重新 build 并重建容器即可生效：

```bash
docker compose up -d --build
```

`--build` 是个通用的习惯做法：镜像本身（Dockerfile、`entrypoint.sh`）有改动时它同样生效，只改 `.env` 时也不过是一次走缓存的廉价重建。它**不会**因此把 HAPI 或 MindFS 升到新版本——而这两个也正是唯一需要你主动重建的；agent CLI 每次启动都会自己刷新。详见[常见问题](#常见问题)。

---

## 数据存放

| 宿主机目录 | 容器内路径 | 内容 |
|---|---|---|
| `./data` | `/home/devbox` | 所有 agent 的认证与配置、HAPI 数据与 token、MindFS 配置（`~/.config/mindfs`、`~/.local/share/mindfs`）、已安装的 agent 二进制 |
| `./tailscale` | `/var/lib/tailscale` | Tailscale 登录状态（重启不重新认证） |
| `./workspace` | `/workspace` | 代码工作区（MindFS 的会话数据在 `.mindfs/`） |

---

## 常见问题

**Q: 容器起不来，日志里有 FATAL？**
A: 首次启动会自动初始化数据目录与权限。如果看到「无法创建 /home/devbox 下的配置目录」，多半是用了 `--user 1000` 或 compose 的 `user:` 强制非 root 启动——去掉后重启即可，默认方式无需任何手动操作。

**Q: 没看到访问 URL / 二维码？**
A: 稍等几秒再刷新 `docker compose logs -f`，公共中继首次接入需要点时间。确认已按第 3 步操作：配了 `TS_AUTHKEY` 走 Tailscale，没配走中继。

**Q: 国内下载慢 / agent 装不上？**
A: 在 `.env` 里设 `NPM_REGISTRY=https://registry.npmmirror.com` 后重启容器。`grok` / `cursor` / `kimi` / `agy` 走的是官方安装脚本而不是 npm，可能需要代理或手动安装；它们的日志在 `/tmp/install-<agent>.log`。

**Q: Tailscale 没连上？**
A: `docker exec -u devbox devbox cat /tmp/tailscale-up.log` 查看原因，再确认 `TS_AUTHKEY` 有效、管理后台已批准节点。

**Q: 哪些东西会自己更新，哪些要重新 build？**
A: 分几类看：

- **agent CLI**——`AGENT` 里的全部——默认**每次启动容器都会刷新**，所以跟着 `latest` 走的那几个会自己升级，你不用管。它们装在 `~/.local/bin`（在 `./data` 卷里，所以重建后依然还在）。设 `*_VERSION` 则是锁版本而不是跟 `latest`。
  - npm 装的那几个（Claude Code、Codex、OpenCode、Copilot、Pi、`pi-acp`）没有新版本时只是多取一次元数据。
  - 官方脚本装的那几个（Grok、Cursor、Kimi、Antigravity）每次启动都要重新下载整个 CLI——`AGENT_UPDATE=npm` 省掉的就是这部分带宽（代价是不再刷新它们）；`AGENT_UPDATE=false` 则是完全关掉刷新。
- **HAPI 和 MindFS** 是构建时烘进镜像的，而 Docker 会缓存那几层，所以即使上游已经发了新版本，`docker compose up -d --build` 复用到的仍是旧的那次安装。想真正拿到新版，得 `docker compose build --no-cache` 再 `docker compose up -d`。
- **你自己的改动**（`.env`、Dockerfile、`entrypoint.sh`）则由 `docker compose up -d --build` 生效。

**Q: 怎么更新 agent CLI？**
A: 通常不用管——`AGENT` 里的每一个每次启动容器都已经刷新过了。真要手动做（想立刻强制一次，或你把 `AGENT_UPDATE` 设成了 `false`），怎么做取决于它是哪种安装方式。

*npm 装的*——Claude Code、Codex、OpenCode、Copilot、Pi，以及 `pi-acp` 桥。原地升级即可，不用重启容器，新开的会话就用上新二进制（registry 换成你的 `NPM_REGISTRY`，加 `@<版本>` 可锁版本）：

```bash
docker exec -u devbox devbox bash -c 'npm install -g --prefix ~/.local @openai/codex@latest'
```

*官方脚本装的*——Grok、Cursor、Kimi、Antigravity。重跑它的安装脚本：

```bash
docker exec -u devbox devbox bash -c 'curl -fsSL https://x.ai/cli/install.sh | bash'
```

如果脚本不肯覆盖已有安装，先定位二进制再删掉：

```bash
docker exec -u devbox devbox bash -c 'command -v grok'
```

*删掉让 devbox 重装*——两种方式都适用，也是应用 `*_VERSION` 改动的正路：删掉旧安装、重建容器，entrypoint 会把 `AGENT` 里的全部重新装一遍：

```bash
docker exec -u devbox devbox bash -c 'rm -rf ~/.local/lib/node_modules ~/.local/bin/*'
docker compose up -d --build
```

`~/.local` 是容器里 agent 的安装区（对应宿主机上的 `./data/.local`，所以重建后依然存在）。注意它同时也会清掉你自己以用户级装在那里的东西；另外，脚本装的 agent 只有把二进制放在 `~/.local/bin` 时才会被这条清到——`command -v <agent>` 指向别处的话，要单独删那个路径。

**Q: 怎么手工微调自动生成的配置——比如某个模型不能开 reasoning？**
A: 默认情况下 devbox 从不覆盖已存在的配置文件，直接在原地改就行（在 `./data` 里，例如 `data/.pi/agent/models.json`），或者挂载自己的一份。agent 运行时重新读取的文件不需要重启容器；挂载是更稳妥的做法，因为容器内改的内容重建后就没了。注意：如果设了 `CONFIG_FORCE_OVERWRITE=true`，每次启动都会按 `.env` 覆盖这些文件，手工改动会被冲掉。

**Q: 能让 agent 自己装系统包吗？**
A: 可以——`devbox` 用户有**免密 sudo**，在会话里让 Claude Code 等 agent 用 `sudo` 装系统依赖（如 `sudo apt-get install -y build-essential`），你在手机上审批一下，它就能自己装完。语言级依赖（npm / pip / venv）不需要 sudo。

注意这类包会落在容器可写层，`docker compose down` 或重建后就没了。需要长期保留的依赖，建议写进派生镜像（`FROM devbox:latest` 后 `RUN apt-get install -y ...`）。

---

## 附录：环境变量参考

以下变量都写在 `.env` 里：

| 类别 | 变量 | 默认 | 说明 |
|---|---|---|---|
| **控制层** | `CONTROL` | `hapi` | `hapi` 或 `mindfs`（二选一，互斥） |
| **agent 安装** | `AGENT` | `claude` | 启动时装哪些 CLI（逗号分隔；`none` 表示跳过） |
| | `AGENT_UPDATE` | `all` | 每次启动是否重装：`all` = `AGENT` 里的全部重装——Claude Code / Codex / OpenCode / Copilot / Pi / `pi-acp` 走 npm，Grok / Cursor / Kimi / Antigravity 走官方脚本（后者每次重启都会重新下载整个 CLI）；`npm` = 只重装 npm 那几个，没新版本时只取一次元数据；`false` = 绝不碰已装好的 |
| | `NPM_REGISTRY` | `https://registry.npmjs.org` | npm 镜像，国内建议 npmmirror |
| | `CLAUDE_VERSION` / `CODEX_VERSION` / `OPENCODE_VERSION` / `COPILOT_VERSION` / `PI_VERSION` / `PI_ACP_VERSION` | `latest` | 走 npm 安装的那几个 CLI 的版本锁定（`PI_ACP_VERSION` 是 MindFS 下 Pi 用的 ACP 桥） |
| **Claude Code** | `ANTHROPIC_BASE_URL` | `https://api.anthropic.com` | API 端点 / 网关 |
| | `ANTHROPIC_API_KEY` | - | 密钥（以 `x-api-key` 发送） |
| | `ANTHROPIC_AUTH_TOKEN` | - | 备选：以 Bearer token 发送 |
| **Codex** | `OPENAI_API_KEY` | - | 官方 key（一次性登录） |
| | `CODEX_BASE_URL` / `CODEX_API_KEY` / `CODEX_MODEL` | - / - / `gpt-5.1` | 第三方网关，自动生成配置 |
| **OpenCode** | `OPENAI_API_KEY` | - | 标准 provider 环境变量 |
| | `OPENCODE_BASE_URL` / `OPENCODE_API_KEY` | - | 第三方网关，自动生成配置 |
| | `OPENCODE_MODEL` | `gpt-4o-mini` | 模型 ID，逗号分隔；首个作为默认模型 |
| **Grok** | `XAI_API_KEY` | - | 官方 xAI 端点 |
| | `GROK_BASE_URL` / `GROK_API_KEY` | - | 第三方中转，自动生成配置 |
| | `GROK_MODEL` | `grok-4.5` | 模型 ID，逗号分隔；每个生成一张 `[model.<id>]` 表 |
| | `GROK_API_BACKEND` | `chat_completions` | `chat_completions` / `responses` / `messages` |
| **Kimi** | `KIMI_API_KEY` | - | Moonshot 官方端点 |
| **Pi** | `PI_BASE_URL` / `PI_API_KEY` | - | 第三方 provider（必须配置） |
| | `PI_MODEL` | `gpt-4o-mini` | 模型 ID，逗号分隔；每条只写 `{ id, reasoning }` |
| | `PI_API` | `openai-completions` | `openai-completions` / `openai-responses` / `anthropic-messages` / `google-generative-ai` |
| **HAPI** | `HAPI_NO_RELAY` | 自动 | 留空 = 自动（有 Tailscale 走私网，否则走公共中继）；`true` / `false` 强制指定 |
| | `HAPI_LISTEN_HOST` / `HAPI_LISTEN_PORT` | `127.0.0.1` / `3006` | hub 监听地址 / 端口（Tailscale 连上后监听地址变为 `0.0.0.0`） |
| | `HAPI_RELAY_FORCE_TCP` | `false` | 公共中继 UDP 不通时强制走 TCP |
| | `TELEGRAM_BOT_TOKEN` / `SERVERCHAN_SENDKEY` | - | 可选：权限审批推送通知 |
| | `RUNNER_EXTRA_ARGS` | - | 追加给 `hapi runner start` 的额外参数 |
| **MindFS** | `MINDFS_LISTEN_PORT` | `7331` | 服务端口 |
| | `MINDFS_NO_RELAYER` | 自动 | 留空 = 自动（有 Tailscale 走私网，否则允许 a9gent 中继）；`true` / `false` 强制指定 |
| | `MINDFS_E2EE` | `false` | `true` = 启用端到端加密（首次启动打印配对密钥） |
| **Tailscale** | `TS_AUTHKEY` | 空 | 留空 = 不启用 Tailscale |
| | `TS_HOSTNAME` | `devbox-vps` | tailnet 节点名 |
| | `TS_SSH` | `true` | `true` = 启用 Tailscale SSH，`false` = 关闭 |
| | `TS_EXTRA_ARGS` | - | 额外的 `tailscale up` 参数 |
| **其他** | `WORKSPACE_ROOT` | `/workspace` | 控制层允许浏览、新建会话的目录（`docker-compose.yml` 已设好） |
| | `CONFIG_FORCE_OVERWRITE` | `false` | `true` = 每次启动只要所需变量齐全，就按环境变量重新生成并覆盖已有的 agent 配置（Codex / Grok / Pi / OpenCode）；默认保留已有文件（手工修改 / 挂载的文件优先） |

**构建期参数**——这些传给 `docker build` / `docker compose build`，不写在 `.env` 里：

| 参数 | 默认 | 说明 |
|---|---|---|
| `NPM_REGISTRY` | `https://registry.npmjs.org` | 烘进镜像的 HAPI 用哪个 registry 安装 |
| `MINDFS_VERSION` | `latest` | 烘进镜像的 MindFS 发行版；`latest` 表示构建时解析最新 tag。GitHub API 不可达时也用它钉住版本 |
| `MINDFS_BASE_URL` | `https://github.com` | MindFS 下载源前缀（国内可换镜像站点） |

> 高级用法（如 `CORS_ORIGINS`、`HAPI_PUBLIC_URL`）参考 [HAPI 官方文档](https://github.com/tiann/hapi/blob/main/docs/guide/installation.md)。

---

## 安全提示

- 不要把 `.env` 提交到 git（已在 `.gitignore` 中忽略）；密钥只存在于运行时环境变量和卷里。
- `devbox` 默认配置了免密 sudo，等同 root 权限，便于 agent 自行安装系统依赖。不需要的话可删掉 `/etc/sudoers.d/devbox`，或改用更受限的 sudoers 规则。
- 走 Tailscale 时，手机与 VPS 之间是端到端加密的私有隧道，**不经过任何第三方**。中继模式的传输同样是加密的，但流量确实会经过厂商的中继（HAPI 走自己的，MindFS 走 a9gent 的），而不是留在你的 tailnet 内。
- VPS 防火墙不需要放行任何端口；3006 / 7331 默认不对外发布。
- 建议定期轮换 API key 和 HAPI 的访问 token（`/home/devbox/.hapi/settings.json` 里的 `cliApiToken`）。

---

## 相关链接

- HAPI：<https://github.com/tiann/hapi>
- MindFS：<https://github.com/a9gent/mindfs>
- Claude Code 开发容器文档：<https://code.claude.com/docs/en/devcontainer>
- Tailscale Docker 文档：<https://tailscale.com/kb/1282/docker>
