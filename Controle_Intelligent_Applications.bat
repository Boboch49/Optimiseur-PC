@echo off
chcp 65001 >nul
setlocal EnableExtensions
title Contrôle intelligent des applications - Optimiseur PC (Cédric Boboch)

:: --- Droits administrateur nécessaires : relance automatique si besoin
net session >nul 2>&1
if %errorlevel% neq 0 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)

set "CLE=HKLM\SYSTEM\CurrentControlSet\Control\CI\Policy"
set "VAL=VerifiedAndReputablePolicyState"

:menu
cls
echo ==================================================================
echo   Contrôle intelligent des applications (Smart App Control)
echo   Optimiseur PC - créé par Cédric Boboch
echo ==================================================================
echo.
set "ETAT=inconnu"
for /f "tokens=3" %%a in ('reg query "%CLE%" /v %VAL% 2^>nul ^| find "%VAL%"') do set "ETAT=%%a"
if "%ETAT%"=="0x0" echo   État actuel : DÉSACTIVÉ
if "%ETAT%"=="0x1" echo   État actuel : ACTIVÉ
if "%ETAT%"=="0x2" echo   État actuel : en évaluation (Windows décide tout seul)
if "%ETAT%"=="inconnu" echo   État actuel : non disponible sur ce PC (Windows 10 ou ancienne version)
echo.
echo   Cette protection de Windows 11 bloque les programmes non signés,
echo   comme l'Optimiseur PC. La désactiver permet de le lancer, mais
echo   Windows bloquera aussi moins de logiciels dangereux.
echo   Microsoft Defender (l'antivirus) reste actif dans tous les cas.
echo.
echo   1. Désactiver le Contrôle intelligent des applications
echo   2. Réactiver (ouvre Sécurité Windows)
echo   3. Quitter
echo.
set "CHOIX="
set /p "CHOIX=  Ton choix (1, 2 ou 3) : "
if "%CHOIX%"=="1" goto desactiver
if "%CHOIX%"=="2" goto reactiver
if "%CHOIX%"=="3" exit /b 0
goto menu

:desactiver
if "%ETAT%"=="inconnu" (
  echo.
  echo   Cette protection n'existe pas sur ce PC : rien à faire.
  echo   Si l'Optimiseur est bloqué par un écran bleu « Windows a protégé votre ordinateur »,
  echo   clique sur « Informations complémentaires » puis « Exécuter quand même ».
  echo.
  pause
  goto menu
)
if "%ETAT%"=="0x0" (
  echo.
  echo   La protection est déjà désactivée.
  echo.
  pause
  goto menu
)
echo.
echo   Le propriétaire de ce PC est-il d'accord pour désactiver cette protection ?
set "OK="
set /p "OK=  Confirmer la désactivation (O/N) : "
if /i not "%OK%"=="O" goto menu

:: Sauvegarde de l'ancien état à côté du fichier
reg export "%CLE%" "%~dp0Sauvegarde_ControleIntelligent_%COMPUTERNAME%.reg" /y >nul 2>&1

reg add "%CLE%" /v %VAL% /t REG_DWORD /d 0 /f >nul
if errorlevel 1 (
  echo.
  echo   ÉCHEC : Windows a refusé la modification.
  echo   Fais-le à la main : Sécurité Windows ^> Contrôle des applications et du navigateur
  echo   ^> Paramètres du contrôle intelligent des applications ^> Désactivé.
  echo.
  pause
  goto menu
)

:: Application immédiate de la nouvelle règle (Windows 11 22H2 et plus), sinon au redémarrage
where citool.exe >nul 2>&1
if %errorlevel%==0 (
  citool.exe --refresh >nul 2>&1
  echo.
  echo   Fait : le Contrôle intelligent des applications est désactivé.
  echo   Tu peux lancer l'Optimiseur PC. Si Windows le bloque encore, redémarre le PC.
) else (
  echo.
  echo   Fait. REDÉMARRE le PC pour que ce soit pris en compte.
)
echo.
echo   Une sauvegarde de l'ancien réglage a été créée à côté de ce fichier.
echo.
pause
goto menu

:reactiver
echo.
echo   La fenêtre Sécurité Windows va s'ouvrir :
echo   Contrôle des applications et du navigateur ^> Paramètres du contrôle
echo   intelligent des applications ^> choisis « Activé ».
echo   (Si l'interrupteur est grisé, installe les dernières mises à jour Windows.)
echo.
start "" "windowsdefender://appbrowser"
pause
goto menu
