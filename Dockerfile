# The tools that build the three repositories, in one image: apt-ftparchive for apt,
# createrepo_c and rpmsign for dnf, repo-add for pacman, flatpak, and gpg to sign all of them.
# scripts/build-site.sh builds it and runs scripts/make-repos.sh inside.
FROM debian:trixie-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       apt-utils ca-certificates createrepo-c curl flatpak gnupg libarchive-tools makepkg ostree pacman-package-manager python3 rpm zstd \
    && rm -rf /var/lib/apt/lists/*

# nfpm makes the little packages scripts/check.sh installs. A pinned release, checked
# against its SHA-256.
ARG TARGETARCH
ARG NFPM_VERSION=2.49.2
ARG NFPM_SHA256_AMD64=494554fc9105c0bcea5c5e8e6cb9b4ac155ff5b22f27501c9e9e8d8803ca1c15
ARG NFPM_SHA256_ARM64=c8fbda66464c76d0dff238ac6edbca5d818c14b333a10611f7dd9a492b7cefde
RUN set -eu; \
    case "$TARGETARCH" in \
      amd64) nfpm_arch=x86_64 nfpm_sha=$NFPM_SHA256_AMD64 ;; \
      arm64) nfpm_arch=arm64 nfpm_sha=$NFPM_SHA256_ARM64 ;; \
      *) echo "No nfpm for $TARGETARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/nfpm.tar.gz "https://github.com/goreleaser/nfpm/releases/download/v${NFPM_VERSION}/nfpm_${NFPM_VERSION}_Linux_${nfpm_arch}.tar.gz"; \
    echo "$nfpm_sha  /tmp/nfpm.tar.gz" | sha256sum --check --strict; \
    tar -xzf /tmp/nfpm.tar.gz -C /usr/local/bin nfpm; \
    rm /tmp/nfpm.tar.gz
