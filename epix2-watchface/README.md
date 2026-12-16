# Epix Pulse — cadran Connect IQ pour Garmin Epix 2

Cadran AMOLED pensé pour l'Epix 2 (416 px) et compatible Epix Pro 42/47/51 mm (mise à l'échelle automatique).

![Aperçu](preview/apercu.png)

## Ce qu'il affiche

| Zone | Donnée |
|---|---|
| Centre | Heure XXL (heures blanches, minutes en couleur d'accent) + secondes |
| Arc gauche | Progression des pas vers l'objectif du jour (vert quand atteint) |
| Arc droit | Body Battery (vert > 50, jaune > 25, rouge sinon) |
| Haut | Point connexion téléphone + nombre de notifications, date |
| Ligne du bas | Fréquence cardiaque, calories, température météo (°C/°F selon la montre) |
| Bas | Batterie de la montre |

**Mode Always-On** : heure réduite en gris, sans arcs, décalée chaque minute — respecte la règle anti‑marquage AMOLED de Garmin (< 10 % de pixels allumés) et économise la batterie.

**Réglages** (app Connect IQ sur le téléphone) : couleur d'accent (cyan, orange, vert lime, rouge, jaune, violet) et affichage des secondes. Le format 12 h / 24 h suit celui de la montre.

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
monkeyc -d epix2 -f monkey.jungle -o EpixPulse.prg -y /chemin/developer_key.der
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
