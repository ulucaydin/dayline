#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

if [[ -f "$root/.env.deploy.local" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$root/.env.deploy.local"
  set +a
fi

stamp_file="$root/.git/dayline-deployed.sha"

source_fingerprint() {
  node -e '
    const { createHash } = require("node:crypto");
    const { readdirSync, readFileSync, statSync, existsSync } = require("node:fs");
    const { join } = require("node:path");
    const hash = createHash("sha256");
    const roots = ["index.html", "package.json", "vite.config.js", "src", "public", "worker", "server", "scripts/build-voice.js", "scripts/build-worker.js", "scripts/dayline-mcp-stdio.mjs"];
    const walk = (p) => {
      if (!existsSync(p)) return;
      const st = statSync(p);
      if (st.isDirectory()) {
        for (const name of readdirSync(p).sort()) {
          if (name === "__pycache__") continue;
          walk(join(p, name));
        }
      } else if (!p.endsWith(".pyc")) {
        hash.update(p + "\0");
        hash.update(readFileSync(p));
      }
    };
    for (const r of roots) walk(r);
    process.stdout.write(hash.digest("hex"));
  '
}

if [[ "${1:-}" == "--fingerprint" ]]; then
  source_fingerprint
  exit 0
fi

target="${DAYLINE_DEPLOY_TARGET:?Set DAYLINE_DEPLOY_TARGET in .env.deploy.local or environment}"
live_url="${DAYLINE_LIVE_URL:?Set DAYLINE_LIVE_URL in .env.deploy.local or environment}"
server_host="${DAYLINE_SERVER_HOST:-}"
server_dir="${DAYLINE_SERVER_DIR:-}"

echo "==> Running unit tests..."
npm test

echo "==> Building production PWA..."
npm run build

echo "==> Syncing dist/client/ to $target..."
rsync -az --delete \
  -e "ssh -o BatchMode=yes -o ConnectTimeout=6" \
  "$root/dist/client/" "$target"

if [[ -f "$root/server/dayline_api.py" && -n "$server_host" && -n "$server_dir" ]]; then
  echo "==> Syncing API server to ${server_host}:${server_dir}..."
  rsync -az \
    -e "ssh -o BatchMode=yes -o ConnectTimeout=6" \
    "$root/server/dayline_api.py" "$root/server/dayline_mcp.py" "$root/server/dayline-api.service" "$root/server/test_dayline_api.py" \
    "${server_host}:${server_dir}"
  ssh -o BatchMode=yes -o ConnectTimeout=6 "$server_host" bash -s -- "${server_dir%/}" <<'EOF'
    set -euo pipefail
    srv_dir="$1"
    python3 -m unittest discover -s "$srv_dir" -p "test_*.py"
    mkdir -p "$HOME/.config/systemd/user"
    cp "$srv_dir/dayline-api.service" "$HOME/.config/systemd/user/dayline-api.service"
    systemctl --user daemon-reload
    systemctl --user enable --now dayline-api.service
    systemctl --user restart dayline-api.service
    for _ in 1 2 3 4 5; do
      if curl -fsS --max-time 2 http://127.0.0.1:8742/health >/dev/null 2>&1; then
        exit 0
      fi
      sleep 0.3
    done
    echo "ERROR: dayline-api health check failed on 127.0.0.1:8742" >&2
    exit 1
EOF
fi

local_version="$(grep -oE "version = '[0-9a-f]+'" "$root/dist/client/sw.js" | head -n 1 || true)"
remote_version="$(curl -fsS --max-time 8 "${live_url}sw.js" | grep -oE "version = '[0-9a-f]+'" | head -n 1 || true)"

if [[ -n "$local_version" && "$local_version" != "$remote_version" ]]; then
  echo "ERROR: Live sw.js ($remote_version) does not match built sw.js ($local_version) at $live_url" >&2
  exit 1
fi

if [[ -f "$root/server/dayline_api.py" && -n "$server_host" && -n "$server_dir" ]]; then
  if ! curl -fsS --max-time 8 "${live_url}api/health" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'; then
    echo "ERROR: Live API health check failed at ${live_url}api/health" >&2
    exit 1
  fi
fi

if [[ -d "$root/.git" ]]; then
  source_fingerprint > "$stamp_file"
fi

echo "==> Deployed cleanly to $live_url ($local_version)"
