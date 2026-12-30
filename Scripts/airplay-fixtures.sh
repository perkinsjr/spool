#!/bin/bash
set -euo pipefail

# Generate synthetic clips for the Mac integration and window checks. Never
# overwrite an existing directory. The only audio samples are digital silence.
mkdir -m 700 "${1:?Pass a new directory for the test clips}"
cd "$1"
make_clip() {
    ffmpeg -nostdin -hide_banner -loglevel error -n "$@"
}
make_clip -f lavfi -i 'testsrc2=size=480x270:rate=24:duration=22' -an \
    -c:v libx264 -threads 2 -pix_fmt yuv420p -b:v 220k -g 48 -bf 3 -movflags +faststart first.mp4
make_clip -i first.mp4 -an -c copy second.mkv
make_clip -i first.mp4 -ss 4 -t 12 -an -c copy index.mov
make_clip -i first.mp4 -an -t 6 -c:v libx265 -x265-params 'pools=2:log-level=error' -b:v 175k hevc.mkv
make_clip -i first.mp4 -an -t 6 -c:v libvpx-vp9 -deadline realtime -threads 2 -b:v 150k unsupported.mkv
printf '1\n00:00:01,000 --> 00:00:04,000\nFirst caption\n\n2\n00:00:05,000 --> 00:00:08,000\nSecond caption\n' > captions.srt
make_clip -i first.mp4 -f lavfi -i 'anullsrc=r=48000:cl=stereo:d=22' -i captions.srt \
    -map 0:v -map 1:a -map 1:a -map 2:s -map 2:s -c:v copy -c:a aac -c:s:0 srt -c:s:1 ass \
    -metadata:s:a:0 language=eng -metadata:s:a:1 language=spa \
    -metadata:s:s:0 language=eng -metadata:s:s:1 language=spa silent-audio.mkv
make_clip -i silent-audio.mkv -map 0:v -map 0:a:0 -t 6 -c:v copy -c:a flac unsupported-audio.mkv
