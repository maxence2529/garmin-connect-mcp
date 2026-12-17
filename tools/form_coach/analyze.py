#!/usr/bin/env python3
"""Form Coach — analyse vidéo d'un exercice de musculation.

Reproduit le principe d'une app de coaching par caméra :
  * squelette + angles articulaires superposés à la vidéo,
  * vitesse des mains, angle du bras / genou, inclinaison du buste,
  * comptage automatique des répétitions et découpage en phases,
  * note /10 par répétition,
  * rapport JSON + Markdown de la série.

Usage :
    python tools/form_coach/analyze.py VIDEO --model pose_landmarker_full.task \
        [--exercise auto|squat|cable_fly] [--out DOSSIER]

Dépendances : mediapipe, opencv-python-headless, numpy, ffmpeg (CLI).
Modèle : https://storage.googleapis.com/mediapipe-models/pose_landmarker/
         pose_landmarker_full/float16/latest/pose_landmarker_full.task
"""
from __future__ import annotations

import argparse
import json
import math
import os
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field, asdict

import cv2
import numpy as np
import mediapipe as mp
from mediapipe.tasks import python as mp_python
from mediapipe.tasks.python import vision

# --- indices MediaPipe Pose -------------------------------------------------
NOSE = 0
L_SH, R_SH, L_EL, R_EL, L_WR, R_WR = 11, 12, 13, 14, 15, 16
L_HIP, R_HIP, L_KN, R_KN, L_AN, R_AN = 23, 24, 25, 26, 27, 28
BONES = [(L_SH, R_SH), (L_SH, L_EL), (L_EL, L_WR), (R_SH, R_EL), (R_EL, R_WR),
         (L_SH, L_HIP), (R_SH, R_HIP), (L_HIP, R_HIP), (L_HIP, L_KN),
         (L_KN, L_AN), (R_HIP, R_KN), (R_KN, R_AN)]

GREEN = (90, 210, 60)      # BGR
WHITE = (255, 255, 255)
DARK = (30, 30, 30)
ORANGE = (40, 170, 255)
RED = (70, 70, 235)

EXERCISES = {
    "squat": {
        "name": "Squat barre (back squat)",
        "signal": "knee",           # angle moyen des genoux
        "top_is_high": True,        # en haut = angle grand
        "phases": ["Descente", "Bas", "Montée", "Haut"],
        "gauge_label": "Genou",
    },
    "cable_fly": {
        "name": "Écarté poulie basse (bas → haut)",
        "signal": "arm",            # angle bras / buste
        "top_is_high": False,       # position de départ = bras bas/écartés
        "phases": ["Tirage", "Contraction", "Retour", "Étirement"],
        "gauge_label": "Angle bras",
    },
}


# --- géométrie ---------------------------------------------------------------
def angle3(a, b, c) -> float:
    """Angle ABC en degrés (vecteurs 2D ou 3D)."""
    ba, bc = np.asarray(a) - np.asarray(b), np.asarray(c) - np.asarray(b)
    n = np.linalg.norm(ba) * np.linalg.norm(bc)
    if n < 1e-9:
        return float("nan")
    return float(np.degrees(np.arccos(np.clip(np.dot(ba, bc) / n, -1, 1))))


def vec_angle(u, v) -> float:
    n = np.linalg.norm(u) * np.linalg.norm(v)
    if n < 1e-9:
        return float("nan")
    return float(np.degrees(np.arccos(np.clip(np.dot(u, v) / n, -1, 1))))


def smooth(x: np.ndarray, win: int) -> np.ndarray:
    x = np.asarray(x, float).copy()
    idx = np.arange(len(x))
    good = ~np.isnan(x)
    if good.sum() < 2:
        return x
    x = np.interp(idx, idx[good], x[good])
    if win < 2:
        return x
    k = np.ones(win) / win
    pad = np.pad(x, (win // 2, win - 1 - win // 2), mode="edge")
    return np.convolve(pad, k, mode="valid")


# --- extraction --------------------------------------------------------------
@dataclass
class FrameData:
    t: float
    ok: bool
    px: np.ndarray | None = None     # (33,3) pixels + visibilité
    world: np.ndarray | None = None  # (33,3) mètres


def normalize_video(src: str, dst: str, height: int = 1280) -> None:
    """Réencode (applique la rotation du téléphone) en H.264 hauteur fixe."""
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-vf",
                    f"scale=-2:{height}", "-an", "-c:v", "libx264", "-preset",
                    "veryfast", "-crf", "20", dst], check=True)


def extract(video: str, model: str) -> tuple[list[FrameData], float, tuple[int, int]]:
    cap = cv2.VideoCapture(video)
    fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    w, h = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH)), int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    opts = vision.PoseLandmarkerOptions(
        base_options=mp_python.BaseOptions(model_asset_path=model),
        running_mode=vision.RunningMode.VIDEO, num_poses=1,
        min_pose_detection_confidence=0.5, min_tracking_confidence=0.5)
    frames: list[FrameData] = []
    with vision.PoseLandmarker.create_from_options(opts) as lm:
        i = 0
        while True:
            ok, bgr = cap.read()
            if not ok:
                break
            t = i / fps
            img = mp.Image(image_format=mp.ImageFormat.SRGB,
                           data=cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB))
            res = lm.detect_for_video(img, int(t * 1000))
            if res.pose_landmarks:
                p = np.array([[q.x * w, q.y * h, q.visibility] for q in res.pose_landmarks[0]])
                wl = np.array([[q.x, q.y, q.z] for q in res.pose_world_landmarks[0]])
                frames.append(FrameData(t, True, p, wl))
            else:
                frames.append(FrameData(t, False))
            i += 1
    cap.release()
    return frames, fps, (w, h)


# --- métriques ---------------------------------------------------------------
def metrics(frames: list[FrameData], fps: float) -> dict[str, np.ndarray]:
    n = len(frames)
    keys = ["knee_l", "knee_r", "hip_l", "hip_r", "elbow_l", "elbow_r",
            "arm_l", "arm_r", "torso", "valgus", "hand_y", "hand_speed",
            "stance", "hands_gap"]
    m = {k: np.full(n, np.nan) for k in keys}
    up = np.array([0, -1, 0])  # monde MediaPipe : y vers le bas
    for i, f in enumerate(frames):
        if not f.ok:
            continue
        W, P = f.world, f.px
        m["knee_l"][i] = angle3(W[L_HIP], W[L_KN], W[L_AN])
        m["knee_r"][i] = angle3(W[R_HIP], W[R_KN], W[R_AN])
        m["hip_l"][i] = angle3(W[L_SH], W[L_HIP], W[L_KN])
        m["hip_r"][i] = angle3(W[R_SH], W[R_HIP], W[R_KN])
        m["elbow_l"][i] = angle3(W[L_SH], W[L_EL], W[L_WR])
        m["elbow_r"][i] = angle3(W[R_SH], W[R_EL], W[R_WR])
        m["arm_l"][i] = angle3(W[L_HIP], W[L_SH], W[L_EL])
        m["arm_r"][i] = angle3(W[R_HIP], W[R_SH], W[R_EL])
        mid_sh = (W[L_SH] + W[R_SH]) / 2
        mid_hip = (W[L_HIP] + W[R_HIP]) / 2
        m["torso"][i] = vec_angle(mid_sh - mid_hip, up)     # 0° = vertical
        knees = abs(P[L_KN, 0] - P[R_KN, 0])
        ankles = abs(P[L_AN, 0] - P[R_AN, 0])
        m["valgus"][i] = knees / ankles if ankles > 1 else np.nan
        m["stance"][i] = np.linalg.norm(W[L_AN] - W[R_AN]) / max(
            np.linalg.norm(W[L_SH] - W[R_SH]), 1e-6)
        m["hand_y"][i] = (W[L_WR, 1] + W[R_WR, 1]) / 2 - mid_hip[1]
        m["hands_gap"][i] = np.linalg.norm(W[L_WR] - W[R_WR])
    # vitesse des mains (m/s) relative au bassin, lissée
    wr = np.full((n, 3), np.nan)
    for i, f in enumerate(frames):
        if f.ok:
            hip = (f.world[L_HIP] + f.world[R_HIP]) / 2
            wr[i] = ((f.world[L_WR] - hip) + (f.world[R_WR] - hip)) / 2
    for d in range(3):
        wr[:, d] = smooth(wr[:, d], 5)
    sp = np.linalg.norm(np.diff(wr, axis=0), axis=1) * fps
    m["hand_speed"] = smooth(np.concatenate([[0], sp]), 7)
    m["knee"] = (m["knee_l"] + m["knee_r"]) / 2
    m["arm"] = (m["arm_l"] + m["arm_r"]) / 2
    m["elbow"] = (m["elbow_l"] + m["elbow_r"]) / 2
    m["hip"] = (m["hip_l"] + m["hip_r"]) / 2
    return m


def guess_exercise(m: dict[str, np.ndarray], fps: float) -> str:
    """Choisit l'exercice dont le signal produit le plus de répétitions
    régulières (la plage brute est trompeuse : la mise en place de la barre
    fait beaucoup bouger les bras)."""
    best, best_key = "squat", (-1, 0.0)
    for ex, cfg in EXERCISES.items():
        sig = smooth(m[cfg["signal"]], 7)
        reps = clean_reps(detect_reps(sig, fps, cfg["top_is_high"], 30), fps, len(sig))
        rom = float(np.mean([abs(sig[a] - sig[b]) for a, b, _ in reps])) if reps else 0.0
        key = (len(reps), rom)
        if key > best_key:
            best, best_key = ex, key
    return best


# --- répétitions -------------------------------------------------------------
@dataclass
class Rep:
    idx: int
    start: float
    turn: float
    end: float
    rom: float
    extreme: float
    t_ecc: float
    t_con: float
    peak_speed: float
    score: float = 0.0
    notes: list[str] = field(default_factory=list)
    extra: dict = field(default_factory=dict)


def detect_reps(sig: np.ndarray, fps: float, top_is_high: bool,
                min_rom: float) -> list[tuple[int, int, int]]:
    """Retourne (début, point bas/haut, fin) en indices d'images.

    Machine à états avec hystérésis : on part d'une position « départ »,
    on s'en éloigne d'au moins min_rom puis on y revient.
    """
    s = sig if top_is_high else -sig
    good = ~np.isnan(s)
    if good.sum() < fps:
        return []
    hi = np.nanpercentile(s, 90)
    reps = []
    state, start, ext_i = "top", None, None
    last_top_i = int(np.nanargmax(s[: int(fps * 2)])) if len(s) > fps * 2 else 0
    for i in range(len(s)):
        v = s[i]
        if np.isnan(v):
            continue
        if state == "top":
            if v >= s[last_top_i] or v > hi - min_rom * 0.25:
                if v >= s[last_top_i] - 1:
                    last_top_i = i
            if v < hi - min_rom * 0.6:
                state, start, ext_i = "down", last_top_i, i
        elif state == "down":
            if v < s[ext_i]:
                ext_i = i
            if v > s[ext_i] + min_rom * 0.6 and v > hi - min_rom * 0.35:
                # remonte : chercher la fin = premier max local proche du haut
                j = i
                while j + 1 < len(s) and not np.isnan(s[j + 1]) and s[j + 1] >= s[j]:
                    j += 1
                rom = s[start] - s[ext_i]
                if rom >= min_rom:
                    reps.append((start, ext_i, j))
                state, last_top_i = "top", j
    return reps


def clean_reps(raw, fps: float, n: int, min_dur: float = 1.0):
    """Écarte les faux positifs : durée trop courte, ordre incohérent, ou
    mouvement coupé par le début/la fin de la vidéo (prise du téléphone)."""
    edge = int(0.5 * fps)
    return [(a, b, c) for a, b, c in raw
            if a < b < c and (c - a) / fps >= min_dur and a >= edge and c < n - edge]


def score_rep(ex: str, r: Rep, m, a, b, c, fps) -> None:
    sc = 10.0
    seg = slice(a, c + 1)
    if ex == "squat":
        knee_min = r.extreme
        r.extra["knee_min"] = round(knee_min, 1)
        hip_min = float(np.nanmin(m["hip"][seg]))
        r.extra["hip_min"] = round(hip_min, 1)
        if knee_min > 110:
            sc -= 2.5; r.notes.append("amplitude courte (au-dessus du parallèle)")
        elif knee_min > 100:
            sc -= 1.0; r.notes.append("proche du parallèle — descendre un peu plus")
        lean = float(np.nanmax(m["torso"][seg]))
        r.extra["torso_lean_max"] = round(lean, 1)
        if lean > 50:
            sc -= 1.5; r.notes.append("buste très penché")
        w = int(0.4 * fps)  # fenêtre autour du point bas, là où le valgus compte
        val = float(np.nanmin(m["valgus"][max(a, b - w): min(c, b + w) + 1]))
        r.extra["knee_ankle_ratio_min"] = round(val, 2)
        if val < 0.8:
            sc -= 2.0; r.notes.append("genoux qui rentrent (valgus)")
        elif val < 0.95:
            sc -= 0.75; r.notes.append("léger rapprochement des genoux")
        asym = float(np.nanmean(np.abs(m["knee_l"][seg] - m["knee_r"][seg])))
        r.extra["asym_knee"] = round(asym, 1)
        if asym > 12:
            sc -= 1.0; r.notes.append("asymétrie gauche/droite")
        if r.t_ecc < 0.8:
            sc -= 1.0; r.notes.append("descente trop rapide (< 0,8 s)")
    else:
        el = float(np.nanmin(m["elbow"][seg]))
        r.extra["elbow_min"] = round(el, 1)
        if el < 110:
            sc -= 2.0; r.notes.append("coudes trop fléchis (ça devient un curl/press)")
        elif el < 135:
            sc -= 0.75; r.notes.append("coudes un peu fléchis en fin de mouvement")
        r.extra["arm_top"] = round(float(np.nanmin(m["arm"][seg])), 1)
        r.extra["arm_bottom"] = round(float(np.nanmax(m["arm"][seg])), 1)
        asym = float(np.nanmean(np.abs(m["arm_l"][seg] - m["arm_r"][seg])))
        r.extra["asym_arm"] = round(asym, 1)
        if asym > 15:
            sc -= 1.0; r.notes.append("bras asymétriques")
        tr = float(np.nanmax(m["torso"][seg]) - np.nanmin(m["torso"][seg]))
        r.extra["torso_sway"] = round(tr, 1)
        if tr > 15:
            sc -= 1.5; r.notes.append("élan du buste (triche)")
        if r.rom < 50:
            sc -= 1.5; r.notes.append("amplitude réduite")
        if r.t_ecc < 0.8:
            sc -= 1.0; r.notes.append("retour trop rapide (< 0,8 s)")
    r.score = round(max(sc, 1.0), 1)


# --- rendu -------------------------------------------------------------------
def rounded_rect(img, p1, p2, color, r=20, alpha=0.75):
    over = img.copy()
    x1, y1 = p1
    x2, y2 = p2
    cv2.rectangle(over, (x1 + r, y1), (x2 - r, y2), color, -1)
    cv2.rectangle(over, (x1, y1 + r), (x2, y2 - r), color, -1)
    for cx, cy in [(x1 + r, y1 + r), (x2 - r, y1 + r), (x1 + r, y2 - r), (x2 - r, y2 - r)]:
        cv2.circle(over, (cx, cy), r, color, -1)
    cv2.addWeighted(over, alpha, img, 1 - alpha, 0, img)


def text(img, s, org, scale=0.8, color=WHITE, th=2):
    cv2.putText(img, s, org, cv2.FONT_HERSHEY_SIMPLEX, scale, color, th, cv2.LINE_AA)


def strip_accents(s: str) -> str:
    import unicodedata
    return "".join(c for c in unicodedata.normalize("NFD", s) if unicodedata.category(c) != "Mn")


def render(video, out_path, frames, m, ex, reps, fps, size):
    cfg = EXERCISES[ex]
    w, h = size
    cap = cv2.VideoCapture(video)
    tmp = out_path + ".raw.mp4"
    vw = cv2.VideoWriter(tmp, cv2.VideoWriter_fourcc(*"mp4v"), fps, (w, h))
    sig = m[cfg["signal"]]
    trail: list[tuple[int, int]] = []
    rep_ends = [r.end for r in reps]
    panel_h = int(h * 0.25)
    for i, f in enumerate(frames):
        ok, img = cap.read()
        if not ok:
            break
        t = f.t
        done = sum(1 for e in rep_ends if e <= t)
        cur = next((r for r in reps if r.start <= t <= r.end), None)
        # phase
        phase = 3
        if cur:
            if t < cur.turn - 0.15:
                phase = 0
            elif t <= cur.turn + 0.15:
                phase = 1
            else:
                phase = 2
        if f.ok:
            P = f.px
            for a, b in BONES:
                if P[a, 2] > 0.4 and P[b, 2] > 0.4:
                    cv2.line(img, tuple(P[a, :2].astype(int)), tuple(P[b, :2].astype(int)),
                             WHITE, 3, cv2.LINE_AA)
            for j in (L_SH, R_SH, L_EL, R_EL, L_WR, R_WR, L_HIP, R_HIP, L_KN, R_KN, L_AN, R_AN):
                if P[j, 2] > 0.4:
                    cv2.circle(img, tuple(P[j, :2].astype(int)), 7, WHITE, -1, cv2.LINE_AA)
            key = R_KN if ex == "squat" else R_WR
            kp = tuple(P[key, :2].astype(int))
            trail.append(kp)
            trail = trail[-45:]
            for k in range(1, len(trail)):
                cv2.line(img, trail[k - 1], trail[k], GREEN, 4, cv2.LINE_AA)
            cv2.circle(img, kp, 12, GREEN, 3, cv2.LINE_AA)
            # bulle d'angle
            v = sig[i]
            if not np.isnan(v):
                anchor = P[L_KN if ex == "squat" else L_SH, :2].astype(int)
                x, y = int(anchor[0]) - 170, int(anchor[1]) - 40
                x, y = max(x, 10), max(y, 120)
                rounded_rect(img, (x, y), (x + 130, y + 56), DARK, 26, 0.8)
                text(img, f"{v:.0f} deg", (x + 14, y + 38), 0.85, WHITE, 2)
            sp = m["hand_speed"][i]
            if not np.isnan(sp) and ex != "squat":
                x, y = kp[0] + 25, kp[1] - 30
                x = min(x, w - 200)
                rounded_rect(img, (x, y), (x + 185, y + 52), DARK, 24, 0.8)
                text(img, f"{sp:.2f} m/s", (x + 18, y + 35), 0.8, WHITE, 2)
        # barre du haut
        rounded_rect(img, (10, 10), (w - 10, 100), DARK, 30, 0.7)
        cv2.ellipse(img, (55, 55), (28, 28), -90, 0, 360 * min(done / max(len(reps), 1), 1),
                    GREEN, 6, cv2.LINE_AA)
        text(img, strip_accents(cfg["name"]).replace("→", "->")[:34], (100, 48), 0.75, WHITE, 2)
        text(img, f"{int(t // 60)}:{int(t % 60):02d}", (100, 85), 0.6, (200, 200, 200), 1)
        score = (cur or (reps[done - 1] if done else None))
        if score:
            text(img, f"{score.score:.0f}/10", (w - 150, 70), 1.3,
                 GREEN if score.score >= 7 else ORANGE, 3)
        text(img, f"Rep {done}/{len(reps)}", (w - 170, 92), 0.5, WHITE, 1)
        # panneau bas
        y0 = h - panel_h
        rounded_rect(img, (10, y0), (w - 10, h - 10), DARK, 30, 0.72)
        tw = (w - 40) // 4
        for k, name in enumerate(cfg["phases"]):
            x = 20 + k * tw
            if k == phase:
                rounded_rect(img, (x, y0 + 12), (x + tw - 6, y0 + 52), (90, 90, 90), 12, 0.9)
            text(img, strip_accents(name), (x + 12, y0 + 40), 0.6,
                 WHITE if k == phase else (170, 170, 170), 2 if k == phase else 1)
        cx, cy, rr = 95, y0 + 135, 62
        cv2.circle(img, (cx, cy), rr, (60, 60, 60), 10, cv2.LINE_AA)
        v = sig[i]
        if not np.isnan(v):
            cv2.ellipse(img, (cx, cy), (rr, rr), -90, 0, 360 * min(v / 180, 1), GREEN, 10, cv2.LINE_AA)
            text(img, f"{v:.0f}", (cx - 30, cy + 12), 1.1, WHITE, 3)
        text(img, strip_accents(cfg["gauge_label"]), (cx - 50, cy + 95), 0.5, (200, 200, 200), 1)
        cols = [("Vitesse mains", f"{m['hand_speed'][i]:.2f} m/s"),
                ("Coude", f"{m['elbow'][i]:.0f} deg"),
                ("Buste", f"{m['torso'][i]:.0f} deg"),
                ("Hanche" if ex == "squat" else "Tps rep",
                 f"{m['hip'][i]:.0f} deg" if ex == "squat" else
                 (f"{(cur.end - cur.start):.1f} s" if cur else "-"))]
        for k, (lab, val) in enumerate(cols):
            x = 200 + (k % 2) * ((w - 220) // 2)
            y = y0 + 90 + (k // 2) * 75
            text(img, lab, (x, y), 0.5, (190, 190, 190), 1)
            text(img, val.replace("nan", "-"), (x, y + 35), 0.9, WHITE, 2)
        # courbe
        gx0, gx1 = 25, w - 60
        gy0, gy1 = h - 85, h - 25
        lo = max(0, i - int(fps * 6))
        seg = sig[lo: i + 1]
        if len(seg) > 1:
            pts = []
            for k, v2 in enumerate(seg):
                if np.isnan(v2):
                    continue
                x = gx0 + int((gx1 - gx0) * k / max(fps * 6, 1))
                y = gy1 - int((gy1 - gy0) * min(max(v2, 0), 180) / 180)
                pts.append((x, y))
            if len(pts) > 1:
                cv2.polylines(img, [np.array(pts)], False, GREEN, 3, cv2.LINE_AA)
                cv2.circle(img, pts[-1], 7, GREEN, -1)
                cv2.circle(img, pts[-1], 7, WHITE, 2)
        for lab, frac in (("180", 0), ("90", 0.5), ("0", 1)):
            y = gy0 + int((gy1 - gy0) * frac)
            cv2.line(img, (gx0, y), (gx1, y), (90, 90, 90), 1)
            text(img, lab, (gx1 + 5, y + 5), 0.4, (170, 170, 170), 1)
        vw.write(img)
    vw.release()
    cap.release()
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", tmp, "-c:v", "libx264",
                    "-preset", "veryfast", "-crf", "23", "-pix_fmt", "yuv420p",
                    "-movflags", "+faststart", out_path], check=True)
    os.remove(tmp)


# --- programme principal -----------------------------------------------------
def analyze(src: str, model: str, exercise: str, out_dir: str) -> dict:
    os.makedirs(out_dir, exist_ok=True)
    base = os.path.splitext(os.path.basename(src))[0]
    with tempfile.TemporaryDirectory() as td:
        norm = os.path.join(td, "norm.mp4")
        normalize_video(src, norm)
        frames, fps, size = extract(norm, model)
        m = metrics(frames, fps)
        ex = guess_exercise(m, fps) if exercise == "auto" else exercise
        cfg = EXERCISES[ex]
        sig = smooth(m[cfg["signal"]], 7)
        m[cfg["signal"]] = sig
        min_rom = 35 if ex == "squat" else 30
        raw = clean_reps(detect_reps(sig, fps, cfg["top_is_high"], min_rom), fps, len(sig))
        reps: list[Rep] = []
        for k, (a, b, c) in enumerate(raw, 1):
            seg = slice(a, c + 1)
            r = Rep(idx=k, start=frames[a].t, turn=frames[b].t, end=frames[c].t,
                    rom=round(abs(sig[a] - sig[b]), 1), extreme=round(float(sig[b]), 1),
                    t_ecc=round(frames[b].t - frames[a].t, 2),
                    t_con=round(frames[c].t - frames[b].t, 2),
                    peak_speed=round(float(np.nanmax(m["hand_speed"][seg])), 2))
            if not cfg["top_is_high"]:
                # fly : la phase « aller » est la concentrique
                r.t_ecc, r.t_con = r.t_con, r.t_ecc
            score_rep(ex, r, m, a, b, c, fps)
            reps.append(r)
        out_video = os.path.join(out_dir, f"{base}_analyse.mp4")
        render(norm, out_video, frames, m, ex, reps, fps, size)
    detected = sum(f.ok for f in frames) / max(len(frames), 1)
    summary = {
        "video": os.path.basename(src),
        "exercise": ex,
        "exercise_name": cfg["name"],
        "duration_s": round(frames[-1].t, 1) if frames else 0,
        "pose_detection_rate": round(detected, 3),
        "reps": len(reps),
        "set_time_s": round(reps[-1].end - reps[0].start, 1) if reps else 0,
        "avg_score": round(float(np.mean([r.score for r in reps])), 1) if reps else None,
        "avg_rom_deg": round(float(np.mean([r.rom for r in reps])), 1) if reps else None,
        "avg_rep_time_s": round(float(np.mean([r.end - r.start for r in reps])), 2) if reps else None,
        "stance_ratio_median": round(float(np.nanmedian(m["stance"])), 2),
        "rep_details": [asdict(r) for r in reps],
        "annotated_video": out_video,
    }
    with open(os.path.join(out_dir, f"{base}_analyse.json"), "w") as fh:
        json.dump(summary, fh, ensure_ascii=False, indent=2, default=float)
    return summary


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("videos", nargs="+")
    ap.add_argument("--model", required=True)
    ap.add_argument("--exercise", default="auto", choices=["auto", *EXERCISES])
    ap.add_argument("--out", default="form_coach_out")
    a = ap.parse_args(argv)
    for v in a.videos:
        s = analyze(v, a.model, a.exercise, a.out)
        print(json.dumps({k: v for k, v in s.items() if k != "rep_details"}, ensure_ascii=False))
        for r in s["rep_details"]:
            print(f"  rep {r['idx']}: {r['start']:.1f}-{r['end']:.1f}s ROM {r['rom']}° "
                  f"ext {r['extreme']}° excentrique {r["t_ecc"]}s concentrique {r["t_con"]}s "
                  f"note {r['score']} {r['extra']} {'; '.join(r['notes'])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
