@echo off
setlocal
set "AVERT="
cd /d "%~dp0"
title Construction de l'Optimiseur PC
if not exist "%~dp0Journaux" mkdir "%~dp0Journaux"
echo %time% debut> "%~dp0Journaux\etapes.txt"
set "FW=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319"
if not exist "%FW%\csc.exe" set "FW=%WINDIR%\Microsoft.NET\Framework\v4.0.30319"
if not exist "%FW%\csc.exe" (
  echo Compilateur C# introuvable : installe .NET Framework 4.8.
  if not defined OPC_AUTO pause
  exit /b 1
)
set "WPF=/r:"%FW%\WPF\PresentationFramework.dll" /r:"%FW%\WPF\PresentationCore.dll" /r:"%FW%\WPF\WindowsBase.dll" /r:"%FW%\System.Xaml.dll""
set "VERSION=1.9.4.2"
set "DIST=%~dp0Distribution\OptimiseurPC_v%VERSION%"

echo %time% [0/4]>> "%~dp0Journaux\etapes.txt"
echo [0/4] Verification du script Moteur.ps1...
powershell -NoProfile -Command "$e=$null; [void][System.Management.Automation.Language.Parser]::ParseFile('%~dp0Moteur.ps1',[ref]$null,[ref]$e); if ($e) { $e | ForEach-Object { Write-Host ('  ligne ' + $_.Extent.StartLineNumber + ' : ' + $_.Message) }; exit 1 }" >> "%~dp0Journaux\etapes.txt" 2>&1
if errorlevel 1 goto echec

echo %time% [1/4]>> "%~dp0Journaux\etapes.txt"
echo [1/4] Outils open source : telechargement des dernieres versions officielles...
echo       (seulement ce qui a change depuis la derniere fois)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Moteur.ps1" -Action OutilsTelecharger -Arg "%~dp0Outils" -Dossier "%~dp0." >> "%~dp0Journaux\etapes.txt" 2>&1
if errorlevel 1 (echo   ATTENTION : outils non mis a jour, voir Journaux\etapes.txt & set "AVERT=1")

if not exist "%~dp0notes_version.txt" type nul > "%~dp0notes_version.txt"
echo %time% [2/4]>> "%~dp0Journaux\etapes.txt"
echo [2/4] Compilation de OptimiseurPC.exe...
"%FW%\csc.exe" /nologo /codepage:65001 /target:winexe /optimize+ /out:OptimiseurPC.exe /win32manifest:app.manifest /win32icon:OptimiseurPC.ico ^
  %WPF% /r:System.Management.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll ^
  /resource:Interface.xaml,Interface.xaml /resource:Moteur.ps1,Moteur.ps1 /resource:notes_version.txt,notes_version.txt ^
  /resource:Langues\lang_fr.txt,lang_fr.txt /resource:Langues\lang_en.txt,lang_en.txt /resource:Langues\lang_es.txt,lang_es.txt /resource:Langues\lang_de.txt,lang_de.txt /resource:Langues\lang_it.txt,lang_it.txt /resource:Langues\lang_pt.txt,lang_pt.txt /resource:Langues\lang_nl.txt,lang_nl.txt /resource:Langues\lang_pl.txt,lang_pl.txt /resource:Langues\lang_ru.txt,lang_ru.txt /resource:Langues\lang_ar.txt,lang_ar.txt ^
  OptimiseurPC.cs Moniteur.cs > "%~dp0Journaux\construction_app.txt" 2>&1
if errorlevel 1 (type "%~dp0Journaux\construction_app.txt" & goto echec)

echo %time% [3/4]>> "%~dp0Journaux\etapes.txt"
echo [3/4] Compilation de l'installateur...
"%FW%\csc.exe" /nologo /codepage:65001 /target:winexe /optimize+ /out:Installer_OptimiseurPC_v%VERSION%.exe /win32manifest:app.manifest /win32icon:OptimiseurPC.ico ^
  %WPF% /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll ^
  /resource:OptimiseurPC.exe,OptimiseurPC.exe /resource:Controle_Intelligent_Applications.bat,Controle_Intelligent_Applications.bat Installation.cs > "%~dp0Journaux\construction.txt" 2>&1
if errorlevel 1 (type "%~dp0Journaux\construction.txt" & goto echec)

echo %time% [4/4]>> "%~dp0Journaux\etapes.txt"
echo [4/4] Preparation du dossier d'installation complet...
if not exist "%DIST%" mkdir "%DIST%"
copy /y "Installer_OptimiseurPC_v%VERSION%.exe" "%DIST%\" >nul
copy /y "Controle_Intelligent_Applications.bat" "%DIST%\" >nul
for %%A in ("%~dp0notes_version.txt") do if %%~zA GTR 0 copy /y "%~dp0notes_version.txt" "%DIST%\Nouveautes_v%VERSION%.txt" >nul
if exist "%~dp0Outils\outils.json" robocopy "%~dp0Outils" "%DIST%\Outils" /MIR /NJH /NJS /NP /NFL /NDL >nul
> "%DIST%\LISEZ-MOI.txt" (
  echo OPTIMISEUR PC v%VERSION% - cree par Cedric Boboch
  echo.
  echo 1. Copie TOUT ce dossier sur une cle USB ou sur le PC.
  echo 2. Double-clique sur Installer_OptimiseurPC_v%VERSION%.exe puis sur Installer.
  echo    Tout est inclus : aucun telechargement necessaire.
  echo.
  echo Si Windows affiche "Le Controle intelligent des applications a bloque..." :
  echo    lance d'abord Controle_Intelligent_Applications.bat, choisis 1, puis relance l'installateur.
  echo.
  echo Ne separe pas l'installateur du dossier Outils : il en a besoin.
)
rem Edition Famille (pour les PC des enfants) : meme installateur, le nom contenant "Famille" active filtre, horaires et rapport
set "DISTFAM=%~dp0Distribution\OptimiseurPC_v%VERSION%_Famille"
if not exist "%DISTFAM%" mkdir "%DISTFAM%"
robocopy "%DIST%" "%DISTFAM%" /MIR /XF Installer_OptimiseurPC_v*.exe /NJH /NJS /NP /NFL /NDL >nul
copy /y "Installer_OptimiseurPC_v%VERSION%.exe" "%DISTFAM%\Installer_OptimiseurPC_v%VERSION%_Famille.exe" >nul

echo.
set "DISTNET=%~dp0Distribution\OptimiseurPC_v%VERSION%_Internet"
if not exist "%DISTNET%" mkdir "%DISTNET%"
copy /y "Installer_OptimiseurPC_v%VERSION%.exe" "%DISTNET%\" >nul
copy /y "Controle_Intelligent_Applications.bat" "%DISTNET%\" >nul
if exist "%~dp0serveur.txt" copy /y "%~dp0serveur.txt" "%DISTNET%\" >nul
echo %time% [5/5]>> "%~dp0Journaux\etapes.txt"
echo [5/5] Dossier pour le serveur de mises a jour : une archive par outil...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Moteur.ps1" -Action PreparerServeur -Arg "%~dp0Distribution\Serveur" -Dossier "%~dp0." >> "%~dp0Journaux\etapes.txt" 2>&1
if errorlevel 1 (echo   ATTENTION : dossier serveur non prepare, voir Journaux\etapes.txt & set "AVERT=1")
if defined AVERT (echo %time% OK AVEC AVERTISSEMENTS>> "%~dp0Journaux\etapes.txt") else (echo %time% OK>> "%~dp0Journaux\etapes.txt")
echo OK : dossier d'installation pret :
echo   %DIST%
echo Copie ce dossier entier sur une cle USB pour installer sur d'autres PC.
if not defined OPC_AUTO explorer "%DIST%"
if not defined OPC_AUTO pause
exit /b 0

:echec
echo %time% ECHEC>> "%~dp0Journaux\etapes.txt"
echo.
echo ECHEC de la compilation : envoie une capture de cette fenetre.
if not defined OPC_AUTO pause
exit /b 1
