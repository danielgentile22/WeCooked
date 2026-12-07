#!/bin/bash
# Deploys the server to Fly, but only a clean, pushed main that passes the server check.
# Behind `make server-deploy`; a bare `fly deploy` skips every one of these gates.
#
#   1. refuses a dirty tree, or a HEAD that is not origin/main (after a fetch)
#   2. runs scripts/check.sh --part server (full tier) and refuses on failure
#   3. fly deploy --image-label <short sha>, so each release names its commit
set -euo pipefail
cd "$(dirname "$0")/.."

refuse() { echo "server-deploy: refused: $*" >&2; exit 1; }

[ -z "$(git status --porcelain)" ] || refuse "the working tree is dirty (commit or stash first)"
git fetch --quiet origin main
head=$(git rev-parse HEAD)
[ "$head" = "$(git rev-parse origin/main)" ] || refuse "HEAD ${head:0:7} is not origin/main $(git rev-parse --short origin/main)"

scripts/check.sh --part server || refuse "the server check failed"

label=$(git rev-parse --short HEAD)
echo "server-deploy: deploying $label"
cd server
exec fly deploy --image-label "$label"
