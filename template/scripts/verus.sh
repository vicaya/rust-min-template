#!/bin/sh
# Runs `cargo verus` with the pinned Verus release, installing it first if
# needed. CI and local development use the same command:
#
#   scripts/verus.sh focus --locked    # prove this package
#   scripts/verus.sh verify --locked   # also re-prove vstd (minutes)
#
# Verus drives one exact rustc, which can lag the `rust-version` in
# Cargo.toml, so its toolchain is pinned here, separately from the one that
# builds the crate, and `--ignore-rust-version` is passed to the commands
# that compile. Needs rustup, curl and unzip. Verus is unpacked under
# $VERUS_HOME, by default ~/.cache/verus.
#
# To upgrade, take a release from https://github.com/verus-lang/verus/releases
# and update together: `version`, `toolchain` (the release's version.json),
# the checksums, and `vstd` in Cargo.toml (the crates.io version published
# from the same release).
set -eu

version=0.2026.12.20.7c69201
toolchain=1.100.1

case "$(uname -s)-$(uname -m)" in
    Linux-x86_64)
        platform=x86-linux
        sha256=eadaef1792343e7bb8c220d63411d228d898085f5a66bca79e15754cf443b365
        ;;
    Linux-aarch64 | Linux-arm64)
        platform=arm64-linux
        sha256=56a7e8e065e86b8fb0532f5543c7290061f8c86b0788d15df8b6a8b1f22bb8aa
        ;;
    Darwin-x86_64)
        platform=x86-macos
        sha256=0b9bceedafd35b5965216d9f4fa5e488e4e2fa2c9048e2c5293add2d9e68843a
        ;;
    Darwin-arm64)
        platform=arm64-macos
        sha256=2b4d17369c8e8e19d20455cda8ac057685c0f0735483ea964f99f4c7ba56627c
        ;;
    *)
        echo "verus.sh: no Verus release for $(uname -s) $(uname -m)" >&2
        exit 1
        ;;
esac

[ $# -gt 0 ] || set -- focus --locked

home=${VERUS_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/verus}
dir=$home/$version/verus-$platform
if [ ! -x "$dir/cargo-verus" ]; then
    echo "verus.sh: installing Verus $version into $home/$version" >&2
    mkdir -p "$home"
    tmp=$(mktemp -d "$home/install.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    curl --proto '=https' -sSfL --retry 3 -o "$tmp/verus.zip" \
        "https://github.com/verus-lang/verus/releases/download/release/$version/verus-$version-$platform.zip"
    if command -v sha256sum >/dev/null; then
        actual=$(sha256sum "$tmp/verus.zip")
    else
        actual=$(shasum -a 256 "$tmp/verus.zip")
    fi
    if [ "${actual%% *}" != "$sha256" ]; then
        echo "verus.sh: checksum mismatch for verus-$version-$platform.zip" >&2
        exit 1
    fi
    unzip -q "$tmp/verus.zip" -d "$tmp/unpacked"
    mkdir -p "$home/$version"
    mv "$tmp/unpacked/verus-$platform" "$dir"
    rm -rf "$tmp"
    trap - EXIT
fi

if ! rustup run "$toolchain" rustc --version >/dev/null 2>&1; then
    rustup toolchain install "$toolchain" --profile minimal
fi

# cargo-verus wants --ignore-rust-version after its own options, but it has
# to come before the `--` that starts the arguments for Verus itself.
case $1 in
    focus | verify | build | check)
        count=$#
        flag=--ignore-rust-version
        for arg in "$@"; do
            if [ "$arg" = -- ] && [ -n "$flag" ]; then
                set -- "$@" "$flag"
                flag=
            fi
            set -- "$@" "$arg"
        done
        shift "$count"
        set -- "$@" ${flag:+"$flag"}
        ;;
esac
PATH=$dir:$PATH
export PATH
exec cargo verus "$@"
