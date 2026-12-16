# Epix Pastel — cadran Connect IQ pour Garmin Epix 2

Cadran AMOLED en 4 quadrants pastel pour l'Epix 2 (416 px), compatible Epix Pro 42/47/51 mm (mise à l'échelle automatique).

![Aperçu](preview/apercu.png)

## Ce qu'il affiche

| Zone | Donnée | Couleur selon la valeur |
|---|---|---|
| Arc haut-gauche | Fréquence cardiaque | rouge clair au repos → rouge foncé vif quand elle monte (50 → 170 bpm) |
| Arc haut-droite | Body Battery | vert (100) → jaune → orange → rouge (0) |
| Arc bas-gauche | Calories actives | pêche pâle → orange vif à l'objectif |
| Arc bas-droite | Pas | blanc à 0 pas → bleu à l'objectif du jour |
| Haut | Batterie de la montre | vert → jaune → orange → rouge |
| Centre | Heure empilée (heures / minutes) + date | crème |

Les couleurs sont **interpolées en continu** (pas de saut brusque). La partie non remplie de chaque arc reprend la même teinte, très assombrie.

**Calories actives** : Connect IQ ne donne que les calories totales ; le cadran retire le métabolisme de base écoulé depuis minuit (formule Mifflin‑St Jeor, à partir de ton profil Garmin : poids, taille, âge, sexe). L'objectif se règle dans l'app Connect IQ (500 kcal par défaut).

**Mode Always-On** : heure seule en gris, décalée chaque minute (anti‑marquage AMOLED, < 10 % de pixels allumés).

## Personnaliser

Tout est en haut de `source/EpixFaceView.mc` :
- `GRAD_HR`, `GRAD_BB`, `GRAD_STEPS`, `GRAD_CAL`, `GRAD_BATT` : paliers `[valeur, couleur, …]` des dégradés.
- `HR_MIN` / `HR_MAX` : plage de l'arc de fréquence cardiaque.
- `TIME_LINE_SPACING` : écart entre heures et minutes (à ajuster si elles se chevauchent dans le simulateur).

## Compiler et installer

1. Installer **VS Code** + l'extension **Monkey C** de Garmin, puis le **Connect IQ SDK Manager** (https://developer.garmin.com/connect-iq/sdk/). Dans le SDK Manager, télécharger le dernier SDK et le device **Epix (Gen 2)**.
2. Générer une clé développeur : palette de commandes VS Code → `Monkey C: Generate a Developer Key`.
3. Ouvrir ce dossier `epix2-watchface/` dans VS Code.
4. Tester dans le simulateur : `Monkey C: Run` → choisir `epix2`.
5. Compiler pour la montre : `Monkey C: Build for Device` → `epix2` → produit un fichier `.prg`.
6. Brancher la montre en USB et copier le `.prg` dans `GARMIN/APPS/` (sur Mac, utiliser *OpenMTP* ou *Android File Transfer*).
7. Débrancher : le cadran apparaît dans **Cadrans de montre** sur l'Epix.

En ligne de commande (SDK dans le PATH) :

```bash
monkeyc -d epix2 -f monkey.jungle -o EpixPastel.prg -y /chemin/developer_key.der
```

## Structure

```
manifest.xml              appareils ciblés, permission SensorHistory (Body Battery)
monkey.jungle
source/EpixFaceApp.mc     point d'entrée
source/EpixFaceView.mc    tout le dessin du cadran
resources/                chaînes, icône, réglages utilisateur
preview/                  maquette HTML + aperçu PNG (non embarqués dans le .prg)
```
