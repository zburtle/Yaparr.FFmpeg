#!/usr/bin/env bash
# Builds the FFmpeg that Yaparr uses to share and show screens on macOS: only the parts Yaparr uses, under the LGPL, as shared libraries
# (libavcodec.63.dylib and the others), for Apple silicon (arm64) or Intel (x64), which Yaparr loads into itself. An ffmpeg program is built too,
# only to check the libraries with (verify.sh): it goes in a folder of its own beside the package (check-<name>, with copies of the libraries) and is not
# shipped. Run it on a Mac (the workflow does, on GitHub's macOS machines); see README.md in this folder.
#
#   build-macos.sh [x64|arm64]   which machine to build for; it has to be this machine (default: this machine's)
#
#   FFMPEG_COMMIT   the FFmpeg commit to build (default: the one Yaparr is tested with, as for Windows and Linux)
#   OUT             where the package goes (default: ./out)
#
# libvpx and dav1d are built here and linked in. Nothing else is: the libraries need only what every Mac has (the system's C library and its frameworks:
# VideoToolbox for the hardware encoders and decoders, AVFoundation for the screen and the camera). They run on macOS 12 or newer.
# The files are signed ad hoc (Apple silicon will not load unsigned code); the signing done for a release replaces that (see docs/macos-parity.md in Yaparr).
set -euo pipefail

case "$(uname -m)" in
  x86_64) native=x64 ;;
  arm64) native=arm64 ;;
  *) echo "unsupported machine: $(uname -m)" >&2; exit 1 ;;
esac
TARGET="${1:-$native}"
[ "$TARGET" = "$native" ] || { echo "this machine is $native; build for $TARGET on a $TARGET machine" >&2; exit 1; }

FFMPEG_COMMIT="${FFMPEG_COMMIT:-17a4a474f4013bfef4393abaca282078e24efc35}"
LIBVPX_TAG="${LIBVPX_TAG:-v1.15.2}"
DAV1D_TAG="${DAV1D_TAG:-1.5.1}"
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-12.0}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${WORK:-$PWD/work}"
OUT="${OUT:-$PWD/out}"
SHORT="${FFMPEG_COMMIT:0:10}"
NAME="ffmpeg-yaparr-g${SHORT}-macos-${TARGET}"
PREFIX="$WORK/prefix"
JOBS="$(sysctl -n hw.ncpu)"

# Start from nothing: the work folder and this build's own package (each is a folder of this build's own, never an empty name).
[ -n "$WORK" ] && [ -n "$OUT" ] && [ -n "$NAME" ] || { echo "WORK, OUT and NAME must not be empty" >&2; exit 1; }
rm -rf "${WORK:?}"
rm -rf "${OUT:?}/${NAME:?}" "${OUT:?}/${NAME:?}.zip"
mkdir -p "$WORK" "$OUT/$NAME/bin" "$OUT/$NAME/licenses"
cd "$WORK"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig"

# libvpx (BSD, with Google's patent grant): VP8 only, built here so that every machine gets the same one.
git clone --depth 1 --branch "$LIBVPX_TAG" https://github.com/webmproject/libvpx.git libvpx
( cd libvpx && ./configure --prefix="$PREFIX" --enable-static --disable-shared --enable-pic --enable-vp8 --disable-vp9 \
    --disable-examples --disable-tools --disable-docs --disable-unit-tests >/dev/null && make -j"$JOBS" >/dev/null && make install >/dev/null )

# dav1d (BSD 2-clause), the AV1 decoder every viewer uses.
git clone --depth 1 --branch "$DAV1D_TAG" https://code.videolan.org/videolan/dav1d.git dav1d \
  || { rm -rf dav1d; git clone --depth 1 --branch "$DAV1D_TAG" https://github.com/videolan/dav1d.git dav1d; }
( cd dav1d && meson setup build --prefix="$PREFIX" --libdir=lib --default-library=static -Dbuildtype=release -Denable_tools=false -Denable_tests=false -Denable_examples=false >/dev/null \
    && ninja -C build >/dev/null && ninja -C build install >/dev/null )

git clone --filter=blob:none https://github.com/FFmpeg/FFmpeg.git src
git -C src checkout --detach "$FFMPEG_COMMIT"
cd src

# What goes in, and why (the same as the Linux build, with the Mac's capture and hardware encoders in place of Linux's ones):
#   libvpx_vp8, vp8            VP8 in software: the encoder for computers without a usable hardware encoder, and the decoder
#   h264_videotoolbox          H.264 on the Mac's own encoder (the hardware does the work)
#   hevc_videotoolbox          H.265, only while WITH_HEVC=1 (the default), as on the other systems
#   h264 (decoder, parser)     every viewer decodes H.264 (in software, or on the hardware, next line)
#   h264_videotoolbox, hevc_videotoolbox, av1_videotoolbox (hwaccels)   decoding on the Mac's hardware (AV1 only on newer chips: the
#                              app asks, and falls back to dav1d); the picture is copied back to memory
#   libdav1d, av1 (parser), av1_metadata   every viewer decodes AV1 in software with dav1d; av1_metadata is what the IVF writer uses
#   ivf, h264 (demuxers/muxers), rawvideo, pipe   the pictures go in and out through standard input and output
#   avfoundation (indev)       copying a screen, and the camera, through AVFoundation (the system asks the person's leave for each: Screen Recording, Camera)
#   hwupload, hwdownload, format, scale   the conversion of each picture
#   mpegts (demuxer), aac (decoder, parser)   a movie from a media server (Jellyfin), as for the other systems; the muxers and encoders next to them are only for verify.sh
#   mjpeg (decoder)            a camera gives its pictures either as MJPEG, which this turns into pictures, or raw, which rawvideo does
#   lavfi, color, testsrc2, null, wrapped_avframe   only for Yaparr's tests and the checks in verify.sh
# Nothing else is switched on: no GPL part (no x264, x265), nothing "nonfree", no network, no other codec, no other program.
WITH_HEVC="${WITH_HEVC:-1}"
HEVC_ENC=""; HEVC_DEC=""; HEVC_PARSER=""; HEVC_HWACCEL=""
if [ "$WITH_HEVC" = 1 ]; then
  HEVC_ENC=",hevc_videotoolbox"; HEVC_DEC=",hevc"; HEVC_PARSER=",hevc"; HEVC_HWACCEL=",hevc_videotoolbox"
fi
./configure \
  --prefix="$PREFIX" \
  --pkg-config-flags=--static \
  --disable-everything --disable-autodetect \
  --enable-shared --disable-static \
  --install-name-dir='@rpath' \
  --disable-doc --disable-debug --disable-network \
  --disable-ffplay --disable-ffprobe \
  --enable-avfoundation --enable-videotoolbox \
  --enable-libvpx --enable-libdav1d \
  --enable-encoder=libvpx_vp8,h264_videotoolbox,rawvideo,aac,pcm_f32le${HEVC_ENC} \
  --enable-decoder=vp8,h264,libdav1d,rawvideo,wrapped_avframe,aac,mjpeg${HEVC_DEC} \
  --enable-hwaccel=h264_videotoolbox,av1_videotoolbox${HEVC_HWACCEL} \
  --enable-parser=h264,vp8,av1,aac${HEVC_PARSER} \
  --enable-demuxer=ivf,h264,rawvideo,mpegts \
  --enable-muxer=ivf,h264,rawvideo,null,mpegts,pcm_f32le \
  --enable-indev=avfoundation,lavfi \
  --enable-bsf=h264_mp4toannexb,av1_metadata \
  --enable-protocol=pipe,file \
  --enable-filter=scale,format,null,hwupload,hwdownload,color,testsrc2,anullsrc,aresample \
  || { tail -n 80 ffbuild/config.log; exit 1; }

make -j"$JOBS"

VERSION="$(./ffbuild/version.sh .)"
# The program finds its libraries next to itself once they are copied out (in the build folder they are each in their own folder; the link to the
# real name is made here with DYLD_LIBRARY_PATH for the one run that asks for its version).
LIBPATH=""
for l in libavcodec libavdevice libavfilter libavformat libavutil libswresample libswscale; do LIBPATH="$LIBPATH$PWD/$l:"; done
CONFIGURE_LINE="$(DYLD_LIBRARY_PATH="$LIBPATH" ./ffmpeg -hide_banner -version 2>&1 | sed -n 's/^configuration: //p' | head -1)"
BIN="$OUT/$NAME/bin"
cp ffmpeg "$BIN/ffmpeg"
# The libraries, each as one file under the name it is loaded by (libavcodec.63.dylib): a zip keeps no links, and one file per library is smaller than the
# real file and its two names. Each is told to find the others next to itself (@loader_path), and the program too.
for lib in libavcodec libavdevice libavfilter libavformat libavutil libswresample libswscale; do
  file="$(ls "$lib"/$lib.[0-9]*.dylib | awk -F. 'NF == 3' | head -1)"
  [ -n "$file" ] || { echo "no $lib.<major>.dylib in $lib"; exit 1; }
  cp -L "$file" "$BIN/$(basename "$file")"
done
strip -x "$BIN"/lib*.dylib "$BIN/ffmpeg"
for f in "$BIN"/lib*.dylib "$BIN/ffmpeg"; do
  install_name_tool -add_rpath @loader_path "$f" 2>/dev/null || true
  case "$f" in *.dylib) install_name_tool -id "@rpath/$(basename "$f")" "$f" ;; esac
done
# Apple silicon will not load code that is not signed; an ad hoc signature (no certificate) is enough for the system.
codesign --force --sign - "$BIN"/lib*.dylib "$BIN/ffmpeg"
CHECK="$OUT/check-$NAME"
rm -rf "${CHECK:?}" && mkdir -p "$CHECK"
cp -a "$BIN/"* "$CHECK/"
rm "$BIN/ffmpeg"
cp COPYING.LGPLv2.1 "$OUT/$NAME/LICENSE.txt"

LICENSE_DIR="$OUT/$NAME/licenses"
mkdir -p "$LICENSE_DIR/libvpx" "$LICENSE_DIR/dav1d"
cp "$WORK/libvpx/LICENSE" "$WORK/libvpx/PATENTS" "$LICENSE_DIR/libvpx/"
cp "$WORK/dav1d/COPYING" "$LICENSE_DIR/dav1d/"

{
  echo "FFmpeg $VERSION"
  echo "commit $FFMPEG_COMMIT"
  echo "built from https://github.com/zburtle/Yaparr.FFmpeg${GITHUB_SHA:+ at commit $GITHUB_SHA}${GITHUB_RUN_ID:+ (workflow run $GITHUB_RUN_ID)}"
  echo
  echo "configure: $CONFIGURE_LINE"
  echo
  echo "Libraries used:"
  echo "libvpx $LIBVPX_TAG (built from source)"
  echo "dav1d $DAV1D_TAG (built from source)"
  echo
  echo "Compiler: $(clang --version | head -1)"
  echo "macOS: $(sw_vers -productVersion), built for macOS $MACOSX_DEPLOYMENT_TARGET or newer"
} > "$OUT/$NAME/BUILD-INFO.txt"

cat > "$OUT/$NAME/SOURCE.txt" <<EOT
This is a build of FFmpeg, made for Yaparr (https://github.com/zburtle/Yaparr), with only the parts Yaparr uses.

FFmpeg is licensed under the GNU Lesser General Public License, version 2.1 or later (LICENSE.txt). It is not built with any
GPL or "nonfree" part. It is FFmpeg's shared libraries (the .dylib files in the bin folder), which Yaparr loads into itself; there is no
ffmpeg program. They are kept apart from Yaparr so that they can be replaced with a build of your own: put your libraries in the same
place, or set YAPARR_FFMPEG_LIBS to the folder that has them.

The source code of this build, the exact commit of FFmpeg that was built, is the file ffmpeg-g${SHORT}-source.tar.xz in the
same release, and https://github.com/FFmpeg/FFmpeg/commit/${FFMPEG_COMMIT}.
The way it was configured and built is in BUILD-INFO.txt here and in the source of the build scripts
(https://github.com/zburtle/Yaparr.FFmpeg).

Built in: libvpx (BSD licence, with Google's patent grant) and dav1d (the AV1 decoder, BSD 2-clause licence). Their licences are in the licenses folder.
The rest (VideoToolbox, AVFoundation and the C library) is the Mac's own.

FFmpeg is a trademark of Fabrice Bellard, originator of the FFmpeg project. Yaparr is not endorsed by the FFmpeg project.
EOT

( cd "$OUT" && zip -9 -r -X "$NAME.zip" "$NAME" )
echo "NAME=$NAME" > "$OUT/name-macos-$TARGET.txt"
echo "Built $OUT/$NAME.zip"
