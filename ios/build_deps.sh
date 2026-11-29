#!/bin/sh
# Builds the two native dependencies the iOS app links against. Run on macOS with Xcode installed
# (a GitHub Actions macos runner works: see .github/workflows/ios.yml).
#
#   ./ios/build_deps.sh <out-dir>
#
# Produces, for arm64 iOS:
#   <out>/wgpu/lib/libwgpu_native.a   wgpu-native with its Metal backend
#   <out>/wgpu/include/               wgpu-native.h + the WebGPU C headers
#   <out>/ffmpeg/lib/lib{avformat,avcodec,avutil}.a
#   <out>/ffmpeg/include/
#
# FFmpeg is built with only the Bink demuxer and decoders: that is all host/bink.c uses, and it keeps
# the static libraries small enough to link quickly.
set -e
OUT=${1:?usage: build_deps.sh <out-dir>}
OUT=$(cd "$OUT" 2>/dev/null && pwd || (mkdir -p "$OUT" && cd "$OUT" && pwd))
SRC="$OUT/src"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
MIN_IOS=14.0
JOBS=$(sysctl -n hw.ncpu)
mkdir -p "$SRC" "$OUT/wgpu/lib" "$OUT/wgpu/include" "$OUT/ffmpeg/lib"

# ---------------------------------------------------------------- wgpu-native
if [ ! -f "$OUT/wgpu/lib/libwgpu_native.a" ]; then
    echo "== wgpu-native (aarch64-apple-ios)"
    [ -d "$SRC/wgpu-native" ] || git clone --depth 1 --recursive https://github.com/gfx-rs/wgpu-native "$SRC/wgpu-native"
    # the repo pins its Rust channel in rust-toolchain.toml, so the iOS std must be installed for
    # that channel -- run rustup from inside the checkout, not before cloning it
    ( cd "$SRC/wgpu-native" && rustup target add aarch64-apple-ios )
    ( cd "$SRC/wgpu-native" && \
      IPHONEOS_DEPLOYMENT_TARGET=$MIN_IOS make lib-native-release TARGET=aarch64-apple-ios )
    cp "$SRC/wgpu-native/target/aarch64-apple-ios/release/libwgpu_native.a" "$OUT/wgpu/lib/"
    # host/render_wgpu.c includes <webgpu/webgpu.h> and <webgpu/wgpu.h>, which is the layout
    # wgpu-native's own release packages use (include/webgpu/)
    mkdir -p "$OUT/wgpu/include/webgpu"
    cp "$SRC/wgpu-native/ffi/webgpu-headers/webgpu.h" "$OUT/wgpu/include/webgpu/"
    cp "$SRC/wgpu-native/ffi/wgpu.h" "$OUT/wgpu/include/webgpu/"
    echo "   headers: $(find "$OUT/wgpu/include" -type f | tr '\n' ' ')"
fi

# ---------------------------------------------------------------- ffmpeg (Bink only)
if [ ! -f "$OUT/ffmpeg/lib/libavcodec.a" ]; then
    echo "== ffmpeg (bink demuxer + decoders, aarch64-apple-ios)"
    [ -d "$SRC/ffmpeg" ] || git clone --depth 1 -b release/8.0 https://github.com/FFmpeg/FFmpeg "$SRC/ffmpeg"
    cd "$SRC/ffmpeg"
    ./configure \
        --prefix="$OUT/ffmpeg" \
        --target-os=darwin --arch=arm64 --cpu=armv8-a --enable-cross-compile \
        --sysroot="$SDK" --cc="xcrun -sdk iphoneos clang" --cxx="xcrun -sdk iphoneos clang++" \
        --extra-cflags="-arch arm64 -miphoneos-version-min=$MIN_IOS -fembed-bitcode-marker" \
        --extra-ldflags="-arch arm64 -miphoneos-version-min=$MIN_IOS" \
        --enable-static --disable-shared --disable-programs --disable-doc --disable-avdevice \
        --disable-swscale --disable-swresample \
        --disable-encoders --disable-muxers --disable-bsfs --disable-parsers \
        --disable-everything --disable-autodetect --disable-network \
        --enable-demuxer=bink --enable-protocol=file \
        --enable-decoder=bink,binkaudio_dct,binkaudio_rdft \
        --enable-parser=bink
    make -j"$JOBS"
    make install
    cd "$OUT"
fi

echo ""
echo "done:"
echo "  WGPU=$OUT/wgpu"
echo "  FFMPEG=$OUT/ffmpeg"
