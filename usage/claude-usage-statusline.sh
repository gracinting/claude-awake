#!/bin/bash
# Claude Code status line command that also reports usage limits to the
# claude-awake menu bar app.
#
# Claude Code runs this after each reply and passes session info as JSON on stdin.
# For Pro/Max subscribers that JSON includes `rate_limits.five_hour` and
# `rate_limits.seven_day` (used_percentage, resets_at). We save them per account
# and print a short status line.
#
#   settings.json:  "statusLine": {"type": "command",
#                     "command": "/path/claude-usage-statusline.sh Company"}
#
# The single argument is the account label shown in the menu bar. Each config
# folder (~/.claude, ~/.claude-personal) passes its own label.

LABEL=$(printf '%s' "${1:-Claude}" | tr -cd 'A-Za-z0-9 _-')
OUT_DIR="$HOME/Library/Application Support/claude-awake/usage"
JQ=$(command -v jq || echo /usr/bin/jq)

input=$(cat)

# Save only when this reply carried limit data. Before the first reply of a
# session it's absent, and we keep the last known numbers instead of erasing them.
if printf '%s' "$input" | "$JQ" -e '.rate_limits | (.five_hour or .seven_day)' >/dev/null 2>&1; then
  mkdir -p "$OUT_DIR"
  tmp="$OUT_DIR/.$LABEL.$$.tmp"
  if printf '%s' "$input" | "$JQ" --arg label "$LABEL" --argjson now "$(date +%s)" '{
        label: $label,
        updated: $now,
        five_hour: .rate_limits.five_hour,
        seven_day: .rate_limits.seven_day
      }' > "$tmp"; then
    mv "$tmp" "$OUT_DIR/$LABEL.json"
  else
    rm -f "$tmp"
  fi
fi

# The status line itself: "Company · Opus · 5h 23% · 7d 41%"
printf '%s' "$input" | "$JQ" -r --arg label "$LABEL" '
  def pct(w): if w and w.used_percentage != null then "\(w.used_percentage | floor)%" else null end;
  [ $label,
    (.model.display_name // empty),
    (pct(.rate_limits.five_hour) | if . then "5h \(.)" else empty end),
    (pct(.rate_limits.seven_day) | if . then "7d \(.)" else empty end)
  ] | join(" · ")' 2>/dev/null || printf '%s\n' "$LABEL"
