#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

install_app=true
if [[ "${1:-}" == "--no-install" ]]; then
  install_app=false
fi

echo "==> Running DaylineCore Swift unit tests..."
swift run --package-path "$root/macos" DaylineCoreTests

echo "==> Building optimized release binary (arm64)..."
swift build --package-path "$root/macos" -c release --product Dayline
bin_dir="$(swift build --package-path "$root/macos" -c release --show-bin-path)"
binary_path="$bin_dir/Dayline"

if [[ ! -x "$binary_path" ]]; then
  echo "ERROR: Compiled binary not found at $binary_path" >&2
  exit 1
fi

app_dir="$root/dist/macos/Dayline.app"
contents="$app_dir/Contents"
rm -rf "$app_dir"
mkdir -p "$contents/MacOS" "$contents/Resources"

cp "$binary_path" "$contents/MacOS/Dayline"
chmod +x "$contents/MacOS/Dayline"

# Generate native AppIcon.icns from public/icons/icon-512.png
icon_src="$root/public/icons/icon-512.png"
if [[ -f "$icon_src" ]] && command -v sips >/dev/null && command -v iconutil >/dev/null; then
  tmp_icon="$(mktemp -d)"
  trap 'rm -rf "$tmp_icon"' EXIT
  iconset="$tmp_icon/AppIcon.iconset"
  mkdir -p "$iconset"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$icon_src" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    if [[ "$double" -le 512 ]]; then
      sips -z "$double" "$double" "$icon_src" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
    else
      cp "$icon_src" "$iconset/icon_${size}x${size}@2x.png"
    fi
  done
  iconutil -c icns "$iconset" -o "$contents/Resources/AppIcon.icns"
fi

cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Dayline</string>
  <key>CFBundleExecutable</key>
  <string>Dayline</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.dayline.macos</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Dayline</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>Dayline reads busy times locally to suggest tasks that fit before your next event. It does not edit your Mac calendars.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>Dayline uses the microphone to dictate tasks and voice updates.</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>Dayline uses on-device Speech Recognition to transcribe spoken tasks privately on your Mac.</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing $app_dir..."
codesign --force --deep --sign - "$app_dir"
codesign --verify --deep --strict "$app_dir"

# Seed ~/.config/dayline/macos.env from local .env.deploy.local if not yet created (never committed to git)
if [[ -f "$root/.env.deploy.local" && ! -f "$HOME/.config/dayline/macos.env" ]]; then
  live_url="$(grep -E '^DAYLINE_LIVE_URL=' "$root/.env.deploy.local" | head -n 1 | cut -d= -f2- | tr -d '"' | tr -d "'" || true)"
  if [[ -n "$live_url" ]]; then
    mkdir -p "$HOME/.config/dayline"
    printf 'DAYLINE_SERVER_URL=%s\n' "$live_url" > "$HOME/.config/dayline/macos.env"
    chmod 600 "$HOME/.config/dayline/macos.env"
    echo "==> Seeded ~/.config/dayline/macos.env from .env.deploy.local"
  fi
fi

if [[ "$install_app" == true ]]; then
  echo "==> Installing to /Applications/Dayline.app..."
  rm -rf "/Applications/Dayline.app"
  cp -R "$app_dir" "/Applications/Dayline.app"
  codesign --verify --deep --strict "/Applications/Dayline.app"
  echo "==> Installed cleanly: /Applications/Dayline.app"
else
  echo "==> Built cleanly: $app_dir"
fi
