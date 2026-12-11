#!/bin/sh
# Regenerates the parity fixture from a fast-justify checkout.
#   Scripts/parity/generate.sh /path/to/fast-justify
set -eu
FAST_JUSTIFY=$(cd "$1" && pwd)
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
WORK=$(mktemp -d)
SRC="$FAST_JUSTIFY/packages/fast-justify/src"
cat > "$WORK/entry.ts" <<TS
export * from "$SRC/index";
export { hyphenate as hyphenateEnglish } from "$SRC/english";
export { hyphenate as hyphenateSpanish } from "$SRC/spanish";
export { hyphenate as hyphenateGalician } from "$SRC/galician";
TS
npx --yes esbuild@0.24.0 "$WORK/entry.ts" --bundle --format=esm --platform=node --outfile="$WORK/fast-justify.mjs" --log-level=warning
node "$ROOT/Scripts/parity/generate.mjs" "$ROOT/Tests/TypographyCoreTests/Fixtures/parity.json" "$WORK/fast-justify.mjs" "$FAST_JUSTIFY"
rm -rf "$WORK"
