#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
boost_include="${BOOST_INCLUDE_DIR:-$(brew --prefix boost)/include}"
git clone --quiet --depth 1 --branch v2.0.12 --recurse-submodules --shallow-submodules \
    https://github.com/arvidn/libtorrent.git "$scratch/libtorrent"

libraries=()
for platform in appletvos appletvsimulator; do
    build="$scratch/$platform"
    arch="arm64"
    if [[ "$platform" = appletvsimulator && "$(uname -m)" = x86_64 ]]; then arch="x86_64"; fi
    cmake -S "$project/NativeTorrent" -B "$build" -Wno-dev \
        -DLIBTORRENT_SOURCE="$scratch/libtorrent" -DCMAKE_SYSTEM_NAME=tvOS \
        -DCMAKE_OSX_SYSROOT="$platform" -DCMAKE_OSX_ARCHITECTURES="$arch" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_BUILD_TYPE=Release \
        -DBoost_NO_BOOST_CMAKE=ON -DBoost_INCLUDE_DIR="$boost_include" \
        -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY
    cmake --build "$build" --target CineTorrentBridge --parallel "${TORRENT_BUILD_JOBS:-6}"
    xcrun libtool -static -o "$build/libCineTorrent.a" \
        "$build/libCineTorrentBridge.a" "$build/libtorrent/libtorrent-rasterbar.a"
    libraries+=(-library "$build/libCineTorrent.a" -headers "$project/NativeTorrent/include")
done
xcodebuild -create-xcframework "${libraries[@]}" -output "$scratch/CineTorrent.xcframework"
mkdir -p "$project/Vendor"
rm -rf "$project/Vendor/CineTorrent.xcframework"
mv "$scratch/CineTorrent.xcframework" "$project/Vendor/"
cp "$scratch/libtorrent/COPYING" "$project/Vendor/libtorrent-COPYING.txt"
