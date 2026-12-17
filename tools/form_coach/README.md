# Form Coach — analyse vidéo d'une série de musculation

Outil autonome (indépendant du serveur MCP) qui reproduit le principe des apps
de coaching par caméra : squelette superposé, angles articulaires, vitesse des
mains, comptage des répétitions, découpage en phases et note /10 par rep.

## Installation

```bash
pip install -r tools/form_coach/requirements.txt
# Linux sans écran : MediaPipe a besoin de libEGL / libGLES
sudo apt-get install -y libegl1 libgles2 ffmpeg
curl -LO https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_full/float16/latest/pose_landmarker_full.task
```

## Utilisation

```bash
python tools/form_coach/analyze.py ma_serie.mp4 --model pose_landmarker_full.task --out resultats/
```

`--exercise auto|squat|cable_fly` (auto par défaut : l'exercice est deviné
d'après le signal qui donne les répétitions les plus régulières).

Sorties, par vidéo :

* `<nom>_analyse.mp4` — vidéo annotée (squelette, bulle d'angle, vitesse,
  onglets de phase, jauge, métriques, courbe des 6 dernières secondes) ;
* `<nom>_analyse.json` — résumé de la série et détail rep par rep.

## Métriques

| Métrique | Calcul |
|---|---|
| Angle genou / hanche / coude | angle 3D entre les points « world » MediaPipe (mètres) |
| Angle bras | angle hanche–épaule–coude (0° = bras le long du corps) |
| Buste | inclinaison épaules→hanches par rapport à la verticale |
| Vitesse mains | vitesse 3D des poignets relative au bassin, lissée (m/s) |
| Ratio genoux/chevilles | écart des genoux / écart des chevilles au point bas (< 0,95 ⇒ valgus) |

## Limites

Estimation monoculaire : les valeurs absolues dépendent de l'angle de caméra
(une caméra posée au sol, de face, voit mal l'inclinaison avant du buste).
Elles sont fiables pour comparer les reps entre elles et d'une séance à
l'autre, filmées au même endroit.
