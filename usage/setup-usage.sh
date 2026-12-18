#!/bin/bash
# Sets up usage-limit reporting for two Claude accounts. Run as yourself (no sudo):
#   ./usage/setup-usage.sh
# install.sh also runs it for you.
#
#   Company  → your normal `claude` (config folder ~/.claude)
#   Personal → a new `claude-personal` command (config folder ~/.claude-personal)
#
# Safe to re-run. It never replaces a status line you set up yourself.
set -euo pipefail
if [ "$(id -u)" = 0 ]; then echo "Run this as yourself, not with sudo." >&2; exit 1; fi

HERE="$(cd "$(dirname "$0")" && pwd)"
JQ=$(command -v jq || echo /usr/bin/jq)
[ -x "$JQ" ] || { echo "jq is required (included with macOS 15+, or: brew install jq)" >&2; exit 1; }

SHARE="$HOME/.local/share/claude-awake"
REPORTER="$SHARE/claude-usage-statusline.sh"
USAGE_DIR="$HOME/Library/Application Support/claude-awake/usage"
PERSONAL_DIR="$HOME/.claude-personal"
LAUNCHER="$HOME/.local/bin/claude-personal"

mkdir -p "$SHARE" "$USAGE_DIR" "$HOME/.local/bin" "$PERSONAL_DIR"
install -m 755 "$HERE/claude-usage-statusline.sh" "$REPORTER"

# The menu bar lists these accounts, in this order, even before they have data.
printf 'Company\nPersonal\n' > "$USAGE_DIR/accounts"

# Adds our statusLine to a settings.json, unless it already has someone else's.
add_status_line() {  # $1 = settings.json path, $2 = label
  local file="$1" cmd="$REPORTER $2"
  [ -f "$file" ] || echo '{}' > "$file"
  local current
  current=$("$JQ" -r '.statusLine.command // ""' "$file")
  if [ -n "$current" ] && [[ "$current" != *claude-usage-statusline.sh* ]]; then
    echo "  ! $file already has a status line ($current). Left it alone;"
    echo "    $2 usage won't be reported until you remove it and re-run this script."
    return
  fi
  cp "$file" "$file.bak-claude-awake"
  "$JQ" --arg cmd "$cmd" '.statusLine = {type: "command", command: $cmd, padding: 0}' \
    "$file.bak-claude-awake" > "$file"
  echo "  ✓ $2 reporting via $file"
}

echo "Status lines:"
add_status_line "$HOME/.claude/settings.json" Company
add_status_line "$PERSONAL_DIR/settings.json" Personal

# `claude-personal`: Claude Code with its own config folder, so it keeps its own
# login (stored separately in the keychain), history and settings.
cat > "$LAUNCHER" <<'EOF'
#!/bin/bash
# Claude Code signed in with your personal account (see claude-awake/usage).
export CLAUDE_CONFIG_DIR="$HOME/.claude-personal"
exec "$(command -v claude || echo "$HOME/.local/bin/claude")" "$@"
EOF
chmod 755 "$LAUNCHER"
echo "  ✓ claude-personal command at $LAUNCHER"

echo
CLAUDE_BIN=$(command -v claude || echo "$HOME/.local/bin/claude")
if CLAUDE_CONFIG_DIR="$PERSONAL_DIR" "$CLAUDE_BIN" auth status 2>/dev/null | "$JQ" -e '.loggedIn' >/dev/null; then
  echo "Personal account: signed in."
else
  echo "Next: sign in your personal account once:"
  echo "  claude-personal auth login"
fi
