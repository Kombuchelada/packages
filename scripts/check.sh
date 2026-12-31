#!/bin/bash
# Checks the repositories end to end, the way their users meet them: builds a site from
# little test packages with a throwaway key, serves it on a private Docker network, and in
# a clean container of each distribution follows the front page's steps to add the
# repository and install from it. Then it publishes a newer version and checks that the
# distribution's own upgrade brings it in, and publishes one signed by a different key and
# checks that nobody installs it until it's signed by the right one.
#
# All of it goes through the counter (counter/), as it does for users: that each package
# manager follows it to the file, and that every install and upgrade is counted once, is
# checked along the way.
#
#   ./scripts/check.sh [packages-dir]
#
# With a directory of real packages (say, Glowbar's build/linux-packages), those are
# published next to the test packages and each one is installed from the repository too,
# except where needs-newer.txt says the distribution is too old for it.
# The real signing key is never involved. Needs docker.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
extra="${1:+$(realpath "$1")}"
tools=kombuchelada-packages-tools
run="repo-check-$$"
counter=kombuchelada-packages-counter
base_url=http://repo.test

case "$(uname -m)" in
  x86_64) package_arch=amd64 ;;
  aarch64) package_arch=arm64 ;;
  *) echo "No check on $(uname -m)" >&2; exit 1 ;;
esac

work="$(mktemp -d)"
cleanup() {
  docker ps --all --quiet --filter "label=$run" | xargs --no-run-if-empty docker rm --force > /dev/null
  docker network rm "$run" > /dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$work"/{site,packages-1,packages-2,packages-3,keys}

docker build --quiet --tag "$tools" "$root" > /dev/null
docker build --quiet --tag "$counter" "$root/counter" > /dev/null
in_tools() { # runs a command in the tools image as this user, with $work at /work
  docker run --rm --interactive --user "$(id -u):$(id -g)" --env HOME=/tmp \
    --volume "$work:/work" --workdir /work "$tools" "$@"
}

echo "== making two throwaway keys and three versions of a test package"
# The same kind of key as the real one, so the check says something about it.
for key in ours theirs; do
  in_tools bash -c "
    export GNUPGHOME=\$(mktemp -d)
    gpg --batch --quiet --passphrase '' --quick-generate-key 'Repository check ($key)' rsa4096 sign never
    gpg --batch --armor --export > keys/$key.asc
    gpg --batch --armor --export-secret-keys > keys/$key.private.asc"
done
fingerprint="$(in_tools gpg --batch --with-colons --show-keys keys/ours.asc 2> /dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"

for version in 1 2 3; do
  echo "$version" > "$work/version"
  cat > "$work/nfpm.yaml" <<EOF
name: kombuchelada-repo-check
arch: $package_arch
version: $version.0.0
release: 1
maintainer: Repository check <check@example.invalid>
description: A test package for scripts/check.sh
license: MIT
contents:
  - src: version
    dst: /usr/share/kombuchelada-repo-check/version
EOF
  for packager in deb rpm archlinux; do
    in_tools nfpm package --config nfpm.yaml --packager "$packager" --target "packages-$version/" > /dev/null
  done
  # An app that is nothing but the version. The runtime it names doesn't have to exist.
  in_tools bash -c "
    set -e
    app=io.github.kombuchelada.repo-check
    mkdir -p /tmp/app/files /tmp/app/export
    cp version /tmp/app/files/
    platform=org.example.Platform/$(uname -m)/1
    printf '[Application]\nname=%s\nruntime=%s\nsdk=%s\ncommand=true\n' \$app \$platform \$platform > /tmp/app/metadata
    flatpak build-export /tmp/repo /tmp/app stable
    flatpak build-bundle /tmp/repo packages-$version/repo-check-$version.0.0-$(uname -m).flatpak \$app stable" > /dev/null
done
# Each stage publishes everything before it too, as a real repository keeps old versions.
cp "$work"/packages-1/* "$work/packages-2/"
cp "$work"/packages-2/* "$work/packages-3/"
real_packages=""
real_flatpaks=""
if [[ -n "$extra" ]]; then
  for stage in 1 2 3; do
    find "$extra" -maxdepth 1 -type f \( -name '*.deb' -o -name '*.rpm' -o -name '*.pkg.tar.zst' -o -name '*.flatpak' \) \
      -exec cp {} "$work/packages-$stage/" \;
  done
  # Their names, from the .debs: a package is expected to come in all three formats.
  # shellcheck disable=SC2016 # $deb is for the shell in the container
  real_packages="$(in_tools bash -c 'for deb in packages-1/*.deb; do dpkg-deb -f "$deb" Package; done' \
    | grep -vx kombuchelada-repo-check | sort -u | paste -sd' ' || true)"
  real_flatpaks="$(find "$extra" -maxdepth 1 -name '*.flatpak' -printf '%f\n' | sed -E 's/-[^-]+-[^-]+$//' | sort -u | paste -sd' ')"
  echo "   also publishing from $extra: ${real_packages:-no packages there}${real_flatpaks:+, and as Flatpaks: $real_flatpaks}"
fi

# publish <stage> <key>: replaces what the server serves with a site built from that stage's
# packages and signed by that key. The public key served is always ours.
publish() {
  local built
  built="$(mktemp -d -p "$work")"
  BASE_URL="$base_url" "$root/scripts/build-site.sh" "$work/packages-$1" "$work/keys/$2.asc" "$built" \
    < "$work/keys/$2.private.asc" > "$work/build.log" \
    || { cat "$work/build.log" >&2; exit 1; }
  cp "$work/keys/ours.asc" "$built/key.asc"
  find "$work/site" -mindepth 1 -delete
  cp -a "$built/." "$work/site/"
}

docker network create "$run" > /dev/null
server="$(docker run --detach --label "$run" --network "$run" --network-alias pages.test \
  --volume "$work/site:/site:ro" "$tools" python3 -m http.server 80 --directory /site)"
counting="$(docker run --detach --label "$run" --network "$run" --network-alias repo.test \
  --env ORIGIN=http://pages.test --env COUNTS_TOKEN=test "$counter")"
for _ in {1..60}; do
  docker exec "$server" curl -sS -o /dev/null http://repo.test/ 2> /dev/null && break
  sleep 0.5
done
docker exec "$server" curl -sS -o /dev/null http://repo.test/ || { docker logs "$counting" >&2; exit 1; }

# counted <kind> <format> [package] [version]: the counter's total for it, on any architecture.
counted() {
  docker exec "$server" curl -fsS -H 'Authorization: Bearer test' http://repo.test/counts | python3 -c '
import json, sys
kind, format, package, version = (sys.argv[1:] + ["", ""])[:4]
print(sum(row["count"] for row in json.load(sys.stdin)["rows"]
          if (row["kind"], row["format"], row["package"], row["version"]) == (kind, format, package, version)))' "$@"
}

# What runs in each distribution's container: `setup` is the front page's steps, without
# sudo as the container's user is root; `upgrade` is the distribution's own way to update.
# What the package managers print goes to stderr, which check() keeps for a failure.
cat > "$work/client.sh" <<'CLIENT'
set -euo pipefail
family="$1" action="$2" base_url="$3" fingerprint="$4"
shift 4
package=kombuchelada-repo-check
case "$family:$action" in
  apt:setup)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq && apt-get install -y -qq ca-certificates curl >&2
    install -d -m 0755 /etc/apt/keyrings
    curl -fsSL -o /etc/apt/keyrings/kombuchelada.asc "$base_url/key.asc"
    echo "deb [signed-by=/etc/apt/keyrings/kombuchelada.asc] $base_url/apt stable main" > /etc/apt/sources.list.d/kombuchelada.list
    apt-get update -qq
    apt-get install -y -qq "$package" "$@" >&2
    ;;
  apt:upgrade)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get upgrade -y -qq >&2
    ;;
  dnf:setup)
    curl -fsSL -o /etc/yum.repos.d/kombuchelada.repo "$base_url/rpm/kombuchelada.repo"
    dnf install -y -q "$package" "$@" >&2
    ;;
  dnf:upgrade)
    dnf upgrade -y -q --refresh "$package" >&2
    ;;
  pacman:setup)
    pacman-key --init >&2
    curl -fsSL "$base_url/key.asc" | pacman-key --add - >&2
    pacman-key --lsign-key "$fingerprint" >&2
    printf '\n[kombuchelada]\nServer = %s/arch/$arch\n' "$base_url" >> /etc/pacman.conf
    pacman -Sy --noconfirm "$package" "$@" >&2
    ;;
  pacman:upgrade)
    pacman -Sy --noconfirm "$package" >&2
    ;;
  flatpak:setup)
    # Without the runtimes, which come from Flathub and aren't what is checked here.
    for app in repo-check "$@"; do
      flatpak install -y --noninteractive --no-deps "$base_url/flatpak/$app.flatpakref" >&2
    done
    ;;
  flatpak:upgrade)
    flatpak update -y --noninteractive --no-deps io.github.kombuchelada.repo-check >&2
    ;;
  flatpak:version)
    cat /var/lib/flatpak/app/io.github.kombuchelada.repo-check/current/active/files/version
    ;;
  *:version)
    cat /usr/share/kombuchelada-repo-check/version
    ;;
esac
CLIENT

# needs_newer <package> <image>: whether needs-newer.txt says the image is too old for it.
needs_newer() {
  awk -v package="$1" -v image="$2" '
    { sub(/#.*/, "") }
    $1 == package && $2 == image { found = 1 }
    END { exit !found }' "$root/needs-newer.txt"
}

# <family> <image>
check() {
  local family="$1" image="$2" client version package wanted="" real="$real_packages"
  local name=kombuchelada-repo-check checks before=() after=()
  echo "== $family on $image"
  [[ "$family" != flatpak ]] || real="$real_flatpaks" name=repo-check
  for package in $real; do
    if needs_newer "$package" "$image"; then
      echo "      leaving out $package, which needs a newer distribution (needs-newer.txt)"
    else
      wanted+="${wanted:+ }$package"
    fi
  done
  client="$(docker run --detach --label "$run" --network "$run" --volume "$work/client.sh:/client.sh:ro" "$image" sleep infinity)"
  # What the package manager prints is kept for when a step fails.
  inside() { docker exec "$client" bash /client.sh "$family" "$1" "$base_url" "$fingerprint" "${@:2}" 2> "$work/client.log"; }
  fail() { cat "$work/client.log" >&2; echo "FAIL: $1" >&2; exit 1; }

  checks="$(counted check "$family")"
  for version in 1 2 3; do before+=("$(counted download "$family" "$name" "$version.0.0")"); done
  publish 1 ours
  # shellcheck disable=SC2086 # the real packages' names, one word each
  inside setup $wanted || fail "couldn't install from the repository"
  version="$(inside version)"
  [[ "$version" == 1 ]] || fail "installed version $version, not 1"
  echo "ok    added the repository and installed from it${wanted:+ (with $wanted)}"

  publish 2 ours
  inside upgrade || fail "the upgrade failed"
  version="$(inside version)"
  [[ "$version" == 2 ]] || fail "after the upgrade the version is $version, not 2"
  echo "ok    an upgrade brought in the newer version"

  # The same new version twice: signed by someone else, then by us. Only the key differs.
  publish 3 theirs
  inside upgrade || true
  version="$(inside version)"
  [[ "$version" == 2 ]] || fail "installed version $version, published under a key that isn't ours"
  publish 3 ours
  inside upgrade || fail "the upgrade failed"
  version="$(inside version)"
  [[ "$version" == 3 ]] || fail "after the upgrade the version is $version, not 3"
  echo "ok    a version signed with another key isn't installed, and is once it's signed with ours"

  for version in 1 2 3; do after+=("$(counted download "$family" "$name" "$version.0.0")"); done
  for version in 0 1 2; do
    (( after[version] == before[version] + 1 )) \
      || fail "version $(( version + 1 )) was counted $(( after[version] - before[version] )) times, not once"
  done
  (( $(counted check "$family") > checks )) || fail "looking for updates wasn't counted"
  echo "ok    the install and both upgrades were counted once each"

  docker rm --force "$client" > /dev/null
}

echo "== the counter"
publish 1 ours
deb="$(cd "$work/site" && echo apt/pool/main/k/kombuchelada-repo-check/*.deb)"
ask() { docker exec "$server" curl -sS -o /dev/null -w '%{http_code}' "$@"; }
[[ "$(ask http://repo.test/counts)" == 401 && "$(ask -H 'Authorization: Bearer wrong' http://repo.test/counts)" == 401 ]] \
  || { echo "FAIL: the counts are open to anyone" >&2; exit 1; }
# None of these is a download: a look at it, the rest of one that broke off, a file that isn't there.
ask --head "http://repo.test/$deb" > /dev/null
ask --header 'Range: bytes=100-' "http://repo.test/$deb" > /dev/null
ask "http://repo.test/apt/pool/main/m/made-up/made-up_1.0.0-1_amd64.deb" > /dev/null
sleep 1
[[ "$(docker exec "$server" curl -fsS -H 'Authorization: Bearer test' http://repo.test/counts)" == '{"rows":[]}' ]] \
  || { echo "FAIL: something that isn't a download was counted" >&2; exit 1; }
ask "http://repo.test/$deb" > /dev/null
sleep 1
[[ "$(counted download apt kombuchelada-repo-check 1.0.0)" == 1 ]] || { echo "FAIL: a download wasn't counted" >&2; exit 1; }
echo "ok    it counts downloads only, and shows the counts only with the token"

check apt debian:12
check apt debian:13
check apt ubuntu:24.04
check apt ubuntu:26.04
check dnf almalinux:8
check dnf fedora:latest
check flatpak "$tools"
if [[ "$(uname -m)" == x86_64 ]]; then
  check pacman archlinux:latest
else
  echo "== pacman: skipped, Arch's container image is x86_64 only"
fi
echo "All repository checks passed."
