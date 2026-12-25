#!/usr/bin/env bash
# Repository setup of the AI maintenance and review workflows: installs what
# the agent needs to build and test this repository into its container
# image. Runs as root under `bash -euo pipefail`, in a throwaway copy of the
# checkout, while the image is built; the agent itself cannot install
# anything. Adapt this when copying the workflows to another repository.
# shellcheck disable=SC2016 # $PATH is for the attempts' environment
set -euo pipefail

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends build-essential curl >/dev/null
export RUSTUP_HOME=/opt/rust/rustup CARGO_HOME=/opt/rust/cargo
curl --proto '=https' --tlsv1.2 -fsSL -o /tmp/rustup-init \
  "https://static.rust-lang.org/rustup/dist/$(uname -m)-unknown-linux-gnu/rustup-init"
chmod +x /tmp/rustup-init
/tmp/rustup-init -y -q --no-modify-path --profile minimal --default-toolchain stable
rm /tmp/rustup-init
/opt/rust/cargo/bin/rustup component add --toolchain stable rustfmt clippy llvm-tools-preview
# install_tool BINARY URL SHA256: unpacks one pinned release binary, once its
# checksum matches: the agent runs next to it with an API key. To upgrade a
# tool, update its version and both checksums together.
install_tool() {
  curl --proto '=https' --tlsv1.2 -fsSL -o /tmp/tool.tar.gz "$2"
  printf '%s  %s\n' "$3" /tmp/tool.tar.gz | sha256sum -c --quiet
  tar -xzf /tmp/tool.tar.gz -C /opt/rust/cargo/bin "$1"
  rm /tmp/tool.tar.gz
}
arch=$(uname -m)
llvm_cov_ver=v0.9.2 # as in ci.yml
case "$arch" in
  x86_64)
    llvm_cov_sha256=1e0ed5c64f11e9217f7b9d7c776b3125eab26f27d49313919c909881a2fc7cff
    ;;
  aarch64)
    llvm_cov_sha256=150331cd34177e52ec9aed2e32dfe624714030752b5436595281af15c778e38e
    ;;
  *)
    echo "no pinned tools for $arch" >&2
    exit 1
    ;;
esac
install_tool cargo-llvm-cov \
  "https://github.com/taiki-e/cargo-llvm-cov/releases/download/$llvm_cov_ver/cargo-llvm-cov-$arch-unknown-linux-gnu.tar.gz" \
  "$llvm_cov_sha256"
chmod -R a+rwX /opt/rust
printf '%s\n' RUSTUP_HOME=/opt/rust/rustup CARGO_HOME=/opt/rust/cargo \
  'PATH=/opt/rust/cargo/bin:$PATH' >>/etc/ai-maintenance/env
