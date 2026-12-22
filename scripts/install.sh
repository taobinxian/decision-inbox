#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_SRC="$ROOT_DIR/build/DecisionInbox.app"
APP_DST="/Applications/DecisionInbox.app"
CLI_SRC="$ROOT_DIR/scripts/decision-inbox"
CLI_DST="$HOME/.local/bin/decision-inbox"
HOOK_SCRIPT="$ROOT_DIR/scripts/agy-hook.mjs"
HOOKS_JSON="$HOME/.gemini/config/hooks.json"
PLIST_PATH="$HOME/Library/LaunchAgents/com.taobinxian.decision-inbox.plist"
NODE_BIN="$(command -v node || echo /opt/homebrew/opt/node/bin/node)"

if [[ ! -d "$APP_SRC" ]]; then
  echo "App bundle missing, running build-app.sh first..."
  bash "$ROOT_DIR/scripts/build-app.sh"
fi

echo "[1/4] Installing DecisionInbox.app to /Applications..."
if pgrep -x DecisionInboxApp >/dev/null 2>&1; then
  pkill -x DecisionInboxApp || true
  sleep 1
fi
rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"
codesign --force --deep --sign - "$APP_DST"

echo "[2/4] Linking CLI to $CLI_DST..."
mkdir -p "$HOME/.local/bin"
chmod +x "$CLI_SRC" "$HOOK_SCRIPT"
ln -sf "$CLI_SRC" "$CLI_DST"

echo "[3/4] Merging decision-inbox hooks into $HOOKS_JSON..."
mkdir -p "$(dirname "$HOOKS_JSON")"
if [[ -f "$HOOKS_JSON" ]]; then
  cp "$HOOKS_JSON" "${HOOKS_JSON}.bak.$(date +%Y%m%d-%H%M%S)"
fi
"$NODE_BIN" - "$HOOKS_JSON" "$NODE_BIN" "$HOOK_SCRIPT" << 'EOF'
const fs = require("fs");
const [hooksPath, nodeBin, hookScript] = process.argv.slice(2);
let data = {};
if (fs.existsSync(hooksPath)) {
  const raw = fs.readFileSync(hooksPath, "utf8").trim();
  if (raw) data = JSON.parse(raw);
}
const cmd = (event) => `"${nodeBin}" "${hookScript}" --event ${event}`;
data["decision-inbox"] = {
  enabled: true,
  PreInvocation: [
    { type: "command", command: cmd("PreInvocation"), timeout: 5 }
  ],
  PreToolUse: [
    {
      matcher: "ask_question",
      hooks: [
        { type: "command", command: cmd("PreToolUse"), timeout: 5 }
      ]
    }
  ],
  Stop: [
    { type: "command", command: cmd("Stop"), timeout: 5 }
  ]
};
fs.writeFileSync(hooksPath, JSON.stringify(data, null, 2) + "\n", "utf8");
console.log("Updated hooks.json cleanly; existing keys preserved:", Object.keys(data).join(", "));
EOF

echo "[4/4] Installing LaunchAgent at $PLIST_PATH..."
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST_PATH" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.taobinxian.decision-inbox</string>
  <key>ProgramArguments</key>
  <array>
    <string>/Applications/DecisionInbox.app/Contents/MacOS/DecisionInboxApp</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
  <key>ProcessType</key>
  <string>Interactive</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>/opt/homebrew/opt/node/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>HOME</key>
    <string>$HOME</string>
  </dict>
</dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)/com.taobinxian.decision-inbox" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST_PATH"
launchctl kickstart -k "gui/$(id -u)/com.taobinxian.decision-inbox"

echo "DecisionInbox installed and launched!"
