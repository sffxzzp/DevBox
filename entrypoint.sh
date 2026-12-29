#!/usr/bin/env bash
# =============================================================================
# devbox container entrypoint
# devbox 容器入口脚本
#
#  0. Runtime dirs & permissions (root bootstrap: mkdir+chown the bind mounts, then
#     drop to devbox/uid 1000)
#     运行时目录与权限（root 引导：mkdir+chown bind mount 后降权到 devbox/uid 1000 运行）
#  0.5 Install agents on demand (controlled by AGENT: claude/codex/opencode/grok/cursor/
#     kimi/copilot/agy/pi; NPM_REGISTRY can point at a mirror; AGENT_UPDATE decides whether an
#     existing install is refreshed on every start — see the 0.5 block below)
#     按需安装 agent（AGENT 变量控制：claude/codex/opencode/grok/cursor/kimi/copilot/agy/pi，
#     NPM_REGISTRY 可配镜像；已装的 agent 是否每次启动都刷新由 AGENT_UPDATE 决定，见下方 0.5 段）
#  1. (Optional) start Tailscale when TS_AUTHKEY is set (userspace mode, no privileges)
#     （可选）TS_AUTHKEY 存在时启动 Tailscale（userspace 模式，无需特权）
#  1.5-1.8 Generate per-agent custom endpoint configs from CODEX_* / GROK_* / PI_* /
#     OPENCODE_* env vars
#     按 CODEX_* / GROK_* / PI_* / OPENCODE_* 环境变量生成各 agent 的自定义端点配置
#  2. Start the control layer — CONTROL=hapi (default) or mindfs, mutually exclusive:
#     hapi  : HAPI hub — smart channel: --no-relay when Tailscale is up, else --relay.
#     mindfs: MindFS service (single binary) — same smart channel: private tailnet when
#             Tailscale is up, else allow the a9gent relay.
#     启动控制层 —— CONTROL=hapi（默认）或 mindfs，二者互斥，由环境变量选择：
#     hapi  : HAPI hub —— 智能通道：Tailscale 连接成功时默认 --no-relay，否则 --relay。
#     mindfs: MindFS 服务（单二进制）—— 同样智能通道：有 Tailscale 走私网，否则允许 a9gent 中继。
#  3. (HAPI only) start the HAPI runner to create sessions remotely
#     （仅 HAPI）启动 HAPI runner，支持从手机/浏览器远程新建会话
#  4. Forward service logs to stdout (docker logs shows the access entry / token)
#     将服务日志转发到 stdout（docker logs 可看到访问入口 / token）
# =============================================================================
set -euo pipefail

HAPI_PORT="${HAPI_LISTEN_PORT:-3006}"
MINDFS_PORT="${MINDFS_LISTEN_PORT:-7331}"

log() { echo "[entrypoint] $*"; }

# Control-layer selection: hapi (default, HAPI hub + runner) or mindfs (MindFS single
# binary); the two are mutually exclusive
# 控制层选择：hapi（默认，HAPI hub + runner）或 mindfs（MindFS 单二进制服务），二者互斥
CONTROL="$(echo "${CONTROL:-hapi}" | tr '[:upper:]' '[:lower:]')"
case "$CONTROL" in
  hapi|mindfs) ;;
  *) echo "[entrypoint] FATAL: unknown CONTROL='$CONTROL' (supported: hapi, mindfs)"; exit 1 ;;
esac

# ---------------------------------------------------------------------------
# 0) Runtime dirs & permissions — root bootstrap: grant the bind mounts, then drop to
#    devbox (uid 1000).
#    The bind mounts (./data -> /home/devbox, ./tailscale -> /var/lib/tailscale,
#    ./workspace) are auto-created by Docker as root on first run, so uid 1000 inside the
#    container can neither write to nor chown them.
#    So this script starts as root by default: it mkdir + chowns those three dirs to
#    devbox, then re-execs itself as devbox via setpriv; all processes then run as uid
#    1000 (equivalent to --user 1000), with no manual chown on the host.
#    If forced to start as non-root (docker run --user 1000 / compose user:), the grant is
#    skipped and the FATAL below explains what to do.
# 0) 运行时目录与权限 —— root 引导：自动授权 bind mount 后降权到 devbox (uid 1000)
#    bind mount（./data → /home/devbox、./tailscale → /var/lib/tailscale、./workspace）
#    由 Docker 首次自动创建时属主是 root，容器内 uid 1000 无法写入也无法 chown。
#    因此默认以 root 启动本脚本：统一 mkdir + chown 这三个目录归 devbox，再用 setpriv
#    降权为 devbox 重新执行脚本，此后所有进程都以 uid 1000 运行（等效 --user 1000）。
#    宿主侧无需任何手动 chown。若被强制以非 root 启动（docker run --user 1000 /
#    compose user:），则跳过授权，由下面的 FATAL 给出提示。
# ---------------------------------------------------------------------------
if [ "$(id -u)" = "0" ]; then
  log "Root bootstrap: granting /home/devbox, /var/lib/tailscale, /workspace, /var/run/tailscale, then dropping to devbox (uid 1000)... | 以 root 引导：自动授权 /home/devbox、/var/lib/tailscale、/workspace、/var/run/tailscale，然后降权到 devbox (uid 1000)..."
  mkdir -p /home/devbox /var/lib/tailscale /workspace
  # Only chown when the owner is not devbox (uid 1000) — triggers once on first creation
  # or when the host pre-seeded root-owned content; skipped on later restarts to avoid
  # repeatedly rewriting ownership of files in the host dirs.
  # 仅当目录属主不是 devbox(uid 1000) 时才 chown（首次创建或宿主预置了 root 内容时触发一次；
  # 之后每次重启跳过，避免反复改写宿主目录内文件的属主）
  if [ "$(stat -c %u /home/devbox)" != "1000" ] \
     || [ "$(stat -c %u /var/lib/tailscale)" != "1000" ] \
     || [ "$(stat -c %u /workspace)" != "1000" ]; then
    chown -R devbox:devbox /home/devbox /var/lib/tailscale /workspace 2>/dev/null || true
  fi
  # The tailscale CLI connects to /var/run/tailscale/tailscaled.sock by default: create it
  # during bootstrap and grant it to devbox.
  # tailscale CLI 默认连接 /var/run/tailscale/tailscaled.sock：引导时创建并授权给 devbox
  mkdir -p /var/run/tailscale
  chown devbox:devbox /var/run/tailscale 2>/dev/null || true
  export HOME=/home/devbox
  exec setpriv --reuid=1000 --regid=1000 --init-groups /usr/local/bin/entrypoint.sh "$@"
fi
LOG_DIR="${HAPI_HOME:-$HOME/.hapi}/logs"
if ! mkdir -p "$HOME/.claude" "$HOME/.hapi/logs" "$HOME/.codex" "$HOME/.grok" \
         "$HOME/.pi/agent" "$HOME/.config/opencode" "$LOG_DIR"; then
  log "FATAL: cannot create the config dirs under $HOME — ./data is not writable. | FATAL: 无法创建 $HOME 下的配置目录 —— ./data 不可写。"
  log "       Started as non-root the container cannot auto-grant ownership; start with the default user (drop --user / user:) | 容器以非 root 启动时无法自动授权；请用默认用户启动（去掉 --user / user: 配置），"
  log "       or run on the host: sudo chown -R 1000:1000 data tailscale | 或在宿主机执行：sudo chown -R 1000:1000 data tailscale"
  exit 1
fi

HUB_PID=""
TAIL_PID=""
TS_CONNECTED=0        # Whether `tailscale up` actually succeeded / tailscale up 是否真的成功

# ---------------------------------------------------------------------------
# 0.5) Install agents on demand — not baked into the image; installed at startup to keep it small
#    AGENT          : comma-separated, e.g. claude / codex / opencode / grok / cursor / kimi / copilot / agy / pi / none
#    AGENT_UPDATE   : all (default) / npm / false — refresh existing installs on every start
#    NPM_REGISTRY   : npm registry, use https://registry.npmmirror.com in mainland China
#    CLAUDE_VERSION / CODEX_VERSION / OPENCODE_VERSION / COPILOT_VERSION / PI_VERSION / PI_ACP_VERSION : pin versions (default latest)
#    Runs as non-root: npm installs use a user-level prefix into ~/.local/bin; curl installers likewise
# 0.5) 按需安装 agent —— 镜像里不预装，启动时按需安装以缩小体积
#    AGENT          : 逗号分隔，如 claude / codex / opencode / grok / cursor / kimi / copilot / agy / pi / none
#    AGENT_UPDATE   : all（默认）/ npm / false —— 是否每次启动都刷新已装好的 agent
#    NPM_REGISTRY   : npm 镜像地址，国内用户可设 https://registry.npmmirror.com
#    CLAUDE_VERSION / CODEX_VERSION / OPENCODE_VERSION / COPILOT_VERSION / PI_VERSION / PI_ACP_VERSION : 版本锁定（默认 latest）
#    以非 root 运行：npm 装的用用户级 prefix 装到 ~/.local/bin；curl 安装脚本同理
# ---------------------------------------------------------------------------
export PATH="$HOME/.local/bin:${PATH}"
NPM_PREFIX="$HOME/.local"
NPM_REGISTRY="${NPM_REGISTRY:-https://registry.npmjs.org}"

# Whether an existing agent install is left alone or refreshed on every container start
# AGENT_UPDATE:
#   all  (default): on every start, re-run the install for everything in AGENT — npm installs
#         for claude/codex/opencode/copilot/pi/pi-acp, and the vendors' own scripts for
#         grok/cursor/kimi/agy. No agent is ever left on an older release, at the cost of
#         re-downloading those CLIs whenever the container restarts.
#   npm  : refresh only the npm-based agents. Cheap — with nothing newer, npm only fetches
#         metadata; the script-installed CLIs are left as they are.
#   false: never touch an existing install — fastest start, works with no network at all.
# 已安装的 agent 是保留还是每次启动都刷新，由 AGENT_UPDATE 决定：
#   all（默认）：每次启动都把 AGENT 里的都重装一遍——claude/codex/opencode/copilot/pi/pi-acp
#         走 npm，grok/cursor/kimi/agy 走官方安装脚本。这样不会有 agent 留在旧版本上，
#         代价是每次重启容器都要重新下载那几个 CLI。
#   npm ：只刷新 npm 装的那几个。开销很小：没新版本时只取一次元数据；
#         脚本装的 CLI 保持原样。
#   false：绝不碰已装好的东西——启动最快，完全无网络也能用。
AGENT_UPDATE="$(echo "${AGENT_UPDATE:-all}" | tr '[:upper:]' '[:lower:]')"

install_agent() {
  local pkg="$1" version="$2" bin="$3"
  if [ "$AGENT_UPDATE" = "false" ] && command -v "$bin" >/dev/null 2>&1; then
    log "Agent '$bin' already available: $(command -v "$bin") (AGENT_UPDATE=false; set AGENT_UPDATE=all to upgrade) | 已就绪（AGENT_UPDATE=false；设 all 可升级）"
    return 0
  fi
  log "Installing $bin ($pkg@$version) from $NPM_REGISTRY ..."
  if npm install -g --prefix "$NPM_PREFIX" "$pkg@$version" --registry="$NPM_REGISTRY" \
      >"/tmp/install-${bin}.log" 2>&1; then
    hash -r
    log "$bin installed: $(command -v "$bin" || echo "$NPM_PREFIX/bin/$bin")"
  else
    log "WARNING: failed to install $bin — see /tmp/install-${bin}.log (check NPM_REGISTRY / network)."
    # An upgrade removes the old version before writing the new one, so a failure can leave
    # nothing behind — say so explicitly instead of letting it look like a harmless retry.
    # 升级会先删旧版本再写新版本，因此失败可能什么都不剩；这种情况要明说，
    # 不能让它看起来只是一次无害的重试。
    if ! command -v "$bin" >/dev/null 2>&1; then
      log "         '$bin' is gone after the failed install — retry with: npm install -g --prefix \"$NPM_PREFIX\" $pkg@$version --registry=\"$NPM_REGISTRY\""
    fi
  fi
}

# Agents installed via their official curl script (not via npm registry; may be slow in China)
# 通过官方 curl 安装脚本装的 agent（不走 npm registry，国内下载可能较慢）
install_curl() {
  local url="$1" bin="$2"
  # Script installers re-download the whole CLI, so only AGENT_UPDATE=all re-runs them.
  # 脚本安装器会重新下载整个 CLI，因此只有 AGENT_UPDATE=all 才重跑它们。
  if [ "$AGENT_UPDATE" != "all" ] && command -v "$bin" >/dev/null 2>&1; then
    log "Agent '$bin' already available: $(command -v "$bin") (AGENT_UPDATE=$AGENT_UPDATE; set AGENT_UPDATE=all to re-run its installer) | 已就绪（AGENT_UPDATE=$AGENT_UPDATE；设 all 可重跑其安装脚本）"
    return 0
  fi
  log "Installing $bin from $url ..."
  if curl -fsSL "$url" | bash >"/tmp/install-${bin}.log" 2>&1; then
    hash -r
    log "$bin installed: $(command -v "$bin" || echo "$NPM_PREFIX/bin/$bin")"
  else
    log "WARNING: failed to install $bin — see /tmp/install-${bin}.log (network / proxy issue; consider installing manually in China) | 安装失败 —— 见日志（网络可达性/代理问题，国内可考虑手动安装）"
    if ! command -v "$bin" >/dev/null 2>&1; then
      log "         '$bin' is gone after the failed install — retry with: curl -fsSL $url | bash"
    fi
  fi
}

AGENTS="${AGENT:-claude}"
IFS=',' read -r -a AGENT_LIST <<< "$AGENTS"
for a in "${AGENT_LIST[@]}"; do
  a="$(echo "$a" | xargs)"   # Trim spaces (common in .env: "claude, codex") / 去空格（.env 里 "claude, codex" 常见）
  case "$a" in
    claude|cc)   install_agent "@anthropic-ai/claude-code"       "${CLAUDE_VERSION:-latest}" claude ;;
    codex)       install_agent "@openai/codex"                   "${CODEX_VERSION:-latest}" codex ;;
    opencode)    install_agent "opencode-ai"                      "${OPENCODE_VERSION:-latest}" opencode ;;
    grok)        install_curl "https://x.ai/cli/install.sh"       grok ;;
    cursor)      install_curl "https://cursor.com/install"        agent ;;
    kimi)        install_curl "https://code.kimi.com/kimi-code/install.sh" kimi ;;
    copilot)     install_agent "@github/copilot"                  "${COPILOT_VERSION:-latest}" copilot ;;
    agy|antigravity) install_curl "https://antigravity.google/cli/install.sh" agy ;;
    pi)          install_agent "@earendil-works/pi-coding-agent"  "${PI_VERSION:-latest}" pi ;;
    none|"")    log "AGENT=none — skipping agent installation." ;;
    *)           log "WARNING: unknown agent '$a' in AGENT (supported: claude, codex, opencode, grok, cursor, kimi, copilot, agy, pi, none)." ;;
  esac
done

# Pi under MindFS goes through the `pi-acp` ACP bridge: MindFS detects that executable, not
# `pi` itself, so without it Pi never shows up when CONTROL=mindfs. Installed here rather
# than in the loop above so a HAPI-only setup does not pull it in.
# MindFS 下 Pi 走的是 `pi-acp` 这个 ACP 桥：它检测的是 `pi-acp` 而非 `pi` 本身，
# 缺了它 CONTROL=mindfs 时 Pi 根本不会出现。放在循环外装，纯 HAPI 用法不会多装一个包。
if [ "$CONTROL" = "mindfs" ] && command -v pi >/dev/null 2>&1; then
  install_agent "pi-acp" "${PI_ACP_VERSION:-latest}" pi-acp
fi

# ---------------------------------------------------------------------------
# 1) Tailscale (optional: enabled only when TS_AUTHKEY is set)
# 1) Tailscale（可选：仅在设置了 TS_AUTHKEY 时启用）
# ---------------------------------------------------------------------------
TS_AUTHKEY="$(echo "${TS_AUTHKEY:-}" | xargs)"   # Trim spaces to avoid trailing-space failures from .env / 去空格，避免 .env 里尾随空格导致失败
if [ -n "$TS_AUTHKEY" ]; then
  log "Starting tailscaled (userspace networking, no privileged caps required)..."
  # Use the default socket path /var/run/tailscale/tailscaled.sock (created and granted to
  # devbox during root bootstrap) so the tailscale CLI connects without --socket; state is
  # persisted in the ./tailscale bind mount.
  # 使用默认 socket 路径 /var/run/tailscale/tailscaled.sock（root 引导时已创建并授权给
  # devbox），这样 tailscale CLI 无需 --socket 即可连接；state 存 ./tailscale bind 里持久化
  mkdir -p /var/lib/tailscale 2>/dev/null \
    || log "WARNING: cannot write /var/lib/tailscale — check ./tailscale mount permissions | 无法写入 /var/lib/tailscale —— 检查 ./tailscale 挂载权限"
  rm -f /var/run/tailscale/tailscaled.sock
  tailscaled \
    --tun=userspace-networking \
    --state=/var/lib/tailscale/tailscaled.state \
    >/tmp/tailscaled.log 2>&1 &

  # Wait for the unix socket to be ready / 等待 unix socket 就绪
  for _ in $(seq 1 30); do
    [ -S /var/run/tailscale/tailscaled.sock ] && break
    sleep 1
  done

  TS_UP=(up --authkey="$TS_AUTHKEY" --hostname="${TS_HOSTNAME:-devbox-vps}")
  if [ "${TS_SSH:-true}" = "true" ]; then
    TS_UP+=(--ssh)          # Enable Tailscale SSH so any device can ssh in / 启用 Tailscale SSH，可从任意设备 ssh 进容器
  fi
  if [ -n "${TS_EXTRA_ARGS:-}" ]; then
    # shellcheck disable=SC2206
    TS_UP+=($TS_EXTRA_ARGS)
  fi

  if tailscale "${TS_UP[@]}" >/tmp/tailscale-up.log 2>&1; then
    TS_CONNECTED=1
    log "Tailscale connected: $(tailscale ip -4 2>/dev/null | tr '\n' ' ')"
    # With Tailscale up, bind the hub to all interfaces by default for direct tailnet IP:3006 access
    # 有 Tailscale 时默认把 hub 绑定到所有网卡，方便通过 tailnet IP:3006 直连
    export HAPI_LISTEN_HOST="${HAPI_LISTEN_HOST:-0.0.0.0}"
  else
    log "WARNING: 'tailscale up' failed (see /tmp/tailscale-up.log). Falling back to HAPI public relay."
  fi
else
  log "TS_AUTHKEY not set — skipping Tailscale (will use HAPI public relay by default)."
fi

export HAPI_LISTEN_HOST="${HAPI_LISTEN_HOST:-127.0.0.1}"

# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# 1.5-1.8) Per-agent custom endpoint configs (optional) — generated from env vars
#      Shared guard gen_config: an existing target file wins by default (never overwritten);
#      with CONFIG_FORCE_OVERWRITE=true it is regenerated from env whenever both required
#      vars are set. Otherwise: both required vars set -> mkdir + call the generator; only
#      one set -> warn and name the empty variable. Each generator writes the file (printf
#      avoids expanding special chars) and logs details.
# 1.5-1.8) 各 agent 自定义端点配置（可选）—— 按环境变量自动生成
#      通用守卫 gen_config：默认目标文件已存在则保留（绝不覆盖）；设 CONFIG_FORCE_OVERWRITE=true
#      后，只要两个必填变量都设置，每次启动都会按环境变量重新生成并覆盖已有文件。
#      否则：两个必填变量都设置 → mkdir + 调用生成函数；只设置其中一个 → 打警告并指出为空的那个变量。
#      各生成函数负责写文件（printf 避免特殊字符展开）与详细日志。
# ---------------------------------------------------------------------------
# true = overwrite existing config files when the env vars are complete (useful after editing
# .env and rebuilding); false (default) = keep existing files (hand edits / mounted files win)
# true = 所需变量齐全时覆盖已存在的配置文件（改了 .env 重建后重新生成）；false（默认）= 保留已有文件（手工修改 / 挂载的文件优先）
CONFIG_FORCE_OVERWRITE="$(echo "${CONFIG_FORCE_OVERWRITE:-false}" | tr '[:upper:]' '[:lower:]')"
gen_config() { # desc path v1 v2 gen n1 n2 / 描述 目标路径 值1 值2 生成函数 变量1名 变量2名
  local desc="$1" path="$2" v1="$3" v2="$4" gen="$5" n1="$6" n2="${7:-}" missing
  # Existing file (mounted by you, or generated on an earlier start) takes precedence unless
  # CONFIG_FORCE_OVERWRITE=true; never report an "incomplete config" warning for an existing file.
  # 已存在的文件（你挂载的，或上次启动生成的）优先，除非设了 CONFIG_FORCE_OVERWRITE=true；
  # 文件已存在时不会报「配置不完整」警告。
  if [ -f "$path" ] && [ "$CONFIG_FORCE_OVERWRITE" != "true" ]; then
    if [ -n "$v1" ] || [ -n "$v2" ]; then
      log "$desc: keeping existing $path (not overwritten; set CONFIG_FORCE_OVERWRITE=true in .env or delete it to regenerate from env) | $desc：保留已存在的 $path（不覆盖；如需按环境变量重新生成，在 .env 里设 CONFIG_FORCE_OVERWRITE=true，或删除该文件后重启容器）"
    fi
    return 0
  fi
  if [ -n "$v1" ] && [ -n "$v2" ]; then
    if [ -f "$path" ]; then
      # A read-only mount or a file owned by another user cannot be rewritten: warn and keep
      # it instead of failing the redirect (which would abort the whole entrypoint).
      # 只读挂载或属主是其他用户的文件无法重写：打警告并保留，避免重定向失败导致整个 entrypoint 退出。
      if [ ! -w "$path" ]; then
        log "WARNING: $desc: cannot overwrite existing $path (not writable — read-only mount or owned by another user); keeping it | $desc：无法覆盖已存在的 $path（不可写 —— 只读挂载或属主是其他用户），保留该文件"
        return 0
      fi
      log "$desc: overwriting existing $path (CONFIG_FORCE_OVERWRITE=true) | $desc：覆盖已存在的 $path（CONFIG_FORCE_OVERWRITE=true）"
    fi
    mkdir -p "$(dirname "$path")"
    "$gen"
  elif [ -n "$v1" ] || [ -n "$v2" ]; then
    if [ -n "$v1" ]; then missing="$n2"; else missing="$n1"; fi
    log "WARNING: incomplete $desc config — $missing is empty; set both $n1 and $n2 to generate $(basename "$path") | $desc 配置不完整 —— $missing 为空；需要同时设置 $n1 和 $n2 才会生成 $(basename "$path")"
  fi
}

# 1.5) Codex — generate ~/.codex/config.toml (env_key style, no interactive login)
#      NOTE: Codex's wire_api currently only supports "responses", so the gateway must be
#      compatible with the OpenAI Responses API.
# 1.5) Codex —— 生成 ~/.codex/config.toml（env_key 方式，无需交互登录）
#      注意：Codex 的 wire_api 目前只支持 "responses"，网关需兼容 OpenAI Responses API。
CODEX_HOME="${HOME}/.codex"
CODEX_MODEL="${CODEX_MODEL:-gpt-5.1}"
gen_codex() {
  # Write config with printf to avoid heredoc shell-expanding values containing $, backticks, etc.
  # 用 printf 写配置，避免 heredoc 对含 $、反引号等特殊字符的值做 shell 展开
  printf '%s\n' \
    '# 由 devbox entrypoint 根据环境变量自动生成' \
    'model_provider = "custom"' \
    "model = \"$CODEX_MODEL\"" \
    '' \
    '[model_providers.custom]' \
    'name = "custom gateway"' \
    "base_url = \"$CODEX_BASE_URL\"" \
    'env_key = "CODEX_API_KEY"' \
    'wire_api = "responses"' \
    >"$CODEX_HOME/config.toml"
  log "Codex: generated $CODEX_HOME/config.toml (provider base_url=$CODEX_BASE_URL, model=$CODEX_MODEL)"
}
gen_config "Codex" "$CODEX_HOME/config.toml" "${CODEX_BASE_URL:-}" "${CODEX_API_KEY:-}" gen_codex CODEX_BASE_URL CODEX_API_KEY
# When not using a gateway, hint at the one-time login if OPENAI_API_KEY is set
# 未走网关时，若设置了 OPENAI_API_KEY 则提示一次性登录方式
if [ -z "${CODEX_BASE_URL:-}${CODEX_API_KEY:-}" ] && [ -n "${OPENAI_API_KEY:-}" ]; then
  log "  Codex: OPENAI_API_KEY is set. On first use, run: docker exec -it -u devbox <container> bash -c 'printenv OPENAI_API_KEY | codex login --with-api-key' | Codex：OPENAI_API_KEY 已设置，首次使用请执行上面这条命令"
fi

# 1.6) Grok — generate ~/.grok/config.toml (env_key style)
#      The official xAI endpoint only needs XAI_API_KEY (read natively by grok). api_backend
#      defaults to chat_completions (most compatible with relays); can also be responses / messages.
#      GROK_MODEL accepts a comma-separated list of model ids; each one becomes its own
#      [model.<id>] table, so several gateway models can be offered at once.
# 1.6) Grok —— 生成 ~/.grok/config.toml（env_key 方式）
#      官方 xAI 端点只需 XAI_API_KEY（grok 原生读取）。api_backend 默认 chat_completions
#      （中转站最通用），也可设 responses / messages。
#      GROK_MODEL 支持逗号分隔的多个模型 id，每个生成一张 [model.<id>] 表，可同时提供多个网关模型。
GROK_HOME="${HOME}/.grok"
gen_grok() {
  local id key first=1 seen="" names=""
  local -a grok_models=()
  # Comma-separated model ids / 逗号分隔的模型 id
  IFS=',' read -r -a grok_models <<< "${GROK_MODEL:-grok-4.5}"
  : >"$GROK_HOME/config.toml"
  for id in "${grok_models[@]}"; do
    id="$(echo "$id" | xargs)"   # Trim spaces / 去空格
    [ -n "$id" ] || continue
    # Duplicate table names are a TOML error, so drop repeated ids / 重复的表名会让 TOML 报错，故去重
    case " $seen " in *" $id "*) continue ;; esac
    seen+=" $id"
    # TOML bare keys allow only A-Za-z0-9_-; model ids often contain '/', so quote when needed
    # TOML 裸键只接受 A-Za-z0-9_-；模型 id 常含 "/"，必要时给键加引号
    case "$id" in
      *[!A-Za-z0-9_-]*) key="\"$id\"" ;;
      *)                key="$id" ;;
    esac
    [ "$first" -eq 1 ] || printf '\n' >>"$GROK_HOME/config.toml"
    first=0
    printf '%s\n' \
      "[model.$key]" \
      "model = \"$id\"" \
      "base_url = \"$GROK_BASE_URL\"" \
      "api_backend = \"${GROK_API_BACKEND:-chat_completions}\"" \
      'env_key = "GROK_API_KEY"' \
      >>"$GROK_HOME/config.toml"
    names+="${names:+, }$id"
  done
  log "Grok: generated $GROK_HOME/config.toml (base_url=$GROK_BASE_URL, models=$names, api_backend=${GROK_API_BACKEND:-chat_completions})"
}
gen_config "Grok" "$GROK_HOME/config.toml" "${GROK_BASE_URL:-}" "${GROK_API_KEY:-}" gen_grok GROK_BASE_URL GROK_API_KEY

# 1.7) Pi — generate ~/.pi/agent/models.json. Pi is third-party only with no official
#      backend, so a provider must be configured.
#      PI_MODEL accepts a comma-separated list of model ids (spaces are trimmed); each entry
#      is written minimally as { id, reasoning } — pi fills contextWindow / maxTokens / the
#      rest from its own defaults.
#      apiKey uses $PI_API_KEY env interpolation (no secret on disk; Pi reads it at runtime).
#      PI_API defaults to openai-completions.
# 1.7) Pi —— 生成 ~/.pi/agent/models.json。Pi 纯第三方、无官方后端，必须配置 provider。
#      PI_MODEL 支持逗号分隔的多个模型 id（自动去空格）；每条只写精简的 { id, reasoning }，
#      contextWindow / maxTokens 等其余字段交给 pi 用默认值。
#      apiKey 写 $PI_API_KEY 环境变量插值（密钥不落盘，Pi 运行时从环境读取）。PI_API 默认 openai-completions。
PI_HOME="${HOME}/.pi/agent"
gen_pi() {
  local id model_lines="" model_names="" sep=""
  local -a pi_models=()
  # Comma-separated model ids -> one {"id": ..., "reasoning": true} entry per model
  # 逗号分隔的模型 id -> 每个模型一条 {"id": ..., "reasoning": true}
  IFS=',' read -r -a pi_models <<< "${PI_MODEL:-gpt-4o-mini}"
  for id in "${pi_models[@]}"; do
    id="$(echo "$id" | xargs)"   # Trim spaces / 去空格
    [ -n "$id" ] || continue
    model_lines+="${sep}        { \"id\": \"$id\", \"reasoning\": true }"
    model_names+="${model_names:+, }$id"
    sep=$',\n'
  done
  # shellcheck disable=SC2016  # $PI_API_KEY 故意写为字面量（密钥不落盘）/ intentionally literal (runtime env interpolation; no secret on disk)
  printf '%s\n' \
    '{' \
    '  "providers": {' \
    '    "custom": {' \
    '      "baseUrl": "'"$PI_BASE_URL"'",' \
    '      "api": "'"${PI_API:-openai-completions}"'",' \
    '      "apiKey": "$PI_API_KEY",' \
    '      "models": [' \
    "$model_lines" \
    '      ]' \
    '    }' \
    '  }' \
    '}' \
    >"$PI_HOME/models.json"
  log "Pi: generated $PI_HOME/models.json (base_url=$PI_BASE_URL, api=${PI_API:-openai-completions}, models=$model_names; apiKey from env interpolation, not stored on disk) | Pi：已生成（apiKey 用环境变量插值，不落盘）"
}
gen_config "Pi" "$PI_HOME/models.json" "${PI_BASE_URL:-}" "${PI_API_KEY:-}" gen_pi PI_BASE_URL PI_API_KEY

# 1.8) OpenCode — generate ~/.config/opencode/opencode.json
#      apiKey uses {env:OPENCODE_API_KEY} interpolation, so no secret is stored on disk.
#      OPENCODE_MODEL accepts a comma-separated list of model ids: the first becomes the
#      default `model`, the rest stay selectable in /models.
# 1.8) OpenCode —— 生成 ~/.config/opencode/opencode.json
#      apiKey 用 {env:OPENCODE_API_KEY} 插值，密钥不落盘。
#      OPENCODE_MODEL 支持逗号分隔的多个模型 id：第一个作为默认 model，其余在 /models 里可选。
OPENCODE_HOME="${HOME}/.config/opencode"
gen_opencode() {
  local id model_entries="" sep="" names="" default_model=""
  local -a opencode_models=()
  # Comma-separated model ids / 逗号分隔的模型 id
  IFS=',' read -r -a opencode_models <<< "${OPENCODE_MODEL:-gpt-4o-mini}"
  for id in "${opencode_models[@]}"; do
    id="$(echo "$id" | xargs)"   # Trim spaces / 去空格
    [ -n "$id" ] || continue
    [ -n "$default_model" ] || default_model="$id"
    model_entries+="${sep}        \"$id\": {
          \"name\": \"$id\"
        }"
    names+="${names:+, }$id"
    sep=$',\n'
  done
  # shellcheck disable=SC2016  # $schema 里的 $ 是 JSON 字段名，故意不展开 / the $ in $schema is a JSON key name, not expanded
  printf '%s\n' \
    '{' \
    '  "$schema": "https://opencode.ai/config.json",' \
    '  "model": "custom/'"$default_model"'",' \
    '  "provider": {' \
    '    "custom": {' \
    '      "npm": "@ai-sdk/openai-compatible",' \
    '      "name": "Custom Gateway",' \
    '      "options": {' \
    '        "baseURL": "'"$OPENCODE_BASE_URL"'",' \
    '        "apiKey": "{env:OPENCODE_API_KEY}"' \
    '      },' \
    '      "models": {' \
    "$model_entries" \
    '      }' \
    '    }' \
    '  }' \
    '}' \
    >"$OPENCODE_HOME/opencode.json"
  log "OpenCode: generated $OPENCODE_HOME/opencode.json (base_url=$OPENCODE_BASE_URL, models=$names, default=$default_model; apiKey via {env:OPENCODE_API_KEY}, not stored on disk) | OpenCode：已生成（apiKey 用 {env:OPENCODE_API_KEY} 插值，不落盘）"
}
gen_config "OpenCode" "$OPENCODE_HOME/opencode.json" "${OPENCODE_BASE_URL:-}" "${OPENCODE_API_KEY:-}" gen_opencode OPENCODE_BASE_URL OPENCODE_API_KEY

# ---------------------------------------------------------------------------
# 2) Start the control layer (CONTROL=hapi|mindfs, mutually exclusive)
#    Channel selection (same logic for both):
#      Tailscale connected -> private tailnet, third-party relay off (traffic stays in your tailnet)
#      Failed/not configured -> allow the third-party relay as a fallback
#        (HAPI: relay.hapi.run, automatic; MindFS: a9gent.com, one-time manual pairing)
#    HAPI_NO_RELAY / MINDFS_NO_RELAYER can override explicitly.
# 2) 启动控制层（CONTROL=hapi|mindfs，二者互斥）
#    通道选择（两者逻辑一致）：
#      Tailscale 连接成功 → 走私网，关闭第三方中继（流量只在你的 tailnet 内）
#      连接失败/未配置 → 允许第三方中继兜底
#        （HAPI: relay.hapi.run 自动接入；MindFS: a9gent.com，首次需手动绑定一次）
#    可用 HAPI_NO_RELAY / MINDFS_NO_RELAYER 显式覆盖。
# ---------------------------------------------------------------------------
WORKSPACE_ROOT="${WORKSPACE_ROOT:-/workspace}"
LOG_TAIL_FILE=""

if [ "$CONTROL" = "mindfs" ]; then
  # ---- MindFS: single binary service, default port 7331 / 单二进制服务，默认端口 7331 ----
  if [ -z "${MINDFS_NO_RELAYER:-}" ]; then
    if [ "$TS_CONNECTED" = "1" ]; then
      MINDFS_NO_RELAYER=true
    else
      MINDFS_NO_RELAYER=false
    fi
  fi

  if [ "$MINDFS_NO_RELAYER" = "true" ]; then
    if [ "$TS_CONNECTED" = "1" ]; then
      # With Tailscale: bind all interfaces, connect via tailnet IP, disable third-party relay
      # 有 Tailscale：绑定所有网卡，走 tailnet IP 直连，关闭第三方中继
      MIND_ARGS=(-foreground -addr "0.0.0.0:${MINDFS_PORT}" -no-relayer)
      log "MindFS channel: Tailscale (third-party relay off; traffic stays in your tailnet) | MindFS 通道：Tailscale（第三方中继已关闭，流量只在你的 tailnet 内）"
    else
      MIND_ARGS=(-foreground -addr "127.0.0.1:${MINDFS_PORT}" -no-relayer)
      log "WARNING: MINDFS_NO_RELAYER=true but Tailscale is not connected — the service only listens on 127.0.0.1 and cannot be reached remotely! | WARNING: MINDFS_NO_RELAYER=true 但 Tailscale 未连接 —— 服务只监听 127.0.0.1，无法从远程访问！"
      log "         Check TS_AUTHKEY / network, or set MINDFS_NO_RELAYER=false to use the a9gent public relay. | 请检查 TS_AUTHKEY/网络，或把 MINDFS_NO_RELAYER 设为 false 使用 a9gent 公共中继。"
    fi
  else
    # No Tailscale: fall back to the a9gent relay (first time needs a manual UI pairing)
    # 无 Tailscale：允许 a9gent 中继兜底（首次需在本地 UI 点绑定按钮完成配对）
    MIND_ARGS=(-foreground -addr "127.0.0.1:${MINDFS_PORT}")
    log "MindFS channel: a9gent public relay (first time needs a one-time pairing via the bind button in the local UI) | MindFS 通道：a9gent 公共中继（首次需在本地 UI 绑定按钮登录 a9gent.com 完成配对）"
  fi
  if [ "${MINDFS_E2EE:-false}" = "true" ]; then
    MIND_ARGS+=(-e2ee)
    log "MindFS: end-to-end encryption enabled (-e2ee); the pairing secret is printed on first start. | MindFS：已启用端到端加密（-e2ee），首次启动会在日志里打印配对密钥。"
  fi
  MIND_ARGS+=("$WORKSPACE_ROOT")

  log "Starting MindFS: mindfs ${MIND_ARGS[*]} (listen ${MINDFS_PORT})"
  nohup mindfs "${MIND_ARGS[@]}" >"$LOG_DIR/mindfs.log" 2>&1 &
  HUB_PID=$!

  # Wait for the service port to be ready (up to 60s) / 等待服务端口就绪（最长 60s）
  for _ in $(seq 1 60); do
    if (exec 3<> "/dev/tcp/127.0.0.1/${MINDFS_PORT}") 2>/dev/null; then
      exec 3>&- 2>/dev/null || true
      exec 3<&- 2>/dev/null || true
      break
    fi
    sleep 1
  done
  log "MindFS is up (port ${MINDFS_PORT})."
  LOG_TAIL_FILE="$LOG_DIR/mindfs.log"
else
  # ---- HAPI: hub + runner / HAPI：hub + runner ----
  if [ -z "${HAPI_NO_RELAY:-}" ]; then
    if [ "$TS_CONNECTED" = "1" ]; then
      HAPI_NO_RELAY=true
    else
      HAPI_NO_RELAY=false
    fi
  fi

  HUB_ARGS=(hub)
  if [ "$HAPI_NO_RELAY" = "true" ]; then
    HUB_ARGS+=(--no-relay)
    if [ "$TS_CONNECTED" != "1" ]; then
      log "WARNING: HAPI_NO_RELAY=true but Tailscale is not connected — the hub will only listen on 127.0.0.1 and cannot be reached remotely! | WARNING: HAPI_NO_RELAY=true 但 Tailscale 未连接 —— hub 将只监听 127.0.0.1，无法从远程访问！"
      log "         Check TS_AUTHKEY / network, or set HAPI_NO_RELAY=false to use the official public relay. | 请检查 TS_AUTHKEY/网络，或把 HAPI_NO_RELAY 设为 false 使用官方公共中继。"
    else
      log "HAPI channel: Tailscale (official relay off; traffic stays in your tailnet) | HAPI 通道：Tailscale（官方公共中继已关闭，流量只在你的 tailnet 内）"
    fi
  else
    HUB_ARGS+=(--relay)
    log "HAPI channel: official public relay relay.hapi.run (WireGuard + TLS end-to-end encryption) | HAPI 通道：官方公共中继 relay.hapi.run（WireGuard+TLS 端到端加密）"
  fi

  log "Starting HAPI hub: hapi ${HUB_ARGS[*]} (listen ${HAPI_LISTEN_HOST}:${HAPI_PORT})"
  nohup hapi "${HUB_ARGS[@]}" >"$LOG_DIR/hub.log" 2>&1 &
  HUB_PID=$!

  # Wait for the hub port to be ready (up to 60s) / 等待 hub 端口就绪（最长 60s）
  for _ in $(seq 1 60); do
    if (exec 3<> "/dev/tcp/127.0.0.1/${HAPI_PORT}") 2>/dev/null; then
      exec 3>&- 2>/dev/null || true
      exec 3<&- 2>/dev/null || true
      break
    fi
    sleep 1
  done
  log "HAPI hub is up (port ${HAPI_PORT})."

  # -------------------------------------------------------------------------
  # 3) HAPI runner — create sessions remotely from phone/browser
  #    HAPI runner —— 支持从手机/浏览器远程新建会话
  # -------------------------------------------------------------------------
  RUNNER_ARGS=(runner start --workspace-root "$WORKSPACE_ROOT")
  if [ -n "${RUNNER_EXTRA_ARGS:-}" ]; then
    # shellcheck disable=SC2206
    RUNNER_ARGS+=($RUNNER_EXTRA_ARGS)
  fi

  log "Starting HAPI runner: hapi ${RUNNER_ARGS[*]}"
  nohup hapi "${RUNNER_ARGS[@]}" >"$LOG_DIR/runner.log" 2>&1 &
  LOG_TAIL_FILE="$LOG_DIR/hub.log"
fi

# ---------------------------------------------------------------------------
# 4) Keep the container alive and stream service logs to stdout
#    保持容器存活，并把服务日志流到 stdout
# ---------------------------------------------------------------------------
cleanup() {
  log "Shutting down..."
  kill "$HUB_PID" "$TAIL_PID" 2>/dev/null || true
  if [ "$CONTROL" = "hapi" ]; then
    hapi runner stop >/dev/null 2>&1 || true
  fi
}
trap cleanup TERM INT

log "Container ready. Control layer: $CONTROL | 容器就绪，控制层：$CONTROL"
if [ "$CONTROL" = "mindfs" ]; then
  log "  - Agents (AGENT=$AGENTS): MindFS auto-detects the agent CLIs it knows (~1 min) | agent（AGENT=$AGENTS）：MindFS 会自动检测它认识的 agent CLI（约 1 分钟）"
  log "    Antigravity is not among them; Pi needs the pi-acp bridge (installed automatically) | Antigravity 不在其中；Pi 需要 pi-acp 桥（镜像已自动安装）"
  if [ "$MINDFS_NO_RELAYER" = "true" ] && [ "$TS_CONNECTED" = "1" ]; then
    log "  - Access (Tailscale): install the Tailscale app on your phone with the same tailnet, then open http://<tailnet-IP>:${MINDFS_PORT} | 访问入口（Tailscale）：手机装 Tailscale App 登录同一 tailnet，浏览器打开 http://<tailnet-IP>:${MINDFS_PORT}"
    log "    tailnet IP：docker exec -u devbox <container> tailscale ip -4"
  else
    log "  - Access (a9gent relay): first open http://127.0.0.1:${MINDFS_PORT} locally (or via Tailscale), | 访问入口（a9gent 中继）：先在本地打开 http://127.0.0.1:${MINDFS_PORT}（或经 Tailscale），"
    log "    click the bind button and log in to a9gent.com to pair; then any device can reach it | 在左下角点绑定按钮登录 a9gent.com 完成配对，之后即可从任意设备访问"
  fi
  log "  - Service log: $LOG_DIR/mindfs.log (streamed to stdout) | 服务日志：$LOG_DIR/mindfs.log（已流式输出到 stdout）"
else
  log "  - Agents (AGENT=$AGENTS): pick the CLI when creating a session in the hapi Web UI | agent（AGENT=$AGENTS）：在 hapi Web UI 新建会话时选择用哪个 CLI"
  log "    CLI: docker exec -it -u devbox <container> bash -c 'cd /workspace && hapi' (claude) or 'hapi codex' (codex) | CLI 方式：docker exec -it -u devbox <container> bash -c 'cd /workspace && hapi'（claude）或 'hapi codex'（codex）"
  # hapi only prints the token in public-relay mode (--relay); in direct mode (--no-relay)
  # read it here and print it.
  # hapi 仅在公共中继模式（--relay）打印 token；直连模式（--no-relay）下从这里读取并输出
  HAPI_TOKEN="$(sed -n 's/.*"cliApiToken"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "${HAPI_HOME:-$HOME/.hapi}/settings.json" 2>/dev/null | head -1 || true)"
  if [ "$HAPI_NO_RELAY" = "true" ] && [ "$TS_CONNECTED" = "1" ]; then
    log "  - Access (Tailscale): install the Tailscale app on your phone with the same tailnet, then open http://<tailnet-IP>:${HAPI_PORT} | 访问入口（Tailscale）：手机装 Tailscale App 登录同一 tailnet，浏览器打开 http://<tailnet-IP>:${HAPI_PORT}"
    log "    tailnet IP：docker exec -u devbox <container> tailscale ip -4"
    [ -n "$HAPI_TOKEN" ] && log "    token（cliApiToken）：$HAPI_TOKEN"
    log "    (or read /home/devbox/.hapi/settings.json inside the container) | （token 也可在容器内查看 /home/devbox/.hapi/settings.json）"
  else
    log "  - Access (public relay): docker logs -f <container> (first line has URL + QR), or open https://app.hapi.run and log in with the token | 访问入口（公共中继）：docker logs -f <container>（首行即 URL + 二维码），或访问 https://app.hapi.run 用 token 登录"
    [ -n "$HAPI_TOKEN" ] && log "    token（cliApiToken）：$HAPI_TOKEN"
  fi
  log "  - hub log: $LOG_DIR/hub.log (streamed to stdout) | hub 日志：$LOG_DIR/hub.log（已流式输出到 stdout）"
  log "  - runner log: $LOG_DIR/runner.log | runner 日志：$LOG_DIR/runner.log"
fi

# Background tail keeps the trap in effect (exec would replace the shell, breaking graceful exit)
# 后台 tail 日志流，保持 trap 生效（exec 会替换 shell 导致无法优雅退出）
tail -F "$LOG_TAIL_FILE" &
TAIL_PID=$!
wait "$TAIL_PID" || true
