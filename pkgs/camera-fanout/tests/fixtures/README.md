# MJPG test fixtures

`frame-0.jpg` to `frame-4.jpg` are synthetic.
They are not captures from the webcam, because this repository is public.

## What they match

The real OBSBOT Tiny 2 Lite stream, measured 2026-12-02:

| Property | Webcam | Fixtures |
|---|---|---|
| Size | 1920x1080 | 1920x1080 |
| Chroma sampling | 2x1,1x1,1x1 (4:2:2) | 2x1,1x1,1x1 (4:2:2) |
| Markers | APP0, APP15 (vendor, len 15), DQT×2, SOF0, DHT×4, SOS | APP0, DQT×2, SOF0, DHT×4, SOS |
| Restart markers (DRI) | none | none |
| Frame size | ~239 KB | ~121 KB |
| Rate | 60 fps | n/a |

The fixtures omit the vendor APP15 segment.
Decoders skip APPn segments, so the decode path is the same.

## How to regenerate

ImageMagick 7, from this directory:

```bash
for n in 0 1 2 3 4; do
  x=$((200 + n*300)); y=$((300 + n*80))
  magick -size 1920x1080 gradient:"#1f3a5f-#c8a24a" \
    -fill "#d03030" -draw "circle $x,$y $((x+120)),$y" \
    -fill "#30b050" -draw "rectangle $((1500-n*200)),700 $((1700-n*200)),950" \
    -fill white -pointsize 96 -draw "text 60,140 'frame $n'" \
    -seed $n -attenuate 0.15 +noise Gaussian \
    -sampling-factor 2x1 -quality 85 -interlace none -strip frame-$n.jpg
done
```

`-sampling-factor 2x1` gives 4:2:2, matching the webcam.
`-strip` drops metadata segments so the files stay reproducible in shape.
