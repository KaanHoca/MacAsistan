#!/bin/bash
# MacAsistan'ı (widget dahil) derler ve ~/Applications'a kurar.
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate --quiet
xcodebuild -project MacAsistan.xcodeproj -scheme MacAsistan -configuration Release \
  -derivedDataPath build/DerivedData -allowProvisioningUpdates -skipPackagePluginValidation \
  -quiet build

APP="build/DerivedData/Build/Products/Release/MacAsistan.app"
mkdir -p "$HOME/Applications"
pkill -x MacAsistan 2>/dev/null || true
sleep 1
rm -rf "$HOME/Applications/MacAsistan.app"
cp -R "$APP" "$HOME/Applications/"
# Widget'ın sistemce tanınması için kaydı yenile
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/MacAsistan.app"
open "$HOME/Applications/MacAsistan.app"
echo "Kuruldu ve başlatıldı: $HOME/Applications/MacAsistan.app"
