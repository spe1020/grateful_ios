# Regenerating the web interop fixtures

These scripts run inside a checkout of `spe1020/gratefulday` (they import its code via the `@/` alias).

```sh
# in a gratefulday checkout at the commit you want to capture, with node_modules installed
G=/path/to/grateful_ios; F=$G/Tests/GratefulDayCoreTests/Fixtures
export NODE_OPTIONS=--no-experimental-webstorage   # Node 26+
TZ=America/Chicago npx vite-node $G/scripts/fixtures/gen.ts $F/web_events.json events
for tz in Pacific/Honolulu Pacific/Kiritimati UTC America/New_York Europe/London Asia/Kolkata; do
  TZ=$tz npx vite-node $G/scripts/fixtures/gen.ts /tmp/dates_${tz//\//_}.json dates
done   # then merge the /tmp/dates_*.json files into $F/web_dates.json as {"zones":[...]}
export GD_WEB_COMMIT=$(git rev-parse --short HEAD)   # recorded in the wisdom, affirmation, readers and guard files
npx vite-node $G/scripts/fixtures/gen.ts $G/Sources/DailyContent/Resources/wisdom.json wisdom
TZ=America/Chicago npx vite-node $G/scripts/fixtures/gen.ts $F/wisdom_samples.json wisdom-samples
npx vite-node $G/scripts/fixtures/gen.ts $G/Sources/DailyContent/Resources/affirmations.json affirmations
TZ=America/Chicago npx vite-node $G/scripts/fixtures/gen.ts $F/affirmation_samples.json affirmation-samples
npx vite-node $G/scripts/fixtures/gen.ts $G/App/GratefulDayTests/readers_guard.json readers-guard   # hashes only, no text
npx vite-node $G/scripts/fixtures/gen.ts $G/Sources/DailyContent/Resources/readers.json readers   # Daily Readers: verified passages only
TZ=America/Chicago npx vite-node $G/scripts/fixtures/gen.ts $F/reader_samples.json readers-samples
node $G/scripts/fixtures/ids.mjs $G/Tests/NostrCoreTests/Resources/nostr_tools_cases.json
```

Private-entry and settings ciphertexts use a random nonce, so regenerated files differ byte-for-byte; the tests compare decrypted text and tags, not ciphertext.

## Public share content (kind 1)

`App/GratefulDayTests/WebShareFixture.swift` holds web's "Share to Nostr" content for a few real days, so the iOS note
can be compared with web's byte for byte. Regenerate the JSON lines inside it with:

```sh
TZ=America/Chicago npx vite-node $G/scripts/fixtures/web_share_content.ts build 2026-12-01 2026-12-02 2027-01-01 2027-01-06
```

The template in the script is copied from `src/components/DayDetailDialog.tsx` (`handleShareToNostr`); check it still
matches before regenerating.

## Community feed rules

`Tests/CommunityCoreTests/Fixtures/community_cases.json` holds signed test events and what web's own feed code does with
them. Regenerate it from a checkout whose `src/lib` matches the commit you name:

```sh
GD_WEB_COMMIT=$(git rev-parse --short HEAD) npx vite-node $G/scripts/fixtures/community.ts $G/Tests/CommunityCoreTests/Fixtures/community_cases.json
```
