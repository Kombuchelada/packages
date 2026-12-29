#!/bin/bash
# Downloads the Linux packages (.deb, .rpm, .pkg.tar.zst and .flatpak files) from the GitHub releases
# of every project in projects.txt: from each project's newest releases that have any, up
# to $KEEP of them (default 3). Drafts and pre-releases are passed over.
#
#   ./scripts/fetch-packages.sh <out-dir> [projects-file]
#
# The site is built from these alone, so a release that drops out of the newest $KEEP drops
# out of the repositories. Needs the GitHub CLI; public releases need no sign-in beyond a
# token for the API (GH_TOKEN).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:?usage: fetch-packages.sh <out-dir> [projects-file]}"
projects="${2:-$root/projects.txt}"
keep="${KEEP:-3}"
mkdir -p "$out"

while read -r project; do
  [[ -z "$project" || "$project" == \#* ]] && continue
  kept=0
  # Newest first.
  while read -r tag; do
    (( kept < keep )) || break
    assets="$(gh release view "$tag" --repo "$project" --json assets \
      --jq '[.assets[].name | select(test("\\.(deb|rpm|pkg\\.tar\\.zst|flatpak)$"))] | length')"
    if (( assets == 0 )); then
      echo "$project $tag: no Linux packages"
      continue
    fi
    gh release download "$tag" --repo "$project" --dir "$out" --clobber \
      --pattern '*.deb' --pattern '*.rpm' --pattern '*.pkg.tar.zst' --pattern '*.flatpak'
    echo "$project $tag: $assets packages"
    kept=$(( kept + 1 ))
  done < <(gh release list --repo "$project" --exclude-drafts --exclude-pre-releases --limit 30 \
    --json tagName,publishedAt --jq 'sort_by(.publishedAt) | reverse | .[].tagName')
  (( kept )) || echo "$project: no release with Linux packages yet"
done < "$projects"

echo "Fetched into $out:"
ls -1 "$out"
