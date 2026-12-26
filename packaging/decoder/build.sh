#!/bin/bash
# Builds libmpv-2.dll for the Windows app: mpv with only the decoders for the songs the app takes. No pictures, no
# subtitles, no scripts and nothing that can reach a network. Runs on Ubuntu, see .github/workflows/decoder.yml.
#
# For newer versions change the lines under "Sources", run the workflow, and put the file from it in app/windows/mpv.
set -euo pipefail

T=x86_64-w64-mingw32
W=${1:-$PWD/decoder-build}; P=$W/prefix
mkdir -p "$W" "$P"; cd "$W"
export PKG_CONFIG_LIBDIR=$P/lib/pkgconfig
export CFLAGS="-O2 -fstack-protector-strong -ffile-prefix-map=$W=." CXXFLAGS="-O2 -fstack-protector-strong -ffile-prefix-map=$W=."
export LDFLAGS="-static -static-libgcc -static-libstdc++ -Wl,--dynamicbase,--nxcompat,--high-entropy-va"

# Sources, each held to one exact content.
archive() { # name, sha256, address
  curl -sSfL --retry 3 "$3" -o "$1.tar" && echo "$2  $1.tar" | sha256sum -c - && mkdir -p "$1" && tar xf "$1.tar" -C "$1" --strip-components=1
}
commit() { # name, commit, address, submodules
  git init -q "$1" && git -C "$1" fetch -q --depth 1 "$3" "$2" && git -C "$1" checkout -q FETCH_HEAD
  test "$(git -C "$1" rev-parse HEAD)" = "$2"
  for s in ${4:-}; do git -C "$1" submodule update -q --init --depth 1 "$s"; done
}
commit ffmpeg 74e4393595cf2b5857f0da925c4e0dd74ea306e5 https://github.com/FFmpeg/FFmpeg.git                      # 9.1
archive mpv bcfebbfa2b65a6d88dc97ea18117831072373e38b5785a2afb874ed4df5070dd https://github.com/mpv-player/mpv/archive/refs/tags/v0.42.0.tar.gz
commit libplacebo 275f7dea27924cdd34ab2e6c20e448b6bc4fab65 https://github.com/haasn/libplacebo.git "3rdparty/jinja 3rdparty/markupsafe 3rdparty/fast_float 3rdparty/Vulkan-Headers"  # 7.387.0
commit freetype 37515cf56ba3349656049edbed89ffc6f6466f2d https://github.com/freetype/freetype.git                # 2.15.0
archive fribidi 1de5e8073d035388b71d0b2d452b1da1f8caeea8a7702997b401fe1b6250727f https://github.com/fribidi/fribidi/releases/download/v1.0.18/fribidi-1.0.18.tar.xz
archive harfbuzz e2ec49090744383cdbe7df808c1cedaafba06a97be8dc4211fe546ba585f12cb https://github.com/harfbuzz/harfbuzz/releases/download/15.2.0/harfbuzz-15.2.0.tar.xz
archive libass 2dca25c0e0c837ddf00b52011b3f82cac1e4ddd3ad018227806b0c2288864acc https://github.com/libass/libass/releases/download/0.17.5/libass-0.17.5.tar.xz

cat > cross <<EOF
[built-in options]
buildtype = 'release'
default_library = 'static'
prefer_static = true
auto_features = 'disabled'
wrap_mode = 'nodownload'
[binaries]
c = '$T-gcc-posix'
cpp = '$T-g++-posix'
ar = '$T-ar'
nm = '$T-nm'
strip = '$T-strip'
pkg-config = 'pkg-config'
windres = '$T-windres'
dlltool = '$T-dlltool'
[host_machine]
system = 'windows'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF
part() { # name, options
  local n=$1; shift
  echo "::group::$n"
  meson setup "$n/out" "$n" --cross-file cross --prefix "$P" --libdir lib "$@"
  ninja -C "$n/out" install
  echo "::endgroup::"
}

echo "::group::ffmpeg"
mkdir -p ffmpeg/out && (cd ffmpeg/out && ../configure --prefix="$P" --enable-cross-compile --cross-prefix=$T- --cc=$T-gcc-posix --cxx=$T-g++-posix \
  --arch=x86_64 --target-os=mingw32 --pkg-config=pkg-config --pkg-config-flags=--static --enable-static --disable-shared --enable-w32threads \
  --disable-everything --disable-autodetect --disable-network --disable-programs --disable-doc --disable-avdevice --disable-debug \
  --enable-demuxer=mp3,aac,flac,ogg,mov,wav,w64 \
  --enable-parser=mpegaudio,aac,aac_latm,flac,opus,vorbis \
  --enable-decoder=mp1float,mp2float,mp3float,mp3,aac,aac_latm,alac,flac,vorbis,opus,adpcm_ms,adpcm_ima_wav,pcm_alaw,pcm_mulaw,pcm_u8,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s24be,pcm_s32le,pcm_s32be,pcm_f32le,pcm_f64le \
  --enable-protocol=file \
  --enable-filter=abuffer,abuffersink,aformat,anull,aresample,buffer,buffersink,format,null \
  && make -j"$(nproc)" install) || { tail -40 ffmpeg/out/ffbuild/config.log; exit 1; }
echo "::endgroup::"

# mpv does not build without these. The app never shows a picture, so none of it runs.
part libplacebo -Ddemos=false -Dtests=false -D{vulkan,opengl,d3d11,glslang,shaderc,lcms,dovi,libdovi,unwind,xxhash}=disabled
# A part of it is C++, which mpv, being C, does not link by itself.
sed -i 's/^Libs:.*/& -lstdc++/' "$P/lib/pkgconfig/libplacebo.pc"
part freetype -D{brotli,bzip2,harfbuzz,png,zlib}=disabled
part fribidi -D{docs,bin,tests}=false
part harfbuzz -D{tests,docs,utilities}=disabled -Dfreetype=enabled
part libass -Drequire-system-font-provider=false -Dasm=disabled

part mpv --buildtype release -Ddefault_library=shared -Dlibmpv=true -Dcplayer=false -Dgpl=false -Dbuild-date=false -Dgl=disabled \
  -D{wasapi,win32-threads,vector}=enabled
F=$(find "$P" -name 'libmpv-2.dll'); $T-strip -s "$F"; mkdir -p dist; cp "$F" dist/
$T-objdump -p dist/libmpv-2.dll | grep 'DLL Name' | sort -f | tee dist/needs.txt
# Nothing but Windows itself, and no way into a network.
if grep -iE 'libgcc|libstdc|winpthread|ws2_32|winhttp|wininet|dnsapi' dist/needs.txt; then echo 'Not wanted'; exit 1; fi
sha256sum dist/libmpv-2.dll | tee dist/sha256.txt; ls -l dist
