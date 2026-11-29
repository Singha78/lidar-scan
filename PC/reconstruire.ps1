<#
  Reconstruction 3D haute précision sur PC à partir des photos JPEG de l'app LiDAR Scan.
  Chaîne gratuite COLMAP (calibration + positions des photos) + OpenMVS (nuage dense, maillage, texture).
  Fonctionne SANS carte NVIDIA (calcul sur le processeur).

  Utilisation :
    - glissez le .zip (ou le dossier) Photos_JPEG sur reconstruire.bat
    - ou : powershell -ExecutionPolicy Bypass -File reconstruire.ps1 -Photos "C:\...\Photos_JPEG.zip" -Qualite normal

  Qualité :
    rapide  : ~10-30 min  (aperçu)
    normal  : ~30-90 min  (recommandé)
    max     : plusieurs heures (pleine résolution)
#>
param(
    [string]$Photos,
    [string]$Sortie,
    [ValidateSet('rapide', 'normal', 'max')]
    [string]$Qualite = 'normal'
)

$ErrorActionPreference = 'Stop'
$outils = Join-Path $PSScriptRoot 'outils'

function Write-Step([string]$text) {
    Write-Host ''
    Write-Host ('=== ' + (Get-Date -Format 'HH:mm:ss') + ' · ' + $text) -ForegroundColor Cyan
}

function Stop-WithMessage([string]$text) {
    Write-Host ''
    Write-Host $text -ForegroundColor Red
    exit 1
}

function Find-Tool([string]$folder, [string[]]$names) {
    if (-not (Test-Path $folder)) { return $null }
    foreach ($n in $names) {
        $hit = Get-ChildItem -Path $folder -Recurse -Filter $n -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}

function Invoke-Tool([string]$exe, [string[]]$arguments, [string]$label) {
    Write-Host ('> ' + (Split-Path $exe -Leaf) + ' ' + ($arguments -join ' ')) -ForegroundColor DarkGray
    & $exe @arguments
    if ($LASTEXITCODE -ne 0) { Stop-WithMessage ("Échec de l'étape : " + $label + " (code " + $LASTEXITCODE + ").") }
}

# Choisit, parmi plusieurs noms d'option possibles (selon la version de COLMAP), celui qui existe.
function Select-Option([string]$help, [string[]]$candidates) {
    foreach ($c in $candidates) { if ($help -match [regex]::Escape('--' + $c)) { return $c } }
    return $null
}

# ---------------------------------------------------------------- Outils
$colmap = Find-Tool (Join-Path $outils 'colmap') @('COLMAP.bat', 'colmap.bat', 'colmap.exe')
$mvsDir = Join-Path $outils 'openmvs'
$interface = Find-Tool $mvsDir @('InterfaceCOLMAP.exe')

if (-not $colmap -or -not $interface) {
    Write-Host "Outils manquants. Installation (une seule fois) :" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "1. COLMAP : https://github.com/colmap/colmap/releases"
    Write-Host "   Téléchargez l'archive Windows SANS CUDA (nom contenant 'windows-nocuda')"
    Write-Host ("   et extrayez-la dans : " + (Join-Path $outils 'colmap'))
    Write-Host ""
    Write-Host "2. OpenMVS : https://github.com/cdcseacave/openMVS/releases"
    Write-Host "   Téléchargez l'archive Windows x64 (7-Zip peut être nécessaire pour l'ouvrir)"
    Write-Host ("   et extrayez-la dans : " + $mvsDir)
    Write-Host ""
    Write-Host "Puis relancez ce script."
    exit 1
}
$mvsBin = Split-Path $interface -Parent
$densify = Join-Path $mvsBin 'DensifyPointCloud.exe'
$reconstruct = Join-Path $mvsBin 'ReconstructMesh.exe'
$refine = Join-Path $mvsBin 'RefineMesh.exe'
$texture = Join-Path $mvsBin 'TextureMesh.exe'
foreach ($t in @($densify, $reconstruct, $texture)) {
    if (-not (Test-Path $t)) { Stop-WithMessage ("Outil OpenMVS introuvable : " + $t) }
}

# ---------------------------------------------------------------- Photos
if (-not $Photos) {
    $Photos = Read-Host "Chemin du dossier ou du .zip de photos JPEG"
}
$Photos = $Photos.Trim('"')
if (-not (Test-Path $Photos)) { Stop-WithMessage ("Introuvable : " + $Photos) }

$item = Get-Item $Photos
if (-not $Sortie) {
    $base = if ($item.PSIsContainer) { $item.FullName } else { Join-Path $item.DirectoryName $item.BaseName }
    $Sortie = $base + '_reconstruction'
}
New-Item -ItemType Directory -Force -Path $Sortie | Out-Null
$images = Join-Path $Sortie 'images'

if ($item.PSIsContainer) {
    $source = $item.FullName
} else {
    Write-Step "Décompression des photos"
    $tmp = Join-Path $Sortie 'zip'
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    Expand-Archive -Path $item.FullName -DestinationPath $tmp
    $source = $tmp
}
if (-not (Test-Path $images)) {
    New-Item -ItemType Directory -Force -Path $images | Out-Null
    Get-ChildItem -Path $source -Recurse -File | Where-Object { $_.Extension -match '^\.(jpe?g|png)$' } |
        ForEach-Object { Copy-Item $_.FullName -Destination $images }
}
$count = (Get-ChildItem $images -File).Count
if ($count -lt 20) { Stop-WithMessage ("Seulement " + $count + " photos JPEG trouvées : il en faut au moins 20 (idéalement 80 à 200).") }
Write-Host ($count.ToString() + " photos · qualité : " + $Qualite + " · dossier : " + $Sortie) -ForegroundColor Green

switch ($Qualite) {
    'rapide' { $maxSize = 2000; $level = 2; $doRefine = $false }
    'normal' { $maxSize = 3200; $level = 1; $doRefine = $true }
    'max'    { $maxSize = 0;    $level = 0; $doRefine = $true }
}

# ---------------------------------------------------------------- COLMAP
$db = Join-Path $Sortie 'database.db'
$sparse = Join-Path $Sortie 'sparse'
$dense = Join-Path $Sortie 'dense'

$ErrorActionPreference = 'Continue'
$helpExtract = (& $colmap feature_extractor -h 2>&1 | Out-String)
$helpMatch = (& $colmap exhaustive_matcher -h 2>&1 | Out-String)
$ErrorActionPreference = 'Stop'
$gpuExtract = Select-Option $helpExtract @('FeatureExtraction.use_gpu', 'SiftExtraction.use_gpu')
$gpuMatch = Select-Option $helpMatch @('FeatureMatching.use_gpu', 'SiftMatching.use_gpu')
$maxImg = Select-Option $helpExtract @('FeatureExtraction.max_image_size', 'SiftExtraction.max_image_size')

if (-not (Test-Path $db)) {
    Write-Step "1/7 Détection des points caractéristiques (COLMAP)"
    $args1 = @('feature_extractor', '--database_path', $db, '--image_path', $images,
               '--ImageReader.single_camera', '1', '--ImageReader.camera_model', 'OPENCV')
    if ($gpuExtract) { $args1 += @("--$gpuExtract", '0') }
    if ($maxImg -and $maxSize -gt 0) { $args1 += @("--$maxImg", "$maxSize") }
    Invoke-Tool $colmap $args1 'extraction'

    Write-Step "2/7 Mise en correspondance des photos"
    $args2 = @('exhaustive_matcher', '--database_path', $db)
    if ($gpuMatch) { $args2 += @("--$gpuMatch", '0') }
    Invoke-Tool $colmap $args2 'correspondances'
}

if (-not (Test-Path (Join-Path $sparse '0'))) {
    Write-Step "3/7 Calcul des positions de l'appareil (structure from motion)"
    New-Item -ItemType Directory -Force -Path $sparse | Out-Null
    Invoke-Tool $colmap @('mapper', '--database_path', $db, '--image_path', $images, '--output_path', $sparse) 'positions'
}
# Plusieurs modèles possibles : on garde le plus complet
$best = Get-ChildItem $sparse -Directory | Sort-Object {
    $f = Join-Path $_.FullName 'images.bin'; if (Test-Path $f) { (Get-Item $f).Length } else { 0 }
} -Descending | Select-Object -First 1
if (-not $best) { Stop-WithMessage "COLMAP n'a pas pu positionner les photos (texture insuffisante, flou ou trop peu de recouvrement)." }

if (-not (Test-Path (Join-Path $dense 'images'))) {
    Write-Step "4/7 Correction de la distorsion de l'objectif"
    $args4 = @('image_undistorter', '--image_path', $images, '--input_path', $best.FullName,
               '--output_path', $dense, '--output_type', 'COLMAP')
    if ($maxSize -gt 0) { $args4 += @('--max_image_size', "$maxSize") }
    Invoke-Tool $colmap $args4 'correction'
}

# ---------------------------------------------------------------- OpenMVS
Push-Location $dense
try {
    Write-Step "5/7 Import dans OpenMVS puis nuage de points dense (le plus long)"
    Invoke-Tool $interface @('-i', '.', '-o', 'scene.mvs', '--image-folder', 'images', '-w', '.') 'import OpenMVS'
    Invoke-Tool $densify @('scene.mvs', '-o', 'scene_dense.mvs', '--resolution-level', "$level", '-w', '.') 'nuage dense'

    Write-Step "6/7 Maillage"
    Invoke-Tool $reconstruct @('scene_dense.mvs', '-o', 'scene_mesh.mvs', '-w', '.') 'maillage'
    $meshScene = 'scene_mesh.mvs'
    if ($doRefine -and (Test-Path $refine)) {
        Invoke-Tool $refine @('scene_mesh.mvs', '-o', 'scene_refine.mvs', '--resolution-level', "$level", '-w', '.') 'affinage'
        $meshScene = 'scene_refine.mvs'
    }

    Write-Step "7/7 Texture et export OBJ"
    Invoke-Tool $texture @($meshScene, '-o', 'scene_texture.mvs', '--export-type', 'obj', '-w', '.') 'texture'
}
finally {
    Pop-Location
}

# ---------------------------------------------------------------- Résultat
$result = Join-Path $Sortie 'resultat'
New-Item -ItemType Directory -Force -Path $result | Out-Null
Get-ChildItem $dense -File | Where-Object { $_.Name -like 'scene_texture*' -or $_.Name -like 'scene_*.ply' } |
    ForEach-Object { Copy-Item $_.FullName -Destination $result -Force }

Write-Host ''
Write-Host "Terminé ! Résultat dans : $result" -ForegroundColor Green
Write-Host "IMPORTANT : l'échelle de ce modèle est arbitraire." -ForegroundColor Yellow
Write-Host "Ouvrez scene_texture.obj (avec ses images) ou le .ply dans PC\visionneuse.html,"
Write-Host "outil Échelle : cliquez T1 puis T2 de la mire et saisissez 150 (mm), puis 'Exporter STL (mm)'."
Start-Process explorer.exe $result
