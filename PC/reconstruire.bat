@echo off
rem Glissez le .zip ou le dossier Photos_JPEG sur ce fichier pour lancer la reconstruction 3D.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0reconstruire.ps1" -Photos "%~1" -Qualite normal
pause
