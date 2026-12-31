# Kombuchelada packages for Linux

The apt, dnf, pacman and Flatpak repositories for [Kombuchelada](https://github.com/Kombuchelada)'s
Linux software, served at **<https://kombuchelada.github.io/packages/>**. Add the one for
your distribution once, and the software installs and updates with the rest of your system.

It carries, each for x86-64 and 64-bit ARM:

- [Glowbar](https://kombuchelada.github.io/glowbar/) (`glowbar`), which controls the light
  bar on AORUS FO-series monitors.
- [Retroglow](https://kombuchelada.github.io/retroglow/) (`retroglow`), which sets the
  lighting and DPI of the Ducky Secret M Retro mouse. Its window needs Qt 6.2, which means
  Ubuntu 22.04, Debian 12, a current Fedora or Arch, or later; on RHEL 9, AlmaLinux 9 and
  Rocky Linux 9, turn on EPEL first.
- [Klatch](https://kombuchelada.github.io/klatch/) (`klatch`), iMessage on KDE Plasma through
  your own BlueBubbles server. It needs Debian 13, Ubuntu 26.04, Linux Mint 27, a current
  Fedora or Arch, or later; anywhere else, take the Flatpak.

The steps below install `glowbar`. Any other package installs the same way by its name.

## Add the repository

### Debian, Ubuntu, Linux Mint (apt)

```sh
sudo install -d -m 0755 /etc/apt/keyrings
sudo curl -fsSL -o /etc/apt/keyrings/kombuchelada.asc https://packages.avendesora.io/key.asc
echo "deb [signed-by=/etc/apt/keyrings/kombuchelada.asc] https://packages.avendesora.io/apt stable main" | sudo tee /etc/apt/sources.list.d/kombuchelada.list
sudo apt update
sudo apt install glowbar
```

### Fedora, RHEL, AlmaLinux, Rocky Linux (dnf)

```sh
sudo curl -fsSL -o /etc/yum.repos.d/kombuchelada.repo https://packages.avendesora.io/rpm/kombuchelada.repo
sudo dnf install glowbar
```

dnf shows the signing key the first time and asks whether to trust it. Compare it with the
fingerprint below.

### Arch Linux (pacman)

```sh
curl -fsSL https://packages.avendesora.io/key.asc | sudo pacman-key --add -
sudo pacman-key --lsign-key A268521A4870053F4D8B494E7D226F0F9384A49D
printf '\n[kombuchelada]\nServer = https://packages.avendesora.io/arch/$arch\n' | sudo tee -a /etc/pacman.conf
sudo pacman -Sy glowbar
```

### Flatpak

For Klatch, on any distribution with [Flatpak](https://flatpak.org/setup/). This adds the
repository too, so the app updates with your others:

```sh
flatpak install https://packages.avendesora.io/flatpak/klatch.flatpakref
```

### What is counted

A download through `packages.avendesora.io` adds one to a daily total, and nothing about you
is kept: [Counting downloads](#counting-downloads) has the details. If you added the
repository at its earlier address, `kombuchelada.github.io/packages`, it keeps working and
has the same packages.

### The signing key

Every package and every index is signed with one key, [key.asc](key.asc):

```text
A268 521A 4870 053F 4D8B  494E 7D22 6F0F 9384 A49D
```

To remove a repository, delete what you added: `/etc/apt/sources.list.d/kombuchelada.list`
and `/etc/apt/keyrings/kombuchelada.asc` for apt, `/etc/yum.repos.d/kombuchelada.repo` for
dnf, the `[kombuchelada]` section of `/etc/pacman.conf` (and
`sudo pacman-key --delete A268521A4870053F4D8B494E7D226F0F9384A49D`) for pacman, or
`flatpak remote-delete kombuchelada` for Flatpak.

## How it works

No package is stored here. The [Publish workflow](.github/workflows/publish.yml) builds the
whole site from scratch each time:

1. `scripts/fetch-packages.sh` downloads the `.deb`, `.rpm`, `.pkg.tar.zst` and `.flatpak` files from
   the GitHub releases of every project in [projects.txt](projects.txt): each project's
   three newest releases that have any. Drafts and pre-releases are passed over. Files it
   already has from an earlier run aren't downloaded again.
2. `scripts/check.sh` publishes them to a test server with a throwaway key, and in a clean
   container of Debian, Ubuntu, AlmaLinux 8, Fedora and Arch follows the steps above to
   install every package from it, but for a package that
   [needs-newer.txt](needs-newer.txt) says the distribution is too old for. Flatpaks are
   installed without their runtimes, which come from Flathub. It also checks that an upgrade
   brings in a newer version, that a version signed with another key isn't installed, and
   that the [counter](#counting-downloads) counts each install and upgrade once. Nothing is
   published unless this passes.
3. `scripts/build-site.sh` builds the four repositories, signs every rpm, every Arch
   package, every Flatpak and all four indexes with the key in the `SIGNING_KEY` secret, and writes the
   front page.
4. The site goes to GitHub Pages, and `scripts/wait-for-site.sh` waits until the live site
   serves it. The run fails if it never does.

It runs on every push to `main`, and when a project's release workflow starts it after
attaching new packages to a release. To run it by hand: `gh workflow run publish.yml`.

| Path | What it is |
| --- | --- |
| `/key.asc` | The public half of the signing key |
| `/apt` | The apt repository: suite `stable`, component `main`, `amd64` and `arm64` |
| `/rpm/<arch>` | The dnf repositories, `x86_64` and `aarch64`, and `/rpm/kombuchelada.repo` |
| `/arch/<arch>` | The pacman repositories, named `kombuchelada` |
| `/flatpak/repo` | The Flatpak repository: each app's newest release, branch `stable` |
| `/counted.json` | Which files the counter counts, and what each one is |
| `/flatpak/<app>.flatpakref` | Adds that repository and installs the app; `/flatpak/kombuchelada.flatpakrepo` only adds it |

### Adding a project

Add its `owner/repo` to `projects.txt`. Its releases need `.deb`, `.rpm` or `.pkg.tar.zst`
files attached, unsigned: they're signed here. A Flatpak goes along as a single-file bundle of
the branch `stable`, named `<app>-<version>-<arch>.flatpak`, where `<app>` is the last part of
the app's id. To have a release show up right away, the
project's release workflow runs `gh workflow run publish.yml --repo Kombuchelada/packages`
once the files are attached, with a fine-grained token that has **Actions: Read and write**
on this repository.

A package that can't run on one of the distributions `scripts/check.sh` installs on gets a
line in [needs-newer.txt](needs-newer.txt), or the check fails there.

### Checking a change

```sh
./scripts/check.sh                    # the repositories, with little test packages
./scripts/check.sh <packages-dir>     # and with real packages installed from them too
```

It needs only Docker, makes its own keys, and takes a minute or two.

### Counting downloads

GitHub Pages keeps no download counts. [counter/](counter) is a Cloudflare Worker for
`packages.avendesora.io` that adds one to a total and redirects to the same path on GitHub
Pages, which serves the file. The packages, the indexes and their signatures are the same at
both addresses, and only what goes through the Worker is counted.

It keeps totals: per day (UTC), how many times each package, version, format and
architecture was downloaded, and how often each format's index was looked at. It doesn't
store or log addresses, user agents or anything else about who asked. If counting fails, the
install goes on.

A download isn't a person: an upgrade is another one.

To deploy it, with a Cloudflare API token in `CLOUDFLARE_API_TOKEN` and the domain on that
account:

```sh
cd counter
npm ci
npx wrangler d1 create packages-counter               # once; put its id in wrangler.toml
npx wrangler d1 migrations apply packages-counter --remote
npx wrangler deploy
npx wrangler secret put COUNTS_TOKEN                  # once; what reading the counts takes
```

`curl -H "Authorization: Bearer $COUNTS_TOKEN" https://packages.avendesora.io/counts` gives
every total as JSON.

### The signing key's private half

It's in this repository's `SIGNING_KEY` secret (an ASCII-armored export with no passphrase)
and in the maintainer's password manager, with its revocation certificate. It's an RSA 4096
key with no expiry, made for these repositories and used for nothing else.

To set the secret again from the backup: `gh secret set SIGNING_KEY < private-key.asc`.

Replacing the key means every user has to fetch the new `key.asc` (and, on Arch, run
`pacman-key --lsign-key` for it) before their next update works. `scripts/build-site.sh`
refuses to sign with a key that isn't the one in `key.asc`, so the two can't drift apart:
change both together.

## License

[MIT](LICENSE). The packages keep their own licenses.
