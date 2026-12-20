# Draws the LiftJudge icon: three referee lights in a light box over the yellow depth
# line, on the app's near-black. Needs Pillow.
#   python tool/icon/draw.py tool/icon/icon_1024.png tool/icon/icon_1024_safe_zone.png
# The second image keeps everything inside the circle that Android adaptive icons and
# web "maskable" icons preserve; it is the source for those. Platform files are the
# first image resized (iOS, Android legacy, web), on a rounded tile for macOS.
import sys
from PIL import Image, ImageDraw, ImageFilter

def master(path, size=1024, pad=1.0):
    k = 4  # supersample
    n = size * k
    img = Image.new('RGB', (n, n), (13, 13, 13))
    # Soft lift towards the centre, so the black is not flat.
    glow = Image.new('L', (n, n), 0)
    ImageDraw.Draw(glow).ellipse([n*0.08, n*0.02, n*0.92, n*0.86], fill=255)
    glow = glow.filter(ImageFilter.GaussianBlur(n*0.12))
    img.paste((30, 30, 28), mask=glow.point(lambda v: v*0.55))
    def s(v):  # design units (1024) -> pixels, scaled about the centre by pad
        return (512 + (v - 512) * pad) * k
    ly = 448  # centre of the lights
    r = 92
    xs = (304, 512, 720)
    # The light box: a dark housing the lights sit in.
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([s(172), s(ly-140), s(852), s(ly+140)], radius=70*k*pad,
                        fill=(38, 38, 36), outline=(70, 70, 66), width=int(6*k*pad))
    # Glow of the lit lights.
    halo = Image.new('L', (n, n), 0)
    hd = ImageDraw.Draw(halo)
    for cx in xs:
        hd.ellipse([s(cx-r*1.3), s(ly-r*1.3), s(cx+r*1.3), s(ly+r*1.3)], fill=150)
    halo = halo.filter(ImageFilter.GaussianBlur(26*k*pad))
    img.paste((242, 241, 236), mask=halo)
    d = ImageDraw.Draw(img)
    for cx in xs:
        d.ellipse([s(cx-r), s(ly-r), s(cx+r), s(ly+r)], fill=(242, 241, 236))
    # The depth line under the box, rounded ends.
    y, h, x0, x1 = 716, 34, 212, 812
    d.rounded_rectangle([s(x0), s(y-h/2), s(x1), s(y+h/2)], radius=h/2*k*pad, fill=(245, 197, 66))
    img.resize((size, size), Image.LANCZOS).save(path)

master(sys.argv[1])
master(sys.argv[2], pad=0.78)  # for maskable/adaptive: content inside the safe zone
