#!/bin/zsh
# Builds a double-clickable JICompanion.app, including the WidgetKit extension.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/JICompanion.app
APPEX=$APP/Contents/PlugIns/JICompanionWidgets.appex
QLEX=$APP/Contents/PlugIns/JICompanionPreview.appex
rm -rf $APP; mkdir -p $APP/Contents/MacOS $APPEX/Contents/MacOS $QLEX/Contents/MacOS
cp .build/release/JICompanion $APP/Contents/MacOS/
cp Resources/Info.plist $APP/Contents/Info.plist
cp .build/release/JICompanionWidgets $APPEX/Contents/MacOS/
cp Resources/Widgets-Info.plist $APPEX/Contents/Info.plist
cp .build/release/JICompanionPreview $QLEX/Contents/MacOS/
cp Resources/Preview-Info.plist $QLEX/Contents/Info.plist

# App Intents (Shortcuts, Siri, Spotlight, Control Center) need a metadata bundle that Xcode normally generates;
# the same tool runs here on the compile-time constants SwiftPM's build already writes.
intents_metadata() {
  local module=$1 srcdir=$2 out=$3
  local const=$(find .build/out/Intermediates.noindex -path "*Release/${module}-*.build/*" -name "${module}-primary.swiftconstvalues" 2>/dev/null | head -1)
  if [ -z "$const" ]; then echo "warning: no App Intents constants for $module"; return 0; fi
  local tmp=build/intents-$module; mkdir -p $tmp $out
  find "$PWD/$srcdir" -name '*.swift' > $tmp/sources.txt
  echo "$PWD/$const" > $tmp/const.txt
  xcrun appintentsmetadataprocessor --output $out \
    --toolchain-dir "$(dirname $(dirname $(dirname $(xcrun --find swiftc))))" --module-name $module \
    --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" \
    --platform-family macOS --deployment-target 14.0 --target-triple "$(uname -m)-apple-macos14.0" \
    --source-file-list $tmp/sources.txt --swift-const-vals-list $tmp/const.txt --quiet-warnings 2>&1 | grep -iv "^20.*\(Starting\|Writing\|Metadata root\)" || true
  rm -rf $tmp
}
mkdir -p $APP/Contents/Resources $APPEX/Contents/Resources
cp Resources/Brand/Wordmark-dark.png Resources/Brand/Wordmark-light.png $APP/Contents/Resources/
cp Resources/AppIcon.icns $APP/Contents/Resources/   # regenerate with: swift Tools/make-icon.swift
intents_metadata JICompanion Sources/JICompanion $APP/Contents/Resources
intents_metadata JICompanionWidgets Sources/JICompanionWidgets $APPEX/Contents/Resources

# Ad-hoc signing normally gives every build a new identity, so macOS asks for Bluetooth / Calendar / Location /
# Automation permission again after each rebuild. A designated requirement based on the bundle identifier makes the
# permissions stick. The extension is signed first (it needs its sandbox entitlements), then the app.
codesign --force --sign - --identifier com.opengits.JICompanion.widgets \
  --entitlements Resources/Widgets.entitlements \
  -r='designated => identifier "com.opengits.JICompanion.widgets"' $APPEX
codesign --force --sign - --identifier com.opengits.JICompanion.preview \
  --entitlements Resources/Preview.entitlements \
  -r='designated => identifier "com.opengits.JICompanion.preview"' $QLEX
codesign --force --sign - --identifier com.opengits.JICompanion \
  -r='designated => identifier "com.opengits.JICompanion"' $APP

# Tell macOS about the extension so the widgets appear in the gallery.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f $APP >/dev/null 2>&1 || true
pluginkit -a $APPEX >/dev/null 2>&1 || true
pluginkit -a $QLEX >/dev/null 2>&1 || true
/System/Library/CoreServices/pbs -update >/dev/null 2>&1 || true
echo "Built $APP — run: open $APP"
