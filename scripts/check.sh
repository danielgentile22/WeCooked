#!/bin/bash
# The one entry point for every check in the repo. CI, the pre-push hook and the deploy and
# release gates all call it; nothing else should run checks on their own.
#
#   scripts/check.sh                       # full tier, every part this machine can run
#   scripts/check.sh --fast                # quick tier (typecheck and unit tests, no builds or UI tests)
#   scripts/check.sh --part server         # one part; repeat --part for several
#
# Parts: server (SvelteKit typecheck, vitest, and in the full tier the production build),
# and kit (WeCookedKit `swift test`, macOS only).
# On a machine without Xcode the default is the server part alone.
# Ends with one PASS or FAIL line and exits non-zero on failure.
set -uo pipefail
cd "$(dirname "$0")/.."

tier=full
parts=()
while [ $# -gt 0 ]; do
	case "$1" in
	--fast) tier=fast ;;
	--full) tier=full ;;
	--part) shift; parts+=("${1:?--part needs server or kit}") ;;
	--part=*) parts+=("${1#--part=}") ;;
	-h | --help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) echo "error: unknown argument $1" >&2; exit 2 ;;
	esac
	shift
done
if [ ${#parts[@]} -eq 0 ]; then
	if [ "$(uname)" = Darwin ] && command -v xcodebuild >/dev/null; then
		parts=(server kit)
	else
		parts=(server)
	fi
fi

started=$SECONDS
summary=()
step() { echo; echo "== $*"; }
finish() {
	local result=$1
	echo
	printf '%s\n' "${summary[@]}"
	echo "$result: check ($tier tier: ${parts[*]}) in $((SECONDS - started))s"
	[ "$result" = PASS ]
}

part_server() {
	cd server || return 1
	# CI starts from a clean checkout; locally node_modules is already there.
	if [ -n "${CI:-}" ] || [ ! -d node_modules ]; then
		step "server: npm ci"
		npm ci --no-audit --no-fund || return 1
	fi
	step "server: typecheck"
	npm run check || return 1
	step "server: unit tests"
	npm test || return 1
	cd .. || return 1
	# server tests rewrite the Kit fixtures; CI fails when a change forgot to commit them.
	if [ -n "${CI:-}" ]; then
		git diff --exit-code --stat -- WeCookedKit/Tests/Fixtures \
			|| { echo "error: the server tests changed WeCookedKit/Tests/Fixtures; commit them" >&2; return 1; }
	fi
	if [ "$tier" = full ]; then
		step "server: production build"
		(cd server && npm run build) || return 1
	fi
}

part_kit() {
	step "kit: swift test"
	make kit-test
}

for part in "${parts[@]}"; do
	case "$part" in
	server | kit) ;;
	*) echo "error: unknown part $part (server or kit)" >&2; exit 2 ;;
	esac
	part_started=$SECONDS
	if (part_$part); then
		summary+=("  ok    $part ($((SECONDS - part_started))s)")
	else
		summary+=("  FAIL  $part ($((SECONDS - part_started))s)")
		finish FAIL
		exit 1
	fi
done
finish PASS
