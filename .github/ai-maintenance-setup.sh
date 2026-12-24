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
curl --proto '=https' --tlsv1.2 -fsSL \
  "https://github.com/taiki-e/cargo-llvm-cov/releases/latest/download/cargo-llvm-cov-$(uname -m)-unknown-linux-gnu.tar.gz" \
  | tar -xz -C /opt/rust/cargo/bin
cg_ver=v0.26.0
curl --proto '=https' --tlsv1.2 -fsSL \
  "https://github.com/cargo-generate/cargo-generate/releases/download/${cg_ver}/cargo-generate-${cg_ver}-$(uname -m)-unknown-linux-gnu.tar.gz" \
  | tar -xz -C /opt/rust/cargo/bin cargo-generate
chmod -R a+rwX /opt/rust
printf '%s\n' RUSTUP_HOME=/opt/rust/rustup CARGO_HOME=/opt/rust/cargo \
  USER=agent 'PATH=/opt/rust/cargo/bin:$PATH' >>/etc/ai-maintenance/env
