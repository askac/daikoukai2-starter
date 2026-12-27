#!/usr/bin/env bash
# Run from a separate build directory in an MSYS2 UCRT64 shell with
# GCC, make and pkg-config. Only the verified upstream tarballs are used.
set -euo pipefail
jobs=${JOBS:-4}
prefix="$PWD/audio-libs"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig"
sha256sum -c "$(dirname "$0")/audio.sha256"
for lib in libogg-1.3.6 libvorbis-1.3.7; do
    tar -xf "$lib.tar.xz"
    (
        cd "$lib"
        ./configure --prefix="$prefix" --disable-shared --enable-static --disable-oggtest
        make -j"$jobs"
        make install
    )
done
tar -xf ffmpeg-7.1.6.tar.xz
cd ffmpeg-7.1.6
./configure --disable-autodetect --disable-doc --disable-debug --disable-network \
    --disable-ffplay --disable-ffprobe --disable-avdevice --disable-swscale \
    --disable-x86asm --enable-small --disable-everything --pkg-config-flags=--static \
    --extra-ldflags="-static" --enable-libvorbis --enable-protocol=file \
    --enable-demuxer=wav --enable-decoder=pcm_s16le --enable-filter=ebur128,anull,aresample,aformat \
    --enable-encoder=pcm_s16le,libvorbis --enable-muxer=null,ogg
make -j"$jobs" ffmpeg.exe
