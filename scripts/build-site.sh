#!/bin/bash
# Builds the site (the apt, dnf, pacman and Flatpak repositories, the public key and the front page)
# from a directory of package files, signing with the private key given on stdin.
#
#   ./scripts/build-site.sh <packages-dir> <public-key.asc> <site-dir> < private-key.asc
#
# The public key is published as the site's key.asc, and the private key has to be its other
# half. The site directory must be empty or not exist yet. The work is done by
# scripts/make-repos.sh in a container that has the repository tools; the private key is
# piped into it and never written to disk.
#
# BASE_URL is where the site will be served (default: https://kombuchelada.github.io/packages).
# Needs docker.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
usage="usage: build-site.sh <packages-dir> <public-key.asc> <site-dir> < private-key.asc"
packages="$(realpath "${1:?$usage}")"
public_key="$(realpath "${2:?$usage}")"
mkdir -p "${3:?$usage}"
site="$(realpath "$3")"
base_url="${BASE_URL:-https://kombuchelada.github.io/packages}"

docker build --quiet --tag kombuchelada-packages-tools "$root" > /dev/null
# As the person running this, so the site's files are theirs.
docker run --rm --interactive --user "$(id -u):$(id -g)" --env HOME=/tmp --env "BASE_URL=$base_url" \
  --volume "$root:/repo:ro" --volume "$packages:/packages:ro" --volume "$public_key:/key.asc:ro" \
  --volume "$site:/site" kombuchelada-packages-tools \
  /repo/scripts/make-repos.sh /packages /key.asc /site
