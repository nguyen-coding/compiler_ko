#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
architecture="${1:?Usage: scripts/build-deb.sh <amd64|i386|arm64|armhf> [output-dir]}"
output_dir="${2:-$repo_root/dist}"

case "$architecture" in
    amd64)
        zig_target="x86_64-linux-gnu.2.17"
        ;;
    i386)
        zig_target="x86-linux-gnu.2.17"
        ;;
    arm64)
        zig_target="aarch64-linux-gnu.2.17"
        ;;
    armhf)
        zig_target="arm-linux-gnueabihf.2.17"
        ;;
    *)
        printf 'Unsupported Debian architecture: %s\n' "$architecture" >&2
        exit 2
        ;;
esac

version="$(sed -n 's/^[[:space:]]*\.version = "\([^"]*\)",/\1/p' "$repo_root/build.zig.zon" | head -n 1)"
if [[ -z "$version" ]]; then
    printf 'Could not read package version from build.zig.zon\n' >&2
    exit 1
fi

if ! command -v zig >/dev/null 2>&1; then
    printf 'Zig 0.16.0 is required to build this package\n' >&2
    exit 1
fi
if ! command -v dpkg-deb >/dev/null 2>&1; then
    printf 'dpkg-deb is required to build this package\n' >&2
    exit 1
fi

build_dir="$(mktemp -d "${TMPDIR:-/tmp}/compiler-ko-deb.XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT

zig build -Dtarget="$zig_target" -p "$build_dir/install"

package_root="$build_dir/package"
install -D -m 0755 "$build_dir/install/bin/ko" "$package_root/usr/bin/ko"
install -d -m 0755 "$package_root/usr/lib/compiler-ko"
shopt -s nullglob
libraries=("$build_dir/install/lib/"*.so)
if (( ${#libraries[@]} == 0 )); then
    printf 'Build produced no shared libraries in %s\n' "$build_dir/install/lib" >&2
    exit 1
fi
install -m 0644 "${libraries[@]}" "$package_root/usr/lib/compiler-ko/"

install -d -m 0755 "$package_root/DEBIAN"
cat > "$package_root/DEBIAN/control" <<EOF
Package: compiler-ko
Version: $version
Section: devel
Priority: optional
Architecture: $architecture
Depends: libc6 (>= 2.17), libstdc++6
Maintainer: compiler_ko maintainers
Description: compiler and runtime for the .ko programming language
 The package includes the ko command and its built-in shared libraries.
EOF

mkdir -p "$output_dir"
output_path="$output_dir/compiler-ko_${version}_${architecture}.deb"
dpkg-deb --build --root-owner-group "$package_root" "$output_path"
printf 'Created %s\n' "$output_path"
