# LiDAR Scan – application iOS de relevé de pièces

Application iPhone (SwiftUI + Apple RoomPlan + ARKit) qui utilise le capteur **LiDAR** pour scanner une pièce, puis exporte vers le PC un **modèle 3D** et un **plan coté**.

## Ce que fait l'application

**Trois modes de scan :**

| Mode | Technologie | Résultat | Précision typique |
|---|---|---|---|
| **Scanner une pièce** | Apple RoomPlan | Murs, portes, fenêtres, ouvertures et mobilier, avec toutes les cotes | 1 à 3 cm |
| **Scanner un maillage 3D** | ARKit Scene Reconstruction | Maillage brut de tout l'environnement | 2 à 5 cm |
| **Scanner un objet (haute précision)** | Apple Object Capture (photogrammétrie + LiDAR pour l'échelle) | Pièce mécanique / objet : STL et OBJ en **mm**, USDZ texturé | ~1 mm sur iPhone, mieux sur PC |

## Scan d'objet haute précision (pièce automobile, mécanique…)

1. **Préparez** : matifiez la pièce (spray de scan AESUB, ou talc), lumière douce et forte, support mat et texturé.
   Imprimez [PC/mire_echelle.html](PC/mire_echelle.html) **à 100 %** et posez-la à côté de l'objet.
2. **Scannez** dans l'app (« Scanner un objet ») : 3 passes (basse ≈ 15°, moyenne ≈ 45°, plongeante ≈ 70°),
   puis retournez l'objet si le dessous compte. Visez 100 à 200 photos. L'app guide en direct (trop près, trop vite…).
3. **Résultat iPhone** : `modele_mm.stl` (Z vers le haut, pour Fusion 360 / FreeCAD / impression 3D),
   `modele_mm.obj`, `modele.usdz` texturé. À l'échelle réelle grâce au LiDAR.
4. **Plus précis sur PC** : dans la fiche du scan, « Préparer les photos JPEG pour le PC », téléchargez
   `Photos_JPEG` (Wi-Fi), puis **glissez le .zip sur [PC/reconstruire.bat](PC/reconstruire.bat)**.
   Le script enchaîne COLMAP + OpenMVS (gratuits, **fonctionnent sans carte NVIDIA**). Au premier lancement,
   il indique où télécharger et extraire ces deux outils (dossier `PC/outils/`).
5. **Coter** dans [PC/visionneuse.html](PC/visionneuse.html) :
   - **Échelle** : cliquez les centres de T1 et T2 de la mire, saisissez 150 → le modèle PC est remis à l'échelle exacte ;
   - **Distance** (avec ΔX/ΔY/ΔZ) et **Diamètre** (3 points sur le bord d'un trou ou d'un cylindre) ;
   - **Exporter STL (mm)** pour la CAO.

> Vérifiez toujours une cote connue au pied à coulisse : c'est elle qui donne la précision réelle obtenue.

**Fichiers produits pour chaque pièce** (dossier `Scans/<date>_<nom>/`) :

| Fichier | Contenu | Ouvrir avec (PC) |
|---|---|---|
| `rapport.html` | Plan coté + tableaux des cotes (surface, hauteur, murs, portes, fenêtres, allèges, mobilier) | N'importe quel navigateur |
| `plan_cote.dxf` | Plan 2D coté, **en millimètres**, calques MURS / PORTES / FENETRES / COTES… | AutoCAD, LibreCAD, FreeCAD, DraftSight, SketchUp Pro |
| `plan_cote.svg` | Plan coté vectoriel | Navigateur, Inkscape, Illustrator |
| `modele_3d.obj` + `.mtl` | Modèle 3D en mètres, avec couleurs (murs, portes, fenêtres, sol, mobilier) | Blender, SketchUp, Fusion 360, Visionneuse 3D Windows |
| `modele_3d.dxf` | Modèle 3D (faces 3D) en mm, Z vers le haut | AutoCAD, BricsCAD |
| `modele_3d.usdz` | Modèle 3D natif Apple | Blender, aperçu AR sur iPhone |
| `cotes.csv` | Toutes les cotes en tableau | Excel (séparateur `;`) |
| `cotes.json`, `roomplan_brut.json` | Données brutes | Scripts, développement |
| `maillage_brut.obj` | Maillage LiDAR capturé pendant le scan (si disponible) | Blender, MeshLab, CloudCompare |

**Transfert vers le PC (3 façons) :**
1. **Wi-Fi (le plus simple)** : activez « Partage Wi-Fi vers le PC » dans l'app, puis ouvrez l'adresse affichée (ex. `http://192.168.1.23:8080`) dans le navigateur du PC → bouton « Tout télécharger (.zip) ».
2. **Câble USB** : app *Appareils Apple* (ou iTunes) sur le PC → votre iPhone → *Fichiers* → *LiDAR Scan*.
3. **Partage** : bouton « Partager tout le dossier (.zip) » → OneDrive, Google Drive, e-mail…

## Appareils compatibles

iPhone avec LiDAR : **12 Pro / 12 Pro Max, 13 Pro, 14 Pro, 15 Pro, 16 Pro, 17 Pro** (et Max), ou iPad Pro 2020+. **iOS 17 minimum.**

---

## Installation

Un PC Windows ne peut pas compiler une app iOS (il faut macOS + Xcode). On utilise donc **GitHub Actions**, qui compile gratuitement l'app sur un Mac dans le cloud et produit un fichier `.ipa` **non signé**. Sideloadly le signe ensuite avec votre Apple ID.

### Étape 1 – Compiler le fichier .ipa avec GitHub (gratuit)

1. Créez un compte sur [github.com](https://github.com) si besoin.
2. Créez un **nouveau dépôt** (bouton *New*), par exemple `lidar-scan`. Il peut être **public** (minutes de compilation macOS illimitées) ou privé (quota gratuit limité).
3. Envoyez le contenu de ce dossier dans le dépôt :
   - **Sans ligne de commande** : sur la page du dépôt, *Add file → Upload files*, glissez **tout le contenu** du dossier `LiDAR` (y compris le dossier caché `.github` – sous Windows, activez l'affichage des éléments masqués), puis *Commit changes*.
   - **Avec git** (dans PowerShell, depuis ce dossier) :
     ```powershell
     git init; git add .; git commit -m "LiDAR Scan"; git branch -M main
     git remote add origin https://github.com/VOTRE_COMPTE/lidar-scan.git
     git push -u origin main
     ```
4. Onglet **Actions** du dépôt → le workflow *Build IPA* démarre tout seul (sinon : *Run workflow*). Durée : ~5 à 10 min.
5. Quand il est vert ✅, cliquez dessus → section *Artifacts* → téléchargez **LiDARScan-ipa** (un .zip) → extrayez **LiDARScan.ipa**.

> Si le workflow est rouge ❌, téléchargez l'artefact `xcodebuild-log` (ou ouvrez l'étape « Compiler ») et envoyez-moi les lignes `error:` : je corrigerai le code.

### Étape 2 – Installer avec Sideloadly

1. Installez **iTunes** et **iCloud** *version site Apple* (pas Microsoft Store) – ou l'app *Appareils Apple* – puis [Sideloadly](https://sideloadly.io).
2. Branchez l'iPhone en USB, déverrouillez-le, acceptez « Faire confiance à cet ordinateur ».
3. Dans Sideloadly : glissez `LiDARScan.ipa`, saisissez votre **Apple ID**, cliquez **Start**.
4. Sur l'iPhone :
   - *Réglages → Confidentialité et sécurité → **Mode développeur*** → activer (l'iPhone redémarre).
   - *Réglages → Général → **VPN et gestion de l'appareil*** → votre Apple ID → *Faire confiance*.
5. Lancez **LiDAR Scan**, autorisez la caméra et le réseau local (nécessaire pour le transfert Wi-Fi).

> Avec un Apple ID gratuit, l'app expire au bout de **7 jours** : relancez Sideloadly pour la réinstaller (vos scans sont conservés si vous ne supprimez pas l'app). Sideloadly peut le faire automatiquement en Wi-Fi (option *auto-refresh*).

---

## Utilisation

1. **Scanner une pièce** → balayez lentement chaque mur, le sol et le plafond, en passant devant les portes et fenêtres. Faites le tour complet.
2. Touchez **Terminer** → RoomPlan calcule le modèle (quelques secondes).
3. Donnez un nom → **Enregistrer et exporter**. Tous les fichiers sont générés.
4. Dans la fiche du scan : plan coté, cotes de chaque élément, aperçu 3D/AR, partage.

Conseils : bon éclairage, déplacements lents, évitez les miroirs et grandes baies vitrées. Précision typique RoomPlan : **1 à 3 cm** ; contrôlez au mètre les cotes critiques avant une commande.

### Lire les cotes

- Murs : `M1`, `M2`… avec leur longueur sur le plan (cote rouge) et leur hauteur dans le rapport.
- Portes : `P1 0,83×2,04` = largeur × hauteur.
- Fenêtres : `F1 1,20×1,35 (all. 0,90)` = largeur × hauteur, hauteur d'allège.
- DXF : unités **millimètres** (dans AutoCAD, tapez `UNITS` → millimètres si besoin).

---

## Structure du projet

```
project.yml                     Définition du projet Xcode (XcodeGen)
.github/workflows/build-ipa.yml Compilation automatique de l'.ipa
LiDARScan/
  App/        Point d'entrée
  Capture/    Écrans de scan (RoomPlan, maillage ARKit)
  Export/     Générateurs OBJ, DXF, SVG, CSV, rapport HTML
  Model/      Stockage des scans, modèles de données
  Server/     Serveur HTTP Wi-Fi
  Views/      Liste des scans et fiche détaillée
```

Sur un Mac, vous pouvez aussi l'ouvrir directement : `brew install xcodegen && xcodegen generate && open LiDARScan.xcodeproj`.
