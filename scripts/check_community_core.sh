#!/bin/bash
# Proves CommunityCore can't reach the journal, an account, a key or any
# signing, encryption or decryption code (Audit P6). Run after `swift build`.
# Usage: scripts/check_community_core.sh [build folder, default .build/debug]
#
# 1. Its only package dependency is NostrCore.
# 2. Its source imports only Foundation and NostrCore.
# 3. Its compiled code uses only the NostrCore calls listed here. NostrCore
#    also holds key and NIP-44 code, so this is a list of what's allowed, not
#    of what's forbidden: anything new fails until it's reviewed and added.
# 4. Its compiled code uses no Keychain, storage or network calls.
set -euo pipefail

cd "$(dirname "$0")/.."
BUILD="${1:-.build/debug}"
SOURCE=Sources/CommunityCore
failed=0
fail() { echo "FAIL: $*"; failed=1; }

dependencies=$(swift package describe --type json | python3 -c '
import json, sys
target = next(t for t in json.load(sys.stdin)["targets"] if t["name"] == "CommunityCore")
print(" ".join(sorted(target.get("target_dependencies", []) + target.get("product_dependencies", []))))')
echo "dependencies: $dependencies"
[ "$dependencies" = "NostrCore" ] || fail "CommunityCore must depend on NostrCore only"

# Any line with the word import, so attributes and `import struct X.Y` count.
imports=$(grep -rhE '(^|[^[:alnum:]_])import[[:space:]]' "$SOURCE" --include='*.swift' | sort -u)
echo "imports:"; echo "$imports"
extra=$(echo "$imports" | grep -vxE 'import (Foundation|NostrCore)' || true)
[ -z "$extra" ] || fail "import not allowed: $extra"

symbols=$(mktemp -d)
trap 'rm -rf "$symbols"' EXIT
if [ -f "$BUILD/CommunityCore.o" ]; then
  objects=("$BUILD/CommunityCore.o")        # Xcode 27: one file for the module
else
  objects=("$BUILD"/CommunityCore.build/*.o) # Xcode 26: one per source file
  [ -f "${objects[0]}" ] || { echo "FAIL: no compiled CommunityCore in $BUILD, run swift build first"; exit 1; }
  sources=$(find "$SOURCE" -name '*.swift' | wc -l | tr -d ' ')
  [ "${#objects[@]}" -ge "$sources" ] || fail "${#objects[@]} compiled files for $sources source files"
fi
echo "compiled: ${objects[*]}"
nm -u "${objects[@]}" | grep -E '^_' | sort -u | xcrun swift-demangle > "$symbols/used"

# Every use of NostrCore, less the allowed ones.
grep 'NostrCore' "$symbols/used" > "$symbols/nostr" || true
allowed='NostrCore\.((NostrEvent|NostrReference)([^[:alnum:]_]|$)|NostrKeys\.(npub|data)\(|NostrKeys$)'
# NostrEvent and NostrReference hold public data only. NostrKeys.npub and
# .data(hex:) turn a public key into text.
others=$(sed -E "s/$allowed/ok/g" "$symbols/nostr" | grep 'NostrCore\.' || true)
[ -z "$others" ] || fail "NostrCore calls not on the list:
$others"

private=$(grep -E '_SecItem|_SecKey|_SecRandom|NSURLSession|NSURLConnection|NSFileManager|NSUserDefaults|NSUbiquitous|contentsOf|FileManager|UserDefaults|URLSession|SwiftData|CoreData|CryptoKit|P256K|secp256k1|GratefulDayCore|_dlsym|_NSClassFromString|_nw_' "$symbols/used" || true)
[ -z "$private" ] || fail "calls not allowed:
$private"

# Without this, an empty or stripped build would pass.
grep -q 'NostrEvent.isValid' "$symbols/nostr" || fail "the signature check isn't found, so this check proves nothing"

[ "$failed" -eq 0 ] && echo "PASS: CommunityCore uses $(wc -l < "$symbols/nostr" | tr -d ' ') NostrCore symbols, all allowed"
exit "$failed"
