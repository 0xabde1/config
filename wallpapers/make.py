#!/usr/bin/env python3
"""Fond d'écran topographique vert, assorti au logo 0xabde1 (#5CFF8A).

Volontairement calme : relief lisse, peu de lignes, contraste bas, pour rester
lisible derrière des terminaux transparents. Dérivé de ../topo/topo.py.

Usage : python3 make.py            -> toutes les variantes, toutes les tailles
"""
import os

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
# (largeur, hauteur, épaisseur de ligne en px, gain de luminosité des lignes, suréchantillonnage)
# L'écran externe 1080p (~81 ppp) a besoin de lignes plus épaisses, plus claires et
# lissées par suréchantillonnage ; l'écran Retina du Mac garde des lignes fines.
# 3840x2160 : version universelle (maclock), nette une fois réduite sur les deux écrans.
SIZES = [(1920, 1080, 1.5, 1.45, 3), (3024, 1964, 1.35, 1.0, 1), (3840, 2160, 3.0, 1.25, 1)]
SEED = 7
LEVELS = 20                      # nombre de lignes de niveau (topo.py : 46)

BG_TOP, BG_BOTTOM = np.array([11, 19, 14]), np.array([5, 9, 7])
MINOR = np.array([34, 88, 54])   # lignes fines
MAJOR = np.array([52, 140, 84])  # une ligne sur 5
LOGO = np.array([92, 255, 138])  # sommets, variante "sommet"

VARIANTS = {"topo-vert-sommet": 0.55}  # nom -> intensité du vert logo au sommet


def noise(rng, w: int, h: int, cells: int) -> np.ndarray:
    grid = rng.random((cells + 3, int(cells * h / w) + 3)).astype(np.float32)
    img = Image.fromarray(np.ascontiguousarray((grid * 65535).astype(np.uint16).T))
    return np.asarray(img.resize((w, h), Image.BICUBIC), dtype=np.float32) / 65535


def render(out_w: int, out_h: int, summit: float, line_px: float, gain: float, ss: int) -> Image.Image:
    w, h = out_w * ss, out_h * ss
    rng = np.random.default_rng(SEED)
    relief = np.zeros((h, w), np.float32)
    amp, total = 1.0, 0.0
    for cells in (3, 6, 12):                     # relief lisse : pas de petites crêtes
        relief += amp * noise(rng, w, h, cells)
        total += amp
        amp *= 0.45
    relief /= total

    # Massif à droite du centre : la gauche reste calme pour les fenêtres.
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    d = np.sqrt(((xx - w * 0.66) / w) ** 2 + ((yy - h * 0.58) / h * 0.9) ** 2)
    relief = relief * 0.75 + np.exp(-(d / 0.28) ** 2) * 0.55

    f = relief * LEVELS
    gy, gx = np.gradient(f)
    slope = np.sqrt(gx ** 2 + gy ** 2) + 1e-4
    dist = np.abs((f % 1.0) - 0.5)               # 0.5 = sur la ligne
    width = line_px * ss
    line = np.clip(1 - (0.5 - dist) / (slope * width), 0, 1)
    major = np.floor(f) % 5 == 4

    t = (yy / h)[..., None]
    img = BG_TOP * (1 - t) + BG_BOTTOM * t
    glow = (np.clip((relief - 0.70) / 0.25, 0, 1) * summit)[..., None]
    colour = np.clip(np.where(major[..., None], MAJOR, MINOR) * gain, 0, 255) * (1 - glow) + LOGO * glow
    alpha = (line * np.where(major, 0.90, 0.55))[..., None]
    alpha = alpha * (0.35 + 0.65 * np.clip(1 - d / 0.75, 0, 1))[..., None]  # vignette douce
    img = img * (1 - alpha) + colour * alpha
    out = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")
    return out.resize((out_w, out_h), Image.LANCZOS) if ss > 1 else out


def main() -> None:
    for w, h, line_px, gain, ss in SIZES:
        for name, summit in VARIANTS.items():
            path = os.path.join(HERE, f"{name}-{w}x{h}.png")
            render(w, h, summit, line_px, gain, ss).save(path, optimize=True)
            print(path)


if __name__ == "__main__":
    main()
