#!/bin/bash
# The full tier's UI suites, which the shared check stage skips because they need a seeded
# server and per-test prep. Starts a throwaway dev server on :5173 (the port Debug builds
# and the UI tests use) with its own database, password "wecooked" and no Claude, R2,
# Brave or push keys, seeds it, then runs every free UI suite on one simulator. Never
# touches server/local.db or the committed screenshots.
#
# Left out, run by hand against a dev database that has the state:
#   unit 5 spends Claude calls (make ios-ui-test-unit5);
#   units 7 and 8 need variations made by Claude scaling (Shakshuka at 6, pancakes at 13)
#   and the "Lemony White Beans on Toast" recipe, which seed-local.mjs does not create
#   (make ios-ui-test-unit7, make ios-ui-test-unit8).
#
#   scripts/ui-check.sh <simulator udid>                 # every free suite
#   scripts/ui-check.sh <simulator udid> ios-ui-test-unit6  # only the named make targets
set -uo pipefail
cd "$(dirname "$0")/.."
udid=${1:?usage: scripts/ui-check.sh <simulator udid> [make target...]}
shift
targets=("$@")
[ ${#targets[@]} -gt 0 ] || targets=(ios-ui-test ios-ui-test-unit6 ios-ui-test-unit9)

dir=$PWD/build/ui-check
port=5173
if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null 2>&1; then
	echo "error: port $port is in use (a dev server?). The UI suites need it; stop it and rerun." >&2
	lsof -nP -iTCP:$port -sTCP:LISTEN >&2
	exit 1
fi
rm -rf "$dir" && mkdir -p "$dir/screenshots"
[ -d server/node_modules ] || (cd server && npm ci --no-audit --no-fund) || exit 1

hash=$(cd server && node -e "require('@node-rs/argon2').hash('wecooked').then(h => process.stdout.write(h))") || exit 1
# Variables set here win over server/.env, so the keys it holds are blanked, not inherited.
(cd server && exec env DATABASE_PATH="$dir/wecooked.db" APP_PASSWORD_HASH="$hash" \
	SESSION_SECRET="$(openssl rand -hex 32)" IMAGE_STORE=local IMAGE_STORE_DIR="$dir/images" \
	ANTHROPIC_API_KEY= BRAVE_SEARCH_API_KEY= APNS_KEY= R2_ACCESS_KEY_ID= R2_SECRET_ACCESS_KEY= \
	npx vite dev --port $port --strictPort) >"$dir/server.log" 2>&1 &
server=$!
trap 'kill $server 2>/dev/null; wait $server 2>/dev/null' EXIT

for _ in $(seq 1 60); do
	[ "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$port/api/v1/recipes")" != 000 ] && break
	kill -0 $server 2>/dev/null || { echo "error: the dev server exited:" >&2; tail -20 "$dir/server.log" >&2; exit 1; }
	sleep 1
done
(cd server && SEED_PASSWORD=wecooked node scripts/seed-local.mjs) >"$dir/seed.log" 2>&1 \
	|| { echo "error: seeding failed:" >&2; cat "$dir/seed.log" >&2; exit 1; }

# The unit scripts' prep edits this database, not server/local.db.
export DB=$dir/wecooked.db
args=(SIM="platform=iOS Simulator,id=$udid" SIM_NAME="$udid" SCREENSHOT_DIR="$dir/screenshots")
failed=()
for target in "${targets[@]}"; do
	echo "== $target"
	started=$SECONDS
	if make "$target" "${args[@]}" >"$dir/$target.log" 2>&1; then
		echo "   passed ($((SECONDS - started))s)"
	else
		echo "   FAILED ($((SECONDS - started))s, $dir/$target.log):"
		grep -E 'error:|failed|Failed:' "$dir/$target.log" | head -15
		failed+=("$target")
	fi
done
[ ${#failed[@]} -eq 0 ] || { echo "UI suites failed: ${failed[*]}" >&2; exit 1; }
