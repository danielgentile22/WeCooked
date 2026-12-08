#!/bin/bash
# Ships to TestFlight with the shared ship (~/Projects/skills/scripts/ios/ADOPTION.md):
# clean pushed main, the full scripts/check.sh, archive with a UTC timestamp build number,
# export, upload, wait for processing, set the What to Test notes, tag v<version>+<build>.
# Settings are in ios.conf; credentials in ~/.appstoreconnect/asc.env and signing.env.
#
#   scripts/ios-export.sh                      # ship
#   scripts/ios-export.sh --no-upload          # check, archive and export only
#   scripts/ios-export.sh --dry-run            # verify checkout and credentials, change nothing
#   scripts/ios-export.sh --notes-file FILE    # What to Test text (default: commit subjects)
exec "$HOME/Projects/skills/scripts/ios/ship.sh" "$@"
