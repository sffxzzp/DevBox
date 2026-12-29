# devbox — AI coding agents on your VPS, driven from your phone

[中文说明 →](README.zh-CN.md)

**devbox** is one Docker image for your VPS. It installs the AI coding agent CLIs you pick and puts a **remote control layer** in front of them, so you can chat, approve tool calls and start sessions from a phone or browser — **without opening a single public port**.

Agents: **Claude Code · Codex · OpenCode · Grok · Cursor · Kimi · Copilot · Antigravity · Pi**

- 📱 **Mobile / browser ready** — HAPI Web UI (PWA-capable): remote chat, tool approval, remote session creation
- 🔀 **Selectable control layer** — `CONTROL=hapi` (default) or `CONTROL=mindfs`
- 🔒 **Tailscale direct access (recommended)** — end-to-end encrypted private tunnel, no third party involved
- 🧩 **Agents installed on demand** — nothing preinstalled, so the image stays small
- 💾 **Persistent data** — auth, config and code live on host volumes

---

## Quick start

### 1) Configure

```bash
cp .env.example .env
```

Set at least one agent's credentials — Claude Code, for example:

```env
ANTHROPIC_BASE_URL=https://api.anthropic.com
ANTHROPIC_API_KEY=sk-xxx
```

Recommended, for direct phone→VPS access with no public port:

```env
TS_AUTHKEY=tskey-auth-xxxx      # create one at https://login.tailscale.com/admin/settings/keys
TS_HOSTNAME=devbox-vps
```

In mainland China, also add:

```env
NPM_REGISTRY=https://registry.npmmirror.com
```

### 2) Start

```bash
docker compose up -d --build
docker compose logs -f
```

First boot installs the CLIs listed in `AGENT` (default `claude`), initializes the data dirs and brings up the control layer. Every later start re-runs the install for everything in `AGENT`, so `latest` keeps tracking upstream. Set `AGENT=none` to skip installation.

### 3) Open it

**Tailscale (recommended)** — from any device signed in to the same tailnet, open `http://<tailnet-ip>:3006`:

```bash
docker compose logs | grep 'Tailscale connected'   # or:
docker exec -u devbox devbox tailscale ip -4
```

**Public relay** — used automatically when `TS_AUTHKEY` is empty. The first lines of the logs carry the access URL, QR code and token; alternatively open <https://app.hapi.run> and log in with that token.

> ⚠️ `HAPI_NO_RELAY=true` with no working Tailscale connection leaves the hub listening on `127.0.0.1` only, so remote access breaks. The entrypoint warns you if it detects this combination.

### First run (once)

The HAPI Web UI asks for the token from the logs. It is persisted, so this happens once — re-read it any time:

```bash
docker exec -u devbox devbox cat /home/devbox/.hapi/settings.json    # cliApiToken
```

Each agent also has to claim your key or log in once:

```bash
docker exec -it -u devbox devbox bash
cd /workspace && claude
```

---

## Agents

`AGENT` decides what gets installed at startup (comma-separated, e.g. `AGENT=claude,codex`):

| Agent | `AGENT=` value | Required variables | One-time auth |
|---|---|---|---|
| Claude Code | `claude` (or `cc`) | `ANTHROPIC_BASE_URL` + `ANTHROPIC_API_KEY` | run `claude` once |
| Codex | `codex` | `OPENAI_API_KEY`, or `CODEX_BASE_URL` + `CODEX_API_KEY` | `codex login --with-api-key` (automatic with a gateway) |
| OpenCode | `opencode` | `OPENAI_API_KEY`, or `OPENCODE_BASE_URL` + `OPENCODE_API_KEY` | automatic, or `opencode auth login` |
| Grok | `grok` | `XAI_API_KEY`, or `GROK_BASE_URL` + `GROK_API_KEY` | automatic |
| Cursor | `cursor` | Cursor account / subscription | `agent login` |
| Kimi Code | `kimi` | `KIMI_API_KEY` | automatic |
| Copilot | `copilot` | GitHub account | `copilot login` |
| Antigravity | `agy` (or `antigravity`) | Google account | `agy` |
| Pi | `pi` | `PI_BASE_URL` + `PI_API_KEY` (third-party only — a provider is required) | automatic |
| — | `none` | — | skip installation |

Login/auth commands run as the `devbox` user: `docker exec -it -u devbox devbox bash`, then run them there.

CLIs are installed into `~/.local/bin` at runtime and never baked into the image. All of them are refreshed on every container start (`AGENT_UPDATE`), and pinning works through the matching `*_VERSION` variable (default `latest`) — see the [reference table](#environment-variables).

### Third-party gateways

Codex, OpenCode, Grok and Pi can talk to any OpenAI-compatible gateway instead of the vendor endpoint. Set `*_BASE_URL` + `*_API_KEY` and devbox writes the agent's config file at startup — no manual editing:

| Agent | Generated file | Worth knowing |
|---|---|---|
| Codex | `~/.codex/config.toml` | `wire_api = "responses"` is Codex's only valid value, so the gateway must implement the OpenAI Responses API |
| Grok | `~/.grok/config.toml` | one `[model.<id>]` table per ID in `GROK_MODEL`; `GROK_API_BACKEND` picks `chat_completions` / `responses` / `messages` |
| Pi | `~/.pi/agent/models.json` | each `PI_MODEL` ID is written as `{ id, reasoning }`; the key is an env-var reference, never stored on disk |
| OpenCode | `~/.config/opencode/opencode.json` | the first ID in `OPENCODE_MODEL` becomes the default model; the key is a `{env:...}` reference |

Rules that apply to all four:

- **Both** variables must be set. When no config file exists yet, setting only one makes devbox warn and generate nothing.
- **An existing file wins by default.** If the target file is already there — say you mounted your own — devbox leaves it untouched. That is how you hand-tune anything the generator does not cover. To regenerate it from env after you change `.env` and rebuild, either set `CONFIG_FORCE_OVERWRITE=true` (overwrites on every start whenever the required vars are set) or delete the file and restart the container (one-time regeneration).
- `*_MODEL` takes a comma-separated list of model IDs (Codex excepted: there it is the single default model).
- Ready-made files live in [`examples/`](examples/), including `claude-settings.example.json` for putting Claude Code's gateway settings in `~/.claude/settings.json`.

---

## Control layer: HAPI or MindFS

Two interchangeable control layers ship in the image. `CONTROL` picks one; they are mutually exclusive, so only one runs:

| | `CONTROL=hapi` (default) | `CONTROL=mindfs` |
|---|---|---|
| Service | HAPI hub + runner | MindFS single binary |
| Port | 3006 | 7331 |
| Agents | every agent in the [table above](#agents) | auto-detects the agent CLIs it knows¹ |
| Remote access | Tailscale, or the HAPI public relay (fully automatic) | Tailscale, or the a9gent relay (one-time manual pairing) |
| Extras | Telegram Mini App, seamless local↔remote handoff | task board, file browser, plugins, session import/sync |

¹ MindFS drives agents through its own bundled adapter list rather than devbox's, so the two sets are not identical. Two caveats: **Antigravity is not on MindFS's list**, and MindFS detects **Pi** as the `pi-acp` ACP bridge rather than `pi` itself. devbox installs that bridge for you whenever `CONTROL=mindfs` and `pi` is present (pin it with `PI_ACP_VERSION`).

Switch layers by editing `.env` and recreating the container:

```bash
# .env
CONTROL=mindfs

docker compose up -d --build
```

**MindFS notes**

- Over Tailscale it works fully automatically, exactly like HAPI. Without Tailscale it falls back to the a9gent.com relay, which needs a **one-time manual pairing**: open the local UI (`http://127.0.0.1:7331` on the host, or via Tailscale), click the bind button in the bottom-left corner and log in to a9gent.com. Unlike HAPI's relay, this cannot be automated.
- If you use a third-party gateway (custom `*_BASE_URL`), verify it once under MindFS: Claude and Codex are driven through native SDK paths rather than plain CLI wrapping.
- Related variables: `MINDFS_LISTEN_PORT`, `MINDFS_NO_RELAYER`, `MINDFS_E2EE`.

---

## Daily usage

- **Phone / browser** — open the Web UI (add it to your home screen for a PWA), pick an agent when creating a session, then chat, approve tool access and take over remotely.
- **CLI, occasionally**:

```bash
docker exec -it -u devbox devbox bash
cd /workspace && hapi            # Claude Code
cd /workspace && hapi codex      # or hapi grok / hapi opencode / ...
```

After changing `AGENT`, or any other variable in `.env`, apply it by rebuilding and recreating the container:

```bash
docker compose up -d --build
```

`--build` is the uniform habit: it also covers changes to the image itself (the Dockerfile, `entrypoint.sh`), and when only `.env` changed it is just a cheap cached rebuild. It does **not** move HAPI or MindFS to a newer release — and it does not need to: the agent CLIs refresh on every start, the control layers are the ones that have to be rebuilt deliberately. Details in [the FAQ](#faq).

---

## Data persistence

| Host path | Container path | Contents |
|---|---|---|
| `./data` | `/home/devbox` | every agent's auth and config, the HAPI token and data, MindFS config (`~/.config/mindfs`, `~/.local/share/mindfs`), installed agent binaries |
| `./tailscale` | `/var/lib/tailscale` | Tailscale state (no re-auth on restart) |
| `./workspace` | `/workspace` | your code workspace (MindFS session data lives in `.mindfs/`) |

---

## FAQ

**Q: The container won't start, or there is a FATAL in the logs?**
A: The first boot initializes the data dirs and their permissions automatically. If you see "cannot create the config dirs under /home/devbox" you are most likely forcing a non-root start with `--user 1000` or compose's `user:` — remove that and restart; the default path needs no manual steps.

**Q: I don't see the access URL / QR code?**
A: Wait a few seconds and refresh `docker compose logs -f`; the public relay takes a moment on first connect. Make sure you followed step 3: with `TS_AUTHKEY` set use Tailscale, otherwise the relay.

**Q: Downloads are slow, or agents fail to install in mainland China?**
A: Set `NPM_REGISTRY=https://registry.npmmirror.com` in `.env` and restart the container. `grok` / `cursor` / `kimi` / `agy` install through their official shell scripts instead of npm, so they may need a proxy or a manual install; their logs are at `/tmp/install-<agent>.log`.

**Q: Tailscale isn't connecting?**
A: Run `docker exec -u devbox devbox cat /tmp/tailscale-up.log` to see why, then check that `TS_AUTHKEY` is valid and the node is approved in the admin console.

**Q: What updates itself, and what needs a rebuild?**
A: It depends on the piece:

- **Agent CLIs** — everything in `AGENT` — are refreshed on every container start by default, so the ones tracking `latest` move forward without you doing anything. They live in `~/.local/bin` (inside the `./data` volume, which is why they survive rebuilds). `*_VERSION` pins a version instead of tracking `latest`.
  - The npm-installed ones (Claude Code, Codex, OpenCode, Copilot, Pi, `pi-acp`) cost only a metadata fetch when nothing is newer.
  - The script-installed ones (Grok, Cursor, Kimi, Antigravity) re-download their CLI on each start — that is exactly the bandwidth `AGENT_UPDATE=npm` saves you by leaving them alone. `AGENT_UPDATE=false` stops refreshing anything.
- **HAPI and MindFS** are baked into the image at build time, and Docker caches those layers, so `docker compose up -d --build` reuses the cached install even once a newer release exists. Use `docker compose build --no-cache` followed by `docker compose up -d` to resolve them fresh.
- **Your own changes** to `.env`, the Dockerfile or `entrypoint.sh` are applied by `docker compose up -d --build`.

**Q: How do I update an agent CLI?**
A: Usually you don't have to — every agent in `AGENT` is already refreshed every time the container starts. When you want to do it by hand anyway (to force it right now, or with `AGENT_UPDATE=false`), how depends on how that CLI was installed.

*Installed via npm* — Claude Code, Codex, OpenCode, Copilot, Pi, and the `pi-acp` bridge. Upgrade in place; no container restart is needed, the next session already uses the new binary (swap in your `NPM_REGISTRY`, and append `@<version>` to pin):

```bash
docker exec -u devbox devbox bash -c 'npm install -g --prefix ~/.local @openai/codex@latest'
```

*Installed by the vendor's own shell script* — Grok, Cursor, Kimi, Antigravity. Re-run that installer:

```bash
docker exec -u devbox devbox bash -c 'curl -fsSL https://x.ai/cli/install.sh | bash'
```

If it balks at replacing an existing install, locate the binary and delete it first:

```bash
docker exec -u devbox devbox bash -c 'command -v grok'
```

*Remove it and let devbox reinstall* — works for either kind, and is how you apply a `*_VERSION` change: drop the install, recreate the container, and the entrypoint does a fresh install of everything in `AGENT`:

```bash
docker exec -u devbox devbox bash -c 'rm -rf ~/.local/lib/node_modules ~/.local/bin/*'
docker compose up -d --build
```

`~/.local` is the agent install area inside the container (it is `./data/.local` on the host, which is why it survives rebuilds). Be aware it also clears anything else you installed there at the user level, and that it only catches the script-installed agents whose binaries landed in `~/.local/bin` — if `command -v <agent>` points somewhere else, remove that path separately.

**Q: How do I hand-tune a generated config — say a model that must not run in reasoning mode?**
A: By default devbox never overwrites an existing config file, so just edit it in place (inside `./data`, e.g. `data/.pi/agent/models.json`), or mount your own. Files the agent re-reads at runtime need no container restart; mounting is the durable option because an edit inside the container is lost on rebuild. Note: with `CONFIG_FORCE_OVERWRITE=true`, those files are overwritten from `.env` on every start, so hand edits are lost.

**Q: Can an agent install OS packages itself?**
A: Yes — the `devbox` user has **passwordless sudo**, so ask Claude Code and friends to use `sudo` for system dependencies (e.g. `sudo apt-get install -y build-essential`), approve it on your phone, and the agent completes the install on its own. Language-level dependencies (npm / pip / venv) need no sudo.

Note that such packages land in the container's writable layer and are lost on `docker compose down` or a rebuild. For anything long-lived, bake it into a derived image (`FROM devbox:latest` then `RUN apt-get install -y ...`).

---

## Environment variables

All of these go in `.env`:

| Category | Variable | Default | Description |
|---|---|---|---|
| **Control layer** | `CONTROL` | `hapi` | `hapi` or `mindfs` (mutually exclusive) |
| **Agent install** | `AGENT` | `claude` | Which CLIs to install at startup (comma-separated; `none` to skip) |
| | `AGENT_UPDATE` | `all` | Re-install on every start: `all` = everything in `AGENT` — npm installs for Claude Code / Codex / OpenCode / Copilot / Pi / `pi-acp`, plus the vendors' scripts for Grok / Cursor / Kimi / Antigravity (those re-download the whole CLI each restart); `npm` = only the npm-based agents, which costs just a metadata fetch when nothing is newer; `false` = never touch an existing install |
| | `NPM_REGISTRY` | `https://registry.npmjs.org` | npm registry; npmmirror recommended in mainland China |
| | `CLAUDE_VERSION` / `CODEX_VERSION` / `OPENCODE_VERSION` / `COPILOT_VERSION` / `PI_VERSION` / `PI_ACP_VERSION` | `latest` | Version pinning for the npm-installed CLIs (`PI_ACP_VERSION` is the MindFS ACP bridge for Pi) |
| **Claude Code** | `ANTHROPIC_BASE_URL` | `https://api.anthropic.com` | API endpoint / gateway |
| | `ANTHROPIC_API_KEY` | - | Key (sent as `x-api-key`) |
| | `ANTHROPIC_AUTH_TOKEN` | - | Alternative Bearer token |
| **Codex** | `OPENAI_API_KEY` | - | Official key (one-time login) |
| | `CODEX_BASE_URL` / `CODEX_API_KEY` / `CODEX_MODEL` | - / - / `gpt-5.1` | Third-party gateway; config generated automatically |
| **OpenCode** | `OPENAI_API_KEY` | - | Standard provider env |
| | `OPENCODE_BASE_URL` / `OPENCODE_API_KEY` | - | Third-party gateway; config generated automatically |
| | `OPENCODE_MODEL` | `gpt-4o-mini` | Comma-separated model IDs; the first becomes the default model |
| **Grok** | `XAI_API_KEY` | - | Official xAI endpoint |
| | `GROK_BASE_URL` / `GROK_API_KEY` | - | Third-party relay; config generated automatically |
| | `GROK_MODEL` | `grok-4.5` | Comma-separated model IDs; each becomes one `[model.<id>]` table |
| | `GROK_API_BACKEND` | `chat_completions` | `chat_completions` / `responses` / `messages` |
| **Kimi** | `KIMI_API_KEY` | - | Moonshot official endpoint |
| **Pi** | `PI_BASE_URL` / `PI_API_KEY` | - | Third-party provider (required) |
| | `PI_MODEL` | `gpt-4o-mini` | Comma-separated model IDs; each is written as `{ id, reasoning }` |
| | `PI_API` | `openai-completions` | `openai-completions` / `openai-responses` / `anthropic-messages` / `google-generative-ai` |
| **HAPI** | `HAPI_NO_RELAY` | auto | Empty = auto (tailnet if Tailscale is up, otherwise the public relay); `true` / `false` to force |
| | `HAPI_LISTEN_HOST` / `HAPI_LISTEN_PORT` | `127.0.0.1` / `3006` | Hub listen address / port (the host becomes `0.0.0.0` once Tailscale is connected) |
| | `HAPI_RELAY_FORCE_TCP` | `false` | Force TCP when the relay's UDP is blocked |
| | `TELEGRAM_BOT_TOKEN` / `SERVERCHAN_SENDKEY` | - | Optional: permission-approval push notifications |
| | `RUNNER_EXTRA_ARGS` | - | Extra arguments appended to `hapi runner start` |
| **MindFS** | `MINDFS_LISTEN_PORT` | `7331` | Service port |
| | `MINDFS_NO_RELAYER` | auto | Empty = auto (tailnet if Tailscale is up, otherwise the a9gent relay); `true` / `false` to force |
| | `MINDFS_E2EE` | `false` | `true` = end-to-end encryption (pairing secret printed on first start) |
| **Tailscale** | `TS_AUTHKEY` | empty | Empty = Tailscale disabled |
| | `TS_HOSTNAME` | `devbox-vps` | tailnet node name |
| | `TS_SSH` | `true` | `true` = enable Tailscale SSH, `false` = disable |
| | `TS_EXTRA_ARGS` | - | Extra `tailscale up` arguments |
| **Misc** | `WORKSPACE_ROOT` | `/workspace` | Directory the control layer may browse and create sessions in (already set by `docker-compose.yml`) |
| | `CONFIG_FORCE_OVERWRITE` | `false` | `true` = regenerate and overwrite existing agent configs (Codex / Grok / Pi / OpenCode) from env on every start when their vars are complete; default keeps existing files (hand edits / mounted files win) |

**Build-time arguments** — pass these to `docker build` / `docker compose build`, not `.env`:

| Argument | Default | Description |
|---|---|---|
| `NPM_REGISTRY` | `https://registry.npmjs.org` | Registry for the baked-in HAPI install |
| `MINDFS_VERSION` | `latest` | MindFS release to bake in; `latest` resolves the newest tag at build time. Also the fallback when the GitHub API is unreachable |
| `MINDFS_BASE_URL` | `https://github.com` | Download prefix for MindFS (point at a mirror in China) |

> Advanced options such as `CORS_ORIGINS` and `HAPI_PUBLIC_URL` are documented in the [HAPI docs](https://github.com/tiann/hapi/blob/main/docs/guide/installation.md).

---

## Security notes

- Do not commit `.env` (already ignored by `.gitignore`); secrets live only in the runtime environment and the volumes.
- `devbox` has passwordless sudo by default, equivalent to root, so agents can install system dependencies. Delete `/etc/sudoers.d/devbox` or use a stricter sudoers rule if you do not need it.
- With Tailscale, phone↔VPS traffic stays in an end-to-end-encrypted private tunnel **with no third party involved**. Relay mode encrypts transport as well, but the traffic does pass through the vendor's relay (HAPI's, or a9gent's for MindFS) rather than staying inside your tailnet.
- No firewall port has to be opened on the VPS; 3006/7331 are not published by default.
- Rotate API keys and the HAPI token (`cliApiToken` in `/home/devbox/.hapi/settings.json`) regularly.

---

## Related links

- HAPI: <https://github.com/tiann/hapi>
- MindFS: <https://github.com/a9gent/mindfs>
- Claude Code devcontainer docs: <https://code.claude.com/docs/en/devcontainer>
- Tailscale Docker docs: <https://tailscale.com/kb/1282/docker>
