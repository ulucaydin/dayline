#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

target="${DAYLINE_DEPLOY_TARGET:-uluc@100.119.188.21:/home/uluc/dayline/}"
server_host="${DAYLINE_SERVER_HOST:-uluc@100.119.188.21}"
server_dir="${DAYLINE_SERVER_DIR:-/home/uluc/dayline-server/}"
live_url="${DAYLINE_LIVE_URL:-https://uluc.tailccfe47.ts.net/dayline/}"
stamp_file="$root/.git/dayline-deployed.sha"

source_fingerprint() {
  node -e '
    const { createHash } = require("node:crypto");
    const { readdirSync, readFileSync, statSync, existsSync } = require("node:fs");
    const { join } = require("node:path");
    const hash = createHash("sha256");
    const roots = ["index.html", "package.json", "vite.config.js", "src", "public", "worker", "server", "scripts/build-voice.js", "scripts/build-worker.js"];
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

echo "==> Running unit tests..."
npm test

echo "==> Building production PWA..."
npm run build

echo "==> Syncing dist/client/ to $target..."
rsync -az --delete \
  -e "ssh -o BatchMode=yes -o ConnectTimeout=6" \
  "$root/dist/client/" "$target"

if [[ -f "$root/server/dayline_api.py" ]]; then
  echo "==> Syncing API server to ${server_host}:${server_dir}..."
  rsync -az \
    -e "ssh -o BatchMode=yes -o ConnectTimeout=6" \
    "$root/server/dayline_api.py" "$root/server/dayline-api.service" "$root/server/test_dayline_api.py" \
    "${server_host}:${server_dir}"
  ssh -o BatchMode=yes -o ConnectTimeout=6 "$server_host" '
    set -euo pipefail
    python3 -m unittest discover -s /home/uluc/dayline-server -p "test_*.py"
    mkdir -p "$HOME/.config/systemd/user"
    cp /home/uluc/dayline-server/dayline-api.service "$HOME/.config/systemd/user/dayline-api.service"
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
  '
fi

local_version="$(grep -oE "version = '[0-9a-f]+'" "$root/dist/client/sw.js" | head -n 1 || true)"
remote_version="$(curl -fsS --max-time 8 "${live_url}sw.js" | grep -oE "version = '[0-9a-f]+'" | head -n 1 || true)"

if [[ -n "$local_version" && "$local_version" != "$remote_version" ]]; then
  echo "ERROR: Live sw.js ($remote_version) does not match built sw.js ($local_version) at $live_url" >&2
  exit 1
fi

if [[ -f "$root/server/dayline_api.py" ]]; then
  if ! curl -fsS --max-time 8 "${live_url}api/health" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'; then
    echo "ERROR: Live API health check failed at ${live_url}api/health" >&2
    exit 1
  fi
fi

if [[ -d "$root/.git" ]]; then
  source_fingerprint > "$stamp_file"
fi

echo "==> Deployed cleanly to $live_url ($local_version)"
