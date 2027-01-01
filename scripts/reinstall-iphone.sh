#!/bin/bash
# Renews CashSnap on your iPhone: builds it, backs up your data, installs over the old app, then checks your data.
# A free Apple ID signs an app for 7 days, so this is for once a week. Plug in the iPhone and unlock it first.
#
#   scripts/reinstall-iphone.sh                  the whole thing
#   scripts/reinstall-iphone.sh --backup-only    only the backup; nothing is built or installed
#   scripts/reinstall-iphone.sh --committed      builds the last commit, leaving out unfinished changes
#   scripts/reinstall-iphone.sh --with-changes   builds the files as they are, unfinished changes included
#
# Backups go to "Phone Backups" beside this project, outside Git. They hold your real ledger: keep them private.
# It never uninstalls the app. Deleting CashSnap from the phone deletes the data on it.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

mode=""
case "${1:-}" in
    "") ;;
    --backup-only|--committed|--with-changes) mode="$1" ;;
    *) sed -n '2,11s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac

backups="$(cd .. && pwd)/Phone Backups"
work="build/reinstall"
log="$PWD/$work/build.log"
mkdir -p "$work"
temp=$(mktemp -d "${TMPDIR:-/tmp}/cashsnap-reinstall.XXXXXX")
trap 'rm -rf "$temp"' EXIT

stop() { printf '\nSTOPPED: %s\n' "$1" >&2; exit 1; }
step() { printf '\n%s\n' "$1"; }

# MARK: iPhone

find_phone() {
    xcrun devicectl list devices --json-output "$temp/devices.json" >/dev/null 2>&1 || stop "Xcode could not list your devices. Nothing was changed."
    /usr/bin/python3 -I - "$temp/devices.json" <<'PY'
import json, sys
for device in json.load(open(sys.argv[1]))["result"]["devices"]:
    hardware, link = device["hardwareProperties"], device["connectionProperties"]
    if hardware.get("reality") == "physical" and hardware.get("deviceType") == "iPhone" and link.get("pairingState") == "paired":
        print(hardware["udid"])
PY
}

is_unlocked() {
    rm -f "$temp/lock.json"
    xcrun devicectl device info lockState --device "$phone" --timeout 30 --json-output "$temp/lock.json" >/dev/null 2>&1 || return 2
    grep -Eq '"passcodeRequired" *: *false' "$temp/lock.json"
}

# iOS won't hand over every file while the phone is locked.
wait_for_unlock() {
    local waited=0 state
    while true; do
        state=0; is_unlocked || state=$?
        [ "$state" = 0 ] && return 0
        if [ "$waited" = 0 ]; then
            if [ "$state" = 1 ]; then echo "  Unlock your iPhone and keep it unlocked. Waiting..."
            else echo "  Can't reach your iPhone. Plug it in and unlock it. Waiting..."; fi
        fi
        [ "$waited" -lt "${UNLOCK_WAIT:-180}" ] || return 1
        sleep 3; waited=$((waited + 3))
    done
}

# copy_folder <domain> <identifier> <new folder>
copy_folder() {
    mkdir "$3"
    xcrun devicectl device copy from --device "$phone" --timeout 300 --domain-type "$1" --domain-identifier "$2" \
        --source "Library/Application Support" --destination "$3" > "$temp/copy.log" 2>&1
}

# Since the widget, the ledger the app uses is in the folder it shares with the widget. iOS copied it there and left the
# old one behind, which looks fine but is out of date. Only an app from before the widget has no shared folder. Any other
# failure must not fall back to the old ledger. copy_data <new folder>
copy_data() {
    shared=""
    rm -rf "${temp:?}/shared"
    copy_folder appDataContainer "$id" "$1" || return 1
    if copy_folder appGroupDataContainer "group.$id" "$temp/shared"; then
        [ -s "$temp/shared/Pitaka.store" ] || return 0
        rm -f "$1"/Pitaka.store* && mv "$temp/shared"/Pitaka.store* "$1/" || return 1
        shared=yes
    else
        grep -q "ContainerLookupErrorDomain error 7" "$temp/copy.log"
    fi
}

# MARK: Ledger

# Works on a copy, because opening a database can change the files beside it. open_ledger <folder> <name>
open_ledger() {
    [ -s "$1/Pitaka.store" ] || return 1
    rm -rf "${temp:?}/$2"; mkdir "$temp/$2"
    cp "$1"/Pitaka.store* "$temp/$2/"
    [ "$(sqlite3 "$temp/$2/Pitaka.store" 'pragma integrity_check' 2>/dev/null)" = ok ] || return 1
    [ "$(tables "$2" | grep -c -x -e ZACCOUNT -e ZTRANSACTION)" = 2 ]
}

tables() { sqlite3 "$temp/$1/Pitaka.store" "select name from sqlite_master where type = 'table' and name glob 'Z[A-Z]*' order by name"; }
rows() { sqlite3 "$temp/$1/Pitaka.store" "select count(*) from \"$2\""; }

summary() {
    local table
    for table in $(tables "$1"); do printf '  %-18s %s\n' "$(echo "${table#Z}" | tr '[:upper:]' '[:lower:]')" "$(rows "$1" "$table")"; done
}

# Prints each table whose rows went missing. Matches rows one by one, so a new row can't hide a lost one.
lost_rows() {
    local table gone
    for table in $(tables before); do
        if ! tables after | grep -qx "$table"; then echo "  ${table#Z}: the whole table is missing"; continue; fi
        gone=$(sqlite3 "$temp/before/Pitaka.store" "attach '$temp/after/Pitaka.store' as later; select count(*) from main.\"$table\" where Z_PK not in (select Z_PK from later.\"$table\")") \
            || gone="unreadable"
        [ "$gone" = 0 ] || echo "  ${table#Z}: $gone missing"
    done
}

# MARK: Steps

build_app() {
    local source="." changed
    changed=$(git status --porcelain -- . ':!video' ':!docs' ':!scripts' ':!PitakaTests' ':!*.md')
    if [ "$mode" = --committed ]; then
        source="$work/source"
        rm -rf "$source"; mkdir "$source"
        git archive HEAD | tar -x -C "$source"
        for file in Config.xcconfig Secrets.xcconfig; do [ ! -f "Config/$file" ] || cp "Config/$file" "$source/Config/"; done
        echo "  Using the last commit: $(git log -1 --format='%h %s')"
    elif [ -n "$changed" ] && [ "$mode" != --with-changes ]; then
        printf '\nThese app files have changes that are not committed:\n%s\n' "$changed"
        stop "Unfinished changes could reach your iPhone. Nothing was changed on it.
  Run again with --committed to leave them out, or --with-changes to include them."
    fi

    # Never leave an old app here to be installed by mistake.
    rm -rf "$app"
    xcodebuild build -project "$source/Pitaka.xcodeproj" -scheme Pitaka -configuration Release -destination "id=$phone" \
        -derivedDataPath "$work/derived" -allowProvisioningUpdates > "$log" 2>&1 \
        || { grep -F "error:" "$log" | sort -u | head -5 || true; stop "The build failed, so your iPhone was not touched. Full log: $log"; }
    [ -d "$app" ] || stop "The build made no app, so your iPhone was not touched. Full log: $log"
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")" = "$id" ] \
        || stop "The built app has a different ID and would install as a separate, empty app. Your iPhone was not touched."
}

# The app and its extensions are signed separately. The earliest date is the one that counts.
check_signing() {
    local profile date earliest="" left
    while IFS= read -r profile; do
        date=$(security cms -D -i "$profile" 2>/dev/null | plutil -extract ExpirationDate raw -o - -) || stop "Could not read the app's signing date. Your iPhone was not touched."
        if [ -z "$earliest" ] || [[ "$date" < "$earliest" ]]; then earliest="$date"; fi
    done < <(find "$app" -name embedded.mobileprovision)
    [ -n "$earliest" ] || stop "The app has no signing for an iPhone. Your iPhone was not touched."
    expires=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$earliest" +%s)
    left=$((expires - $(date +%s)))
    expires=$(date -r "$expires" "+%A, %B %-d at %-I:%M %p")
    [ "$left" -gt 0 ] || stop "Xcode used signing that already expired ($expires). Open Xcode > Settings > Accounts, check you are signed in, and try again. Your iPhone was not touched."
    echo "  Signed until $expires"
    if [ "$left" -lt $((5 * 86400)) ]; then
        echo "  NOTE: Xcode reused signing you already had, so this does not buy a fresh week. Run it again after that time."
    fi
}

back_up() {
    local label try
    wait_for_unlock || stop "Your iPhone stayed locked or out of reach, so there is no backup and nothing was installed."
    mkdir -p "$backups"; chmod 700 "$backups"
    for try in 1 2; do
        rm -rf "$temp/copy"
        if copy_data "$temp/copy" && open_ledger "$temp/copy" before; then
            label=$(date "+%Y-%m-%d %H%M%S")
            backup="$backups/$label"
            mkdir "$backup" || stop "A backup named $label already exists. Nothing was installed."
            ditto "$temp/copy" "$backup" && diff -r "$temp/copy" "$backup" >/dev/null || stop "The backup could not be saved. Is the disk full? Nothing was installed."
            rm -rf "$temp/copy"
            echo "  Saved and readable: $backup"
            summary before
            return
        fi
        [ "$try" = 2 ] || { echo "  The copy was incomplete. Trying once more..."; sleep 2; wait_for_unlock || true; }
    done
    grep -i "error" "$temp/copy.log" | head -3 || true
    stop "No good backup could be made, so nothing was installed. Your data is still on the phone.
  Keep the iPhone unlocked and run this again. Do not delete CashSnap."
}

install_app() {
    # Without the shared folder, the app would open the old ledger and newer entries would seem gone.
    if [ -n "$shared" ] && ! codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -qF "group.$id"; then
        stop "This build is from before the widget and would open an old copy of your data, so nothing was installed.
  Run again with --with-changes, or commit the widget first."
    fi
    wait_for_unlock || stop "Your iPhone locked or was unplugged, so nothing was installed. Your backup is fine."
    xcrun devicectl device install app --device "$phone" "$app" > "$temp/install.log" 2>&1 \
        || { grep -i "error\|reason" "$temp/install.log" | head -5 || true
             stop "The install failed. Do not delete CashSnap: that would delete its data. Run this again.
  Your backup: $backup"; }
    echo "  Installed"
}

check_data() {
    local try copied="" lost table old new
    opened=""
    wait_for_unlock || true
    if xcrun devicectl device process launch --terminate-existing --device "$phone" "$id" > "$temp/launch.log" 2>&1; then
        sleep "${WAIT:-6}"
        if xcrun devicectl device info processes --device "$phone" 2>/dev/null | grep -q "/Pitaka.app/Pitaka"; then opened=yes; fi
    fi
    for try in 1 2; do
        rm -rf "$temp/copy"
        if copy_data "$temp/copy" && open_ledger "$temp/copy" after; then copied=yes; break; fi
        [ "$try" = 2 ] || { sleep 2; wait_for_unlock || true; }
    done
    [ -n "$copied" ] || stop "CashSnap was installed, but its data could not be read back to check it. Open the app and look.
  Do not delete CashSnap. Your backup: $backup"

    lost=$(lost_rows)
    if [ -n "$lost" ]; then
        printf '\n!!! DATA IS MISSING AFTER THE INSTALL !!!\n%s\n' "$lost"
        stop "Do not delete CashSnap, and do not sync it with your Mac yet.
  Everything from before is in your backup: $backup"
    fi
    echo "  Every row from before is still there"
    for table in $(tables after); do
        new=$(rows after "$table"); old=$(rows before "$table" 2>/dev/null || echo 0)
        [ "$new" = "$old" ] || echo "  ${table#Z}: $old before, $new now$([ "$table" != ZFXRATESNAPSHOT ] || echo " (a new exchange rate, as expected)")"
    done
}

# MARK: Run

id=$(xcodebuild -showBuildSettings -project Pitaka.xcodeproj -scheme Pitaka -configuration Release -destination 'generic/platform=iOS' 2>/dev/null \
    | awk '$1 == "APP_BUNDLE_ID" { print $3; exit }') || true
[ -n "$id" ] || stop "Could not read the app's ID from the project."
[ "$id" != com.example.pitaka ] || stop "Config/Config.xcconfig is missing your own app ID. Without it, this would install a separate, empty app."
app="$work/derived/Build/Products/Release-iphoneos/Pitaka.app"

found=$(find_phone)
[ -n "$found" ] || stop "No iPhone found. Plug it in, unlock it, and tap Trust if it asks."
[ "$(echo "$found" | wc -l | tr -d ' ')" = 1 ] || stop "More than one iPhone is paired with this Mac. Unpair the others in Xcode > Window > Devices and Simulators."
phone="$found"

if [ "$mode" = --backup-only ]; then
    step "Backing up your data"
    back_up
    step "Done. Nothing was installed."
    exit 0
fi

step "1 of 4  Building CashSnap (a few minutes)"
build_app
check_signing
step "2 of 4  Backing up your data"
back_up
step "3 of 4  Installing over the old app"
install_app
step "4 of 4  Checking your data"
check_data

if [ -n "$opened" ]; then step "Done. CashSnap is running on your iPhone, signed until $expires."
else
    step "Installed, and your data is there, but CashSnap did not open by itself."
    echo "Open it on the iPhone. If it says Untrusted Developer, go to Settings > General > VPN & Device Management and trust it."
fi
