#!/usr/bin/env python3
"""Génère les polices bitmap (format BMFont .fnt + .png) du cadran à partir de Nunito.

Connect IQ n'accepte pas de TTF : il faut des polices bitmap.

IMPORTANT : Garmin ignore le canal alpha des PNG de police. L'anti-crénelage est
codé en niveaux de gris : pixel opaque, blanc = encre, noir = fond, gris = bord
lissé (avec antialias="true" dans fonts.xml). Une copie avec alpha est aussi
écrite dans preview/fonts/ pour l'aperçu HTML.

Les métriques sont
« serrées » : la hauteur de ligne va du haut du glyphe le plus haut à la ligne de
base, pour que TEXT_JUSTIFY_VCENTER centre visuellement le texte.

Usage : python3 tools/make_fonts.py   (depuis le dossier epix2-watchface)
"""
import os
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
W = {700: "nunito-latin-700-normal.woff", 800: "nunito-latin-800-normal.woff",
     900: "nunito-latin-900-normal.woff"}

DATE_CHARS = (" .-%0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZÀÂÄÇÉÈÊËÎÏÔÖÙÛÜ"
              "àâäçéèêëîïôöùûü")  # minuscules accentuées : au cas où toUpper() les laisse
# id, graisse, taille (px pour l'écran 416), caractères, espacement ajouté (px)
FONTS = [
    ("TimeFont", "time", 800, 140, "0123456789", 2),
    ("AodFont",  "aod",  800,  84, "0123456789", 1),
    ("DateFont", "date", 700,  30, DATE_CHARS, 1),
    ("PillFont", "pill", 800,  25, "0123456789,.-%k", 1),
]
# dossier de ressources -> largeur d'écran
TARGETS = {"resources": 416, "resources-epix2pro42mm": 390, "resources-epix2pro51mm": 454}


def build(out_dir, name, weight, size, chars, track=0, preview_dir=None):
    font = ImageFont.truetype(os.path.join(HERE, "nunito", W[weight]), size)
    ascent, _ = font.getmetrics()
    glyphs = []
    for ch in chars:
        l, t, r, b = font.getbbox(ch)
        adv = round(font.getlength(ch)) + track
        if ch == " " or r <= l:
            glyphs.append((ch, None, 0, 0, 0, 0, adv))
            continue
        pad = 1
        img = Image.new("L", (r - l + 2 * pad, b - t + 2 * pad), 0)
        ImageDraw.Draw(img).text((pad - l, pad - t), ch, font=font, fill=255)
        glyphs.append((ch, img, l - pad, t - pad, r, b, adv))

    ref_top = min(g[3] for g in glyphs if g[1] is not None)
    line_h = ascent - ref_top

    # Empaquetage simple en lignes
    atlas_w = 256
    while True:
        x = y = row_h = 0
        pos = []
        for g in glyphs:
            if g[1] is None:
                pos.append((0, 0)); continue
            gw, gh = g[1].size
            if x + gw + 1 > atlas_w:
                x, y, row_h = 0, y + row_h + 1, 0
            pos.append((x, y)); x += gw + 1; row_h = max(row_h, gh)
        atlas_h = y + row_h + 1
        if atlas_h <= atlas_w:
            break
        atlas_w *= 2

    atlas = Image.new("RGB", (atlas_w, atlas_h), (0, 0, 0))            # montre
    atlas_pv = Image.new("RGBA", (atlas_w, atlas_h), (255, 255, 255, 0))  # aperçu
    lines = []
    for g, (px, py) in zip(glyphs, pos):
        ch, img, ox, oy, _, _, adv = g
        if img is None:
            lines.append(f"char id={ord(ch)} x=0 y=0 width=0 height=0 xoffset=0 yoffset=0 "
                         f"xadvance={adv} page=0 chnl=15")
            continue
        atlas.paste(Image.merge("RGB", (img, img, img)), (px, py))
        white = Image.new("RGBA", img.size, (255, 255, 255, 255))
        white.putalpha(img)
        atlas_pv.paste(white, (px, py))
        lines.append(f"char id={ord(ch)} x={px} y={py} width={img.width} height={img.height} "
                     f"xoffset={ox} yoffset={oy - ref_top} xadvance={adv} page=0 chnl=15")

    atlas.save(os.path.join(out_dir, f"{name}.png"))
    if preview_dir:
        atlas_pv.save(os.path.join(preview_dir, f"{name}.png"))
    with open(os.path.join(out_dir, f"{name}.fnt"), "w", encoding="utf-8") as f:
        f.write(f'info face="Nunito" size={size} bold=1 italic=0 charset="" unicode=1 '
                f'stretchH=100 smooth=1 aa=1 padding=0,0,0,0 spacing=1,1\n')
        f.write(f"common lineHeight={line_h} base={ascent - ref_top} scaleW={atlas_w} "
                f"scaleH={atlas_h} pages=1 packed=0\n")
        f.write(f'page id=0 file="{name}.png"\n')
        f.write(f"chars count={len(lines)}\n")
        f.write("\n".join(lines) + "\n")


def main():
    for folder, width in TARGETS.items():
        out = os.path.join(ROOT, folder, "fonts")
        os.makedirs(out, exist_ok=True)
        k = width / 416.0
        xml = ["<fonts>"]
        pv = None
        if width == 416:
            pv = os.path.join(ROOT, "preview", "fonts")
            os.makedirs(pv, exist_ok=True)
        for rid, name, weight, size, chars, track in FONTS:
            build(out, name, weight, round(size * k), chars, max(1, round(track * k)) if track else 0, pv)
            xml.append(f'    <font id="{rid}" filename="{name}.fnt" antialias="true"/>')
        xml.append("</fonts>")
        with open(os.path.join(out, "fonts.xml"), "w", encoding="utf-8") as f:
            f.write("\n".join(xml) + "\n")
        print("ok", folder)


if __name__ == "__main__":
    main()
