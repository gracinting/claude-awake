#!/bin/bash
# Installs claude-awake (root LaunchDaemon) and its menu bar switch.
# Run with: sudo ./install.sh        (re-running it is safe; it upgrades in place)
set -euo pipefail

if [ "$(id -u)" != 0 ]; then echo "Please run with sudo: sudo $0" >&2; exit 1; fi
USER_NAME="${SUDO_USER:-}"
if [ -z "$USER_NAME" ] || [ "$USER_NAME" = root ]; then
  echo "Run this with sudo from your own account (not as root), so the menu bar app is set up for you." >&2; exit 1
fi
USER_ID=$(id -u "$USER_NAME")
USER_HOME=$(dscl . -read "/Users/$USER_NAME" NFSHomeDirectory | awk '{print $2}')

HERE="$(cd "$(dirname "$0")" && pwd)"
BIN=/usr/local/bin/claude-awake
PLIST=/Library/LaunchDaemons/com.claude-awake.plist
LABEL=com.claude-awake
CONTROL_DIR="/Library/Application Support/claude-awake"
APP_SRC="$HERE/menubar/build/Claude Awake.app"
APP_DST="/Applications/Claude Awake.app"
AGENT_LABEL=local.claude-awake.menubar
AGENT_PLIST="$USER_HOME/Library/LaunchAgents/$AGENT_LABEL.plist"

# --- 1. the background service ------------------------------------------------
mkdir -p /usr/local/bin
install -m 755 -o root -g wheel "$HERE/claude-awake.sh" "$BIN"

# The on/off switch lives in a folder you own, so the menu bar app can flip it
# without sudo. The daemon only ever compares its contents to "off".
mkdir -p "$CONTROL_DIR"
chown "$USER_NAME":staff "$CONTROL_DIR"; chmod 755 "$CONTROL_DIR"
[ -f "$CONTROL_DIR/mode" ] || echo on > "$CONTROL_DIR/mode"
chown "$USER_NAME":staff "$CONTROL_DIR/mode"; chmod 644 "$CONTROL_DIR/mode"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>            <string>$LABEL</string>
  <key>ProgramArguments</key> <array><string>$BIN</string><string>run</string></array>
  <key>RunAtLoad</key>        <true/>
  <key>KeepAlive</key>        <true/>
  <key>StandardOutPath</key>  <string>/Library/Logs/claude-awake.log</string>
  <key>StandardErrorPath</key><string>/Library/Logs/claude-awake.log</string>
</dict>
</plist>
EOF
chown root:wheel "$PLIST"; chmod 644 "$PLIST"
launchctl bootout system "$PLIST" 2>/dev/null || true
launchctl bootstrap system "$PLIST"

# --- 2. the menu bar app ------------------------------------------------------
# Built as you, not root, so ./menubar/build stays owned by you.
sudo -u "$USER_NAME" "$HERE/menubar/build.sh"

launchctl bootout "gui/$USER_ID" "$AGENT_PLIST" 2>/dev/null || true
pkill -x ClaudeAwake 2>/dev/null || true
rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"

# Start it at login. KeepAlive is off, so "Quit" from the menu really quits.
sudo -u "$USER_NAME" mkdir -p "$USER_HOME/Library/LaunchAgents"
cat > "$AGENT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>            <string>$AGENT_LABEL</string>
  <key>ProgramArguments</key> <array><string>$APP_DST/Contents/MacOS/ClaudeAwake</string></array>
  <key>RunAtLoad</key>        <true/>
  <key>ProcessType</key>      <string>Interactive</string>
</dict>
</plist>
EOF
chown "$USER_NAME":staff "$AGENT_PLIST"; chmod 644 "$AGENT_PLIST"
launchctl bootstrap "gui/$USER_ID" "$AGENT_PLIST"

# --- 3. usage limits in the menu bar (Company + Personal) ---------------------
echo
sudo -u "$USER_NAME" -H "$HERE/usage/setup-usage.sh"

echo
echo "Installed. Look for the cup icon in your menu bar."
echo "  status:  claude-awake status"
echo "  log:     tail -f /Library/Logs/claude-awake.log"
echo "  remove:  sudo $HERE/uninstall.sh"
