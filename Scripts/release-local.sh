#!/bin/bash
#
# A release made from this Mac, with the inputs of the GitHub release workflow,
# its read-only check and the suggestions for its inputs.
#
# Usage: Scripts/release-local.sh --help
#
set -euo pipefail

# Release notes and commit subjects are not ASCII, and a shell without a locale
# would read them as if they were.
export LANG="${LANG:-en_US.UTF-8}"
export LC_ALL="${LC_ALL:-en_US.UTF-8}"

cd "$(dirname "$0")/.."

# Standard library only, so no Bundler: this runs before any gem is installed.
# exec, so that ruby keeps the process ID and gets the signals itself.
exec ruby -Ifastlane/lib -rinvoices_tracker/local_release_command \
  -e 'exit InvoicesTracker::LocalReleaseCommand.main(ARGV)' -- "$@"
