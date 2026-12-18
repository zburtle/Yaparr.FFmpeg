# Yaparr.FFmpeg

[Yaparr](https://github.com/zburtle/Yaparr) shares and shows screens with FFmpeg's libraries, loaded into itself (see `src/Yaparr.Screen` there). This repository builds those libraries with only the parts Yaparr uses, under the LGPL, as shared libraries: for Windows x64 (DLLs) and for Linux x64 and arm64 (`.so` files). No ffmpeg program is shipped: the build makes one only to check the libraries with (`verify.sh`), in a `check-<name>` folder beside the package.

## What is in it

| For | Parts |
|---|---|
| AV1 on the graphics card | `av1_nvenc` (NVIDIA RTX 40 and newer), `av1_amf` (AMD RX 7000 and newer), `av1_qsv` (Intel Arc and newer); on Linux `av1_nvenc` and `av1_vaapi` |
| Viewing AV1 | `libdav1d` (dav1d, BSD 2-clause, built in), the `av1` parser and the `av1_metadata` filter that the IVF writer uses |
| VP8 in software | `libvpx` (encoder), `vp8` (decoder), the IVF container |
| H.264 on the graphics card | `h264_nvenc` (NVIDIA), `h264_amf` (AMD), `h264_qsv` (Intel) |
| Viewing H.264 | the `h264` decoder and parser, and the `h264_d3d11va`, `h264_d3d11va2`, `h264_d3d12va` and `h264_dxva2` hardware decoders (used only when the viewer or the preview of a share is asked to decode on the graphics card), and the `scale_d3d12` filter (the preview scales on the card, so that only the small picture is copied back) |
| Capture | Windows: the `gfxcapture` filter (Windows Graphics Capture), `hwdownload`, `format`, `scale`. Linux: `x11grab`, `hwupload`, `format`, `scale` |
| The camera (video calls) | Windows: the `dshow` input device (DirectShow). Linux: `v4l2` (Video4Linux). Both with the `mjpeg` and `rawvideo` decoders, since a camera sends its pictures as MJPEG or raw |
| Linux H.264 on the graphics card | `h264_nvenc` (NVIDIA) and `h264_vaapi` (Intel and AMD, through VA-API) instead of the three Windows ones |
| Input and output | the `pipe` protocol, raw pictures (on Linux also as input: the Wayland pictures GStreamer reads), the raw H.264 stream |
| A movie from a media server (Jellyfin) | the `mpegts` demuxer and the `aac` decoder and parser: the server sends an MPEG transport stream of H.264 and AAC, which Yaparr fetches itself (there is no network in this build) and hands over as bytes. The `aac` decoder is FFmpeg's own (LGPL) |
| Tests only | `lavfi`, the `color`, `testsrc2`, `anullsrc` and `aresample` filters, the `null`, `mpegts` and `pcm_f32le` muxers, the `aac` and `pcm_f32le` encoders (`verify.sh` makes a transport stream with them and decodes it) |

Nothing else: no GPL part (no x264, no x265), nothing "nonfree", no network, no other codec. `verify.sh` checks all of that on every build and fails if a GPL or nonfree flag, an unexpected codec, or a DLL (Windows) or shared library (Linux) that would have to be shipped with it shows up.

## Building and publishing

The `Build` workflow (`.github/workflows/build.yml`) runs `build.sh` in MSYS2 on a Windows machine, and `build-linux.sh` on Ubuntu 22.04 (x64 and arm64), then `verify.sh` on each (on Linux with a virtual X server, so a real screen capture is tried). A pull request builds and checks it; the result is an artifact of the run.

To publish a build, run the workflow by hand and give it a release tag such as `ffmpeg-4`. That creates a release holding:

- `ffmpeg-yaparr-g<commit>-win64.zip`: the libraries `bin/avcodec-*.dll`, `avfilter`, `avformat`, `avdevice`, `avutil`, `swscale` and `swresample`, `LICENSE.txt` (LGPL 2.1), `SOURCE.txt`, `BUILD-INFO.txt` (how it was configured, the versions of what was used) and `licenses/` (libvpx, oneVPL, AMF and NVIDIA headers, the compiler runtime);
- `ffmpeg-g<commit>-source.tar.xz`: the exact FFmpeg source it was built from;
- `ffmpeg-yaparr-g<commit>-linux-x64.zip` and `-linux-arm64.zip`: the shared libraries `bin/libavcodec.so.63` and the others, and the same notices (`LICENSE.txt`, `SOURCE.txt`, `BUILD-INFO.txt`, `licenses/`: libvpx, the X11 client libraries, the NVIDIA codec headers, libva);
- `SHA256SUMS.txt`.

**The Linux libraries** are built on Ubuntu 22.04, so they run on any system with glibc 2.35 or newer (Ubuntu 22.04, Debian 12, Fedora 36 and later). libvpx and the X11 client libraries (libxcb, libXau, libXdmcp) are linked in. Two things are not, on purpose: the C library, and libva (with libdrm), which finds the graphics driver for H.264 on Intel and AMD cards and has to be the computer's own, so that machine needs `libva2` installed for the libraries to load (desktops have it; Yaparr's `.deb` depends on it). NVIDIA's encoder and decoder libraries belong to the driver and are opened when they are used, so the libraries load without them and Yaparr falls back to the next encoder.

**The macOS libraries** (`build-macos.sh`, on GitHub's Apple silicon and Intel Macs) are for macOS 12 or newer: the same parts as on Linux, with `h264_videotoolbox` and `hevc_videotoolbox` for the Mac's hardware encoder, VideoToolbox decoding, and the `avfoundation` input device for the screen and the camera in place of `x11grab` and `v4l2`. libvpx and dav1d are linked in; the rest is the Mac's own. The files are `bin/libavcodec.63.dylib` and the others, named `@rpath/<file>`, looking for each other next to themselves, and signed ad hoc (Apple silicon will not load unsigned code; the app's own signing replaces it). It has not yet been run on a real Mac with a screen: the checks on the runner cover what is in the libraries, not the Screen Recording permission.

The source file is what the LGPL asks for when the binary is passed on, so it always goes up with the build.

## Using a build

1. Run the workflow with a release tag.
2. Download the zip and run the tests that share a real monitor against its libraries from a checkout of Yaparr: `set YAPARR_FFMPEG_LIBS=...\bin`, then the tests and `tools/Yaparr.ScreenDemo` as `src/Yaparr.Screen/README.md` there says.
3. Put the new URLs, SHA-256, sizes and the paths inside the zips into `FfmpegPackage` (`src/Yaparr.Screen/FfmpegInstaller.cs` in Yaparr: the Windows, Linux x64 and Linux arm64 packages), in a pull request there.

The builds up to `ffmpeg-3` are releases of the Yaparr repository (https://github.com/zburtle/Yaparr/releases); they stay there, because Yaparr versions already out download them from those addresses.

## Changing what is in it

Edit the `./configure` options in `build.sh` (Windows) or `build-linux.sh` (Linux) and the matching checks in `verify.sh`, and open a pull request: the build will say if something is missing. Keep to LGPL parts: anything GPL (x264, x265 and others) or "nonfree" (fdk-aac) must not go in. A different FFmpeg commit can be built by giving it to the workflow; Yaparr needs one with the `gfxcapture` fixes of 24 October 2026.
