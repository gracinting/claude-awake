#!/bin/bash
# Removes claude-awake and its menu bar app, and restores normal sleep.
# Run with: sudo ./uninstall.sh
if [ "$(id -u)" != 0 ]; then echo "Please run with sudo: sudo $0" >&2; exit 1; fi

PLIST=/Library/LaunchDaemons/com.claude-awake.plist
launchctl bootout system "$PLIST" 2>/dev/null || true
rm -f "$PLIST" /usr/local/bin/claude-awake /var/run/claude-awake.status
rm -rf "/Library/Application Support/claude-awake"

USER_NAME="${SUDO_USER:-}"
if [ -n "$USER_NAME" ] && [ "$USER_NAME" != root ]; then
  USER_ID=$(id -u "$USER_NAME")
  USER_HOME=$(dscl . -read "/Users/$USER_NAME" NFSHomeDirectory | awk '{print $2}')
  AGENT_PLIST="$USER_HOME/Library/LaunchAgents/local.claude-awake.menubar.plist"
  launchctl bootout "gui/$USER_ID" "$AGENT_PLIST" 2>/dev/null || true
  rm -f "$AGENT_PLIST"
fi
pkill -x ClaudeAwake 2>/dev/null || true
rm -rf "/Applications/Claude Awake.app"

pmset -a disablesleep 0
echo "Removed. Normal lid-close sleep is restored."
