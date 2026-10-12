#!/bin/bash
# MacAsistan — Claude Code hook'u.
# Hook JSON'unu olduğu gibi ~/.macasistan/inbox/<epoch>-<rastgele>.json olarak bırakır;
# uygulama bu dosyaları okuyup siler. Asistanın kendi claude çağrıları kaydedilmez.
[ -n "$MACASISTAN_BRAIN" ] && exit 0
DIR="$HOME/.macasistan/inbox"
mkdir -p "$DIR"
f="$DIR/$(date +%s)-$$-$RANDOM.json"
cat > "$f.tmp" && mv "$f.tmp" "$f"
exit 0
