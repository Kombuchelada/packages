#!/bin/bash
# Downloads the Linux packages (.deb, .rpm, .pkg.tar.zst and .flatpak files) from the GitHub releases
# of every project in projects.txt: from each project's newest releases that have any, up
# to $KEEP of them (default 3). Drafts and pre-releases are passed over.
#
#   ./scripts/fetch-packages.sh <out-dir> [projects-file]
#
# $CACHE, if set, is a directory that keeps the files between runs, each under its SHA-256. A
# file whose GitHub digest is there isn't downloaded again: every download from here would
# count as one in the release's own statistics. What no release asked for this time is
# removed from it.
#
# The site is built from these alone, so a release that drops out of the newest $KEEP drops
# out of the repositories. Needs the GitHub CLI; public releases need no sign-in beyond a
# token for the API (GH_TOKEN).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:?usage: fetch-packages.sh <out-dir> [projects-file]}"
projects="${2:-$root/projects.txt}"
keep="${KEEP:-3}"
cache="${CACHE:-}"
mkdir -p "$out" ${cache:+"$cache"}
used=" "

# fetch <project> <tag> <name> <digest, as sha256:...>
fetch() {
  local sha="${4#sha256:}"
  if [[ -n "$cache" && "$sha" =~ ^[0-9a-f]{64}$ ]]; then
    used+="$sha "
    if [[ -f "$cache/$sha" ]] && sha256sum --check --status <<< "$sha  $cache/$sha"; then
      cp "$cache/$sha" "$out/$3"
      reused=$(( reused + 1 ))
      return
    fi
  fi
  gh release download "$2" --repo "$1" --dir "$out" --clobber --pattern "$3"
  if [[ "$sha" =~ ^[0-9a-f]{64}$ ]]; then
    sha256sum --check --status <<< "$sha  $out/$3" || { echo "error: $3 isn't the file GitHub has a digest for" >&2; exit 1; }
    [[ -z "$cache" ]] || cp "$out/$3" "$cache/$sha"
  fi
}

while read -r project; do
  [[ -z "$project" || "$project" == \#* ]] && continue
  kept=0
  # Newest first.
  while read -r tag; do
    (( kept < keep )) || break
    mapfile -t assets < <(gh release view "$tag" --repo "$project" --json assets \
      --jq '.assets[] | select(.name | test("\\.(deb|rpm|pkg\\.tar\\.zst|flatpak)$")) | "\(.name) \(.digest)"')
    wait "$!"
    if (( ${#assets[@]} == 0 )); then
      echo "$project $tag: no Linux packages"
      continue
    fi
    reused=0
    for asset in "${assets[@]}"; do fetch "$project" "$tag" "${asset% *}" "${asset##* }"; done
    echo "$project $tag: ${#assets[@]} packages, $reused of them from the cache"
    kept=$(( kept + 1 ))
  done < <(gh release list --repo "$project" --exclude-drafts --exclude-pre-releases --limit 30 \
    --json tagName,publishedAt --jq 'sort_by(.publishedAt) | reverse | .[].tagName')
  (( kept )) || echo "$project: no release with Linux packages yet"
done < "$projects"

if [[ -n "$cache" ]]; then
  for file in "$cache"/*; do
    name="${file##*/}"
    # Only names this script gives.
    [[ ! "$name" =~ ^[0-9a-f]{64}$ || "$used" == *" $name "* ]] || rm "$file"
  done
fi

echo "Fetched into $out:"
ls -1 "$out"
