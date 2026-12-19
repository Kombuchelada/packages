#!/bin/bash
# Waits until the live site serves the build in <site-dir>, and fails if it doesn't within
# $WAIT seconds (default 300).
#
#   ./scripts/wait-for-site.sh <site-dir> [base-url]
#
# The Publish workflow runs it after the deploy step, whose "success" has been seen on a
# deployment that never went live: Pages reports a deployment's state under the commit it
# was built from, so a second publish of one commit reads the answer of the first.
#
# It compares the apt index, which holds the time it was signed and so differs in every
# build. Pages replaces a site whole, so one file answers for the rest.
set -euo pipefail

site="${1:?usage: wait-for-site.sh <site-dir> [base-url]}"
base="${2:-https://kombuchelada.github.io/packages}"
wait="${WAIT:-300}"
index=apt/dists/stable/InRelease
[[ -f "$site/$index" ]] || { echo "error: $site has no $index: it isn't a built site" >&2; exit 1; }

live="$(mktemp)"
trap 'rm -f "$live"' EXIT
deadline=$(( SECONDS + wait ))
try=0
while :; do
  try=$(( try + 1 ))
  # A new query each time, so no cache between here and Pages answers with an old copy.
  if curl -fsS --max-time 30 -o "$live" "$base/$index?build=$$-$try" && cmp -s "$live" "$site/$index"; then
    echo "$base serves this build"
    exit 0
  fi
  (( SECONDS < deadline )) || break
  sleep 10
done

echo "error: after $wait seconds $base still doesn't serve this build" >&2
echo "  built: $(sed -n 's/^Date: //p' "$site/$index")" >&2
echo "  live:  $(sed -n 's/^Date: //p' "$live" | grep . || echo 'nothing')" >&2
exit 1
