#!/usr/bin/env bash
# Checks a build of FFmpeg's libraries: what is in them, what is not, and that they still do the things Yaparr asks of them. The checks
# are made with the ffmpeg program the build leaves beside the package (check-<name>, not shipped), which uses copies of the same libraries;
# the libraries of the package itself are checked too, and that no program is shipped with them.
#   verify.sh out/check-<name>/ffmpeg.exe out/<name>/bin     (the Windows build)
#   verify.sh out/check-<name>/ffmpeg out/<name>/bin         (a Linux build)
set -uo pipefail

FF="${1:?usage: verify.sh path/to/check/ffmpeg[.exe] [path/to/package/bin]}"
LIBS="${2:-$(dirname "$FF")}"
HERE="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"
failed=0
ok()   { echo "ok    $*"; }
fail() { echo "FAIL  $*"; failed=1; }
has()  { grep -q -- "$2" <<<"$1"; }
case "$FF" in *.exe) PLATFORM=windows ;; *) if [ "$(uname -s)" = Darwin ]; then PLATFORM=macos; else PLATFORM=linux; fi ;; esac
# The size of a file in bytes (stat has no one form for every system).
file_size() { wc -c < "$1" | tr -d " "; }

# Every option given is listed in the encoder's help: has_options <encoder> <option>...
has_options() {
  local encoder="$1" help opt; shift
  help="$("$FF" -hide_banner -h encoder="$encoder" 2>&1)"
  for opt in "$@"; do has "$help" "  -$opt " && ok "$encoder has option $opt" || fail "$encoder has no option $opt"; done
}

version="$("$FF" -hide_banner -version 2>&1)"
echo "$version" | head -2

# Licence: no GPL part, nothing nonfree, not even version 3 (which would make it LGPL 3 instead of 2.1).
for bad in --enable-gpl --enable-nonfree --enable-version3 --enable-libx264 --enable-libx265; do
  if has "$version" "$bad"; then fail "configured with $bad"; else ok "not configured with $bad"; fi
done
has "$version" "--enable-libvpx" && ok "has libvpx" || fail "no libvpx"
has "$version" "--enable-libdav1d" && ok "has libdav1d" || fail "no libdav1d"

encoders="$("$FF" -hide_banner -encoders 2>&1)"
decoders="$("$FF" -hide_banner -decoders 2>&1)"
filters="$("$FF" -hide_banner -filters 2>&1)"
if [ "$PLATFORM" = windows ]; then
  wanted_encoders="libvpx h264_nvenc h264_amf h264_qsv av1_nvenc av1_amf av1_qsv rawvideo"
  [ "${WITH_HEVC:-1}" = 1 ] && wanted_encoders="$wanted_encoders hevc_nvenc hevc_amf hevc_qsv"
  wanted_filters="gfxcapture hwdownload format scale scale_d3d12"
  wanted_decoders="vp8 h264 libdav1d aac mjpeg rawvideo"
  wanted_devices="dshow"
  [ "${WITH_HEVC:-1}" = 1 ] && wanted_decoders="$wanted_decoders hevc"
elif [ "$PLATFORM" = macos ]; then
  wanted_encoders="libvpx h264_videotoolbox rawvideo"
  [ "${WITH_HEVC:-1}" = 1 ] && wanted_encoders="$wanted_encoders hevc_videotoolbox"
  wanted_filters="hwupload hwdownload format scale"
  wanted_decoders="vp8 h264 libdav1d rawvideo aac mjpeg"
  wanted_devices="avfoundation"
  [ "${WITH_HEVC:-1}" = 1 ] && wanted_decoders="$wanted_decoders hevc"
else
  wanted_encoders="libvpx h264_nvenc h264_vaapi av1_nvenc av1_vaapi rawvideo"
  [ "${WITH_HEVC:-1}" = 1 ] && wanted_encoders="$wanted_encoders hevc_nvenc hevc_vaapi"
  wanted_filters="hwupload hwdownload scale_vaapi format scale"
  wanted_decoders="vp8 h264 libdav1d rawvideo aac mjpeg"
  wanted_devices="video4linux2,v4l2"
  [ "${WITH_HEVC:-1}" = 1 ] && wanted_decoders="$wanted_decoders hevc"
fi
if [ "$PLATFORM" = macos ]; then
  hwaccels="$("$FF" -hide_banner -hwaccels 2>&1)"
  grep -q -x -- "videotoolbox" <<<"$hwaccels" && ok "hwaccel videotoolbox" || fail "hwaccel videotoolbox is missing"
elif [ "$PLATFORM" = linux ]; then
  # Decoding H.264 on the graphics card: NVIDIA's NVDEC (through CUDA) and VA-API for Intel and AMD; a preview scales on the card with scale_vaapi.
  hwaccels="$("$FF" -hide_banner -hwaccels 2>&1)"
  for a in cuda vaapi; do grep -q -x -- "$a" <<<"$hwaccels" && ok "hwaccel $a" || fail "hwaccel $a is missing"; done
fi
for e in $wanted_encoders; do has "$encoders" " $e " && ok "encoder $e" || fail "encoder $e is missing"; done
for d in $wanted_decoders; do has "$decoders" " $d " && ok "decoder $d" || fail "decoder $d is missing"; done
for f in $wanted_filters; do has "$filters" " $f " && ok "filter $f" || fail "filter $f is missing"; done
# The camera, for video calls (the build machine has none, so only that the device is there).
devices="$("$FF" -hide_banner -devices 2>&1)"
for v in $wanted_devices; do has "$devices" " $v " && ok "camera device $v" || fail "camera device $v is missing"; done

# Nothing that should not be there: the GPL encoders, other video codecs, the network.
# (hevc is the decoder's name and the hevc_* ones are the card encoders, wanted above while WITH_HEVC=1; with WITH_HEVC=0 they must be gone.)
if [ "${WITH_HEVC:-1}" != 1 ]; then
  for e in hevc hevc_nvenc hevc_amf hevc_qsv hevc_vaapi; do has "$encoders$decoders" " $e " && fail "$e should not be in this build (WITH_HEVC=0)" || ok "no $e"; done
fi
for e in libx264 libx265 libopenh264 libaom libaom-av1 mpeg4 libsvtav1 librav1e; do has "$encoders" " $e " && fail "encoder $e should not be in this build" || ok "no encoder $e"; done

if [ "$PLATFORM" = windows ]; then
  # The gfxcapture options Yaparr's command line uses (the build must have the October 2026 fixes, dup_frames among them).
  help="$("$FF" -hide_banner -h filter=gfxcapture 2>&1)"
  for opt in hwnd hmonitor max_framerate capture_cursor resize_mode dup_frames; do has "$help" "$opt" && ok "gfxcapture option $opt" || fail "gfxcapture has no option $opt"; done

  # Decoding on the graphics card through Direct3D 11 and 12, and scaling there: the preview of a share decodes with d3d12va, scales with
  # scale_d3d12 and copies only the small picture back (the app falls back to d3d11va, then to software, where there is no D3D12).
  hwaccels="$("$FF" -hide_banner -hwaccels 2>&1)"
  for a in d3d11va d3d12va; do grep -q -x -- "$a" <<<"$hwaccels" && ok "hwaccel $a" || fail "hwaccel $a is missing"; done
  help="$("$FF" -hide_banner -h filter=scale_d3d12 2>&1)"
  for opt in " w " " h " format; do has "$help" "$opt" && ok "scale_d3d12 option$opt" || fail "scale_d3d12 has no option$opt"; done

  # The encoders take the picture formats Yaparr gives them.
  for pair in "h264_qsv nv12" "h264_amf yuv420p" "h264_nvenc yuv420p"; do
    set -- $pair
    line="$("$FF" -hide_banner -h encoder="$1" 2>&1 | grep 'Supported pixel formats')"
    has "$line" " $2" && ok "$1 takes $2" || fail "$1 does not take $2 ($line)"
  done
  for pair in "av1_qsv nv12" "av1_amf yuv420p" "av1_nvenc yuv420p"; do
    set -- $pair
    line="$("$FF" -hide_banner -h encoder="$1" 2>&1 | grep 'Supported pixel formats')"
    has "$line" " $2" && ok "$1 takes $2" || fail "$1 does not take $2 ($line)"
  done
  # The options Yaparr's command line gives the AV1 encoders (the app builds them in FfmpegArgs.AddEncoder); an option that is not there
  # makes FFmpeg refuse to start the encoder, which is how a share would silently fall back to H.264.
  has_options av1_nvenc preset tune rc rc-lookahead forced-idr zerolatency   # (bf is one of FFmpeg's own options for every encoder, not listed in the encoder's help)
  has_options av1_amf usage quality rc async_depth forced_idr header_insertion_mode
  has_options av1_qsv preset async_depth forced_idr   # (no scenario: only the H.264 and H.265 Quick Sync encoders have it)
elif [ "$PLATFORM" = macos ]; then
  # The screen and camera grabber and the options Yaparr's command line uses with it.
  help="$("$FF" -hide_banner -h demuxer=avfoundation 2>&1)"
  for opt in framerate pixel_format video_size capture_cursor capture_mouse_clicks list_devices; do has "$help" "$opt" && ok "avfoundation option $opt" || fail "avfoundation has no option $opt"; done
  # The options Yaparr's command line gives the hardware encoders; an option that is not there makes FFmpeg refuse to start the encoder.
  has_options h264_videotoolbox realtime allow_sw profile
else
  # The screen grabber and the options Yaparr's command line uses with it.
  devices="$("$FF" -hide_banner -devices 2>&1)"
  has "$devices" " x11grab " && ok "device x11grab" || fail "device x11grab is missing"
  help="$("$FF" -hide_banner -h demuxer=x11grab 2>&1)"
  for opt in window_id draw_mouse video_size framerate; do has "$help" "$opt" && ok "x11grab option $opt" || fail "x11grab has no option $opt"; done
  line="$("$FF" -hide_banner -h encoder=h264_nvenc 2>&1 | grep 'Supported pixel formats')"
  has "$line" " yuv420p" && ok "h264_nvenc takes yuv420p" || fail "h264_nvenc does not take yuv420p ($line)"
  has_options av1_nvenc preset tune rc rc-lookahead forced-idr zerolatency   # (bf is one of FFmpeg's own options for every encoder, not listed in the encoder's help)
  has_options av1_vaapi profile
  # Yaparr's command line also gives h264_vaapi -async_depth; if this FFmpeg has no such option the app has to stop passing it.
  has_options h264_vaapi profile async_depth
fi

# Round trip: VP8 in an IVF stream, then back to raw pictures of the size that went in.
"$FF" -hide_banner -loglevel error -f lavfi -i testsrc2=size=320x240:rate=10 -frames:v 20 \
  -c:v libvpx -deadline realtime -cpu-used 6 -lag-in-frames 0 -auto-alt-ref 0 -error-resilient 1 -b:v 300k -g 10 -f ivf "$TMP/a.ivf" \
  && [ "$(head -c 4 "$TMP/a.ivf")" = "DKIF" ] && ok "VP8 in IVF" || fail "VP8 in IVF"
"$FF" -hide_banner -loglevel error -f ivf -i "$TMP/a.ivf" -f rawvideo -pix_fmt bgra "$TMP/a.raw" \
  && [ "$(file_size "$TMP/a.raw")" = "$((320 * 240 * 4 * 20))" ] && ok "VP8 decodes to 20 pictures of 320x240" || fail "VP8 decode ($(file_size "$TMP/a.raw" 2>/dev/null) bytes)"

# H.264 in software (no card here to encode it): a small stream made with another encoder.
"$FF" -hide_banner -loglevel error -probesize 32 -analyzeduration 0 -f h264 -i "$HERE/tests/tiny.h264" -f rawvideo -pix_fmt bgra "$TMP/b.raw" \
  && [ "$(file_size "$TMP/b.raw")" = "$((64 * 64 * 4 * 5))" ] && ok "H.264 decodes to 5 pictures of 64x64" || fail "H.264 decode ($(file_size "$TMP/b.raw" 2>/dev/null) bytes)"

# A movie from a media server: an MPEG transport stream of H.264 and AAC, read from standard input (Yaparr fetches it over HTTP itself and
# hands the bytes over), giving 5 pictures of 64x64 and one second of 48 kHz stereo sound (the AAC decoder skips its first 1024 samples).
demuxers="$("$FF" -hide_banner -demuxers 2>&1)"
has "$demuxers" " mpegts " && ok "demuxer mpegts" || fail "demuxer mpegts is missing"
"$FF" -hide_banner -loglevel info -framerate 5 -f h264 -i "$HERE/tests/tiny.h264" -filter_complex anullsrc=r=48000:cl=stereo[a]   -t 1 -map 0:v -map "[a]" -c:v copy -c:a aac -b:a 96k -f mpegts "$TMP/m.ts" 2>"$TMP/m.log" && [ -s "$TMP/m.ts" ] && ok "H.264 and AAC in a transport stream" || { cat "$TMP/m.log"; fail "H.264 and AAC in a transport stream"; }
"$FF" -hide_banner -loglevel error -f mpegts -i pipe:0 -map 0:v -f rawvideo -pix_fmt bgra "$TMP/m.raw" -map 0:a -f f32le -ar 48000 -ac 2 "$TMP/m.pcm" < "$TMP/m.ts"   && [ "$(file_size "$TMP/m.raw")" = "$((64 * 64 * 4 * 5))" ] && ok "the stream's picture decodes to 5 pictures of 64x64" || fail "transport stream picture ($(file_size "$TMP/m.raw" 2>/dev/null) bytes)"
pcm="$(file_size "$TMP/m.pcm" 2>/dev/null || echo 0)"
[ "$pcm" -ge $((48000 * 2 * 4 * 9 / 10)) ] && [ "$pcm" -le $((48000 * 2 * 4 * 12 / 10)) ] && ok "the stream's sound decodes to about a second of stereo ($pcm bytes)" || fail "transport stream sound ($pcm bytes)"

# Standard input and output, which is how Yaparr feeds and reads it.
cat "$TMP/a.ivf" | "$FF" -hide_banner -loglevel error -f ivf -i pipe:0 -f rawvideo -pix_fmt bgra pipe:1 | wc -c | tr -d " " | grep -q "^$((320 * 240 * 4 * 20))$" \
  && ok "pipe in, pipe out" || fail "pipe in, pipe out"

if [ "$PLATFORM" = linux ]; then
  # Raw pictures on standard input, which is how the Wayland pictures from GStreamer arrive, encoded as VP8.
  head -c $((320 * 240 * 3 / 2 * 10)) /dev/zero | "$FF" -hide_banner -loglevel error -f rawvideo -pixel_format yuv420p -video_size 320x240 -framerate 10 -i pipe:0     -c:v libvpx -deadline realtime -f ivf "$TMP/c.ivf" && [ "$(head -c 4 "$TMP/c.ivf")" = "DKIF" ] && ok "raw pictures in, VP8 out" || fail "raw pictures in, VP8 out"

  # A real capture, when there is an X server to capture (the workflow starts a virtual one).
  if [ -n "${DISPLAY:-}" ]; then
    "$FF" -hide_banner -loglevel error -nostdin -f x11grab -framerate 5 -video_size 160x120 -i "$DISPLAY" -vf format=yuv420p \
      -c:v libvpx -deadline realtime -frames:v 5 -f ivf pipe:1 | wc -c | grep -vqx 0 && ok "x11grab captures the screen" || fail "x11grab capture"
  else
    echo "skip  x11grab capture (no DISPLAY)"
  fi

  # The libraries are shared (the .so files next to the program, each under the name it is loaded by), and each must find the others next to itself
  # (its runpath is $ORIGIN), because Yaparr loads them into itself by their full paths.
  bindir="$LIBS"
  for lib in avcodec avfilter avformat avdevice avutil swscale swresample; do
    ls "$bindir"/lib$lib.so.[0-9]* >/dev/null 2>&1 && ok "library $lib" || fail "library $lib is missing from the package"
  done
  # What the program and its libraries need from the system: the C library and VA-API only (and each other). libva has to be the computer's
  # own (it finds the graphics driver), and the C library is not shipped with it; everything else is linked in. The C library's symbols must
  # not be newer than the ones of the oldest system it is meant for (Ubuntu 22.04: glibc 2.35).
  for file in "$bindir"/lib*.so.*; do
    runpath="$(readelf -d "$file" | sed -n 's/.*R\(UN\)\{0,1\}PATH.*\[\(.*\)\].*/\2/p')"
    [ "$runpath" = '$ORIGIN' ] && ok "$(basename "$file") looks for libraries next to itself" || fail "$(basename "$file") has runpath '$runpath', not \$ORIGIN"
    deps="$(ldd "$file" | awk '{print $1}' | grep -v '^linux-vdso' | sort -u)"
    echo "$(basename "$file") loads: $(echo $deps)"
    odd="$(echo "$deps" | grep -v -E '^(/lib64/ld-linux-x86-64\.so\.2|/lib/ld-linux-aarch64\.so\.1|libc\.so\.6|libm\.so\.6|libdl\.so\.2|libpthread\.so\.0|librt\.so\.1|libva\.so\.2|libva-drm\.so\.2|libdrm\.so\.2|libgcc_s\.so\.1|lib(avcodec|avfilter|avformat|avdevice|avutil|swscale|swresample)\.so\.[0-9]+)$' || true)"
    [ -z "$odd" ] && ok "$(basename "$file"): only the C library, VA-API and the other libraries" || fail "$(basename "$file"): unexpected libraries: $odd"
    newest="$(objdump -T "$file" | grep -o 'GLIBC_[0-9.]*' | sed 's/GLIBC_//' | sort -V | tail -1)"
    [ -z "$newest" ] || [ "$(printf '%s\n2.35\n' "$newest" | sort -V | tail -1)" = "2.35" ] && ok "$(basename "$file") needs glibc ${newest:-nothing} or newer" || fail "$(basename "$file") needs glibc $newest, newer than 2.35"
  done
  # The encoders Yaparr loads into itself are in the library, not only in the program.
  for e in h264_nvenc h264_vaapi; do
    grep -aq "$e" "$bindir"/libavcodec.so.[0-9]* && ok "libavcodec has $e" || fail "libavcodec has no $e"
  done
elif [ "$PLATFORM" = macos ]; then
  # The libraries are shared (the .dylib files next to the program, each under the name it is loaded by), and each must find the others next to itself
  # (an install name of @rpath/<file> and an rpath of @loader_path), because Yaparr loads them into itself by their full paths.
  bindir="$LIBS"
  for lib in avcodec avfilter avformat avdevice avutil swscale swresample; do
    ls "$bindir"/lib$lib.[0-9]*.dylib >/dev/null 2>&1 && ok "library $lib" || fail "library $lib is missing from the package"
  done
  for file in "$bindir"/lib*.dylib; do
    base="$(basename "$file")"
    id="$(otool -D "$file" | tail -1)"
    [ "$id" = "@rpath/$base" ] && ok "$base is named @rpath/$base" || fail "$base is named '$id', not @rpath/$base"
    otool -l "$file" | grep -A2 LC_RPATH | grep -q '@loader_path' && ok "$base looks for libraries next to itself" || fail "$base has no @loader_path rpath"
    # What it needs: the system's own libraries and frameworks, and the other FFmpeg libraries; nothing that would have to be shipped.
    deps="$(otool -L "$file" | tail -n +2 | awk '{print $1}' | sort -u)"
    echo "$base loads: $(echo $deps)"
    odd="$(echo "$deps" | grep -v -E '^(/usr/lib/|/System/Library/|@rpath/lib(avcodec|avfilter|avformat|avdevice|avutil|swscale|swresample)\.[0-9]+\.dylib)' || true)"
    [ -z "$odd" ] && ok "$base: only the system's libraries and the other libraries" || fail "$base: unexpected libraries: $odd"
    codesign --verify "$file" 2>/dev/null && ok "$base is signed" || fail "$base is not signed"
  done
  # The encoders Yaparr loads into itself are in the library, not only in the program.
  for e in h264_videotoolbox; do
    grep -aq "$e" "$bindir"/libavcodec.[0-9]*.dylib && ok "libavcodec has $e" || fail "libavcodec has no $e"
  done
else
  # What the program and its libraries need from Windows: only system libraries and each other, nothing that would have to be shipped with
  # them. The libraries are shared (the DLLs next to the program), and each is checked on its own.
  bindir="$LIBS"
  for lib in avcodec avfilter avformat avdevice avutil swscale swresample; do
    ls "$bindir"/$lib-*.dll >/dev/null 2>&1 && ok "library $lib" || fail "library $lib is missing from the package"
  done
  if command -v objdump >/dev/null; then
    for file in "$bindir"/*.dll; do
      deps="$(objdump -p "$file" | awk '/DLL Name/ {print tolower($3)}' | sort -u)"
      echo "$(basename "$file") loads: $(echo $deps)"
      odd="$(echo "$deps" | grep -v -E '^((av(codec|filter|format|device|util)|sw(scale|resample))-[0-9]+|libdav1d-[0-9]+|libvpx-[0-9]+|libvpl-[0-9]+|libwinpthread-[0-9]+|libgcc_s_seh-[0-9]+|libstdc\+\+-[0-9]+|kernel32|user32|gdi32|advapi32|shell32|ole32|oleaut32|ws2_32|bcrypt|crypt32|d3d11|d3d12|dxgi|d3d9|mfplat|mf|combase|shlwapi|ntdll|msvcrt|api-ms-win-.*|ucrtbase|setupapi|secur32|userenv|winmm|imm32|version|comdlg32|propsys|dwmapi|dwrite|d2d1|windowscodecs|rpcrt4|powrprof|cfgmgr32|uuid|opengl32|cabinet|psapi)\.dll$' || true)"
      [ -z "$odd" ] && ok "$(basename "$file"): only system DLLs, FFmpeg's own and the ones shipped with them" || fail "$(basename "$file"): unexpected DLLs: $odd"
      # Whatever it names has to be next to it (dav1d, libvpx, the oneVPL dispatcher, winpthreads and the compiler's runtime are shipped; nothing else may be needed).
      for dep in $(echo "$deps" | grep -E '^(libdav1d|libvpx|libvpl|libwinpthread|libgcc_s_seh|libstdc\+\+)-'); do
        [ -e "$bindir/$dep" ] && ok "$(basename "$file") needs $dep, which is shipped" || fail "$(basename "$file") needs $dep, which is not next to it"
      done
    done
    # No two copies of one library (the build leaves unversioned ones that nothing asks for).
    dup="$(cd "$bindir" && ls *.dll | grep -E '^(avcodec|avfilter|avformat|avdevice|avutil|swscale|swresample)\.dll$' || true)"
    [ -z "$dup" ] && ok "no unversioned copies of the libraries" || fail "unversioned copies of libraries: $dup"
  fi
fi

# Only libraries are shipped: no ffmpeg program (Yaparr does not run one), nothing else that runs.
programs="$(cd "$LIBS" && ls ffmpeg ffmpeg.exe ffprobe ffprobe.exe ffplay ffplay.exe 2>/dev/null || true)"
[ -z "$programs" ] && ok "no program in the package" || fail "the package has a program in it: $programs"
size="$(du -ck "$LIBS"/*.dll "$LIBS"/*.so.* "$LIBS"/*.dylib 2>/dev/null | tail -1 | cut -f1)"
echo "the libraries are ${size:-0} KB"
rm -rf "$TMP"
exit $failed
