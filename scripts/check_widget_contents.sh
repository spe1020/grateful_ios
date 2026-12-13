#!/bin/bash
# Checks a built Release GratefulDay.app: its widget extension must carry no
# key, journal or account code, and must match the app's version and build.
# Usage: scripts/check_widget_contents.sh path/to/GratefulDay.app
#
# Each search must also FIND the code in the app itself. Without that, a
# stripped or Debug build would pass without checking anything.
#
# CI builds are unsigned, so this reads the entitlements build setting. The
# real entitlements are read from a signed build:
#   codesign -d --entitlements - GratefulDay.app/PlugIns/GratefulDayWidgets.appex
set -euo pipefail

APP="${1:?path to GratefulDay.app}"
WIDGET="$APP/PlugIns/GratefulDayWidgets.appex"
PROJECT="$(cd "$(dirname "$0")/.." && pwd)/App/GratefulDay.xcodeproj"
failed=0
fail() { echo "FAIL: $*"; failed=1; }

[ -f "$WIDGET/GratefulDayWidgets" ] || { echo "FAIL: no widget extension in $APP"; exit 1; }

symbols=$(mktemp -d)
trap 'rm -rf "$symbols"' EXIT
nm -a "$APP/GratefulDay" > "$symbols/app"
nm -a "$WIDGET/GratefulDayWidgets" > "$symbols/widget"

# Keys, the journal's wire format, and the app's Keychain and storage calls.
for name in NostrCore GratefulDayCore P256K secp256k1 _SecItem SwiftData; do
  in_app=$(grep -c "$name" "$symbols/app" || true)
  in_widget=$(grep -c "$name" "$symbols/widget" || true)
  echo "$name: app $in_app, widget $in_widget"
  [ "$in_app" -gt 0 ] || fail "$name isn't found in the app, so this check proves nothing"
  [ "$in_widget" -eq 0 ] || fail "$name is in the widget"
done

# The other way round: the search can read the widget's own symbols.
grep -q DailyContent "$symbols/widget" || fail "DailyContent isn't found in the widget"

# The file above is all of the widget's code.
extra=$(find "$WIDGET" \( -name '*.dylib' -o -name '*.framework' \) -print)
[ -z "$extra" ] || fail "the widget carries other code: $extra"

value() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist"; }
for key in CFBundleShortVersionString CFBundleVersion; do
  echo "$key: app $(value "$APP" $key), widget $(value "$WIDGET" $key)"
  [ "$(value "$APP" $key)" = "$(value "$WIDGET" $key)" ] || fail "$key differs"
done

# No entitlements file for the widget in any configuration; the app has one.
for config in Debug Release; do
  setting() { xcodebuild -showBuildSettings -project "$PROJECT" -target "$1" -configuration "$config" 2>/dev/null \
    | sed -n 's/^ *CODE_SIGN_ENTITLEMENTS = //p'; }
  [ -n "$(setting GratefulDay)" ] || fail "can't read the app's entitlements setting ($config)"
  widget_setting=$(setting GratefulDayWidgets)
  [ -z "$widget_setting" ] || fail "the widget has an entitlements file ($config): $widget_setting"
done

[ "$failed" -eq 0 ] && echo "PASS: widget contents"
exit "$failed"
