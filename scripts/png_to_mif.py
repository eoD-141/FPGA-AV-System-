#!/usr/bin/env python3
# ============================================================================
# png_to_mif.py  --  Converts a picture into the image ROM file (Andrew,
#                    Wave 1 row 7).
#
# Opens a PNG (or any format Pillow reads), resizes it to 160 x 120, keeps the
# top 4 bits of each colour and writes 19 200 three-digit hex values into a
# Quartus .mif file (WIDTH=12; DEPTH=19200), address = line*160 + x.
#   --hex FILE     also write the same values one per line for $readmemh
#   --back FILE    also rebuild a PNG from the ROM values (the "Done when" check)
#   --demo         no input picture: draw a built-in test picture instead
#
#   python3 png_to_mif.py photo.png --mif ../quartus/image_rom.mif --back check.png
#   python3 png_to_mif.py --demo --mif ../quartus/image_rom.mif --hex ../sim/image_rom.hex
#
# Needs Pillow (pip install pillow).
# ============================================================================
import argparse
from PIL import Image, ImageDraw

W, H = 160, 120


def demo_picture():
    """A recognisable picture: sky gradient, sun, hills and a frame."""
    im = Image.new('RGB', (W, H))
    d = ImageDraw.Draw(im)
    for y in range(H):
        d.line([(0, y), (W, y)], fill=(40 + y, 90 + y, 230))
    d.ellipse([110, 12, 140, 42], fill=(255, 210, 40))
    d.polygon([(0, 95), (40, 60), (85, 95)], fill=(30, 140, 50))
    d.polygon([(55, 95), (105, 55), (160, 95)], fill=(20, 110, 40))
    d.rectangle([0, 95, W, H], fill=(120, 80, 40))
    d.rectangle([0, 0, W - 1, H - 1], outline=(255, 255, 255))
    d.text((8, 100), 'FPGA LINK', fill=(255, 255, 255))
    return im


def to_words(im):
    im = im.convert('RGB').resize((W, H))
    pix = im.load()
    words = []
    for y in range(H):
        for x in range(W):
            r, g, b = pix[x, y]
            words.append(((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4))
    return words


def words_to_png(words, path):
    im = Image.new('RGB', (W, H))
    im.putdata([(((w >> 8) & 0xF) * 17, ((w >> 4) & 0xF) * 17, (w & 0xF) * 17) for w in words])
    im.resize((W * 4, H * 4), Image.NEAREST).save(path)


def main():
    p = argparse.ArgumentParser(description='Picture -> 160x120x12-bit image ROM (.mif)')
    p.add_argument('picture', nargs='?', help='input picture (omit with --demo)')
    p.add_argument('--demo', action='store_true', help='use the built-in test picture')
    p.add_argument('--mif', default='image_rom.mif')
    p.add_argument('--hex', help='also write a $readmemh file')
    p.add_argument('--back', help='also write a PNG rebuilt from the ROM values')
    a = p.parse_args()
    if not a.demo and not a.picture:
        p.error('give a picture or --demo')

    words = to_words(demo_picture() if a.demo else Image.open(a.picture))
    assert len(words) == W * H
    with open(a.mif, 'w') as f:
        f.write(f'-- 160 x 120 image, 12 bits per pixel {{R,G,B}}, address = line*160 + x\n')
        f.write(f'WIDTH=12;\nDEPTH={W * H};\nADDRESS_RADIX=UNS;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n')
        for i, w in enumerate(words):
            f.write(f'    {i} : {w:03X};\n')
        f.write('END;\n')
    if a.hex:
        with open(a.hex, 'w') as f:
            f.writelines(f'{w:03x}\n' for w in words)
    if a.back:
        words_to_png(words, a.back)
    print(f'{a.mif}: {len(words)} words' + (f', {a.hex}' if a.hex else '') + (f', {a.back}' if a.back else ''))


if __name__ == '__main__':
    main()
