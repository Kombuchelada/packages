#!/bin/bash
# Builds the whole site from a directory of package files: an apt, a dnf, a pacman and a
# Flatpak repository, each signed, with the public key and a front page.
# It runs inside the tools image; scripts/build-site.sh is how to run it.
#
#   make-repos.sh <packages-dir> <public-key.asc> <site-dir>    (the private key on stdin)
#
# BASE_URL is where the site will be served, without a trailing slash.
set -euo pipefail

packages="$1" public_key="$2" site="$3"
base_url="${BASE_URL:?BASE_URL is where the site will be served}"
name=kombuchelada
architectures=(amd64:x86_64 arm64:aarch64) # Debian's name for each, and the kernel's

# The key lives only in this container's memory-backed /tmp, and goes with the container.
GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
chmod 700 "$GNUPGHOME"
gpg --batch --quiet --import
fingerprint="$(gpg --batch --with-colons --list-secret-keys | awk -F: '$1 == "fpr" { print $10; exit }')"
[[ -n "$fingerprint" ]] || { echo "No private key came in on stdin" >&2; exit 1; }
# Signing with a key other than the published one would lock every user out.
published="$(gpg --batch --with-colons --show-keys "$public_key" | awk -F: '$1 == "fpr" { print $10; exit }')"
if [[ "$fingerprint" != "$published" ]]; then
  echo "The private key is $fingerprint, but $public_key is $published" >&2
  exit 1
fi
sign() { gpg --batch --yes --local-user "$fingerprint" "$@"; }

mkdir -p "$site"
[[ -z "$(ls -A "$site")" ]] || { echo "$site isn't empty" >&2; exit 1; }
cp "$public_key" "$site/key.asc"
shopt -s nullglob

# --- apt: $site/apt, suite "stable", component "main"
apt="$site/apt"
mkdir -p "$apt/pool/main"
for deb in "$packages"/*.deb; do
  package="$(dpkg-deb -f "$deb" Package)"
  mkdir -p "$apt/pool/main/${package:0:1}/$package"
  cp "$deb" "$apt/pool/main/${package:0:1}/$package/"
done
(
  cd "$apt"
  for pair in "${architectures[@]}"; do
    arch="${pair%%:*}"
    mkdir -p "dists/stable/main/binary-$arch"
    apt-ftparchive --arch "$arch" packages pool > "dists/stable/main/binary-$arch/Packages"
    gzip -9 --keep "dists/stable/main/binary-$arch/Packages"
  done
  apt-ftparchive \
    -o APT::FTPArchive::Release::Origin=Kombuchelada \
    -o APT::FTPArchive::Release::Label=Kombuchelada \
    -o APT::FTPArchive::Release::Suite=stable \
    -o APT::FTPArchive::Release::Codename=stable \
    -o APT::FTPArchive::Release::Components=main \
    -o APT::FTPArchive::Release::Architectures="amd64 arm64" \
    release dists/stable > "$GNUPGHOME/Release"
  mv "$GNUPGHOME/Release" dists/stable/Release
  sign --clearsign --output dists/stable/InRelease dists/stable/Release
  sign --armor --detach-sign --output dists/stable/Release.gpg dists/stable/Release
)

# --- dnf: $site/rpm/<arch>, every package signed and the metadata signed
rpm="$site/rpm"
for pair in "${architectures[@]}"; do mkdir -p "$rpm/${pair##*:}"; done
for file in "$packages"/*.rpm; do
  arch="$(rpm -qp --queryformat '%{ARCH}' "$file" 2> /dev/null)"
  case "$arch" in
    noarch) for pair in "${architectures[@]}"; do cp "$file" "$rpm/${pair##*:}/"; done ;;
    x86_64 | aarch64) cp "$file" "$rpm/$arch/" ;;
    *) echo "$file is for $arch, which this repository doesn't carry" >&2; exit 1 ;;
  esac
done
for pair in "${architectures[@]}"; do
  arch="${pair##*:}"
  for file in "$rpm/$arch"/*.rpm; do
    # rpmsign wants a terminal for gpg to ask a passphrase on. There's none, and no passphrase.
    rpmsign --define "_gpg_name $fingerprint" --addsign "$file" 2> >(grep -v 'GPG_TTY' >&2) > /dev/null
  done
  # gzip, which the dnf in every distribution reads. Older ones don't read zstd metadata.
  createrepo_c --quiet --general-compress-type=gz "$rpm/$arch"
  sign --armor --detach-sign --output "$rpm/$arch/repodata/repomd.xml.asc" "$rpm/$arch/repodata/repomd.xml"
done
cat > "$rpm/$name.repo" <<EOF
[$name]
name=Kombuchelada
baseurl=$base_url/rpm/\$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=$base_url/key.asc
EOF

# --- pacman: $site/arch/<arch>, every package signed and the database signed
for pair in "${architectures[@]}"; do mkdir -p "$site/arch/${pair##*:}"; done
for file in "$packages"/*.pkg.tar.zst; do
  arch="$(bsdtar -xOf "$file" .PKGINFO | sed -n 's/^arch = //p')"
  case "$arch" in
    any) for pair in "${architectures[@]}"; do cp "$file" "$site/arch/${pair##*:}/"; done ;;
    x86_64 | aarch64) cp "$file" "$site/arch/$arch/" ;;
    *) echo "$file is for $arch, which this repository doesn't carry" >&2; exit 1 ;;
  esac
done
for pair in "${architectures[@]}"; do
  (
    cd "$site/arch/${pair##*:}"
    files=(*.pkg.tar.zst)
    for file in "${files[@]}"; do sign --detach-sign --output "$file.sig" "$file"; done
    if (( ${#files[@]} )); then
      repo-add --quiet "$name.db.tar.gz" "${files[@]}"
    else
      # repo-add makes no database from nothing. An empty archive is one with no packages.
      bsdtar -czf "$name.db.tar.gz" -T /dev/null
      cp "$name.db.tar.gz" "$name.files.tar.gz"
    fi
    # repo-add leaves links named .db and .files, and keeps the last database as .old. The
    # web host carries no links, so the names pacman asks for become files.
    for kind in db files; do
      cp --remove-destination "$name.$kind.tar.gz" "$name.$kind"
      sign --detach-sign --output "$name.$kind.sig" "$name.$kind"
    done
    find . -name '*.old' -delete
  )
done

# --- Flatpak: $site/flatpak/repo, with a .flatpakref per app that adds the repository and
# installs the app in one step, and a .flatpakrepo that only adds the repository
flatpak="$site/flatpak"
mkdir -p "$flatpak"
ostree init --mode=archive-z2 --repo="$flatpak/repo"
# Flatpak clients follow the newest commit, so only each app's newest bundle goes in. The names
# are <app>-<version>-<arch>.flatpak.
flatpak_files=""
newest_bundles="$(
  for file in "$packages"/*.flatpak; do basename "$file"; done \
    | sed -E 's/^(.+)-([^-]+)-([^-]+)\.flatpak$/\1 \3 \2 &/' | sort -k1,2 -k3,3Vr | awk '!seen[$1 $2]++ { print $4 }'
)"
for bundle in $newest_bundles; do
  flatpak build-import-bundle --no-update-summary --gpg-sign="$fingerprint" "$flatpak/repo" "$packages/$bundle"
  # <app>-<version>-<arch>.flatpak, for counted.json below.
  arch="${bundle%.flatpak}" arch="${arch##*-}"
  version="${bundle%"-$arch.flatpak"}" version="${version##*-}"
  app="${bundle%"-$version-$arch.flatpak"}"
  ref="$(ostree refs --repo="$flatpak/repo" | grep -E "^app/([^/]*\.)?$app/$arch/stable\$")"
  commit="$(ostree rev-parse --repo="$flatpak/repo" "$ref")"
  # Every install and upgrade to a commit fetches this file of it once, however it gets the rest.
  flatpak_files+="flatpak/repo/objects/${commit:0:2}/${commit:2}.commitmeta flatpak $app $version $arch"$'\n'
done
flatpak build-update-repo --title=Kombuchelada --default-branch=stable --generate-static-deltas \
  --gpg-sign="$fingerprint" "$flatpak/repo"
# ostree's own lock and its scratch space: no client asks for them.
rm -rf "$flatpak/repo/.lock" "$flatpak/repo/tmp"
key_in_base64="$(gpg --batch --export "$fingerprint" | base64 --wrap=0)"
cat > "$flatpak/$name.flatpakrepo" <<EOF
[Flatpak Repo]
Title=Kombuchelada
Url=$base_url/flatpak/repo/
Homepage=$base_url/
GPGKey=$key_in_base64
EOF
flatpak_apps="$(ostree refs --repo="$flatpak/repo" | sed -n 's|^app/\([^/]*\)/.*|\1|p' | sort -u)"
for app in $flatpak_apps; do
  cat > "$flatpak/${app##*.}.flatpakref" <<EOF
[Flatpak Ref]
Name=$app
Branch=stable
Title=${app##*.}
IsRuntime=false
Url=$base_url/flatpak/repo/
SuggestRemoteName=$name
GPGKey=$key_in_base64
RuntimeRepo=https://dl.flathub.org/repo/flathub.flatpakrepo
EOF
done

# --- counted.json: the file that each install or upgrade of a package fetches once, and what
# it is. counter/ counts these and nothing else.
{
  cd "$site"
  for file in apt/pool/main/*/*/*.deb; do
    # shellcheck disable=SC2016 # dpkg-deb's own variables
    echo "$file apt $(dpkg-deb --show --showformat='${Package} ${Version} ${Architecture}' "$file")"
  done
  for file in rpm/*/*.rpm; do
    echo "$file dnf $(rpm -qp --queryformat '%{NAME} %{VERSION} %{ARCH}' "$file" 2> /dev/null)"
  done
  for file in arch/*/*.pkg.tar.zst; do
    echo "$file pacman $(bsdtar -xOf "$file" .PKGINFO \
      | awk -F' = ' '{ value[$1] = $2 } END { print value["pkgname"], value["pkgver"], value["arch"] }')"
  done
  printf '%s' "$flatpak_files"
} | python3 -c '
import json, sys
# One name per architecture and per version, whatever each format calls it.
arches = {"amd64": "x86_64", "arm64": "aarch64", "all": "any", "noarch": "any"}
files = {}
for line in sys.stdin:
    path, format, package, version, arch = line.split()
    if format in ("apt", "pacman"):
        version = version.rpartition("-")[0] or version
    files["/" + path] = {"format": format, "package": package, "version": version, "arch": arches.get(arch, arch)}
json.dump(files, sys.stdout, indent=1, sort_keys=True)
' > "$site/counted.json"

# Nothing the site serves may be a link.
if [[ -n "$(find "$site" -type l)" ]]; then
  echo "Links in the site, which the web host doesn't serve:" >&2
  find "$site" -type l >&2
  exit 1
fi

# --- the front page
packages_list="$(
  for deb in "$apt"/pool/main/*/*/*.deb; do
    printf '%s %s\n' "$(dpkg-deb -f "$deb" Package)" "$(dpkg-deb -f "$deb" Version)"
  done | sort -u -k1,1 -k2,2Vr | awk '{ versions[$1] = versions[$1] (versions[$1] ? ", " : "") $2 } END { for (package in versions) printf "<li><code>%s</code>: %s</li>\n", package, versions[package] }' | sort
)"
[[ -n "$packages_list" ]] || packages_list="<li>None yet.</li>"
spaced_fingerprint="$(sed 's/..../& /g; s/ $//' <<< "$fingerprint")"
sed -e "s|@BASE_URL@|$base_url|g" -e "s|@FINGERPRINT@|$fingerprint|g" \
  -e "s|@SPACED_FINGERPRINT@|$spaced_fingerprint|g" "$(dirname "$0")/../site/index.html" \
  | awk -v list="$packages_list" '{ if ($0 ~ /@PACKAGES@/) print list; else print }' > "$site/index.html"

echo "Built $site, signed by $fingerprint:"
(cd "$site" && find . -type f | sort | sed 's|^\./|  |')
