#!/usr/bin/env python3
# ============================================================================
# frames_to_png.py  --  Turns the frames written by tb_video_source (vs_0..3.hex)
#                       into PNG files (4x enlarged), and checks the colour bars
#                       and the gradient pixel by pixel against the module card.
#   python3 frames_to_png.py --dir ../sim
# Prints PASS or FAIL on its last line.
# ============================================================================
import argparse
import os
from PIL import Image

W, H = 160, 120
BARS = [0xFFF, 0xFF0, 0x0FF, 0x0F0, 0xF0F, 0xF00, 0x00F, 0x000, 0x888, 0xF80]
NAMES = ['bars', 'gradient', 'square', 'image']


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--dir', default='.')
    p.add_argument('--frame', type=int, default=3, help='frame counter value during the dump')
    a = p.parse_args()
    errors = 0
    for s in range(4):
        with open(os.path.join(a.dir, f'vs_{s}.hex')) as f:
            px = [int(t, 16) for t in f.read().split()]
        assert len(px) == W * H, len(px)
        for y in range(H):
            for x in range(W):
                v = px[y * W + x]
                if s == 0 and v != BARS[x >> 4]:
                    errors += 1
                if s == 1 and v != (((x >> 4) & 0xF) << 8 | ((y >> 3) & 0xF) << 4 | ((a.frame >> 2) & 0xF)):
                    errors += 1
        im = Image.new('RGB', (W, H))
        im.putdata([(((w >> 8) & 0xF) * 17, ((w >> 4) & 0xF) * 17, (w & 0xF) * 17) for w in px])
        out = os.path.join(a.dir, f'video_source_{NAMES[s]}.png')
        im.resize((W * 4, H * 4), Image.NEAREST).save(out)
        print(f'  {out}')
    print(f'frames_to_png: errors={errors} -> {"FAIL" if errors else "PASS"}')


if __name__ == '__main__':
    main()
