#!/bin/bash
# Builds the site (the apt, dnf and pacman repositories, the public key and the front page)
# from a directory of package files, signing with the private key given on stdin.
#
#   ./scripts/build-site.sh <packages-dir> <site-dir> < private-key.asc
#
# The site directory must be empty or not exist yet. The work is done by
# scripts/make-repos.sh in a container that has the repository tools; the key is piped into
# it and never written to disk. Environment:
#
#   BASE_URL     where the site will be served (default: https://kombuchelada.github.io/packages)
#   PUBLIC_KEY   the public key to publish, which the private one must match (default: key.asc)
#
# Needs docker.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
packages="$(realpath "${1:?usage: build-site.sh <packages-dir> <site-dir> < private-key.asc}")"
mkdir -p "${2:?usage: build-site.sh <packages-dir> <site-dir> < private-key.asc}"
site="$(realpath "$2")"
public_key="$(realpath "${PUBLIC_KEY:-$root/key.asc}")"
base_url="${BASE_URL:-https://kombuchelada.github.io/packages}"

docker build --quiet --tag kombuchelada-packages-tools "$root" > /dev/null
# As the person running this, so the site's files are theirs.
docker run --rm --interactive --user "$(id -u):$(id -g)" --env HOME=/tmp --env "BASE_URL=$base_url" \
  --volume "$root:/repo:ro" --volume "$packages:/packages:ro" --volume "$public_key:/key.asc:ro" \
  --volume "$site:/site" kombuchelada-packages-tools \
  /repo/scripts/make-repos.sh /packages /key.asc /site
