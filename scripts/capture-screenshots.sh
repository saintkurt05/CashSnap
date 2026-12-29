#!/bin/bash
# Takes the iPhone screenshots for the README, then says how to take the Mac ones.
#
#   scripts/capture-screenshots.sh           needs one booted iPhone simulator
#   SKIP_BUILD=1 scripts/capture-screenshots.sh   reuses the last build
#
# Everything shown is invented: `-screenshot-demo` keeps its ledger in memory and never opens a real one.
set -euo pipefail
cd "$(dirname "$0")/.."

out="docs/screenshots"
build="build/screenshots"
app="$build/Build/Products/Debug-iphonesimulator/Pitaka.app"
mkdir -p "$out"

mac_steps() {
    cat <<'STEPS'

Mac screenshots
  Build a separate demo copy once. It has its own app ID, so it never meets your real CashSnap:

    xcodebuild build -project Pitaka.xcodeproj -scheme Pitaka -destination 'platform=macOS' -derivedDataPath build/screenshots -quiet APP_BUNDLE_ID=com.example.pitaka CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=

  Then, for each picture: run the line, press Command-Shift-4, press Space, hold Option (no shadow), click the
  window, and quit the demo. The picture lands on your Desktop; move it to docs/screenshots/ under this name.

    mac-overview-light.png   open -n build/screenshots/Build/Products/Debug/Pitaka.app --args -screenshot-demo -appAppearance light
    mac-overview-dark.png    open -n build/screenshots/Build/Products/Debug/Pitaka.app --args -screenshot-demo -appAppearance dark
    mac-crypto-light.png     open -n build/screenshots/Build/Products/Debug/Pitaka.app --args -screenshot-demo -appAppearance light -demo-screen crypto
    mac-crypto-dark.png      open -n build/screenshots/Build/Products/Debug/Pitaka.app --args -screenshot-demo -appAppearance dark -demo-screen crypto

  On a Retina display they are 2x. To bring them to 1600 px wide:  sips --resampleWidth 1600 docs/screenshots/mac-*.png

STEPS
}

missing() {
    local name
    for name in iphone-{overview,accounts,crypto,sync}-{light,dark} mac-{overview,crypto}-{light,dark}; do
        [ -f "$out/$name.png" ] || echo "  missing: $out/$name.png"
    done
}

if ! xcrun simctl list devices booted | grep -q "iPhone.*(Booted)"; then
    echo "No iPhone simulator is running, so no iPhone screenshots were taken."
    echo "Open Simulator, start an iPhone, and run this again."
    mac_steps
    missing
    exit 1
fi

if [ -z "${SKIP_BUILD:-}" ] || [ ! -d "$app" ]; then
    echo "Building..."
    log="$build/build.log"
    mkdir -p "$build"
    xcodebuild build -project Pitaka.xcodeproj -scheme Pitaka -destination 'generic/platform=iOS Simulator' \
        -derivedDataPath "$build" > "$log" 2>&1 || { grep "error:" "$log" || true; echo "The build failed. See $log"; exit 1; }
fi

id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Info.plist")
before=$(xcrun simctl ui booted appearance)
restore() {
    xcrun simctl terminate booted "$id" >/dev/null 2>&1 || true
    xcrun simctl status_bar booted clear || true
    case "$before" in light|dark) xcrun simctl ui booted appearance "$before" || true ;; esac
}
trap restore EXIT

xcrun simctl install booted "$app"
xcrun simctl status_bar booted override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100

for look in light dark; do
    xcrun simctl ui booted appearance "$look"
    for screen in overview accounts crypto sync; do
        xcrun simctl launch --terminate-running-process booted "$id" -screenshot-demo -demo-screen "$screen" >/dev/null
        sleep "${WAIT:-5}"
        file="$out/iphone-$screen-$look.png"
        xcrun simctl io booted screenshot --type=png "$file" >/dev/null 2>&1
        # Shown 240 points wide, so this is 3x.
        sips --resampleWidth 720 "$file" >/dev/null
        echo "  $file"
    done
done

mac_steps
missing
