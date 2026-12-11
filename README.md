<div align="center">

<img src="docs/logo.png" alt="Optimiseur PC" width="96">

# Optimiseur PC

**Entretien, sécurité et dépannage de Windows en un clic.**<br>
Gratuit, sans publicité, sans traceur.

[![Version](https://img.shields.io/github/v/release/Boboch49/Optimiseur-PC?label=version&color=2fb574)](https://github.com/Boboch49/Optimiseur-PC/releases/latest)
[![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?logo=windows&logoColor=white)](#configuration-requise)
[![Licence](https://img.shields.io/badge/licence-GPL--3.0-blue)](LICENSE)
[![Langues](https://img.shields.io/badge/langues-10-orange)](#fonctionnalit%C3%A9s)

### [⬇ Télécharger la dernière version](https://github.com/Boboch49/Optimiseur-PC/releases/latest)

<img src="docs/tableau-de-bord.png" alt="Tableau de bord de l'Optimiseur PC" width="820">

</div>

---

## Pourquoi ce logiciel

Beaucoup de logiciels d'optimisation présentés comme gratuits sont en réalité des versions de démonstration :
ils analysent le PC, signalent de nombreux « problèmes », puis exigent un abonnement pour les corriger.
Ils affichent souvent de la publicité et collectent des données d'utilisation.

Après en avoir testé plusieurs, j'ai décidé de développer le mien, avec des engagements simples :

| | |
|---|---|
| **Entièrement gratuit** | Aucune fonction bloquée, aucune version payante, aucun abonnement. |
| **Sans publicité ni traceur** | Aucune donnée personnelle ni statistique d'utilisation n'est collectée ou envoyée. |
| **Réversible** | Point de restauration et sauvegarde du registre avant les modifications importantes. |
| **Transparent** | Code source public : chacun peut vérifier ce que fait le logiciel. |
| **Accessible** | Conçu pour être utilisé sans connaissances techniques. |

<p align="right"><em>— Cédric Boboch</em></p>

## Fonctionnalités

| | Module | Ce qu'il fait |
|:-:|---|---|
| 📊 | **Accueil** | Bouclier de protection, note de santé sur 100 et un gros bouton « Analyser » qui vérifie tout le PC puis propose les réparations. Processeur, carte graphique, températures, disque et mémoire en direct dans « Afficher les détails ». Menu court, outils techniques regroupés dans « Outils avancés ». |
| 🧹 | **Nettoyage et démarrage** | Fichiers inutiles, cache Windows Update, programmes lancés au démarrage. |
| 🛡️ | **Antivirus** | Microsoft Defender réglé en protection maximale, retrait des antivirus d'essai, analyse anti-adware avec ClamAV. |
| 👁️ | **Surveillance permanente** | Clés USB analysées dès leur branchement, nouveaux téléchargements vérifiés, alerte si un disque commence à lâcher. |
| 🚫 | **Bloqueur de publicités** | Publicités, traqueurs et sites dangereux bloqués sur tout le PC (AdGuard DNS), sans extension. |
| 👨‍👩‍👧 | **Famille** | Filtre des sites pour adultes, horaires d'utilisation des enfants, sauvegarde automatique des documents. |
| 🔒 | **Confidentialité** | Télémétrie, publicités de Windows, applications préinstallées inutiles. Tout est réversible. |
| 🎮 | **Jeux** | Mode Jeu automatique dès qu'un jeu se lance (Steam, Epic, GOG, EA, Ubisoft, Riot, Xbox), coupé à sa fermeture. |
| 🌍 | **VPN** | Choix du pays, chiffrement AES-256 uniquement, coupure d'Internet si le VPN tombe et reconnexion automatique (VPN Gate, OpenVPN). |
| 🔧 | **Pilotes et logiciels** | Windows Update, outil du fabricant, Snappy Driver Installer Origin, mises à jour winget. |
| 💽 | **Disques et partitions** | Éditeur à curseur avec aperçu, confirmations avant toute opération risquée. |
| 🆘 | **Secours** | Clé USB antivirus ou de clonage en un clic, aide à distance avec RustDesk. |
| 🔄 | **Entretien automatique** | Chaque semaine : nettoyage, mises à jour et analyse antivirus. Note de santé du PC sur 100. Point de restauration avant chaque modification. |
| 📦 | **Mises à jour automatiques** | Logiciel, outils et signatures antivirus, avec vérification de signature. Chaque mise à jour explique ce qu'elle corrige et applique ses correctifs toute seule. |

Interface disponible en **10 langues** : français, anglais, espagnol, allemand, italien, portugais, néerlandais, polonais, russe et arabe.

<div align="center">
<img src="docs/vpn.png" alt="Onglet VPN" width="720">
</div>

## Installation

1. Télécharger **`Installer_OptimiseurPC_vX.X.exe`** depuis la [page des versions](https://github.com/Boboch49/Optimiseur-PC/releases/latest).
2. Lancer le fichier et cliquer sur **Installer**. C'est tout : la protection, le bloqueur de publicités, l'entretien et la surveillance se règlent automatiquement.
3. Les mises à jour suivantes s'installent automatiquement.

> [!NOTE]
> Le logiciel n'étant pas signé par un certificat commercial, Windows peut afficher « éditeur inconnu ».
> Cliquer sur **Informations complémentaires** puis **Exécuter quand même**.

### Configuration requise

- Windows 10 ou Windows 11 (64 bits)
- Droits administrateur
- Connexion Internet pour les téléchargements et les mises à jour

## Sécurité et vie privée

**Mises à jour signées.** L'index des fichiers publié par le serveur de mises à jour est signé (RSA 3072).
L'Optimiseur et l'installateur contiennent la clé publique et refusent tout index dont la signature est invalide ;
ils se rabattent alors sur GitHub. La clé privée ne quitte jamais le serveur.

**Connexions Internet.** L'Optimiseur ne transmet aucune information sur l'utilisateur. Il se connecte uniquement
aux services nécessaires à ses fonctions, et seulement lorsque ces fonctions sont utilisées :

| Fonction | Destination |
|---|---|
| Mises à jour de l'Optimiseur et de ses outils | Serveur de mises à jour de l'auteur (index signé), GitHub en secours |
| Pilotes | Windows Update, sites des fabricants, Snappy Driver Installer Origin |
| Logiciels installés | winget (Microsoft) |
| Signatures antivirus | Microsoft Defender, base ClamAV |
| VPN | Liste publique VPN Gate, puis le serveur choisi |
| Bloqueur de publicités | Serveurs DNS AdGuard (remplacent ceux de la box ; désactivable en un clic) |
| Note de santé à distance | Uniquement si la case « Envoyer l'état de ce PC au dépanneur » est cochée (désactivée par défaut) |
| Aide à distance | Serveurs RustDesk, uniquement pendant une session demandée |

## Compiler depuis les sources

Sous Windows, exécuter **`Construire.bat`**. Aucun outil à installer : le script utilise le compilateur C#
fourni avec .NET Framework 4. Il télécharge les outils libres depuis leurs sources officielles,
compile `OptimiseurPC.exe` et l'installateur, puis prépare le dossier `Distribution`.

<details>
<summary><strong>Structure du dépôt</strong></summary>

| Fichier | Rôle |
|---|---|
| `OptimiseurPC.cs`, `Interface.xaml`, `Moniteur.cs` | Interface (WPF, C# 5) |
| `Moteur.ps1` | Toutes les actions (PowerShell 5), intégré dans l'exécutable |
| `Installation.cs` | Installateur et désinstalleur |
| `Langues/` | Traductions |

</details>

## Outils tiers

Les outils suivants ne sont pas inclus dans ce dépôt : ils sont téléchargés depuis leurs sources officielles,
sans modification, et restent soumis à leur propre licence.

RustDesk · Ventoy · Rufus · ClamAV · LibreHardwareMonitor · Bulk Crap Uninstaller · WinDirStat ·
Rescuezilla · WinUtil · Snappy Driver Installer Origin · Antivirus Live CD · OpenVPN

## Licence

Distribué sous licence **GPL-3.0** — voir [LICENSE](LICENSE).

<div align="center">
<sub>© 2026 Cédric Boboch</sub>
</div>
