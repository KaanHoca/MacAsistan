#!/bin/bash
# MacAsistan hook'unu ~/.claude/settings.json'a ekler (önce yedek alır). Tekrar çalıştırmak güvenlidir.
set -euo pipefail
cd "$(dirname "$0")/.."

HOOK_DIR="$HOME/.macasistan/bin"
mkdir -p "$HOOK_DIR"
cp hooks/macasistan-hook.sh "$HOOK_DIR/"
chmod +x "$HOOK_DIR/macasistan-hook.sh"
HOOK="$HOOK_DIR/macasistan-hook.sh"

S="$HOME/.claude/settings.json"
[ -f "$S" ] || echo '{}' > "$S"
cp "$S" "$S.macasistan-yedek-$(date +%Y%m%d%H%M%S)"

tmp=$(mktemp)
jq --arg cmd "$HOOK" '
  .hooks //= {} |
  reduce ("SessionStart","UserPromptSubmit","Stop","SessionEnd","Notification") as $ev (.;
    .hooks[$ev] //= [] |
    if any(.hooks[$ev][]?.hooks[]?; .command == $cmd) then .
    else .hooks[$ev] += [{"hooks":[{"type":"command","command":$cmd}]}] end)
' "$S" > "$tmp" && mv "$tmp" "$S"
echo "Hook'lar eklendi: $S"
