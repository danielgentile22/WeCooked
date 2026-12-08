#!/bin/bash
# The one entry point for every check in the repo. CI, the pre-push hook and the deploy and
# release gates all call it; nothing else should run checks on their own.
#
#   scripts/check.sh                       # full tier, every part this machine can run
#   scripts/check.sh --fast                # quick tier (typecheck and unit tests, no builds or UI tests)
#   scripts/check.sh --part server         # one part; repeat --part for several
#
# Parts: server (SvelteKit typecheck, vitest, and in the full tier the production build),
# kit (WeCookedKit `swift test`) and ios (the app's tests on a simulator through the shared
# check stage, ~/Projects/skills/scripts/ios/check.sh, configured in ios.conf; the full
# tier adds the UI suites against a throwaway seeded server, scripts/ui-check.sh).
# kit and ios need macOS; on a machine without Xcode the default is the server part alone.
# The simulator follows the shared stage's IOS_SIM rules (ADOPTION.md there).
# Ends with one PASS or FAIL line and exits non-zero on failure.
set -uo pipefail
cd "$(dirname "$0")/.."

tier=full
parts=()
while [ $# -gt 0 ]; do
	case "$1" in
	--fast) tier=fast ;;
	--full) tier=full ;;
	--part) shift; parts+=("${1:?--part needs server, kit or ios}") ;;
	--part=*) parts+=("${1#--part=}") ;;
	-h | --help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) echo "error: unknown argument $1" >&2; exit 2 ;;
	esac
	shift
done
if [ ${#parts[@]} -eq 0 ]; then
	if [ "$(uname)" = Darwin ] && command -v xcodebuild >/dev/null; then
		parts=(server kit ios)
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

shared=$HOME/Projects/skills/scripts/ios

# The UDID the shared stage will use, so the UI suites run on the same device. Mirrors the
# shared check.sh's IOS_SIM rules: a UDID as is; a label, the runner, or a linked worktree
# get a dedicated copy of the ios.conf pin; the main checkout uses the pin itself.
resolve_sim() {
	local label='' uuid='^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$'
	if [ -n "${IOS_SIM:-}" ]; then
		[[ $IOS_SIM =~ $uuid ]] && { echo "$IOS_SIM"; return; }
		label=$IOS_SIM
	elif [ -n "${GITHUB_ACTIONS:-}" ] && [ -n "${RUNNER_NAME:-}" ]; then
		label=gha-$RUNNER_NAME
	elif [ "$(git rev-parse --path-format=absolute --git-dir)" != "$(git rev-parse --path-format=absolute --git-common-dir)" ]; then
		label=$(basename "$(git rev-parse --show-toplevel)")
	fi
	label=$(printf '%s' "$label" | tr -c 'A-Za-z0-9._-' '-')
	"$shared/simulator.py" pick --name "${IOS_SIM_NAME:-$(git config -f ios.conf check.sim-name)}" \
		--os "${IOS_SIM_OS:-$(git config -f ios.conf check.sim-os)}" --label "$label" | cut -f1
}

part_ios() {
	[ -x "$shared/check.sh" ] || { echo "error: $shared/check.sh is missing (clone the skills repo)" >&2; return 1; }
	local udid
	udid=$(resolve_sim) && [ -n "$udid" ] || return 1
	export IOS_SIM=$udid
	step "ios: shared check stage"
	if [ "$tier" = fast ]; then "$shared/check.sh" --fast; else "$shared/check.sh"; fi || return 1
	if [ "$tier" = full ]; then
		step "ios: UI suites"
		scripts/ui-check.sh "$udid" || return 1
	fi
}

for part in "${parts[@]}"; do
	case "$part" in
	server | kit | ios) ;;
	*) echo "error: unknown part $part (server, kit or ios)" >&2; exit 2 ;;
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
