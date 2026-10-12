#!/bin/bash
# MacAsistan — bir projenin git durumunu SALT OKUNUR özetler.
# Kullanım: proje-durumu.sh <ProjeAdı>   (~/Desktop/Projeler altındaki klasör adı)
ad="$1"
case "$ad" in ""|*/*|.*) echo "Geçersiz proje adı"; exit 1 ;; esac
P="$HOME/Desktop/Projeler/$ad"
[ -d "$P" ] || { echo "Proje bulunamadı: $ad"; exit 1; }
cd "$P" || exit 1
if [ ! -d .git ]; then
  echo "Git deposu DEĞİL (yedek/sürüm geçmişi yok). Son değişen dosyalar:"
  find . -type f -not -path '*/.*' -not -path '*/node_modules/*' -not -path '*/build/*' -not -path '*/.build/*' \
    -mtime -14 -print0 2>/dev/null | xargs -0 ls -lt 2>/dev/null | head -12 | awk '{print "  "$6" "$7" "$8"  "$9}'
  exit 0
fi
echo "Dal: $(git branch --show-current)"
uzak=$(git remote get-url origin 2>/dev/null | sed -E 's#://[^@/]*@#://#')
echo "Uzak depo: ${uzak:-YOK (yedek yok)}"
if up=$(git rev-list --count @{u}..HEAD 2>/dev/null); then echo "Push edilmemiş commit: $up"; fi
echo "Son commitler:"
git log -10 --format='  %cd  %s' --date=format:'%Y-%m-%d %H:%M' 2>/dev/null
n=$(git status --porcelain | wc -l | tr -d ' ')
echo "Commit edilmemiş değişiklik: $n dosya"
git status --porcelain | head -30 | sed 's/^/  /'
[ "$n" -gt 0 ] && git diff --stat 2>/dev/null | tail -1
exit 0
