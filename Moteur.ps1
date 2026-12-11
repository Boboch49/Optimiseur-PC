# Moteur de l'Optimiseur PC - appelé par OptimiseurPC.exe
# Usage : Moteur.ps1 -Action <nom> [-Arg <texte>] -Dossier <dossier de l'exe>
# Les lignes qui commencent par ## sont des données pour l'interface.
param(
    [string]$Action = 'Analyse',
    [string]$Arg = '',
    [string]$Dossier = $PSScriptRoot
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
$Sauvegardes = Join-Path $Dossier 'Sauvegardes'
New-Item -ItemType Directory -Force -Path $Sauvegardes | Out-Null
$H = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'

# ---------------------------------------------------------------- outils
# La sortie est lue par l'interface dans la page de codes OEM (850) : —, ✔, ✖, ▸, œ, … y deviendraient « ? »
function Oem([string]$t) {
    if (-not $t) { return $t }
    return $t.Replace([string][char]0x2014, '-').Replace([string][char]0x2013, '-').Replace([string][char]0x2714, 'OK').Replace([string][char]0x2716, 'X').Replace([string][char]0x25B8, '>').Replace([string][char]0x0153, 'oe').Replace([string][char]0x2026, '...').Replace([string][char]0x2022, [string][char]0x00B7)
}
function Log([string]$t) { [Console]::Out.WriteLine((Oem $t)) }
function D { [Console]::Out.WriteLine((Oem ('##' + ($args -join '|')))) }
function Net([string]$t) { if ($t) { return ($t -replace '[\|\r\n]', ' ').Trim() } else { return '' } }

function Taille([double]$o) {
    if ($o -ge 1GB) { return ('{0:N2} Go' -f ($o / 1GB)) }
    if ($o -ge 1MB) { return ('{0:N0} Mo' -f ($o / 1MB)) }
    return ('{0:N0} Ko' -f ($o / 1KB))
}

function TailleDossier($chemin) {
    if (-not (Test-Path -LiteralPath $chemin)) { return 0 }
    $s = (Get-ChildItem -LiteralPath $chemin -Recurse -Force -File -ErrorAction SilentlyContinue |
          Measure-Object -Property Length -Sum).Sum
    if ($s) { return [double]$s } else { return 0 }
}

function Libre { return [double](Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'").FreeSpace }

function Sauver-Cle([string]$cle, [string]$nom) {
    $f = Join-Path $Sauvegardes "$($H)_$nom.reg"
    & reg.exe query $cle *> $null
    if ($LASTEXITCODE -eq 0) {
        & reg.exe export $cle $f /y *> $null
        Log "  Sauvegarde du registre : $f"
    } else {
        "ABSENTE:$cle" | Out-File -FilePath ($f -replace '\.reg$', '.absente.txt') -Encoding UTF8
    }
}

function Est-Portable {
    $types = (Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue).ChassisTypes
    foreach ($t in $types) { if (@(8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32) -contains [int]$t) { return $true } }
    return [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
}

function Elements-Demarrage {
    $sources = @(
        @{ Run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run';             Appr = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' },
        @{ Run = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run';             Appr = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' },
        @{ Run = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Appr = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32' }
    )
    $res = @()
    foreach ($s in $sources) {
        if (-not (Test-Path $s.Run)) { continue }
        $props = Get-ItemProperty $s.Run
        foreach ($p in $props.PSObject.Properties) {
            if ($p.Name -like 'PS*') { continue }
            $actif = $true
            $e = Get-ItemProperty -Path $s.Appr -Name $p.Name -ErrorAction SilentlyContinue
            if ($e) { $b = $e.($p.Name); if ($b -and ($b[0] % 2) -eq 1) { $actif = $false } }
            $res += [pscustomobject]@{ Nom = $p.Name; Commande = [string]$p.Value; Actif = $actif; Appr = $s.Appr }
        }
    }
    return $res
}

function Infos-Fabricant {
    # Marque du PC ; pour un PC monté (marque générique), on prend la marque de la carte mère.
    $cs = Get-CimInstance Win32_ComputerSystem
    $m = [string]$cs.Manufacturer; $mod = [string]$cs.Model
    $r = @{ Nom = ''; Id = ''; Url = ''; Marque = $m; CarteMere = $false }
    if ($m -match 'System manufacturer|To Be Filled|Default string|O\.E\.M|Not Applicable|^\s*$') {
        $bb = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
        if ($bb) { $m = [string]$bb.Manufacturer; $mod = [string]$bb.Product; $r.Marque = "$m (carte mère $mod)"; $r.CarteMere = $true }
    }
    switch -Regex ($m) {
        'HP|Hewlett' {
            if ($mod -match 'Z\d|Workstation|Elite|ProDesk|ProBook|ZBook') { $r.Nom = 'HP Image Assistant'; $r.Id = 'HP.ImageAssistant'; $r.Url = 'https://ftp.ext.hp.com/pub/caps-softpaq/cmit/HPIA.html' }
            else { $r.Nom = 'HP Support Assistant'; $r.Id = 'HP.SupportAssistant'; $r.Url = 'https://support.hp.com/fr-fr/help/hp-support-assistant' }
        }
        'Dell|Alienware' { $r.Nom = 'Dell Command | Update'; $r.Id = 'Dell.CommandUpdate'; $r.Url = 'https://www.dell.com/support/kbdoc/fr-fr/000177325/dell-command-update' }
        'Lenovo'         { $r.Nom = 'Lenovo System Update'; $r.Id = 'Lenovo.SystemUpdate'; $r.Url = 'ms-windows-store://search/?query=Lenovo%20Vantage' }
        'ASUS' {
            if ($r.CarteMere) { $r.Nom = 'pilotes de la carte mère ASUS'; $r.Url = "https://www.asus.com/fr/searchresult?searchType=support&searchKey=$([uri]::EscapeDataString($mod))" }
            else { $r.Nom = 'MyASUS'; $r.Id = 'msstore:9N7R5S6B0ZZH'; $r.Url = 'ms-windows-store://pdp/?ProductId=9N7R5S6B0ZZH' }
        }
        'Acer'           { $r.Nom = 'Acer Care Center'; $r.Url = 'ms-windows-store://search/?query=Acer%20Care%20Center' }
        'Micro-Star|MSI' { $r.Nom = 'MSI Center'; $r.Id = 'MSI.MSICenter'; $r.Url = 'https://fr.msi.com/Landing/MSI-Center' }
        'Samsung'        { $r.Nom = 'Samsung Update'; $r.Url = 'ms-windows-store://search/?query=Samsung%20Update' }
        'Gigabyte'       { $r.Nom = 'GIGABYTE Control Center'; $r.Url = 'https://www.gigabyte.com/fr/Support/Consumer/Download' }
        'ASRock'         { $r.Nom = 'pilotes de la carte mère ASRock'; $r.Url = "https://www.asrock.com/support/index.fr.asp?cat=Drivers&model=$([uri]::EscapeDataString($mod))" }
    }
    return $r
}

function Winget-Installer($id) {
    # Installation silencieuse ; « msstore:XXXX » = application du Microsoft Store
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return $false }
    if ($id -like 'msstore:*') { winget install --id $id.Substring(8) --source msstore --silent --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Winget-Lignes }
    else { winget install --id $id -e --silent --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Winget-Lignes }
    return ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq -1978335189)
}

function Trouver-Exe($noms, $dossiers) {
    foreach ($d in $dossiers) { foreach ($n in $noms) { if ($d -and (Test-Path $d)) { $f = Get-ChildItem $d -Recurse -Filter $n -ErrorAction SilentlyContinue | Select-Object -First 1; if ($f) { return $f.FullName } } } }
    return $null
}

function Utf8-Repare([string]$s) {
    # winget écrit en UTF-8 mais PowerShell le lit en page OEM (850) : « dÃ©jÃ  » -> « déjà »
    if (-not $s -or $s -notmatch '[^\x00-\x7F]') { return $s }
    try { return (New-Object System.Text.UTF8Encoding($false, $true)).GetString([Console]::OutputEncoding.GetBytes($s)) } catch { return $s }
}

function Winget-Lignes {
    # Filtre les barres de progression de winget et répare les accents
    process { if ($_ -match '[A-Za-z0-9]{2}') { Log (Utf8-Repare ([string]$_).TrimEnd()) } }
}

function Maj-ClamAV($dossierClam) {
    # Télécharge / met à jour les signatures ClamAV dans <dossier ClamAV>\database
    $db = Join-Path $dossierClam 'database'
    New-Item -ItemType Directory -Force -Path $db | Out-Null
    $conf = Join-Path $dossierClam 'freshclam.conf'
    "DatabaseDirectory $db`r`nDatabaseMirror database.clamav.net`r`nConnectTimeout 60`r`nReceiveTimeout 600`r`n" | Set-Content $conf -Encoding ASCII
    $fc = Join-Path $dossierClam 'freshclam.exe'
    if (-not (Test-Path $fc)) { Log '  ClamAV : freshclam.exe introuvable.'; return }
    Log '  ClamAV : mise à jour des signatures (environ 300 Mo la première fois)...'
    & $fc --config-file="$conf" --datadir="$db" --stdout 2>&1 | Where-Object { $_ -match 'updated|up-to-date|à jour|ERROR|WARNING' } | ForEach-Object { Log ("    " + ([string]$_).Trim()) }
    $n = @(Get-ChildItem $db -Include *.cvd, *.cld -Recurse -ErrorAction SilentlyContinue).Count
    if ($n -ge 3) { Log "  ClamAV : signatures prêtes ($n bases)." } else { Log '  ClamAV : signatures incomplètes (pas de connexion ?).' }
}

function Lire-Manifeste($m) {
    # PowerShell 5 renvoie un tableau JSON comme UN seul objet : on le déroule élément par élément
    if (-not (Test-Path $m)) { return @() }
    try { return @((Get-Content $m -Raw -Encoding UTF8 | ConvertFrom-Json) | ForEach-Object { $_ }) } catch { return @() }
}

function Chemin-Outil($id) {
    $m = Join-Path $Dossier 'Outils\outils.json'
    $o = @(Lire-Manifeste $m | Where-Object { $_.id -eq $id }) | Select-Object -First 1
    if (-not $o -or -not $o.chemin) { return $null }
    $c = Join-Path (Join-Path $Dossier 'Outils') ([string]$o.chemin)
    if (Test-Path $c) { return $c } else { return $null }
}

$UrlServeur = 'https://exemple.invalid/optimiseur/'
$UrlRapport = 'https://exemple.invalid/rapport'
$FlagRapport = Join-Path $env:ProgramData 'OptimiseurPC\rapport.on'
$ClePublique = 'tk+oRWADnQGoXr4sLYMmar9tnh1kpY5dPyiJ4qqeMuflDanzYlzJBtpGjXMyK+9tWhyXPxtVIOduF7Y/r953I4HCSQRd0vccZ0C1AOdoZO+vkNBpJYaaLl1bMejOexZ3NZXStYzTsdDwxwO9lrADMNlhkLHn3BZe9NXMcf6zX0T1MWFUupDnK/z69vN+izH9qLJgbLqgI4QGXe8X7BAld+0qZRFoI+q1adSh5r4O4JHmkPJ/kqFOdFodnczO4AYCJ+Vh0XJakKBkReeRmLGL1C2PqehjVfjGDehX6vLITjuQZsa8imoMYH/Fsi3J2sWTH7fJavzIFY0XD73I6uOJj09y0dCDjYCmFkFc8AYvVXDyJByXeaabuCmtKbZjL0+9J1llMcZoVQ8oW8l/f45DFxUNMTtNvY4M6inEYP1lu00TeEXVi2SbO9aTO81D/XoOgcRe3Q5M/DZnD8BpmAqyrUb6w52SbYPurYO3DW19WZQ5wrS/Jo1DFnWhOmcHz4Dj'   # clé publique du serveur de mises à jour (la clé secrète ne quitte jamais le serveur)
function Lire-Signe($nom, $h) {
    # Télécharge un index du serveur de mises à jour et vérifie sa signature RSA ; lève une erreur si elle est absente ou fausse
    $data = (Invoke-WebRequest -Uri ($UrlServeur + $nom) -UseBasicParsing -Headers $h -TimeoutSec 30).RawContentStream.ToArray()
    $sig = (Invoke-WebRequest -Uri ($UrlServeur + $nom + '.sig') -UseBasicParsing -Headers $h -TimeoutSec 30).RawContentStream.ToArray()
    $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
    $pr = New-Object Security.Cryptography.RSAParameters
    $pr.Modulus = [Convert]::FromBase64String($ClePublique); $pr.Exponent = [byte[]](1, 0, 1)
    $rsa.ImportParameters($pr)
    if (-not $rsa.VerifyData($data, 'SHA256', $sig)) { throw "signature de $nom invalide" }
    return @([Text.Encoding]::UTF8.GetString($data).TrimStart([char]0xFEFF) | ConvertFrom-Json | ForEach-Object { $_ })
}
function Maj-DepuisServeur($dossierOutils) {
    # Met à jour les outils présents depuis le serveur de mises à jour. Renvoie $false si le serveur est injoignable.
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $h = @{ 'User-Agent' = 'OptimiseurPC-CedricBoboch' }
    try {
        # PowerShell 5 décode .Content en ISO-8859-1 si le serveur n'annonce pas « charset=utf-8 » : on décode nous-mêmes en UTF-8
        $depot = Lire-Signe 'depot.json' $h
        $infos = Lire-Signe 'outils.json' $h
    } catch { Log "Serveur de mises à jour indisponible ou non vérifié ($($_.Exception.Message)) : mise à jour depuis GitHub."; return $false }
    if (-not $depot) { return $false }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $fMan = Join-Path $dossierOutils 'outils.json'
    $local = @(Lire-Manifeste $fMan)
    $n = 0
    foreach ($d in $depot) {
        if ($d.app -or -not $d.sha256) { continue }
        $loc = $local | Where-Object { $_.id -eq $d.id } | Select-Object -First 1
        if (-not $loc -or -not (Test-Path (Join-Path $dossierOutils $d.id))) { continue }   # outil non choisi à l'installation
        if ([string]$loc.version -eq [string]$d.version) { continue }
        Log "  $($d.nom) : $($loc.version) -> $($d.version)..."
        $tmp = Join-Path $env:TEMP ('opc_' + $d.fichier)
        try {
            Invoke-WebRequest -Uri ($UrlServeur + $d.fichier) -OutFile $tmp -UseBasicParsing -Headers $h -TimeoutSec 900
            if ((Get-FileHash $tmp -Algorithm SHA256).Hash.ToLower() -ne ([string]$d.sha256).ToLower()) { throw 'empreinte incorrecte' }
            $cible = Join-Path $dossierOutils $d.id
            $neuf = $cible + '.nouveau'
            $ancien = $cible + '.ancien'
            Remove-Item $neuf, $ancien -Recurse -Force -ErrorAction SilentlyContinue
            # Un outil lancé depuis ce dossier (LibreHardwareMonitor dans la zone de notification, RustDesk...) verrouille ses fichiers
            $actifs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($cible + '\', [StringComparison]::OrdinalIgnoreCase) })
            if ($actifs.Count -gt 0 -and $d.id -eq 'rustdesk') { Log '    RustDesk est en cours d''utilisation : mise à jour reportée.'; continue }
            # clamd (surveillance) se relance par sa tâche, pas tel quel (il lui faut sa configuration)
            # (le chemin d'un processus SYSTÈME n'est pas toujours lisible : pour ClamAV on se fie aussi au nom)
            $relancerSurv = [bool]($actifs | Where-Object { $_.Name -like 'clam*' -or $_.Name -eq 'freshclam' }) -or ($d.id -eq 'clamav' -and [bool](Get-Process clamd, clamdscan, freshclam -ErrorAction SilentlyContinue))
            if ($relancerSurv) { Arreter-Clam }
            $relancer = @($actifs | Where-Object { $_.Name -notlike 'clam*' -and $_.Name -ne 'freshclam' } | ForEach-Object { $_.Path } | Select-Object -Unique)
            # taskkill /F : Stop-Process est refusé sur un processus lancé sous le compte SYSTÈME
            if ($actifs.Count -gt 0) { foreach ($x in $actifs) { & taskkill.exe /F /T /PID $x.Id 2>&1 | Out-Null }; Start-Sleep 2 }
            [IO.Compression.ZipFile]::ExtractToDirectory($tmp, $neuf)
            # Renommer est tout-ou-rien : si un fichier est encore ouvert, l'ancienne version reste intacte
            try { Rename-Item $cible (Split-Path $ancien -Leaf) -ErrorAction Stop } catch { Remove-Item $neuf -Recurse -Force -ErrorAction SilentlyContinue; throw }
            try { Rename-Item $neuf (Split-Path $cible -Leaf) -ErrorAction Stop } catch { Rename-Item $ancien (Split-Path $cible -Leaf) -ErrorAction SilentlyContinue; throw }
            # Signatures ClamAV (« database », ~300 Mo) : reprises de l'ancienne version au lieu d'être retéléchargées
            foreach ($db in @(Get-ChildItem $ancien -Recurse -Directory -Filter 'database' -ErrorAction SilentlyContinue)) {
                $rel = $db.FullName.Substring($ancien.Length).TrimStart('\')
                $dst = Join-Path $cible $rel
                if (-not (Test-Path $dst) -and (Test-Path (Split-Path $dst))) { Move-Item $db.FullName $dst -ErrorAction SilentlyContinue }
            }
            Remove-Item $ancien -Recurse -Force -ErrorAction SilentlyContinue
            foreach ($r in $relancer) { if (Test-Path $r) { Start-Process -FilePath $r -WindowStyle Minimized -ErrorAction SilentlyContinue } }
            $inf = $infos | Where-Object { $_.id -eq $d.id } | Select-Object -First 1
            if ($inf) { $local = @($local | Where-Object { $_.id -ne $d.id }) + $inf }
            $n++; Log '    à jour.'
        } catch { Log "    échec ($($_.Exception.Message)) : ancienne version conservée." }
        finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue; if ($relancerSurv) { Relancer-Surveillance; $relancerSurv = $false } }
    }
    if ($n) { [IO.File]::WriteAllText($fMan, (ConvertTo-Json @($local) -Depth 4), (New-Object Text.UTF8Encoding($false))) }
    Log "Boîte à outils : $n outil(s) mis à jour depuis le serveur de mises à jour."
    return $true
}
function Rd-Exe { $e = Chemin-Outil 'rustdesk'; return $e }
function Rd-MotDePasse { $c = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; return (-join (1..8 | ForEach-Object { $c[(Get-Random -Maximum $c.Length)] })) }
function Rd-Cmd($exe, $arguments) {
    # RustDesk portable : la sortie n'est lisible qu'en la redirigeant vers un fichier
    # Le RustDesk portable est un lanceur : on appelle le vrai rustdesk.exe qu'il a décompressé
    $vrai = Join-Path $env:LOCALAPPDATA 'rustdesk\rustdesk.exe'
    if (Test-Path $vrai) { $exe = $vrai }
    $f = Join-Path $env:TEMP ('opc_rd_' + [guid]::NewGuid().ToString('N') + '.txt')
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $arguments -PassThru -NoNewWindow -RedirectStandardOutput $f
        if (-not $p.WaitForExit(30000)) { try { $p.Kill() } catch { } }
        if (Test-Path $f) { $txt = Get-Content $f -Raw -ErrorAction SilentlyContinue; if ($env:OPC_DEBUG) { Add-Content (Join-Path $Dossier 'Journaux\rd_debug.txt') "[$arguments] code=$($p.ExitCode) :: $txt" }; return $txt }
    } catch { if ($env:OPC_DEBUG) { Add-Content (Join-Path $Dossier 'Journaux\rd_debug.txt') "EXC [$arguments] $($_.Exception.Message)" } } finally { Remove-Item $f -Force -ErrorAction SilentlyContinue }
    return ''
}
function Rd-Id($exe) {
    # RustDesk 1.5 chiffre son identifiant (enc_id) : on le demande avec --get-id
    for ($i = 0; $i -lt 6; $i++) {
        $l = @(([string](Rd-Cmd $exe '--get-id')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d{6,12}$' })
        if ($l) { return $l[-1] }
        Start-Sleep 3
    }
    return ''
}

# ======================================================== ACTIONS
$script:MoteurChemin = $PSCommandPath

function Copier-Moteur {
    # Copie du moteur dans un dossier réservé aux administrateurs, pour les tâches planifiées
    $dos = Join-Path $env:ProgramData 'OptimiseurPC\Taches'
    New-Item -ItemType Directory -Force -Path $dos | Out-Null
    & icacls.exe $dos /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' 2>&1 | Out-Null
    $dst = Join-Path $dos 'Moteur.ps1'
    if ($script:MoteurChemin -and ($script:MoteurChemin -ne $dst)) { Copy-Item -LiteralPath $script:MoteurChemin -Destination $dst -Force }
    return $dst
}

# ---- Coupure d'Internet si le VPN tombe (pare-feu Windows)
$KsGroupe = 'OptimiseurPC KillSwitch'
$KsTache  = 'Optimiseur PC - Securite VPN'
$VpnCartes = 'TAP-Windows|Wintun|OpenVPN|Data Channel'

function Ip-Nombre([string]$ip) { $b = ([Net.IPAddress]$ip).GetAddressBytes(); return ([int64]$b[0] * 16777216 + [int64]$b[1] * 65536 + [int64]$b[2] * 256 + [int64]$b[3]) }
function Nombre-Ip([int64]$n) { return ('{0}.{1}.{2}.{3}' -f (($n -shr 24) -band 255), (($n -shr 16) -band 255), (($n -shr 8) -band 255), ($n -band 255)) }

function KS-Retirer {
    Remove-NetFirewallRule -Group $KsGroupe -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $KsTache -Confirm:$false -ErrorAction SilentlyContinue
}

function KS-Activer([string[]]$serveurs) {
    KS-Retirer
    $ips = @(foreach ($sv in $serveurs) { if ($sv -match '^\d+\.\d+\.\d+\.\d+$') { $sv } else { @([Net.Dns]::GetHostAddresses($sv) | Where-Object { $_.AddressFamily -eq 'InterNetwork' })[0].IPAddressToString } })
    # Tout Internet est bloqué sur les cartes réseau normales, sauf le réseau local et le serveur VPN.
    # Le trafic du tunnel passe par la carte VPN, qui n'est pas concernée.
    $exclus = @(
        @('0.0.0.0', '0.255.255.255'), @('10.0.0.0', '10.255.255.255'), @('127.0.0.0', '127.255.255.255'),
        @('169.254.0.0', '169.254.255.255'), @('172.16.0.0', '172.31.255.255'), @('192.168.0.0', '192.168.255.255'),
        @('224.0.0.0', '255.255.255.255')
    ) + @($ips | ForEach-Object { , @($_, $_) }) | ForEach-Object { [pscustomobject]@{ D = (Ip-Nombre $_[0]); F = (Ip-Nombre $_[1]) } } | Sort-Object D
    $plages = @(); [int64]$cur = 0
    foreach ($e in $exclus) {
        if ($e.D -gt $cur) { $plages += ((Nombre-Ip $cur) + '-' + (Nombre-Ip ($e.D - 1))) }
        if ($e.F + 1 -gt $cur) { $cur = $e.F + 1 }
    }
    $cartes = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -notmatch $VpnCartes } | ForEach-Object { $_.Name })
    if (-not $cartes) { return $false }
    New-NetFirewallRule -Group $KsGroupe -DisplayName 'Optimiseur PC - coupure si le VPN tombe (IPv4)' -Direction Outbound -Action Block -Profile Any -InterfaceAlias $cartes -RemoteAddress $plages -ErrorAction Stop | Out-Null
    New-NetFirewallRule -Group $KsGroupe -DisplayName 'Optimiseur PC - coupure si le VPN tombe (IPv6)' -Direction Outbound -Action Block -Profile Any -InterfaceAlias $cartes -RemoteAddress '2000::/3' -ErrorAction SilentlyContinue | Out-Null
    # Sécurité : au redémarrage du PC, la coupure est retirée (sinon plus d'Internet du tout)
    $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -Command `"Remove-NetFirewallRule -Group '$KsGroupe' -ErrorAction SilentlyContinue; Unregister-ScheduledTask -TaskName '$KsTache' -Confirm:`$false`""
    $princ = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $KsTache -Action $act -Trigger (New-ScheduledTaskTrigger -AtStartup) -Principal $princ -Description 'Optimiseur PC : retire la coupure VPN au démarrage' -Force | Out-Null
    return $true
}

# ClamAV tourne sous le compte SYSTÈME (tâche Surveillance) : pour libérer ses fichiers, on met la tâche en pause puis taskkill /F
function Arreter-Clam {
    Disable-ScheduledTask -TaskName 'Optimiseur PC - Surveillance' -ErrorAction SilentlyContinue | Out-Null
    Stop-ScheduledTask -TaskName 'Optimiseur PC - Surveillance' -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 15; $i++) {
        $p = @(Get-Process clamd, clamdscan, clamscan, freshclam -ErrorAction SilentlyContinue)
        if (-not $p) { return }
        foreach ($x in $p) { & taskkill.exe /F /T /PID $x.Id 2>&1 | Out-Null }
        Start-Sleep 1
    }
}
function Relancer-Surveillance {
    Enable-ScheduledTask -TaskName 'Optimiseur PC - Surveillance' -ErrorAction SilentlyContinue | Out-Null
    Start-ScheduledTask -TaskName 'Optimiseur PC - Surveillance' -ErrorAction SilentlyContinue
}

# Garde-fou commun : jamais le disque de Windows pour les opérations qui effacent
function Disque-Windows([int]$n) {
    $sd = (Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue).DiskNumber
    $d = Get-Disk -Number $n -ErrorAction SilentlyContinue
    return (-not $d) -or $d.IsBoot -or $d.IsSystem -or $n -eq $sd
}
function Disque-Inquietant([int]$n) {
    $d = Get-Disk -Number $n -ErrorAction SilentlyContinue
    $pd = Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.DeviceId -eq [string]$n } | Select-Object -First 1
    $rc = $null; if ($pd) { $rc = $pd | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue }
    return ($d -and [string]$d.HealthStatus -ne 'Healthy') -or ($rc -and ($rc.ReadErrorsUncorrected -gt 0 -or $rc.Wear -ge 90))
}
function Fenetre-Longue([string]$titre, [string]$code) {
    # Opération longue : exécutée ici, sa progression est affichée dans la page Disques de l'Optimiseur (##DISKPROG)
    & ([scriptblock]::Create($code))
}

# v1.9.3 : plusieurs actions dans un seul PowerShell (démarrage beaucoup plus rapide)
# -Action Lot -Arg "Action1;Action2:argument;..."
if ($Action -eq 'Lot') {
    foreach ($el in ($Arg -split ';')) {
        if (-not $el) { continue }
        $n = $el.Split(':', 2)
        $x = @{ Action = $n[0]; Dossier = $Dossier }
        if ($n.Count -gt 1 -and $n[1]) { $x.Arg = $n[1] }
        try { & $PSCommandPath @x } catch { Log ("Erreur " + $n[0] + " : " + $_.Exception.Message) }
    }
    return
}

switch ($Action) {

# ------------------------------------------------------------ ANALYSE
'Analyse' {
    Log 'Analyse du PC...'
    $d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    D STAT disk ([string][double]$d.FreeSpace) ([string][double]$d.Size)

    $os = Get-CimInstance Win32_OperatingSystem
    $tot = [double]$os.TotalVisibleMemorySize * 1KB; $lib = [double]$os.FreePhysicalMemory * 1KB
    D STAT ram ([string]($tot - $lib)) ([string]$tot)

    $sante = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | ForEach-Object {
        $etat = switch ([string]$_.HealthStatus) { 'Healthy' { 'bon état' } 'Warning' { 'ATTENTION' } 'Unhealthy' { 'DÉFAILLANT' } default { [string]$_ } }
        "$($_.FriendlyName) : $etat"
    }) -join ' ; '
    D STAT health (Net $sante)

    $gpus = @(Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.Name) (pilote $($_.DriverVersion))" }) -join ' ; '
    D STAT gpu (Net $gpus)

    $plan = ((powercfg /getactivescheme) -join ' ')
    if ($plan -match '\((.+)\)') { $plan = $Matches[1] }
    D STAT power (Net $plan)

    $n = @(Elements-Demarrage | Where-Object { $_.Actif }).Count
    D STAT startup $n

    $cs = Get-CimInstance Win32_ComputerSystem
    # « HP HP Z2… » : la marque n'est pas répétée si le modèle la contient déjà
    $marque = ([string]$cs.Manufacturer).Trim(); $modele = ([string]$cs.Model).Trim()
    if ($marque -match 'To Be Filled|System manufacturer|Default') { $marque = '' }
    $nomPc = if ($marque -and $modele -notmatch ('^' + [regex]::Escape($marque.Split(' ')[0]))) { "$marque $modele" } else { $modele }
    D STAT machine (Net $nomPc)
    if (Est-Portable) { D STAT portable 1 } else { D STAT portable 0 }

    $amd = Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'AMD|Radeon' } | Select-Object -First 1
    $nv  = Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'NVIDIA|GeForce|RTX|GTX|Quadro' } | Select-Object -First 1
    if ($nv) {
        $app = @('C:\Program Files\NVIDIA Corporation\NVIDIA app\CEF\NVIDIA app.exe',
                 'C:\Program Files\NVIDIA Corporation\NVIDIA GeForce Experience\NVIDIA GeForce Experience.exe') | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $app) { $app = 'https://www.nvidia.com/fr-fr/software/nvidia-app/' }
        D GPU NVIDIA $app
    } elseif ($amd) {
        $app = @('C:\Program Files\AMD\CNext\CNext\RadeonSoftware.exe') | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $app) { $app = 'https://www.amd.com/fr/support/download/drivers.html' }
        D GPU AMD $app
    }

    $f = Infos-Fabricant
    if ($f.Nom) { D VENDOR (Net $f.Nom) $f.Id $f.Url }
    if (Get-CimInstance Win32_Processor | Where-Object { $_.Name -match 'Intel' }) { D INTEL 1 }

    $cibles = [ordered]@{
        'Fichier d''hibernation'          = 'C:\hiberfil.sys'
        'Fichier d''échange'              = 'C:\pagefile.sys'
        'Ancien Windows (Windows.old)'    = 'C:\Windows.old'
        'Cache Windows Update'            = 'C:\Windows\SoftwareDistribution\Download'
        'Temp Windows'                    = 'C:\Windows\Temp'
        'Temp utilisateur'                = $env:TEMP
        'Corbeille'                       = 'C:\$Recycle.Bin'
        'Rapports d''erreurs Windows'     = 'C:\ProgramData\Microsoft\Windows\WER'
        'Journaux McAfee'                 = 'C:\ProgramData\McAfee\wps\log'
        'Téléchargements'                 = (Join-Path $env:USERPROFILE 'Downloads')
    }
    foreach ($k in $cibles.Keys) {
        $p = $cibles[$k]
        if (Test-Path -LiteralPath $p) {
            $it = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
            if ($it -and -not $it.PSIsContainer) { $t = [double]$it.Length } else { $t = TailleDossier $p }
            D SPACE $k ([string]$t)
        }
    }
    Log 'Analyse terminée.'
}

'GrosDossiers' {
    Log 'Recherche des plus gros dossiers (quelques minutes)...'
    $liste = @()
    foreach ($base in @($env:USERPROFILE, $env:LOCALAPPDATA, $env:APPDATA, 'C:\ProgramData', 'C:\Program Files', 'C:\Program Files (x86)')) {
        Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue |
            Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $_.Name -ne 'AppData' } |
            ForEach-Object { $liste += [pscustomobject]@{ Chemin = $_.FullName; Taille = (TailleDossier $_.FullName) } }
    }
    $liste | Sort-Object Taille -Descending | Select-Object -First 15 | ForEach-Object { D BIG (Net $_.Chemin) ([string]$_.Taille) }
    Log 'Terminé.'
}

'EspaceLibre' { D FREE ([string](Libre)) }

'PointRestauration' {
    Log 'Création d''un point de restauration...'
    try {
        Enable-ComputerRestore -Drive 'C:\' -ErrorAction SilentlyContinue
        New-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' -Name SystemRestorePointCreationFrequency -Value 0 -PropertyType DWord -Force -ErrorAction SilentlyContinue | Out-Null
        Checkpoint-Computer -Description "Optimiseur PC $H" -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Log 'Point de restauration créé.'
    } catch {
        Log "Point de restauration non créé : $($_.Exception.Message)"
        Log '(Windows n''en autorise qu''un toutes les 24 h : un point récent existe sans doute déjà.)'
    }
}

# ---------------------------------------------------------- NETTOYAGE
'Temp' {
    Log 'Suppression des fichiers temporaires (plus de 2 jours)...'
    $lim = (Get-Date).AddDays(-2)
    foreach ($t in @($env:TEMP, 'C:\Windows\Temp')) {
        Get-ChildItem -LiteralPath $t -Recurse -Force -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $lim -and $_.FullName -notlike '*\OptimiseurPC\*' -and $_.FullName -notlike '*\opc_*' } | Remove-Item -Force -ErrorAction SilentlyContinue
    }
    Log 'Fichiers temporaires : terminé.'
}

'NettoyageWindows' {
    Log 'Nettoyage de disque Windows (fichiers système, anciennes mises à jour)...'
    $cats = @('Active Setup Temp Folders', 'D3D Shader Cache', 'Delivery Optimization Files', 'Device Driver Packages',
              'Downloaded Program Files', 'Internet Cache Files', 'Old ChkDsk Files', 'Previous Installations',
              'RetailDemo Offline Content', 'Setup Log Files', 'System error memory dump files', 'System error minidump files',
              'Temporary Files', 'Temporary Setup Files', 'Thumbnail Cache', 'Update Cleanup', 'Upgrade Discarded Files',
              'Windows Error Reporting Files', 'Windows Upgrade Log Files')
    $base = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
    Get-ChildItem $base | ForEach-Object {
        $v = 0; if ($cats -contains $_.PSChildName) { $v = 2 }
        Set-ItemProperty -Path $_.PSPath -Name 'StateFlags0777' -Value $v -Type DWord -ErrorAction SilentlyContinue
    }
    Start-Process cleanmgr.exe -ArgumentList '/sagerun:777' -Wait
    Log 'Nettoyage de disque Windows : terminé.'
}

'CacheWU' {
    Log 'Vidage du cache Windows Update...'
    Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue
    Get-ChildItem 'C:\Windows\SoftwareDistribution\Download' -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Start-Service bits, wuauserv -ErrorAction SilentlyContinue
    Log 'Cache Windows Update : terminé.'
}

'WinSxS' {
    Log 'Compactage des composants Windows (DISM, 5 à 20 min)...'
    & dism.exe /Online /Cleanup-Image /StartComponentCleanup /English 2>&1 | Winget-Lignes
    Log 'Composants Windows : terminé.'
}

'Corbeille' {
    Clear-RecycleBin -DriveLetter C -Force -ErrorAction SilentlyContinue
    Log 'Corbeille vidée.'
}

# ---------------------------------------------------------- DÉMARRAGE
'DemarrageListe' {
    foreach ($e in Elements-Demarrage) {
        if ($e.Actif) { $a = 1 } else { $a = 0 }
        D SU (Net $e.Nom) $a $e.Appr (Net $e.Commande)
    }
}

'DemarrageBascule' {
    $p = $Arg.Split('|')
    $appr = $p[0]; $nom = $p[1]; $cible = $p[2]
    $regPath = $appr -replace '^HKCU:', 'HKCU' -replace '^HKLM:', 'HKLM'
    Sauver-Cle $regPath ('StartupApproved_' + ($regPath -split '\\')[-1])
    if (-not (Test-Path $appr)) { New-Item -Path $appr -Force | Out-Null }
    if ($cible -eq '1') { $o = 2 } else { $o = 3 }
    [byte[]]$val = @($o, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    Set-ItemProperty -Path $appr -Name $nom -Value $val -Type Binary
    if ($cible -eq '1') { Log "$nom : réactivé au démarrage." } else { Log "$nom : désactivé au démarrage." }
}

# ------------------------------------------------------- PERFORMANCES
'PlanAlim' {
    if (Est-Portable) {
        powercfg /setactive SCHEME_BALANCED | Out-Null
        Log 'PC portable : plan "Équilibré" activé (meilleur compromis batterie/performances).'
    } else {
        powercfg /setactive SCHEME_MIN | Out-Null
        if ($LASTEXITCODE -ne 0) { Log 'Le plan "Performances élevées" n''existe pas sur ce PC : plan actuel conservé.' }
        else { Log 'Plan "Performances élevées" activé.' }
    }
}

'Hibernation' {
    if ($Arg -eq 'off') { powercfg /hibernate off | Out-Null; Log 'Hibernation désactivée (hiberfil.sys supprimé, démarrage rapide désactivé).' }
    else { powercfg /hibernate /type reduced | Out-Null; Log 'Fichier d''hibernation réduit (démarrage rapide conservé).' }
}

'GameDVR' {
    Sauver-Cle 'HKCU\System\GameConfigStore' 'GameConfigStore'
    Sauver-Cle 'HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'GameDVR'
    Set-ItemProperty 'HKCU:\System\GameConfigStore' -Name 'GameDVR_Enabled' -Value 0 -Type DWord
    if (-not (Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR')) { New-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' -Force | Out-Null }
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' -Name 'AppCaptureEnabled' -Value 0 -Type DWord
    Log 'Enregistrement Xbox Game DVR en arrière-plan désactivé.'
}

'Optimiser' {
    $media = (Get-Partition -DriveLetter C -ErrorAction SilentlyContinue | Get-Disk | Get-PhysicalDisk -ErrorAction SilentlyContinue).MediaType
    if ($media -eq 'HDD') { Log 'Disque dur mécanique : défragmentation...'; Optimize-Volume -DriveLetter C -Defrag }
    else { Log 'SSD : optimisation TRIM...'; Optimize-Volume -DriveLetter C -ReTrim }
    Log 'Optimisation du disque : terminé.'
}

# ---------------------------------------------------------- RÉPARATION
'Reparation' {
    Log 'DISM : réparation de l''image Windows (10 à 30 min)...'
    & dism.exe /Online /Cleanup-Image /RestoreHealth /English 2>&1 | Winget-Lignes
    Log 'SFC : vérification des fichiers système (10 à 20 min)...'
    & sfc.exe /scannow *> $null
    switch ($LASTEXITCODE) {
        0 { Log 'SFC : aucun problème trouvé (ou tout a été réparé).' }
        default { Log "SFC terminé (code $LASTEXITCODE). Détails : C:\Windows\Logs\CBS\CBS.log" }
    }
}

# ---------------------------------------------------- RÉGLAGES DURABLES
'AssistantStockage' {
    $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy'
    Sauver-Cle 'HKCU\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy' 'StorageSense'
    if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
    Set-ItemProperty $k -Name '01'   -Value 1  -Type DWord
    Set-ItemProperty $k -Name '2048' -Value 7  -Type DWord
    Set-ItemProperty $k -Name '04'   -Value 1  -Type DWord
    Set-ItemProperty $k -Name '08'   -Value 1  -Type DWord
    Set-ItemProperty $k -Name '256'  -Value 30 -Type DWord
    Set-ItemProperty $k -Name '32'   -Value 0  -Type DWord
    Set-ItemProperty $k -Name '512'  -Value 0  -Type DWord
    Log 'Assistant Stockage : hebdomadaire, corbeille 30 jours, Téléchargements jamais touchés.'
}

'LimiteDO' {
    $k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
    Sauver-Cle 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DeliveryOptimization'
    if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
    Set-ItemProperty $k -Name 'DOAbsoluteMaxCacheSize' -Value 5 -Type DWord
    Log 'Cache de Delivery Optimization limité à 5 Go.'
}

'LimiteWER' {
    $k = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting'
    Sauver-Cle 'HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting' 'WER'
    Set-ItemProperty $k -Name 'MaxQueueCount' -Value 50 -Type DWord
    Set-ItemProperty $k -Name 'MaxArchiveCount' -Value 50 -Type DWord
    Log 'Rapports d''erreurs Windows limités à 50.'
}

'Restaurer' {
    if ($Arg -like '*.reg') {
        & reg.exe import $Arg 2>&1 | ForEach-Object { Log $_ }
        Log "Sauvegarde restaurée : $Arg"
    } elseif (Test-Path $Arg) {
        $cle = (Get-Content $Arg -Raw).Trim() -replace '^ABSENTE:', ''
        & reg.exe delete $cle /f 2>&1 | ForEach-Object { Log $_ }
        Log "Clé supprimée (elle n'existait pas avant) : $cle"
    }
    Log 'Redémarre le PC pour que tout soit pris en compte.'
}

# ---------------------------------------------------------- PILOTES
'PilotesRecherche' {
    Log 'Recherche des pilotes sur Windows Update (1 à 3 min)...'
    try {
        $s = New-Object -ComObject Microsoft.Update.Session
        $se = $s.CreateUpdateSearcher(); $se.ServiceID = '7971f918-a847-4430-9279-4a52d1efe18d'; $se.SearchScope = 1; $se.ServerSelection = 3
        $r = $se.Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
        foreach ($u in $r.Updates) { D DRV (Net $u.Title) }
        D DRVCOUNT $r.Updates.Count
        Log "$($r.Updates.Count) pilote(s) disponible(s)."
    } catch { Log "Erreur Windows Update : $($_.Exception.Message)"; D DRVCOUNT 0 }

    $err = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Error' })
    if ($err.Count -gt 0) { foreach ($e in $err) { Log "Périphérique en erreur : $($e.FriendlyName) ($($e.Class))" } }
    else { Log 'Aucun périphérique en erreur.' }
}

'PilotesInstaller' {
    try {
        $s = New-Object -ComObject Microsoft.Update.Session
        $se = $s.CreateUpdateSearcher(); $se.ServiceID = '7971f918-a847-4430-9279-4a52d1efe18d'; $se.SearchScope = 1; $se.ServerSelection = 3
        Log 'Recherche des pilotes...'
        $r = $se.Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
        if ($r.Updates.Count -eq 0) { Log 'Aucun pilote à installer.'; break }
        $col = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $r.Updates) { if (-not $u.EulaAccepted) { $u.AcceptEula() }; [void]$col.Add($u) }
        Log "Téléchargement de $($col.Count) pilote(s)..."
        $dl = $s.CreateUpdateDownloader(); $dl.Updates = $col; [void]$dl.Download()
        Log 'Installation...'
        $in = $s.CreateUpdateInstaller(); $in.Updates = $col; $res = $in.Install()
        for ($i = 0; $i -lt $col.Count; $i++) {
            $c = $res.GetUpdateResult($i).ResultCode
            if ($c -eq 2) { $t = 'OK' } elseif ($c -eq 3) { $t = 'OK avec erreurs' } else { $t = "ÉCHEC (code $c)" }
            Log "  $($col.Item($i).Title) : $t"
        }
        if ($res.RebootRequired) { Log 'Un redémarrage est nécessaire pour finir l''installation.' }
    } catch { Log "Erreur Windows Update : $($_.Exception.Message)" }
}

'PilotesFabricant' {
    $f = Infos-Fabricant
    Log "Marque détectée : $($f.Marque)"
    if (-not $f.Nom) { Log 'Pas d''outil de fabricant connu pour cette marque : Windows Update et SDIO s''en chargent.'; break }
    $pf = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'))
    if ($f.Id) {
        Log "Outil officiel : $($f.Nom) (installation silencieuse)..."
        if (-not (Winget-Installer $f.Id)) { Log "  $($f.Nom) n'a pas pu être installé automatiquement (code $LASTEXITCODE)." }
    } else {
        Log "Outil officiel : $($f.Nom). Pas d'installation automatique possible pour cette marque : bouton « Logiciel du fabricant » si besoin."
        break
    }
    # Pour Dell, Lenovo et HP (gamme pro), on lance aussi la mise à jour des pilotes du fabricant, sans fenêtre
    switch -Regex ($f.Id) {
        'Dell.CommandUpdate' {
            $cli = Trouver-Exe @('dcu-cli.exe') @((Join-Path $env:ProgramFiles 'Dell'), (Join-Path ${env:ProgramFiles(x86)} 'Dell'))
            if ($cli) { Log '  Dell : recherche et installation des pilotes du fabricant (5 à 20 min)...'; $p = Start-Process $cli -ArgumentList '/applyUpdates -silent -reboot=disable' -WindowStyle Hidden -Wait -PassThru; Log "  Dell Command Update terminé (code $($p.ExitCode))." }
        }
        'Lenovo.SystemUpdate' {
            $cli = Trouver-Exe @('tvsu.exe') @((Join-Path ${env:ProgramFiles(x86)} 'Lenovo\System Update'), (Join-Path $env:ProgramFiles 'Lenovo\System Update'))
            if ($cli) { Log '  Lenovo : recherche et installation des pilotes du fabricant (5 à 20 min)...'; $p = Start-Process $cli -ArgumentList '/CM -search A -action INSTALL -includerebootpackages 1,3,4 -noicon -noreboot -nolicense' -WindowStyle Hidden -Wait -PassThru; Log "  Lenovo System Update terminé (code $($p.ExitCode))." }
        }
        'HP.ImageAssistant' {
            $cli = Trouver-Exe @('HPImageAssistant.exe') $pf
            if ($cli) {
                $rap = Join-Path $env:ProgramData 'OptimiseurPC\HPIA'; New-Item -ItemType Directory -Force -Path $rap | Out-Null
                Log '  HP : analyse et installation des pilotes du fabricant (5 à 20 min)...'
                $p = Start-Process $cli -ArgumentList "/Operation:Analyze /Action:Install /Category:Drivers,Firmware /Selection:All /Silent /ReportFolder:`"$rap`" /SoftpaqDownloadFolder:`"$rap\SoftPaqs`"" -WindowStyle Hidden -Wait -PassThru
                Log "  HP Image Assistant terminé (code $($p.ExitCode))."
            }
        }
        default { Log "  $($f.Nom) est installé : il vérifie lui-même les mises à jour de la marque." }
    }
}

'Winget' {
    # Arg = identifiant winget
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Log 'winget absent sur ce PC.'; D WINGETFAIL 1; break }
    Log "Installation / mise à jour de $Arg..."
    if (Winget-Installer $Arg) { Log 'Terminé.' } else { Log "winget a échoué (code $LASTEXITCODE)."; D WINGETFAIL 1 }
}

'LogicielsListe' {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Log 'winget absent : installe "Programme d''installation d''application" depuis le Microsoft Store.'; break }
    winget upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>&1 | Winget-Lignes
}

'LogicielsMaj' {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Log 'winget absent : installe "Programme d''installation d''application" depuis le Microsoft Store.'; break }
    Log 'Mise à jour de tous les logiciels (peut être long)...'
    winget upgrade --all --include-unknown --silent --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Winget-Lignes
    Log 'Mise à jour des logiciels : terminé.'
}

# ------------------------------------------- SÉCURITÉ : ADWARE / PUP
'AdwareScan' {
    Log 'Recherche de logiciels publicitaires, PUP et pirates de navigateur...'
    $n = 0

    # 1. Programmes installés connus comme indésirables
    $pup = 'OneLaunch|Wave Browser|WaveBrowser|Shift Browser|WebNavigator|Web Companion|Lavasoft|ByteFence|Segurazo|SAntivirus|' +
           'Restoro|Reimage|PC Accelerate|PC Optimizer Pro|Driver Support|DriverUpdate|Slimware|SlimCleaner|MyPC Backup|' +
           'Search Baron|SearchAwesome|Conduit|Babylon|Ask Toolbar|MyWay|Yontoo|Mindspark|Coupon|Browser Assistant|' +
           'Hola Free VPN|Total AV|Advanced Mac|Reg Clean Pro|Systweak|Advanced SystemCare|WinZip Driver Updater|Smart PC Cleaner'
    $cles = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    Get-ItemProperty $cles -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and $_.DisplayName -match $pup } | ForEach-Object {
        $u = $_.QuietUninstallString; if (-not $u) { $u = $_.UninstallString }
        D ADW 'Programme' (Net $_.DisplayName) (Net "Éditeur : $($_.Publisher)") 'uninstall' (Net $u); $n++
    }

    # 2. Proxy imposé (pirate de navigation)
    $is = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    if ($is.ProxyEnable -eq 1 -and $is.ProxyServer) { D ADW 'Proxy' 'Serveur proxy activé' (Net $is.ProxyServer) 'proxy' '-'; $n++ }
    if ($is.AutoConfigURL) { D ADW 'Proxy' 'Script de configuration automatique' (Net $is.AutoConfigURL) 'proxy' '-'; $n++ }

    # 3. Navigateurs "gérés par une organisation" (stratégies imposées)
    foreach ($p in @('HKLM\SOFTWARE\Policies\Google\Chrome', 'HKCU\SOFTWARE\Policies\Google\Chrome',
                     'HKLM\SOFTWARE\Policies\Microsoft\Edge', 'HKCU\SOFTWARE\Policies\Microsoft\Edge',
                     'HKLM\SOFTWARE\Policies\BraveSoftware\Brave', 'HKLM\SOFTWARE\Policies\Mozilla\Firefox')) {
        $ps = $p -replace '^HKLM', 'HKLM:' -replace '^HKCU', 'HKCU:'
        if (Test-Path $ps) {
            $v = (Get-ItemProperty $ps -ErrorAction SilentlyContinue).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }
            $sous = @(Get-ChildItem $ps -ErrorAction SilentlyContinue).Count
            $suspect = @($v | Where-Object { $_.Name -match 'Homepage|NewTabPage|DefaultSearch|RestoreOnStartup|StartupURLs|ExtensionInstallForcelist|ProxySettings' }).Count -gt 0
            if ($sous -gt 0) { $suspect = $suspect -or (Test-Path "$ps\ExtensionInstallForcelist") }
            if ($suspect) { D ADW 'Navigateur' "Stratégie imposée : $p" 'Page d''accueil, recherche ou extensions forcées' 'policy' $p; $n++ }
        }
    }

    # 4. Fichier hosts modifié
    $hosts = 'C:\Windows\System32\drivers\etc\hosts'
    $lignes = @(Get-Content $hosts -ErrorAction SilentlyContinue | Where-Object { $_ -and $_.Trim() -notmatch '^#' -and $_.Trim() -ne '' })
    $lignes = @($lignes | Where-Object { $_ -notmatch '^\s*(127\.0\.0\.1|::1)\s+localhost\s*$' })
    if ($lignes.Count -gt 0) { D ADW 'Hosts' "Fichier hosts modifié ($($lignes.Count) ligne(s))" (Net ($lignes[0..([math]::Min(2, $lignes.Count - 1))] -join ' ; ')) 'hosts' '-'; $n++ }

    # 5. Tâches planifiées qui ouvrent des pubs ou lancent un programme caché
    Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' -and $_.TaskPath -notlike '\Microsoft\*' } | ForEach-Object {
        $t = $_
        foreach ($a in $t.Actions) {
            $ex = [string]$a.Execute; $ar = [string]$a.Arguments
            $navUrl = ($ex -match 'chrome|msedge|firefox|brave|opera|iexplore') -and ($ar -match 'https?://')
            $cache  = ($ex -match '\\AppData\\(Roaming|Local\\Temp)\\|\\Users\\Public\\') -and ($ex -match '\.(exe|vbs|js|cmd|bat)$')
            if ($navUrl -or $cache) {
                D ADW 'Tâche planifiée' (Net "$($t.TaskPath)$($t.TaskName)") (Net "$ex $ar") 'task' (Net "$($t.TaskPath)$($t.TaskName)"); $n++
            }
        }
    }

    # 6. Raccourcis de navigateur détournés (une adresse ajoutée à la fin)
    $dossiers = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory'),
                  "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar",
                  "$env:APPDATA\Microsoft\Windows\Start Menu\Programs", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs")
    $sh = New-Object -ComObject WScript.Shell
    foreach ($d in $dossiers) {
        Get-ChildItem -LiteralPath $d -Filter *.lnk -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
            $l = $sh.CreateShortcut($_.FullName)
            if ($l.TargetPath -match 'chrome|msedge|firefox|brave|opera' -and $l.Arguments -match 'https?://') {
                D ADW 'Raccourci' (Net $_.Name) (Net $l.Arguments) 'shortcut' (Net $_.FullName); $n++
            }
        }
    }

    # 7. Extensions de navigateur (à vérifier par toi)
    $profils = @{ 'Chrome' = "$env:LOCALAPPDATA\Google\Chrome\User Data"; 'Edge' = "$env:LOCALAPPDATA\Microsoft\Edge\User Data"; 'Brave' = "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data" }
    foreach ($nav in $profils.Keys) {
        Get-ChildItem -LiteralPath $profils[$nav] -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' } | ForEach-Object {
            Get-ChildItem -LiteralPath (Join-Path $_.FullName 'Extensions') -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $man = Get-ChildItem -LiteralPath $_.FullName -Recurse -Filter manifest.json -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($man) {
                    try {
                        $j = Get-Content $man.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                        $nom = [string]$j.name
                        if ($nom -like '__MSG_*') { $nom = $_.Name }
                        if ($j.chrome_url_overrides -or $j.chrome_settings_overrides) {
                            D ADW 'Extension' (Net "$nav : $nom") 'Modifie la page d''accueil, l''onglet ou le moteur de recherche' 'ext' $nav; $n++
                        } else {
                            D EXT (Net $nav) (Net $nom)
                        }
                    } catch { }
                }
            }
        }
    }

    D ADWCOUNT $n
    if ($n -eq 0) { Log 'Aucun élément suspect trouvé par cette analyse.' } else { Log "$n élément(s) suspect(s) trouvé(s)." }
}

'AdwareFix' {
    $p = $Arg.Split('|', 2); $type = $p[0]; $data = ''; if ($p.Count -gt 1) { $data = $p[1] }
    switch ($type) {
        'uninstall' {
            Log "Lancement de la désinstallation : $data"
            $data = $data -replace "'", '"'
            if ($data -match '^\s*"?([^"]+?\.exe)"?\s*(.*)$') {
                if ($Matches[2]) { Start-Process -FilePath $Matches[1] -ArgumentList $Matches[2] -Wait } else { Start-Process -FilePath $Matches[1] -Wait }
            }
            else { Start-Process cmd.exe -ArgumentList "/c $data" -WindowStyle Hidden -Wait }
            Log 'Désinstalleur terminé.'
        }
        'proxy' {
            Sauver-Cle 'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings' 'InternetSettings'
            $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
            Set-ItemProperty $k -Name ProxyEnable -Value 0 -Type DWord
            Remove-ItemProperty $k -Name ProxyServer, AutoConfigURL -ErrorAction SilentlyContinue
            Log 'Proxy et script de configuration automatique supprimés.'
        }
        'policy' {
            Sauver-Cle $data ('Strategie_' + (($data -split '\\')[-1]))
            & reg.exe delete $data /f 2>&1 | Out-Null
            Log "Stratégie supprimée : $data (redémarre le navigateur)."
        }
        'hosts' {
            $h = 'C:\Windows\System32\drivers\etc\hosts'
            Copy-Item $h (Join-Path $Sauvegardes "$($H)_hosts.txt") -Force
            "# Fichier hosts par défaut (réinitialisé par Optimiseur PC)`r`n# 127.0.0.1 localhost`r`n# ::1 localhost`r`n" | Set-Content $h -Encoding ASCII
            Log 'Fichier hosts réinitialisé (ancien fichier sauvegardé).'
        }
        'task' {
            # data = chemin complet de la tâche (« \Dossier\Nom ») : le « | » d'origine était remplacé par Net
            $i = $data.LastIndexOf('\'); $tp = $data.Substring(0, $i + 1); $tn = $data.Substring($i + 1)
            try { Disable-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction Stop | Out-Null; Log "Tâche désactivée : $tp$tn" }
            catch { Log "Impossible de désactiver la tâche $tp$tn : $($_.Exception.Message)" }
        }
        'shortcut' {
            Copy-Item -LiteralPath $data (Join-Path $Sauvegardes ("$($H)_" + (Split-Path $data -Leaf))) -Force
            $sh = New-Object -ComObject WScript.Shell; $l = $sh.CreateShortcut($data); $l.Arguments = ''; $l.Save()
            Log "Raccourci réparé : $data"
        }
        'ext' { Log "Ouvre $data, menu Extensions, et supprime l'extension signalée." }
    }
}

'DefenderPUA' {
    try {
        Set-MpPreference -PUAProtection Enabled -ErrorAction Stop
        Log 'Blocage des applications potentiellement indésirables activé dans Microsoft Defender.'
    } catch {
        Log 'Impossible de régler Defender : un autre antivirus (McAfee ?) le remplace sans doute.'
    }
    $k = 'HKCU:\Software\Microsoft\Edge\SmartScreenPuaEnabled'
    if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
    Set-ItemProperty $k -Name '(default)' -Value 1 -Type DWord -ErrorAction SilentlyContinue
    Log 'Blocage des téléchargements indésirables activé dans Microsoft Edge.'
}

'SafetyScanner' {
    $dest = Join-Path $env:TEMP 'msert.exe'
    Log 'Téléchargement de Microsoft Safety Scanner (environ 200 Mo)...'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri 'https://go.microsoft.com/fwlink/?LinkId=212732' -OutFile $dest -UseBasicParsing
        $sig = Get-AuthenticodeSignature $dest
        if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Microsoft') { Log 'Signature invalide : fichier supprimé, analyse annulée.'; Remove-Item $dest -Force; break }
        Log 'Fichier vérifié (signé par Microsoft). Analyse rapide en cours (10 à 30 min)...'
        if ($Arg -eq 'full') { Start-Process $dest -ArgumentList '/Q /F' -Wait } else { Start-Process $dest -ArgumentList '/Q' -Wait }
        $logf = "$env:SystemRoot\debug\msert.log"
        if (Test-Path $logf) { Get-Content $logf -Tail 25 | ForEach-Object { Log $_ } }
        Remove-Item $dest -Force -ErrorAction SilentlyContinue
        Log 'Microsoft Safety Scanner : terminé.'
    } catch { Log "Échec : $($_.Exception.Message)" }
}

# ---------------------------------------------------------- SECOURS
'DefenderOffline' {
    try {
        $st = Get-MpComputerStatus -ErrorAction Stop
        if (-not $st.AntivirusEnabled) { Log 'Microsoft Defender n''est pas l''antivirus actif (un autre antivirus, comme McAfee, le remplace) : analyse hors ligne impossible.'; break }
        Log 'Le PC va redémarrer pour l''analyse hors ligne...'
        Start-MpWScan -ErrorAction Stop
    } catch { Log "Analyse hors ligne impossible : $($_.Exception.Message)" }
}

'WinRE' {
    $re = (& reagentc.exe /info) -join ' '
    if ($re -match 'Disabled|D.sactiv') { & reagentc.exe /enable | Out-Null }
    Log 'Redémarrage vers l''environnement de récupération dans 10 secondes...'
    & shutdown.exe /r /o /t 10
}

# ---------------------------------------------------- CHANGER DE DISQUE
'Disques' {
    $sysDisk = (Get-Partition -DriveLetter C -ErrorAction SilentlyContinue).DiskNumber
    foreach ($d in (Get-Disk | Sort-Object Number)) {
        $pd = Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.DeviceId -eq [string]$d.Number } | Select-Object -First 1
        $media = 'Inconnu'; if ($pd) { $media = [string]$pd.MediaType }
        $bus = [string]$d.BusType
        $etat = [string]$d.HealthStatus
        if ($d.Number -eq $sysDisk) { $sys = 1 } else { $sys = 0 }
        $style = [string]$d.PartitionStyle
        D DISK $d.Number (Net $d.FriendlyName) $media $bus ([string][double]$d.Size) $style $sys $etat
        $parts = @(Get-Partition -DiskNumber $d.Number -ErrorAction SilentlyContinue | Sort-Object Offset)
        $fin = 0
        foreach ($p in $parts) {
            $lettre = ''; if ($p.DriveLetter) { $lettre = [string]$p.DriveLetter + ':' }
            $nom = switch -Regex ([string]$p.Type) { 'System' { 'Démarrage (EFI)' } 'Reserved' { 'Réservée' } 'Recovery' { 'Récupération' } default { 'Données' } }
            if ($p.IsHidden -and $nom -eq 'Données') { $nom = 'Cachée' }
            $label = ''; $dispo = ''
            if ($p.DriveLetter) { $v = Get-Volume -DriveLetter $p.DriveLetter -ErrorAction SilentlyContinue; if ($v) { $label = [string]$v.FileSystemLabel; $nom = 'Données'; if ($v.Size -gt 0) { $dispo = [string][double]$v.SizeRemaining } } }
            if ($lettre -eq 'C:') { $nom = 'Windows' }
            $gap = [double]$p.Offset - $fin
            if ($fin -gt 0 -and $gap -gt 104857600) { D PART $d.Number '' 'Non alloué' '' ([string]$gap) '' ([string]$fin) }
            D PART $d.Number $lettre $nom (Net $label) ([string][double]$p.Size) $p.PartitionNumber ([string][double]$p.Offset) $dispo
            $fin = [double]$p.Offset + [double]$p.Size
        }
        $reste = [double]$d.Size - $fin
        if ($parts.Count -eq 0) { $reste = [double]$d.Size }
        if ($reste -gt 104857600) { D PART $d.Number '' 'Non alloué' '' ([string]$reste) '' ([string]$fin) }
    }
    # Possibilité d'agrandir C:
    try {
        $c = Get-Partition -DriveLetter C
        $sup = Get-PartitionSupportedSize -DriveLetter C
        $gain = [double]$sup.SizeMax - [double]$c.Size
        if ($gain -gt 1073741824) { D CEXT ([string]$gain) }
        else {
            $apres = Get-Partition -DiskNumber $c.DiskNumber | Where-Object { $_.Offset -gt $c.Offset } | Sort-Object Offset | Select-Object -First 1
            $libreDisque = [double](Get-Disk -Number $c.DiskNumber).LargestFreeExtent
            if ($libreDisque -gt 1073741824 -and $apres) { D CBLOCK ([string]$libreDisque) (Net ([string]$apres.Type)) }
            else { D CEXT 0 }
        }
    } catch { D CEXT 0 }
    Log 'Inventaire des disques terminé.'
}

# ------------------------------------------------- ÉDITEUR DE PARTITIONS (curseurs)
'PartLimites' {
    $a = ([string]$Arg).Split('|')
    try {
        $s2 = Get-PartitionSupportedSize -DiskNumber ([int]$a[0]) -PartitionNumber ([int]$a[1]) -ErrorAction Stop
        D LIMITES $a[0] $a[1] ([string][double]$s2.SizeMin) ([string][double]$s2.SizeMax)
    } catch { D LIMITES $a[0] $a[1] 0 0; Log "Windows ne peut pas changer la taille de cette partition : $($_.Exception.Message)" }
}

'PartRedim' {
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $pn = [int]$a[1]; $t = [double]$a[2]
    $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn -ErrorAction SilentlyContinue
    if (-not $p) { Log 'Partition introuvable.'; break }
    if ([string]$p.Type -match 'System|Reserved|Recovery') { Log 'Sécurité : cette partition de Windows ne se modifie pas.'; break }
    $t = [math]::Floor($t / 1MB) * 1MB
    $s2 = Get-PartitionSupportedSize -DiskNumber $dn -PartitionNumber $pn
    if ($t -lt $s2.SizeMin) { $t = $s2.SizeMin }; if ($t -gt $s2.SizeMax) { $t = $s2.SizeMax }
    $l = if ($p.DriveLetter) { "$($p.DriveLetter):" } else { "partition $pn" }
    Log ("Changement de taille de {0} : {1} -> {2}..." -f $l, (Taille $p.Size), (Taille $t))
    try { Resize-Partition -DiskNumber $dn -PartitionNumber $pn -Size $t -ErrorAction Stop; Log "Terminé : $l fait maintenant $(Taille $t). Tes fichiers n'ont pas été touchés." }
    catch { Log "Échec : $($_.Exception.Message)" }
}

'PartCreer' {
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $off = [double]$a[1]; $t = [double]$a[2]; $nom = $a[3]
    if (-not $nom) { $nom = 'Données' }
    $offOrig = $off
    $off = [math]::Ceiling($off / 1MB) * 1MB
    $t = [math]::Floor(($t - ($off - $offOrig)) / 1MB) * 1MB
    $d = Get-Disk -Number $dn
    if ($d.PartitionStyle -eq 'RAW') { Initialize-Disk -Number $dn -PartitionStyle GPT -ErrorAction SilentlyContinue; Start-Sleep 2; $d = Get-Disk -Number $dn }
    $libre = [double]$d.Size - $off - 2MB
    if ($t -gt $libre) { $t = [math]::Floor($libre / 1MB) * 1MB }
    $plusGrand = [double]$d.LargestFreeExtent
    if ($plusGrand -gt 0 -and $t -gt $plusGrand) { $t = [math]::Floor($plusGrand / 1MB) * 1MB }
    Log "Création d'une partition « $nom » de $(Taille $t)..."
    try {
        # Disque vide : l'interface envoie l'offset 0 (impossible : table de partitions) -> Windows choisit l'emplacement
        if ($off -lt 1MB) { $np = New-Partition -DiskNumber $dn -Size $t -AssignDriveLetter -ErrorAction Stop }
        else { $np = New-Partition -DiskNumber $dn -Offset $off -Size $t -AssignDriveLetter -ErrorAction Stop }
        Start-Sleep 2
        Format-Volume -Partition $np -FileSystem NTFS -NewFileSystemLabel $nom -Confirm:$false -ErrorAction Stop | Out-Null
        $np = Get-Partition -DiskNumber $dn -PartitionNumber $np.PartitionNumber
        Log "Terminé : nouvelle partition $($np.DriveLetter): « $nom » prête à l'emploi."
    } catch { Log "Échec : $($_.Exception.Message)" }
}

'PartSuppr' {
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $pn = [int]$a[1]
    $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn -ErrorAction SilentlyContinue
    if (-not $p) { Log 'Partition introuvable.'; break }
    if ($p.DriveLetter -eq 'C' -or $p.IsBoot -or $p.IsSystem -or [string]$p.Type -match 'System|Reserved|Recovery') { Log 'Sécurité : on ne supprime jamais Windows ni ses partitions cachées.'; break }
    $l = if ($p.DriveLetter) { "$($p.DriveLetter):" } else { "partition $pn" }
    try { Remove-Partition -DiskNumber $dn -PartitionNumber $pn -Confirm:$false -ErrorAction Stop; Log "$l supprimée : sa place est maintenant libre (non allouée)." }
    catch { Log "Échec : $($_.Exception.Message)" }
}

# ------------------------------------------------- MENU CLIC DROIT : vérifier, réparer, formater, santé (v1.9.3)
'PartVerifier' {
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $pn = [int]$a[1]
    $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn -ErrorAction SilentlyContinue
    if (-not $p) { D DISKMSG bad 'Vérification' 'Partition introuvable.'; break }
    $l = if ($p.DriveLetter) { "$($p.DriveLetter):" } else { "partition $pn" }
    $v = $p | Get-Volume -ErrorAction SilentlyContinue
    if (-not $v -or -not $v.FileSystem) { D DISKMSG warn "Vérification de $l" 'Cette partition n''est pas formatée : il n''y a rien à vérifier.'; break }
    Log "Vérification de $l en lecture seule (rien n'est modifié)..."
    $res = ''
    try { $res = [string](Repair-Volume -ObjectId $v.ObjectId -Scan -ErrorAction Stop) }
    catch {
        if ($p.DriveLetter) { & chkdsk.exe "$($p.DriveLetter):" 2>&1 | Out-Null; $res = if ($LASTEXITCODE -eq 0) { 'NoErrorsFound' } else { 'ErreursChkdsk' } }
        else { $res = 'Impossible' }
    }
    $disque = Get-Disk -Number $dn -ErrorAction SilentlyContinue
    $sante = if ($disque -and [string]$disque.HealthStatus -ne 'Healthy') { "\n\nAttention : le disque lui-même signale un problème ($($disque.HealthStatus)). Sauvegarde tes fichiers rapidement." } else { '' }
    switch ($res) {
        'NoErrorsFound' { D DISKMSG $(if ($sante) { 'warn' } else { 'ok' }) "Vérification de $l" ("Aucune erreur trouvée : le système de fichiers ($($v.FileSystem)) est en bon état." + $sante) }
        'Impossible' { D DISKMSG warn "Vérification de $l" 'Windows ne sait pas vérifier cette partition (pas de lettre de lecteur).' }
        default { D DISKMSG warn "Vérification de $l" ("Des erreurs ont été trouvées sur $l.\n\nClic droit sur la partition > « Réparer les erreurs » pour les corriger." + $sante) }
    }
    Log "Vérification de $l terminée ($res)."
}

'PartReparer' {
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $pn = [int]$a[1]
    $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn -ErrorAction SilentlyContinue
    if (-not $p) { D DISKMSG bad 'Réparation' 'Partition introuvable.'; break }
    $l = if ($p.DriveLetter) { "$($p.DriveLetter):" } else { "partition $pn" }
    $v = $p | Get-Volume -ErrorAction SilentlyContinue
    if (-not $v -or -not $v.FileSystem) { D DISKMSG warn "Réparation de $l" 'Cette partition n''est pas formatée : il n''y a rien à réparer.'; break }
    if ($p.DriveLetter -and ("$($p.DriveLetter):" -eq $env:SystemDrive)) {
        # Partition de Windows : la réparation ne peut se faire qu'au redémarrage
        & fsutil.exe dirty set $env:SystemDrive 2>&1 | Out-Null
        Log "Réparation de $l programmée au prochain redémarrage."
        D DISKMSG ok "Réparation de $l" "La réparation de $l se fera au prochain redémarrage du PC.\n\nPendant quelques minutes, un écran noir affichera un pourcentage : ne pas éteindre le PC."
        break
    }
    Log "Réparation de $l (la partition est indisponible quelques instants)..."
    $res = ''
    try {
        $res = [string](Repair-Volume -ObjectId $v.ObjectId -Scan -ErrorAction Stop)
        if ($res -ne 'NoErrorsFound') { $res = [string](Repair-Volume -ObjectId $v.ObjectId -OfflineScanAndFix -ErrorAction Stop); if (-not $res) { $res = 'Repare' } }
    } catch {
        if ($p.DriveLetter) { & chkdsk.exe "$($p.DriveLetter):" /f /x 2>&1 | ForEach-Object { } ; $res = if ($LASTEXITCODE -le 1) { 'Repare' } else { 'Echec' } }
        else { $res = 'Echec' }
    }
    switch ($res) {
        'NoErrorsFound' { D DISKMSG ok "Réparation de $l" 'Aucune erreur : rien à réparer.' }
        'Echec' { D DISKMSG bad "Réparation de $l" "La réparation de $l n'a pas pu se faire. Si des fichiers y sont ouverts, ferme-les puis réessaie." }
        default { D DISKMSG ok "Réparation de $l" "Réparation de $l terminée." }
    }
    Log "Réparation de $l terminée ($res)."
}

'PartFormater' {
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $pn = [int]$a[1]; $fs = $a[2]; $nom = $a[3]
    if ($fs -notin 'NTFS', 'exFAT', 'FAT32') { $fs = 'NTFS' }
    if (-not $nom) { $nom = 'Données' }
    $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn -ErrorAction SilentlyContinue
    if (-not $p) { D DISKMSG bad 'Formatage' 'Partition introuvable.'; break }
    if (($p.DriveLetter -and "$($p.DriveLetter):" -eq $env:SystemDrive) -or $p.IsBoot -or $p.IsSystem -or [string]$p.Type -match 'System|Reserved|Recovery') {
        D DISKMSG bad 'Formatage refusé' 'Sécurité : on ne formate jamais Windows ni ses partitions cachées.'; break
    }
    if ($fs -eq 'FAT32' -and [double]$p.Size -gt 32GB) { D DISKMSG warn 'Formatage' 'Windows ne sait pas formater en FAT32 une partition de plus de 32 Go. Choisis exFAT (compatible clés USB, Mac, consoles récentes).'; break }
    $l = if ($p.DriveLetter) { "$($p.DriveLetter):" } else { "partition $pn" }
    Log "Formatage de $l en $fs (« $nom »)..."
    try {
        # Partition cachée ou d'un autre système (Linux, enregistreur TV...) : on la rend visible et on corrige son type MBR
        if ($p.IsHidden) { Set-Partition -DiskNumber $dn -PartitionNumber $pn -IsHidden $false -ErrorAction SilentlyContinue }
        if ((Get-Disk -Number $dn).PartitionStyle -eq 'MBR') { Set-Partition -DiskNumber $dn -PartitionNumber $pn -MbrType $(if ($fs -eq 'FAT32') { 12 } else { 7 }) -ErrorAction SilentlyContinue }
        $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn
        Format-Volume -Partition $p -FileSystem $fs -NewFileSystemLabel $nom -Confirm:$false -Force -ErrorAction Stop | Out-Null
        $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn
        if (-not $p.DriveLetter) { Add-PartitionAccessPath -DiskNumber $dn -PartitionNumber $pn -AssignDriveLetter -ErrorAction SilentlyContinue; $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn }
        $l2 = if ($p.DriveLetter) { "$($p.DriveLetter):" } else { $l }
        Log "Terminé : $l2 « $nom » est formatée en $fs et vide."
        D DISKMSG ok 'Formatage terminé' "$l2 « $nom » est formatée en $fs et prête à l'emploi."
    } catch { Log "Échec : $($_.Exception.Message)"; D DISKMSG bad 'Formatage' ("Le formatage a échoué : " + (Net $_.Exception.Message)) }
}

'PartAcces' {
    # Rendre accessible une partition cachée ou sans lettre (disque externe, ancien PC...)
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $pn = [int]$a[1]
    $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn -ErrorAction SilentlyContinue
    if (-not $p) { D DISKMSG bad 'Rendre accessible' 'Partition introuvable.'; break }
    if ($p.IsBoot -or $p.IsSystem -or [string]$p.Type -match 'System|Reserved|Recovery') { D DISKMSG bad 'Rendre accessible' 'Sécurité : les partitions cachées de Windows restent cachées.'; break }
    $d = Get-Disk -Number $dn
    if ($d.IsOffline) { Set-Disk -Number $dn -IsOffline $false -ErrorAction SilentlyContinue }
    if ($d.IsReadOnly) { Set-Disk -Number $dn -IsReadOnly $false -ErrorAction SilentlyContinue }
    if ($p.IsHidden) { try { Set-Partition -DiskNumber $dn -PartitionNumber $pn -IsHidden $false -ErrorAction Stop } catch { Log "Impossible d'enlever l'attribut « caché » : $($_.Exception.Message)" } }
    try { Set-Partition -DiskNumber $dn -PartitionNumber $pn -NoDefaultDriveLetter $false -ErrorAction SilentlyContinue } catch { }
    $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn
    if (-not $p.DriveLetter) {
        try { Add-PartitionAccessPath -DiskNumber $dn -PartitionNumber $pn -AssignDriveLetter -ErrorAction Stop } catch { Log "Attribution d'une lettre impossible : $($_.Exception.Message)" }
        Start-Sleep 2; $p = Get-Partition -DiskNumber $dn -PartitionNumber $pn
    }
    $v = $p | Get-Volume -ErrorAction SilentlyContinue
    $fs = if ($v) { [string]$v.FileSystem } else { '' }
    $typeMbr = if ($p.MbrType) { ' (type ' + ('0x{0:X2}' -f [int]$p.MbrType) + ')' } else { '' }
    if ($p.DriveLetter -and $fs -in 'NTFS', 'exFAT', 'FAT32', 'FAT', 'ReFS') {
        Log "Partition accessible en $($p.DriveLetter): ($fs)."
        D DISKMSG ok 'Partition accessible' "La partition est maintenant visible en $($p.DriveLetter): dans l'Explorateur ($fs)."
    } elseif ($p.DriveLetter) {
        Log "Lettre $($p.DriveLetter): donnée mais format non reconnu par Windows$typeMbr."
        D DISKMSG warn 'Format non reconnu' "La partition a reçu la lettre $($p.DriveLetter):, mais Windows ne reconnaît pas son format$typeMbr.\n\nElle vient sûrement d'un autre appareil : Linux, Mac, enregistreur TV, décodeur, console, caméra...\n\nPour l'utiliser sous Windows : clic droit > Formater (cela EFFACE son contenu). Si tu veux garder les fichiers, branche d'abord le disque sur l'appareil d'origine pour les récupérer."
    } else {
        D DISKMSG warn 'Rendre accessible' "Windows n'a pas pu donner de lettre à cette partition$typeMbr : son format n'est pas reconnu.\n\nPour l'utiliser sous Windows : clic droit > Formater, ou clic droit sur le titre du disque > Effacer tout le disque (cela EFFACE son contenu)."
    }
}

'DisqueEffacer' {
    # Efface tout un disque (jamais celui de Windows) et crée une seule partition prête à l'emploi
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $fs = $a[1]; $nom = $a[2]; $style = if ($a.Count -gt 3 -and $a[3] -eq 'MBR') { 'MBR' } else { 'GPT' }
    if ($fs -notin 'NTFS', 'exFAT', 'FAT32') { $fs = 'NTFS' }
    if (-not $nom) { $nom = 'Données' }
    $d = Get-Disk -Number $dn -ErrorAction SilentlyContinue
    if (-not $d) { D DISKMSG bad 'Effacer le disque' 'Disque introuvable.'; break }
    if ($fs -eq 'FAT32' -and [double]$d.Size -gt 32GB) { D DISKMSG warn 'Effacer le disque' 'Windows ne sait pas formater en FAT32 au-delà de 32 Go. Choisis exFAT.'; break }
    if ($style -eq 'MBR' -and [double]$d.Size -gt 2TB) { D DISKMSG warn 'Effacer le disque' 'Le mode MBR ne gère que 2 To : sur ce disque, choisis GPT.'; break }
    $sysDisk = (Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue).DiskNumber
    if ($d.IsBoot -or $d.IsSystem -or $dn -eq $sysDisk) { D DISKMSG bad 'Effacement refusé' 'Sécurité : on n''efface jamais le disque de Windows.'; break }
    Log "Effacement complet du disque $dn ($(Net $d.FriendlyName))..."
    try {
        if ($d.IsOffline) { Set-Disk -Number $dn -IsOffline $false -ErrorAction Stop }
        if ($d.IsReadOnly) { Set-Disk -Number $dn -IsReadOnly $false -ErrorAction Stop }
        if ($d.PartitionStyle -ne 'RAW') { Clear-Disk -Number $dn -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop }
        Start-Sleep 2
        Initialize-Disk -Number $dn -PartitionStyle $style -ErrorAction Stop
        Start-Sleep 2
        if ($style -eq 'MBR') { $np = New-Partition -DiskNumber $dn -UseMaximumSize -AssignDriveLetter -MbrType $(if ($fs -eq 'FAT32') { 'FAT32' } else { 'IFS' }) -ErrorAction Stop }
        else { $np = New-Partition -DiskNumber $dn -UseMaximumSize -AssignDriveLetter -ErrorAction Stop }
        Start-Sleep 2
        Format-Volume -Partition $np -FileSystem $fs -NewFileSystemLabel $nom -Confirm:$false -Force -ErrorAction Stop | Out-Null
        $np = Get-Partition -DiskNumber $dn -PartitionNumber $np.PartitionNumber
        Log "Terminé : le disque $dn est vide ($style), une seule partition $($np.DriveLetter): « $nom » en $fs."
        D DISKMSG ok 'Disque prêt' "Le disque $dn est effacé et prêt ($style) : une seule partition $($np.DriveLetter): « $nom » ($fs), visible dans l'Explorateur."
    } catch { Log "Échec : $($_.Exception.Message)"; D DISKMSG bad 'Effacer le disque' ("L'effacement a échoué : " + (Net $_.Exception.Message)) }
}

'DisqueSurface' {
    # Test de surface en LECTURE SEULE : lit tout le disque bloc par bloc (comme MiniTool / Hard Disk Sentinel)
    $dn = [int]$Arg
    $d = Get-Disk -Number $dn -ErrorAction SilentlyContinue
    if (-not $d) { D DISKMSG bad 'Test de surface' 'Disque introuvable.'; break }
    $rapport = Join-Path $env:ProgramData "OptimiseurPC\surface_disque$dn.txt"
    $code = @'
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class OpcBrut {
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
  public static extern SafeFileHandle CreateFile(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
}
"@
$taille = [double]__TAILLE__
Write-Host "Test de surface du disque __DN__ : __NOM__" -ForegroundColor Cyan
Write-Host ("Taille : {0:N0} Go. Lecture seule : aucun fichier n'est modifié." -f ($taille / 1GB))
Write-Host "Tu peux continuer à utiliser le PC. Ne débranche pas le disque pendant le test." -ForegroundColor Yellow
Write-Host ''
$h = [OpcBrut]::CreateFile('\\.\PhysicalDrive__DN__', 0x80000000, 3, [IntPtr]::Zero, 3, 0, [IntPtr]::Zero)
if ($h.IsInvalid) { Write-Host 'Impossible d''ouvrir le disque.' -ForegroundColor Red; return }
$fs = New-Object IO.FileStream($h, [IO.FileAccess]::Read, 1, $false)
$bloc = 1MB; $buf = New-Object byte[] $bloc; $sect = New-Object byte[] 4096
$pos = [double]0; $mauvais = 0; $lents = 0; $debut = Get-Date; $dernier = -1; $liste = New-Object Collections.Generic.List[string]
$sw = New-Object Diagnostics.Stopwatch
while ($pos -lt $taille) {
    $n = [int][math]::Min($bloc, $taille - $pos)
    $n = $n - ($n % 4096); if ($n -le 0) { break }
    $sw.Restart()
    try { $fs.Position = $pos; [void]$fs.Read($buf, 0, $n) }
    catch {
        # bloc illisible : on le relit secteur par secteur pour compter les secteurs abîmés
        for ($o = 0; $o -lt $n; $o += 4096) {
            try { $fs.Position = $pos + $o; [void]$fs.Read($sect, 0, 4096) } catch { $mauvais++; if ($liste.Count -lt 200) { $liste.Add(('{0:N0} Mo' -f (($pos + $o) / 1MB))) } }
        }
    }
    if ($sw.ElapsedMilliseconds -gt 1500) { $lents++ }
    $pos += $n
    $pc = [int](100 * $pos / $taille)
    if ($pc -ne $dernier) {
        $dernier = $pc
        $ecoule = ((Get-Date) - $debut).TotalSeconds
        $vit = if ($ecoule -gt 0) { $pos / 1MB / $ecoule } else { 0 }
        $reste = if ($vit -gt 0) { [TimeSpan]::FromSeconds(($taille - $pos) / 1MB / $vit) } else { [TimeSpan]::Zero }
        D DISKPROG __DN__ $pc ("{0:N0} Mo/s  -  secteurs illisibles : {1}  -  zones lentes : {2}  -  reste environ {3:hh\:mm}" -f $vit, $mauvais, $lents, $reste)
    }
}
$fs.Close()
$duree = (Get-Date) - $debut
$vitM = $taille / 1MB / [math]::Max(1, $duree.TotalSeconds)
Write-Host ''; Write-Host ''
$res = @("Test de surface du disque __DN__ (__NOM__) le $(Get-Date -Format 'dd/MM/yyyy HH:mm')", ("Durée : {0:hh\:mm\:ss}   Vitesse moyenne : {1:N0} Mo/s" -f $duree, $vitM), "Secteurs illisibles : $mauvais", "Zones lentes (plus de 1,5 s pour 1 Mo) : $lents")
if ($mauvais -gt 0) { $res += 'Emplacements (premiers) : ' + ($liste -join ', ') }
$res | Set-Content '__RAPPORT__' -Encoding UTF8
if ($mauvais -eq 0 -and $lents -eq 0) { Write-Host 'RÉSULTAT : surface en parfait état.' -ForegroundColor Green }
elseif ($mauvais -eq 0) { Write-Host "RÉSULTAT : aucun secteur illisible, mais $lents zone(s) lente(s) : le disque fatigue. Surveille sa santé." -ForegroundColor Yellow }
else {
    Write-Host "RÉSULTAT : $mauvais secteur(s) illisible(s)." -ForegroundColor Red
    Write-Host '1) Copie TOUT DE SUITE tes fichiers importants ailleurs.' -ForegroundColor Red
    Write-Host '2) Ensuite : clic droit sur le disque > « Réparer les secteurs défectueux », ou « Remise à zéro complète » s''il ne contient plus rien d''utile.'
    Write-Host '3) Si le nombre augmente d''un test à l''autre, le disque est en fin de vie : remplace-le.'
}
$conseil = if ($mauvais -gt 0) { "\n\n1) Copie TOUT DE SUITE tes fichiers importants ailleurs.\n2) Ensuite : clic droit sur le disque > « Réparer les secteurs défectueux », ou « Remise à zéro complète » s'il ne contient plus rien d'utile.\n3) Si le nombre augmente d'un test à l'autre, le disque est en fin de vie : remplace-le." } elseif ($lents -gt 0) { "\n\nAucun secteur illisible, mais des zones lentes : le disque fatigue, surveille sa santé." } else { "\n\nSurface en parfait état." }
D DISKMSG $(if ($mauvais -gt 0) { 'bad' } elseif ($lents -gt 0) { 'warn' } else { 'ok' }) 'Test de surface terminé' (($res -join '\n') + $conseil)
'@
    $code = $code.Replace('__DN__', [string]$dn).Replace('__TAILLE__', [string][double]$d.Size).Replace('__NOM__', (Net $d.FriendlyName).Replace("'", ' ')).Replace('__RAPPORT__', $rapport)
    D DISKPROG $dn 0 'Démarrage du test de surface...'
    Fenetre-Longue "Test de surface" $code
}

'DisqueSecteurs' {
    # Répare les secteurs défectueux en gardant les fichiers (chkdsk /r sur chaque partition du disque)
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $seule = if ($a.Count -gt 1) { $a[1] } else { '' }
    $parts = @(Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and (-not $seule -or [string]$_.PartitionNumber -eq $seule) })
    $sys = $env:SystemDrive.TrimEnd(':')
    $lettres = @($parts | Where-Object { [string]$_.DriveLetter -ne $sys } | ForEach-Object { [string]$_.DriveLetter })
    $avecC = @($parts | Where-Object { [string]$_.DriveLetter -eq $sys }).Count -gt 0
    if ($avecC) { & fsutil.exe dirty set $env:SystemDrive 2>&1 | Out-Null; Log "Réparation de $env:SystemDrive programmée au prochain redémarrage." }
    if (-not $lettres) {
        if ($avecC) { D DISKMSG ok 'Réparation' "La partition de Windows ($env:SystemDrive) sera vérifiée et réparée au prochain redémarrage du PC (écran noir avec pourcentage, ne pas éteindre)." }
        else { D DISKMSG warn 'Réparation' 'Aucune partition avec une lettre sur ce disque : rends-la d''abord accessible (clic droit sur la partition).' }
        break
    }
    if (Disque-Inquietant $dn) { Log 'ATTENTION : la santé de ce disque est mauvaise ; la réparation le fait travailler et peut accélérer sa panne.' }
    $bilan = @(); $i = 0
    foreach ($l in $lettres) {
        $i++
        D DISKPROG $dn -1 "Réparation de ${l}: ($i/$($lettres.Count)) : lecture de chaque secteur, les fichiers sont conservés..."
        Log "=== Réparation de ${l}: ==="
        & chkdsk.exe "${l}:" /r /x 2>&1 | ForEach-Object { $t = ([string]$_).Trim(); if ($t -and $t -notmatch '\d+\s*%|pourcent|percent') { Log $t } }
        if ($LASTEXITCODE -le 1) { $bilan += "${l}: réparé (secteurs abîmés mis de côté, fichiers conservés)." } else { $bilan += "${l}: des erreurs n'ont pas pu être corrigées : sauvegarde tes fichiers et pense à remplacer le disque." }
    }
    if ($avecC) { $bilan += "$env:SystemDrive sera réparé au prochain redémarrage du PC." }
    D DISKMSG $(if ($bilan -match 'pas pu') { 'warn' } else { 'ok' }) 'Réparation des secteurs terminée' ($bilan -join '\n')
}

'DisqueZero' {
    # « Formatage bas niveau » des outils de réparation : écrit des zéros sur TOUT le disque (le disque remplace lui-même ses secteurs abîmés)
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $style = if ($a[1] -eq 'MBR') { 'mbr' } else { 'gpt' }; $fs = if ($a[2] -eq 'exFAT') { 'exfat' } else { 'ntfs' }
    if (Disque-Windows $dn) { D DISKMSG bad 'Remise à zéro refusée' 'Sécurité : on n''efface jamais le disque de Windows.'; break }
    $d = Get-Disk -Number $dn
    $pd = Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.DeviceId -eq [string]$dn } | Select-Object -First 1
    if ($pd -and [string]$pd.MediaType -eq 'SSD') { D DISKMSG warn 'Remise à zéro' 'Ce disque est un SSD : écrire des zéros partout l''userait pour rien (il gère seul ses cellules abîmées).\n\nUtilise plutôt « Effacer tout le disque et le préparer » : c''est rapide et Windows prévient le SSD que tout est libre.'; break }
    if ($style -eq 'mbr' -and [double]$d.Size -gt 2TB) { D DISKMSG warn 'Remise à zéro' 'Le mode MBR ne gère que 2 To : choisis GPT pour ce disque.'; break }
    $script = Join-Path $env:TEMP "OptimiseurPC_zero_$dn.txt"
    "select disk $dn`r`nonline disk noerr`r`nattributes disk clear readonly noerr`r`nclean all`r`nconvert $style`r`ncreate partition primary`r`nformat fs=$fs label=Donnees quick`r`nassign`r`n" | Set-Content $script -Encoding ASCII
    $heures = [math]::Max(1, [math]::Round([double]$d.Size / 1GB / 360))
    D DISKPROG $dn -1 "Écriture de zéros sur tout le disque (environ $heures h sur un disque interne, plus en USB). Ne débranche pas le disque."
    Log "Remise à zéro complète du disque $dn ($(Net $d.FriendlyName))..."
    $debut = Get-Date
    & diskpart.exe /s $script 2>&1 | ForEach-Object { $t = ([string]$_).Trim(); if ($t) { Log $t } }
    $code = $LASTEXITCODE
    Remove-Item $script -Force -ErrorAction SilentlyContinue
    $duree = '{0:hh\:mm}' -f ((Get-Date) - $debut)
    if ($code -eq 0) { D DISKMSG ok 'Remise à zéro terminée' "Le disque $dn a été entièrement remis à zéro en $duree. Il est vide et prêt ($fs, $style).\n\nConseil : relance « Santé du disque » puis « Test de surface » pour vérifier que les secteurs abîmés ont été remplacés." }
    else { D DISKMSG bad 'Remise à zéro' "La remise à zéro du disque $dn s'est arrêtée (code $code) après $duree. Le disque a peut-être des secteurs trop abîmés : regarde « Santé du disque »." }
}

'DisqueStyle' {
    # Conversion GPT <-> MBR d'un disque VIDE (Windows ne sait pas le faire sans effacer)
    $a = ([string]$Arg).Split('|'); $dn = [int]$a[0]; $style = if ($a[1] -eq 'MBR') { 'MBR' } else { 'GPT' }
    if (Disque-Windows $dn) { D DISKMSG bad 'Conversion refusée' 'Sécurité : le disque de Windows ne se convertit pas ici.'; break }
    $d = Get-Disk -Number $dn
    $utiles = @(Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { [string]$_.Type -notmatch 'Reserved' })
    if ($utiles.Count -gt 0) { D DISKMSG warn 'Conversion' "Le disque contient encore $($utiles.Count) partition(s). Pour le convertir en $style sans programme payant, il doit être vide : utilise « Effacer tout le disque et le préparer » en choisissant $style."; break }
    if ($style -eq 'MBR' -and [double]$d.Size -gt 2TB) { D DISKMSG warn 'Conversion' 'Le mode MBR ne gère que 2 To : ce disque doit rester en GPT.'; break }
    try {
        if ($d.PartitionStyle -ne 'RAW') { Clear-Disk -Number $dn -RemoveOEM -RemoveData -Confirm:$false -ErrorAction Stop; Start-Sleep 2 }
        Initialize-Disk -Number $dn -PartitionStyle $style -ErrorAction Stop
        D DISKMSG ok 'Conversion' "Le disque $dn est maintenant en $style. Clic droit sur son espace libre > « Créer une partition ici »."
    } catch { D DISKMSG bad 'Conversion' ("La conversion a échoué : " + (Net $_.Exception.Message)) }
}

'MiseANiveau' {
    # Après une mise à jour : on remet à jour, en silence, tout ce que l'ancienne version avait installé
    # (copie du moteur des tâches, surveillance, entretien, filtre, mode Jeu...). Ne change aucun choix de l'utilisateur.
    Log "Application des correctifs de la nouvelle version..."
    $null = Copier-Moteur
    function Etape-Interne($a, $g) { $h = @{ Action = $a; Dossier = $Dossier }; if ($g) { $h.Arg = $g }; try { & $PSCommandPath @h } catch { Log ("Correctif $a : " + $_.Exception.Message) } }
    if (Get-ScheduledTask -TaskName 'Optimiseur PC - Surveillance' -ErrorAction SilentlyContinue) { Etape-Interne 'Surveillance' 'on' }
    if (Get-ScheduledTask -TaskName 'Optimiseur PC - Entretien' -ErrorAction SilentlyContinue) { Etape-Interne 'Entretien' 'on' }
    Etape-Interne 'Filtre' 'etat'
    Etape-Interne 'ModeJeuEtat' ''
    # Nettoyage des fichiers temporaires laissés par les anciennes versions
    Get-ChildItem $env:TEMP -Filter 'OptimiseurPC_*' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) -and $_.Name -notmatch 'erreur' } | Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
    Log 'Correctifs appliqués.'
}

'DisqueSante' {
    $dn = [int]$Arg
    $d = Get-Disk -Number $dn -ErrorAction SilentlyContinue
    $pd = Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.DeviceId -eq [string]$dn } | Select-Object -First 1
    if (-not $d) { D DISKMSG bad 'Santé du disque' 'Disque introuvable.'; break }
    $rc = $null; if ($pd) { $rc = $pd | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue }
    $l = @()
    $etat = [string]$d.HealthStatus
    $l += "État général : " + $(if ($etat -eq 'Healthy') { 'bon' } elseif ($etat -eq 'Warning') { 'à surveiller' } elseif ($etat -eq 'Unhealthy') { 'MAUVAIS' } else { $etat })
    if ($rc) {
        if ($rc.Temperature) { $l += "Température : $($rc.Temperature) °C" + $(if ($rc.TemperatureMax) { " (maximum supporté : $($rc.TemperatureMax) °C)" } else { '' }) }
        if ($rc.Wear -ne $null) { $l += "Usure : $($rc.Wear) %" + $(if ($rc.Wear -ge 90) { '  -> presque usé, prévoir son remplacement' } else { '' }) }
        if ($rc.PowerOnHours) { $l += "Temps d'utilisation : $($rc.PowerOnHours) heures (environ $([math]::Round($rc.PowerOnHours / 24)) jours)" }
        if ($rc.StartStopCycleCount) { $l += "Allumages : $($rc.StartStopCycleCount)" }
        $l += "Erreurs de lecture non corrigées : $([int]$rc.ReadErrorsUncorrected)" + $(if ($rc.ReadErrorsUncorrected -gt 0) { '  -> SAUVEGARDE TES FICHIERS' } else { '' })
        $l += "Erreurs d'écriture non corrigées : $([int]$rc.WriteErrorsUncorrected)"
    } else { $l += "Ce disque ne donne pas plus de détails à Windows (clé USB ou boîtier externe)." }
    $niv = if ($etat -ne 'Healthy' -or ($rc -and ($rc.ReadErrorsUncorrected -gt 0 -or $rc.Wear -ge 90))) { 'warn' } else { 'ok' }
    D DISKMSG $niv "Santé du disque $dn — $(Net $d.FriendlyName)" ($l -join '\n')
    Log "Santé du disque $dn : $etat."
}

'AgrandirC' {
    $c = Get-Partition -DriveLetter C
    $sup = Get-PartitionSupportedSize -DriveLetter C
    if (([double]$sup.SizeMax - [double]$c.Size) -lt 1073741824) { Log 'Aucun espace libre juste après C: : rien à agrandir.'; break }
    Log ("Agrandissement de C: de {0} à {1}..." -f (Taille $c.Size), (Taille $sup.SizeMax))
    try {
        Resize-Partition -DriveLetter C -Size $sup.SizeMax -ErrorAction Stop
        Log 'C: a été agrandi : tout l''espace du disque est maintenant utilisable.'
    } catch { Log "Échec : $($_.Exception.Message)" }
}

# ------------------------------------------------- TEMPÉRATURE PROCESSEUR
'Lhm' {
    function Trouver-Lhm {
        $c = @()
        $man = Join-Path $Dossier 'Outils\outils.json'
        if (Test-Path $man) { try { $l = @(Lire-Manifeste $man | Where-Object { $_.id -eq 'lhm' }); if ($l) { $c += (Join-Path (Join-Path $Dossier 'Outils') $l[0].chemin) } } catch { } }
        $c += @("$env:ProgramFiles\LibreHardwareMonitor\LibreHardwareMonitor.exe")
        $c += @(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Directory -Filter 'LibreHardwareMonitor*' -ErrorAction SilentlyContinue |
                ForEach-Object { Get-ChildItem $_.FullName -Recurse -Filter 'LibreHardwareMonitor.exe' -ErrorAction SilentlyContinue } | ForEach-Object { $_.FullName })
        return ($c | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1)
    }
    if (Get-Process LibreHardwareMonitor -ErrorAction SilentlyContinue) { Log 'LibreHardwareMonitor tourne déjà : la température va s''afficher dans quelques secondes.'; break }
    $exe = Trouver-Lhm
    if (-not $exe) {
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Log 'winget absent : télécharge LibreHardwareMonitor sur https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases'; break }
        Log 'Installation de LibreHardwareMonitor avec winget...'
        winget install --id LibreHardwareMonitor.LibreHardwareMonitor -e --silent --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Winget-Lignes
        $exe = Trouver-Lhm
    }
    if (-not $exe) { Log 'LibreHardwareMonitor introuvable après installation.'; break }
    Log "Lancement de $exe"
    Start-Process -FilePath $exe
    Log 'Dans LibreHardwareMonitor : menu Options > coche « Start Minimized », « Minimize To Tray » et « Run On Windows Startup ».'
    Log 'La température du processeur s''affichera dans le tableau de bord d''ici 15 secondes.'
}

# ------------------------------------------------------ CONFIDENTIALITÉ
'Confidentialite' {
    $choix = $Arg.Split(',')
    $ed = (Get-CimInstance Win32_OperatingSystem).Caption
    Log "Édition : $ed"
    function Val($chemin, $nom, $valeur, $type = 'DWord') {
        if (-not (Test-Path $chemin)) { New-Item -Path $chemin -Force | Out-Null }
        Set-ItemProperty -Path $chemin -Name $nom -Value $valeur -Type $type -ErrorAction SilentlyContinue
    }
    function Sauve($cle) { Sauver-Cle $cle ('Confidentialite_' + (($cle -split '\\')[-1])) }

    if ($choix -contains 'telem') {
        Sauve 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'
        if ($ed -match 'Enterprise|Entreprise|Education|Éducation') { $niv = 0 } else { $niv = 1 }
        Val 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' $niv
        Val 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'DoNotShowFeedbackNotifications' 1
        Val 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'DisableOneSettingsDownloads' 1
        foreach ($s in 'DiagTrack', 'dmwappushservice') {
            $svc = Get-Service $s -ErrorAction SilentlyContinue
            if ($svc) {
                "$s=$((Get-CimInstance Win32_Service -Filter "Name='$s'").StartMode)" | Out-File (Join-Path $Sauvegardes "$($H)_service_$s.txt") -Encoding UTF8
                Stop-Service $s -Force -ErrorAction SilentlyContinue
                Set-Service $s -StartupType Disabled -ErrorAction SilentlyContinue
            }
        }
        if ($niv -eq 0) { Log 'Télémétrie désactivée (niveau 0) et service de télémétrie arrêté.' }
        else { Log 'Télémétrie réduite au minimum autorisé par ton édition (« données requises ») et service de télémétrie (DiagTrack) arrêté : l''envoi régulier est coupé.' }
    }
    if ($choix -contains 'adid') {
        Sauve 'HKCU\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo'
        Val 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 0
        Val 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1
        Log 'Identifiant publicitaire désactivé.'
    }
    if ($choix -contains 'tailored') {
        Sauve 'HKCU\Software\Microsoft\Windows\CurrentVersion\Privacy'
        Val 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled' 0
        Val 'HKCU:\Software\Microsoft\Siuf\Rules' 'NumberOfSIUFInPeriod' 0
        Log 'Expériences personnalisées et demandes de commentaires désactivées.'
    }
    if ($choix -contains 'activity') {
        Sauve 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System'
        Val 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableActivityFeed' 0
        Val 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'PublishUserActivities' 0
        Val 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'UploadUserActivities' 0
        Log 'Historique d''activité désactivé.'
    }
    if ($choix -contains 'ink') {
        Sauve 'HKCU\Software\Microsoft\InputPersonalization'
        Val 'HKCU:\Software\Microsoft\InputPersonalization' 'RestrictImplicitInkCollection' 1
        Val 'HKCU:\Software\Microsoft\InputPersonalization' 'RestrictImplicitTextCollection' 1
        Val 'HKCU:\Software\Microsoft\InputPersonalization\TrainedDataStore' 'HarvestContacts' 0
        Val 'HKCU:\Software\Microsoft\Personalization\Settings' 'AcceptedPrivacyPolicy' 0
        Log 'Collecte de la frappe et de l''écriture manuscrite désactivée.'
    }
    if ($choix -contains 'tasks') {
        $taches = @('\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
                    '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
                    '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
                    '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
                    '\Microsoft\Windows\Autochk\Proxy',
                    '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector',
                    '\Microsoft\Windows\Feedback\Siuf\DmClient',
                    '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload')
        $n = 0
        foreach ($t in $taches) {
            $chem = ($t.Substring(0, $t.LastIndexOf('\') + 1)); $nom = $t.Substring($t.LastIndexOf('\') + 1)
            if (Disable-ScheduledTask -TaskPath $chem -TaskName $nom -ErrorAction SilentlyContinue) { $n++ }
        }
        Log "$n tâche(s) planifiée(s) de collecte désactivée(s)."
    }
    if ($choix -contains 'wersend') {
        Sauve 'HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting'
        Val 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1
        Log 'Envoi des rapports d''erreurs à Microsoft désactivé.'
    }
    if ($choix -contains 'ads') {
        Sauve 'HKCU\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
        $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
        foreach ($v in 'SilentInstalledAppsEnabled', 'SystemPaneSuggestionsEnabled', 'SoftLandingEnabled', 'RotatingLockScreenOverlayEnabled',
                       'PreInstalledAppsEnabled', 'OemPreInstalledAppsEnabled', 'SubscribedContent-338387Enabled', 'SubscribedContent-338388Enabled',
                       'SubscribedContent-338389Enabled', 'SubscribedContent-353694Enabled', 'SubscribedContent-353696Enabled', 'SubscribedContent-310093Enabled') { Val $k $v 0 }
        Val 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' 'ScoobeSystemSettingEnabled' 0
        Val 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'Start_IrisRecommendations' 0
        Val 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ShowSyncProviderNotifications' 0
        Log 'Suggestions, publicités et installations automatiques d''applications désactivées.'
    }
    if ($choix -contains 'bing') {
        Sauve 'HKCU\Software\Microsoft\Windows\CurrentVersion\Search'
        Val 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'BingSearchEnabled' 0
        Val 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1
        Log 'Recherche Bing dans le menu Démarrer désactivée (effet après redémarrage).'
    }
    if ($choix -contains 'widgets') {
        Sauve 'HKLM\SOFTWARE\Policies\Microsoft\Dsh'
        Val 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 0
        Log 'Widgets et actualités de la barre des tâches désactivés (effet après redémarrage).'
    }
    if ($choix -contains 'copilot') {
        Val 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
        Val 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1
        Log 'Copilot intégré et Recall (captures d''écran automatiques) désactivés.'
    }
    if ($choix -contains 'bgapps') {
        Sauve 'HKLM\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy'
        Val 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' 'LetAppsRunInBackground' 2
        Log 'Applications du Microsoft Store bloquées en arrière-plan.'
    }
    Log 'Terminé. Certains réglages prennent effet après un redémarrage.'
}

'ConfidentialiteRetablir' {
    Log 'Rétablissement des réglages Windows par défaut...'
    $pol = @(
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection', 'AllowTelemetry', 'DoNotShowFeedbackNotifications', 'DisableOneSettingsDownloads'),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo', 'DisabledByGroupPolicy'),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'EnableActivityFeed', 'PublishUserActivities', 'UploadUserActivities'),
        @('HKCU:\Software\Policies\Microsoft\Windows\Explorer', 'DisableSearchBoxSuggestions'),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Dsh', 'AllowNewsAndInterests'),
        @('HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot', 'TurnOffWindowsCopilot'),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI', 'DisableAIDataAnalysis'),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy', 'LetAppsRunInBackground'),
        @('HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting', 'Disabled'),
        @('HKCU:\Software\Microsoft\Siuf\Rules', 'NumberOfSIUFInPeriod'))
    foreach ($p in $pol) { if (Test-Path $p[0]) { Remove-ItemProperty -Path $p[0] -Name $p[1..($p.Count - 1)] -ErrorAction SilentlyContinue } }
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' -Name Enabled -Value 1 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' -Name TailoredExperiencesWithDiagnosticDataEnabled -Value 1 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -Name BingSearchEnabled -Value 1 -Type DWord -ErrorAction SilentlyContinue
    foreach ($v in 'RestrictImplicitInkCollection', 'RestrictImplicitTextCollection') { Set-ItemProperty 'HKCU:\Software\Microsoft\InputPersonalization' -Name $v -Value 0 -Type DWord -ErrorAction SilentlyContinue }
    $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
    foreach ($v in 'SystemPaneSuggestionsEnabled', 'SoftLandingEnabled', 'RotatingLockScreenOverlayEnabled', 'SubscribedContent-338388Enabled', 'SubscribedContent-338389Enabled', 'SubscribedContent-353694Enabled', 'SubscribedContent-353696Enabled') {
        Set-ItemProperty $k -Name $v -Value 1 -Type DWord -ErrorAction SilentlyContinue
    }
    Set-Service DiagTrack -StartupType Automatic -ErrorAction SilentlyContinue; Start-Service DiagTrack -ErrorAction SilentlyContinue
    Set-Service dmwappushservice -StartupType Manual -ErrorAction SilentlyContinue
    foreach ($t in @('\Microsoft\Windows\Customer Experience Improvement Program\Consolidator', '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
                     '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser', '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
                     '\Microsoft\Windows\Autochk\Proxy', '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector',
                     '\Microsoft\Windows\Feedback\Siuf\DmClient', '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload')) {
        $chem = ($t.Substring(0, $t.LastIndexOf('\') + 1)); $nom = $t.Substring($t.LastIndexOf('\') + 1)
        Enable-ScheduledTask -TaskPath $chem -TaskName $nom -ErrorAction SilentlyContinue | Out-Null
    }
    Log 'Réglages de confidentialité remis par défaut. Redémarre le PC.'
}

'BloatListe' {
    $liste = [ordered]@{
        'Microsoft.BingNews' = @('Actualités Microsoft', 'Fil d''actualités avec publicités')
        'Microsoft.BingSearch' = @('Recherche Bing', 'Application de recherche Bing')
        'Microsoft.GetHelp' = @('Obtenir de l''aide', 'Assistant d''aide en ligne de Microsoft')
        'Microsoft.Getstarted' = @('Astuces', 'Conseils et publicités pour les produits Microsoft')
        'Microsoft.MicrosoftSolitaireCollection' = @('Solitaire', 'Jeux de cartes avec publicités')
        'Microsoft.People' = @('Contacts', 'Ancienne application de contacts')
        'Microsoft.WindowsFeedbackHub' = @('Hub de commentaires', 'Envoie tes avis à Microsoft')
        'Microsoft.MicrosoftOfficeHub' = @('Microsoft 365 (Office)', 'Raccourci publicitaire vers l''abonnement Office (ne supprime pas Word/Excel)')
        'Microsoft.549981C3F5F10' = @('Cortana', 'Ancien assistant vocal, abandonné par Microsoft')
        'Clipchamp.Clipchamp' = @('Clipchamp', 'Montage vidéo en ligne')
        'MicrosoftTeams' = @('Teams (personnel)', 'Messagerie Teams grand public')
        'MSTeams' = @('Teams', 'Messagerie Teams (garde-la si tu l''utilises pour le travail)')
        'Microsoft.PowerAutomateDesktop' = @('Power Automate', 'Automatisation pour entreprises')
        'Microsoft.Todos' = @('Microsoft To Do', 'Listes de tâches')
        'Microsoft.WindowsMaps' = @('Cartes', 'Cartes hors ligne')
        'Microsoft.MixedReality.Portal' = @('Portail de réalité mixte', 'Pour casques de réalité virtuelle Windows')
        'Microsoft.SkypeApp' = @('Skype', 'Service arrêté par Microsoft')
        'Microsoft.ZuneVideo' = @('Films et TV', 'Ancien lecteur vidéo')
        'Microsoft.Windows.DevHome' = @('Dev Home', 'Outil pour développeurs, abandonné')
        'Microsoft.Copilot' = @('Copilot', 'Assistant IA de Microsoft')
        'Microsoft.YourPhone' = @('Lien avec le mobile', 'Relie un téléphone au PC')
    }
    $tiers = 'king\.com|Disney|Facebook|Instagram|TikTok|AmazonVideo|SpotifyAB|LinkedIn|Netflix|Twitter|Hulu|PandoraMedia|DolbyLaboratories\.DolbyAccess|McAfee'
    $pkgs = @(Get-AppxPackage -ErrorAction SilentlyContinue)
    $n = 0
    foreach ($id in $liste.Keys) {
        $p = $pkgs | Where-Object { $_.Name -eq $id } | Select-Object -First 1
        if ($p) { D BLOAT $p.Name (Net $liste[$id][0]) (Net $liste[$id][1]); $n++ }
    }
    foreach ($p in ($pkgs | Where-Object { $_.Name -match $tiers -and -not $_.IsFramework })) {
        D BLOAT $p.Name (Net ($p.Name -replace '^[^.]+\.', '')) 'Application tierce préinstallée'; $n++
    }
    Log "$n application(s) préinstallée(s) trouvée(s)."
}

'BloatSupprimer' {
    foreach ($nom in $Arg.Split(',')) {
        if (-not $nom) { continue }
        $p = Get-AppxPackage -Name $nom -ErrorAction SilentlyContinue
        foreach ($x in $p) {
            try { Remove-AppxPackage -Package $x.PackageFullName -ErrorAction Stop; Log "Supprimée : $nom" }
            catch { Log "Impossible de supprimer $nom : $($_.Exception.Message)" }
        }
    }
    Log 'Terminé. Ces applications peuvent être réinstallées depuis le Microsoft Store si besoin.'
}

# ---------------------------------------------------------- DÉPANNAGE
'Son' {
    Log 'Réparation du son...'
    foreach ($s in 'AudioEndpointBuilder', 'Audiosrv') { Set-Service $s -StartupType Automatic -ErrorAction SilentlyContinue }
    Restart-Service AudioEndpointBuilder -Force -ErrorAction SilentlyContinue
    Restart-Service Audiosrv -Force -ErrorAction SilentlyContinue
    Log '  Services audio redémarrés.'
    $desact = @(Get-PnpDevice -Class AudioEndpoint, MEDIA -ErrorAction SilentlyContinue | Where-Object { $_.Present -and $_.Status -eq 'Error' -and $_.Problem -eq 'CM_PROB_DISABLED' })
    foreach ($d in $desact) { Enable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction SilentlyContinue; Log "  Réactivé : $($d.FriendlyName)" }
    & pnputil.exe /scan-devices *> $null
    Log '  Détection du matériel relancée.'
    Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Status -eq 'OK') { $e = 'OK' } else { $e = 'PROBLÈME' }
        Log "  [$e] $($_.FriendlyName)"
    }
    Log 'Si le son ne revient pas : vérifie la sortie choisie (icône haut-parleur en bas à droite) et le pilote audio dans la page Pilotes.'
}

'Reseau' {
    Log 'Réparation du réseau...'
    $avant = Test-Connection 1.1.1.1 -Count 1 -Quiet -ErrorAction SilentlyContinue
    Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Disabled' } | ForEach-Object {
        Enable-NetAdapter -Name $_.Name -Confirm:$false -ErrorAction SilentlyContinue; Log "  Carte réseau réactivée : $($_.Name)"
    }
    & ipconfig.exe /flushdns *> $null;  Log '  Cache DNS vidé.'
    & netsh.exe winsock reset *> $null; Log '  Winsock réinitialisé.'
    & netsh.exe int ip reset *> $null;  Log '  Pile TCP/IP réinitialisée.'
    & ipconfig.exe /renew *> $null;     Log '  Adresse IP renouvelée.'
    $apres = Test-Connection 1.1.1.1 -Count 1 -Quiet -ErrorAction SilentlyContinue
    $dns = $false; try { $dns = [bool](Resolve-DnsName microsoft.com -ErrorAction Stop) } catch { }
    if ($apres -and $dns) { Log 'Internet fonctionne.' } elseif ($apres) { Log 'La connexion marche mais les noms de sites ne répondent pas (DNS) : redémarre le PC et la box.' }
    else { Log 'Toujours pas d''accès à Internet : REDÉMARRE le PC (indispensable après ces réparations), puis vérifie la box.' }
    if (-not $avant) { Log 'Rappel : un redémarrage est nécessaire pour terminer la réparation.' }
}

'PeriphErreurs' {
    $n = 0
    Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Error' } | ForEach-Object {
        $hw = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_HardwareIds -ErrorAction SilentlyContinue).Data | Select-Object -First 1
        $nom = $_.FriendlyName; if (-not $nom) { $nom = 'Périphérique inconnu' }
        D DEV (Net $_.InstanceId) (Net $nom) (Net ([string]$_.Class)) (Net ([string]$_.Problem)) (Net ([string]$hw)); $n++
    }
    D DEVCOUNT $n
    if ($n -eq 0) { Log 'Aucun périphérique en erreur.' } else { Log "$n périphérique(s) en erreur." }
}

'PeriphRedemarrer' {
    Disable-PnpDevice -InstanceId $Arg -Confirm:$false -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    Enable-PnpDevice -InstanceId $Arg -Confirm:$false -ErrorAction SilentlyContinue
    $d = Get-PnpDevice -InstanceId $Arg -ErrorAction SilentlyContinue
    Log "Périphérique redémarré : $($d.FriendlyName) — état : $($d.Status)"
}

'PeriphReinstaller' {
    & pnputil.exe /remove-device "$Arg" 2>&1 | Winget-Lignes
    & pnputil.exe /scan-devices 2>&1 | Winget-Lignes
    Log 'Périphérique retiré puis redétecté : Windows a réinstallé son pilote.'
}

'Fantomes' {
    $n = 0
    Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { -not $_.Present -and $_.Class -notin @('Volume', 'VolumeSnapshot', 'SoftwareDevice', 'SoftwareComponent', 'System') } | ForEach-Object {
        $nom = $_.FriendlyName; if (-not $nom) { $nom = $_.InstanceId }
        D GHOST (Net $_.InstanceId) (Net $nom) (Net ([string]$_.Class)); $n++
    }
    D GHOSTCOUNT $n
    Log "$n ancien(s) périphérique(s) non branché(s) trouvé(s)."
}

'FantomesSupprimer' {
    $n = 0
    $ids = Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { -not $_.Present -and $_.Class -notin @('Volume', 'VolumeSnapshot', 'SoftwareDevice', 'SoftwareComponent', 'System') } | ForEach-Object { $_.InstanceId }
    foreach ($id in $ids) {
        & pnputil.exe /remove-device "$id" *> $null
        if ($LASTEXITCODE -eq 0) { $n++ }
    }
    Log "$n ancien(s) périphérique(s) supprimé(s) de la liste de Windows."
}

'Resolution' {
    $basique = $false
    foreach ($v in (Get-CimInstance Win32_VideoController)) {
        Log ("{0} : {1} x {2} à {3} Hz" -f $v.Name, $v.CurrentHorizontalResolution, $v.CurrentVerticalResolution, $v.CurrentRefreshRate)
        if ($v.Name -match 'Basic Display|Carte graphique de base|Basic Render') { $basique = $true }
    }
    if ($basique) { D RES basic; Log 'PROBLÈME : l''écran utilise le pilote de secours de Windows. Installe le pilote de ta carte graphique (page Pilotes).' }
    else { D RES ok; Log 'Le pilote de la carte graphique est bien installé. Pour changer la résolution : Paramètres > Écran (choisis la valeur « recommandée »).' }
}

# ------------------------------------------------------------ PILOTES (v1.3)
'PilotesListe' {
    $lim = (Get-Date).AddYears(-3)
    $n = 0; $vieux = 0
    Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue |
        Where-Object { $_.DeviceName -and $_.DriverProviderName -and $_.DriverProviderName -notmatch '^Microsoft' } |
        Sort-Object DriverDate | ForEach-Object {
            $date = ''; $v = 0
            if ($_.DriverDate) { $date = ([datetime]$_.DriverDate).ToString('yyyy-MM-dd'); if ([datetime]$_.DriverDate -lt $lim) { $v = 1; $vieux++ } }
            $hw = [string]$_.HardWareID
            D DRVI (Net $_.DeviceName) (Net $_.DriverProviderName) (Net $_.DriverVersion) $date $v (Net $hw); $n++
        }
    Log "$n pilote(s) de fabricants installé(s), dont $vieux de plus de 3 ans."
}

'PilotesSauver' {
    $dest = Join-Path $Arg ("Pilotes_" + $env:COMPUTERNAME + "_" + (Get-Date -Format 'yyyy-MM-dd'))
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    Log "Sauvegarde des pilotes dans $dest (quelques minutes)..."
    & pnputil.exe /export-driver * "$dest" *> $null
    $nb = @(Get-ChildItem $dest -Recurse -Filter *.inf -ErrorAction SilentlyContinue).Count
    $t = (Get-ChildItem $dest -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    Log ("Sauvegarde terminée : {0} pilote(s), {1}." -f $nb, (Taille $t))
    Log 'Garde ce dossier sur une clé USB : il permet de réinstaller tes pilotes sans Internet (bouton « Restaurer »).'
}

'PilotesRestaurer' {
    Log "Installation des pilotes depuis $Arg ..."
    & pnputil.exe /add-driver "$Arg\*.inf" /subdirs /install 2>&1 | Winget-Lignes
    Log 'Restauration terminée. Redémarre le PC si Windows le demande.'
}

# ---------------------------------------------------------------- JEUX
'Composants' {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Log 'winget absent : installe « Programme d''installation d''application » depuis le Microsoft Store.'; break }
    $ids = [ordered]@{
        'Microsoft.VCRedist.2015+.x64' = 'Visual C++ 2015-2022 (64 bits)'
        'Microsoft.VCRedist.2015+.x86' = 'Visual C++ 2015-2022 (32 bits)'
        'Microsoft.VCRedist.2013.x64'  = 'Visual C++ 2013 (64 bits)'
        'Microsoft.VCRedist.2013.x86'  = 'Visual C++ 2013 (32 bits)'
        'Microsoft.VCRedist.2010.x64'  = 'Visual C++ 2010 (64 bits)'
        'Microsoft.VCRedist.2010.x86'  = 'Visual C++ 2010 (32 bits)'
        'Microsoft.DirectX'            = 'DirectX (bibliothèques des anciens jeux)'
        'Microsoft.DotNet.DesktopRuntime.8' = '.NET Desktop Runtime 8'
        'Microsoft.XNARedist'          = 'XNA Framework 4.0 (jeux indépendants)'
    }
    foreach ($id in $ids.Keys) {
        Log "▸ $($ids[$id])..."
        $out = winget install --id $id -e --silent --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Out-String
        $out = Utf8-Repare $out
        if ($LASTEXITCODE -eq 0) { Log '    installé ou mis à jour' }
        elseif ($LASTEXITCODE -eq -1978335189 -or $out -match 'already installed|déjà installé|No available upgrade|Aucune mise à niveau') { Log '    déjà à jour' }
        else { Log "    non installé (code $LASTEXITCODE)" }
    }
    Log 'Composants de jeu : terminé.'
}

'ModeJeu' {
    $etat = Join-Path $Sauvegardes 'mode_jeu.json'
    $services = 'WSearch', 'SysMain', 'DiagTrack', 'MapsBroker', 'wuauserv', 'DoSvc', 'WerSvc'
    if ($Arg -eq 'on') {
        if (Test-Path $etat) { Log 'Le mode Jeu est déjà actif.'; D JEU on; break }
        $plan = ((powercfg /getactivescheme) -join ' ')
        $guid = ''; if ($plan -match '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})') { $guid = $Matches[1] }
        $arretes = @()
        foreach ($s in $services) {
            $x = Get-Service $s -ErrorAction SilentlyContinue
            if ($x -and $x.Status -eq 'Running') { Stop-Service $s -Force -ErrorAction SilentlyContinue; $arretes += $s }
        }
        @{ plan = $guid; services = $arretes } | ConvertTo-Json | Set-Content $etat -Encoding UTF8
        powercfg /setactive SCHEME_MIN | Out-Null
        if (-not (Test-Path 'HKCU:\Software\Microsoft\GameBar')) { New-Item 'HKCU:\Software\Microsoft\GameBar' -Force | Out-Null }
        Set-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -Name AutoGameModeEnabled -Value 1 -Type DWord
        [GC]::Collect()
        Log ("Mode Jeu ACTIVÉ : performances maximales, {0} service(s) mis en pause ({1})." -f $arretes.Count, ($arretes -join ', '))
        Log 'Pense à le désactiver après avoir joué (Windows Update est en pause pendant ce temps). Il se coupe aussi tout seul au redémarrage du PC.'
        D JEU on
    } else {
        if (-not (Test-Path $etat)) { Log 'Le mode Jeu n''était pas actif.'; D JEU off; break }
        $e = Get-Content $etat -Raw | ConvertFrom-Json
        foreach ($s in @($e.services)) { Start-Service $s -ErrorAction SilentlyContinue }
        if ($e.plan) { powercfg /setactive $e.plan | Out-Null }
        Remove-Item $etat -Force
        Log 'Mode Jeu DÉSACTIVÉ : services et plan d''alimentation remis comme avant.'
        D JEU off
    }
}

'ModeJeuEtat' {
    # v1.9.3 : le mode Jeu se coupe tout seul au redémarrage du PC (les services en pause sont repartis avec Windows)
    $mj = Join-Path $Sauvegardes 'mode_jeu.json'
    if ((Test-Path $mj) -and (Get-Item $mj).LastWriteTime -lt (Get-CimInstance Win32_OperatingSystem).LastBootUpTime) {
        & $PSCommandPath -Action ModeJeu -Arg off -Dossier $Dossier
        Log 'Mode Jeu coupé automatiquement au redémarrage du PC.'
    } elseif (Test-Path $mj) { D JEU on } else { D JEU off }
}

# ------------------------------------------------------- FICHE SYSTÈME
'FicheSysteme' {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $rv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    D SYSG 'Windows'
    D SYS 'Édition' (Net $os.Caption)
    D SYS 'Version' (Net ("{0} (build {1}.{2})" -f $rv.DisplayVersion, $rv.CurrentBuild, $rv.UBR))
    D SYS 'Installé le' ($os.InstallDate.ToString('dd/MM/yyyy'))
    $up = (Get-Date) - $os.LastBootUpTime
    D SYS 'Allumé depuis' ("{0} j {1} h {2} min" -f $up.Days, $up.Hours, $up.Minutes)
    D SYS 'Nom du PC' (Net $env:COMPUTERNAME)

    D SYSG 'Ordinateur'
    D SYS 'Fabricant / modèle' (Net "$($cs.Manufacturer) $($cs.Model)")
    $bb = Get-CimInstance Win32_BaseBoard
    D SYS 'Carte mère' (Net "$($bb.Manufacturer) $($bb.Product)")
    $bios = Get-CimInstance Win32_BIOS
    D SYS 'BIOS' (Net ("{0} du {1}" -f $bios.SMBIOSBIOSVersion, $bios.ReleaseDate.ToString('dd/MM/yyyy')))
    $sn = [string]$bios.SerialNumber
    if ($sn) { D SYS 'Numéro de série' (Net $sn) }

    D SYSG 'Processeur'
    foreach ($c in (Get-CimInstance Win32_Processor)) {
        D SYS 'Modèle' (Net $c.Name.Trim())
        D SYS 'Cœurs / threads' ("{0} cœurs, {1} threads" -f $c.NumberOfCores, $c.NumberOfLogicalProcessors)
        D SYS 'Fréquence max' ("{0:N2} GHz" -f ($c.MaxClockSpeed / 1000))
    }

    D SYSG 'Mémoire vive'
    D SYS 'Total' (Taille $cs.TotalPhysicalMemory)
    $mods = @(Get-CimInstance Win32_PhysicalMemory)
    $slots = (Get-CimInstance Win32_PhysicalMemoryArray -ErrorAction SilentlyContinue | Measure-Object MemoryDevices -Sum).Sum
    D SYS 'Barrettes' ("{0} utilisée(s) sur {1} emplacement(s)" -f $mods.Count, $slots)
    foreach ($m in $mods) {
        $v = $m.ConfiguredClockSpeed; if (-not $v) { $v = $m.Speed }
        D SYS (Net $m.DeviceLocator) (Net ("{0} — {1} MT/s — {2} {3}" -f (Taille $m.Capacity), $v, ([string]$m.Manufacturer).Trim(), ([string]$m.PartNumber).Trim()))
    }

    D SYSG 'Carte graphique'
    $cles = Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue
    foreach ($g in (Get-CimInstance Win32_VideoController)) {
        $vram = 0
        foreach ($k in $cles) { $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue; if ($p.DriverDesc -eq $g.Name -and $p.'HardwareInformation.qwMemorySize') { $vram = [double]$p.'HardwareInformation.qwMemorySize' } }
        $txt = $g.Name; if ($vram -gt 0) { $txt += " — " + (Taille $vram) }
        D SYS 'Modèle' (Net $txt)
        D SYS 'Pilote' (Net ("{0} du {1}" -f $g.DriverVersion, ([datetime]$g.DriverDate).ToString('dd/MM/yyyy')))
        D SYS 'Affichage' ("{0} x {1} à {2} Hz" -f $g.CurrentHorizontalResolution, $g.CurrentVerticalResolution, $g.CurrentRefreshRate)
    }

    D SYSG 'Stockage'
    foreach ($d in (Get-PhysicalDisk -ErrorAction SilentlyContinue | Sort-Object DeviceId)) {
        D SYS (Net $d.FriendlyName) (Net ("{0} — {1} {2} — {3}" -f (Taille $d.Size), $d.MediaType, $d.BusType, $d.HealthStatus))
    }

    D SYSG 'Réseau'
    foreach ($a in (Get-NetAdapter -Physical -ErrorAction SilentlyContinue)) {
        D SYS (Net $a.Name) (Net ("{0} — {1} — {2}" -f $a.InterfaceDescription, $a.Status, $a.LinkSpeed))
    }
    Log 'Fiche système prête.'
}

# ------------------------------------------------- BOÎTE À OUTILS (GitHub)
'OutilsTelecharger' {
    # Arg = dossier Outils de destination. Télécharge la dernière version officielle (Releases GitHub),
    # vérifie l'empreinte SHA-256 publiée par GitHub, et tient à jour outils.json + LICENCES.txt.
    $dest = $Arg; if (-not $dest) { $dest = Join-Path $Dossier 'Outils' }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $entetes = @{ 'User-Agent' = 'OptimiseurPC-CedricBoboch'; 'Accept' = 'application/vnd.github+json' }
    $catalogue = @(
        @{ id = 'lhm'; nom = 'LibreHardwareMonitor'; repo = 'LibreHardwareMonitor/LibreHardwareMonitor'; motif = '^LibreHardwareMonitor.*\.zip$'; prefere = 'net472'; type = 'zip'; lancer = 'LibreHardwareMonitor.exe'
           desc = 'Températures, ventilateurs et tensions du processeur, de la carte graphique et des disques.' },
        @{ id = 'rustdesk'; nom = 'RustDesk'; repo = 'rustdesk/rustdesk'; motif = '^rustdesk-[\d.]+-x86_64\.exe$'; prefere = ''; type = 'exe'; lancer = ''
           desc = 'Aide à distance gratuite, sans compte : ton ami te donne son identifiant et son mot de passe temporaire.' },
        @{ id = 'ventoy'; nom = 'Ventoy'; repo = 'ventoy/Ventoy'; motif = '^ventoy-[\d.]+-windows\.zip$'; prefere = ''; type = 'zip'; lancer = 'Ventoy2Disk.exe'
           desc = 'Transforme une clé USB en clé de secours qui démarre plusieurs fichiers ISO (antivirus, Rescuezilla, Windows...).' },
        @{ id = 'rufus'; nom = 'Rufus'; repo = 'pbatard/rufus'; motif = '^rufus-[\d.]+p\.exe$'; prefere = ''; type = 'exe'; lancer = ''
           desc = 'Crée une clé USB d''installation de Windows ou de Linux à partir d''un fichier ISO.' },
        @{ id = 'bcu'; nom = 'Bulk Crap Uninstaller'; repo = 'BCUninstaller/Bulk-Crap-Uninstaller'; motif = '_portable\.(zip|7z)$'; prefere = ''; type = 'zip'; lancer = 'BCUninstaller.exe'
           desc = 'Désinstalle plusieurs logiciels d''un coup et nettoie les restes qu''ils laissent (dossiers, registre).' },
        @{ id = 'windirstat'; nom = 'WinDirStat'; repo = 'windirstat/windirstat'; motif = '(?i)windirstat.*\.zip$'; prefere = 'x64'; type = 'zip'; lancer = 'WinDirStat.exe'
           desc = 'Carte en couleurs de ce qui remplit le disque : on voit d''un coup d''œil les gros fichiers.' },
        @{ id = 'clamav'; nom = 'ClamAV (antivirus libre)'; repo = 'Cisco-Talos/clamav'; motif = '(?i)win.*x64.*\.zip$'; prefere = ''; type = 'zip'; lancer = 'clamscan.exe'
           desc = 'Moteur antivirus libre (Cisco Talos) : sert de « deuxième avis » pour analyser un dossier ou une clé USB.' },
        @{ id = 'rescuezilla'; nom = 'Rescuezilla'; repo = 'rescuezilla/rescuezilla'; motif = '64bit.*\.iso$'; prefere = 'resolute'; type = 'iso'; lancer = ''
           desc = 'Clonage de disque et sauvegarde complète, depuis une clé USB de secours (bouton « Préparer la clé de secours »).' },
        @{ id = 'winutil'; nom = 'WinUtil (Chris Titus Tech)'; repo = 'ChrisTitusTech/winutil'; motif = '^winutil\.ps1$'; prefere = ''; type = 'ps1'; lancer = ''
           desc = 'Outil avancé de réglages Windows (installation de logiciels, confidentialité, réparations). Pour utilisateurs avertis.' }
    )
    $fManif = Join-Path $dest 'outils.json'
    $manif = @{}
    if (Test-Path $fManif) { try { (Get-Content $fManif -Raw -Encoding UTF8 | ConvertFrom-Json) | ForEach-Object { $manif[$_.id] = $_ } } catch { } }
    $ok = 0; $maj = 0
    $seulsPresents = ($env:OPC_SEULS_PRESENTS -eq '1')
    foreach ($o in $catalogue) {
        if ($seulsPresents -and -not $manif[$o.id]) { continue }
        try {
            $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$($o.repo)/releases/latest" -Headers $entetes -TimeoutSec 30
            $assets = @($rel.assets | Where-Object { $_.name -match $o.motif })
            if ($o.prefere) { $p = @($assets | Where-Object { $_.name -match $o.prefere }); if ($p.Count -gt 0) { $assets = $p } }
            if ($assets.Count -eq 0) { Log "  $($o.nom) : aucun fichier Windows trouvé dans la version $($rel.tag_name)."; continue }
            $a = $assets[0]
            $deja = $manif[$o.id]
            $dossierOutil = Join-Path $dest $o.id
            if ($deja -and $deja.version -eq $rel.tag_name -and (Test-Path (Join-Path $dest $deja.chemin))) { Log "  $($o.nom) $($rel.tag_name) : déjà à jour."; $ok++; continue }
            Log "  $($o.nom) $($rel.tag_name) : téléchargement de $($a.name) ($([math]::Round($a.size / 1MB, 1)) Mo)..."
            $tmp = Join-Path $env:TEMP ("opc_" + $a.name)
            Invoke-WebRequest -Uri $a.browser_download_url -OutFile $tmp -UseBasicParsing -Headers @{ 'User-Agent' = 'OptimiseurPC-CedricBoboch' } -TimeoutSec 600
            $verif = 'empreinte non publiée par GitHub'
            if ($a.digest -and $a.digest -like 'sha256:*') {
                $h = (Get-FileHash $tmp -Algorithm SHA256).Hash.ToLower()
                if ($h -ne $a.digest.Substring(7).ToLower()) { Remove-Item $tmp -Force; Log "  $($o.nom) : EMPREINTE INCORRECTE, fichier rejeté."; continue }
                $verif = 'empreinte SHA-256 vérifiée'
            }
            $actifs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($dossierOutil + '\', [StringComparison]::OrdinalIgnoreCase) })
            if ($actifs.Count -gt 0) {
                if ($o.id -eq 'rustdesk') { Remove-Item $tmp -Force; Log "  $($o.nom) : en cours d'utilisation, mise à jour reportée."; continue }
                $actifs | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 2
            }
            if (Test-Path $dossierOutil) { Remove-Item $dossierOutil -Recurse -Force -ErrorAction Stop }
            New-Item -ItemType Directory -Force -Path $dossierOutil | Out-Null
            if ($o.type -eq 'zip') {
                if ($a.name -like '*.7z') { & "$env:SystemRoot\System32\tar.exe" -xf $tmp -C $dossierOutil 2>&1 | Out-Null }
                else { Expand-Archive -Path $tmp -DestinationPath $dossierOutil -Force }
                Remove-Item $tmp -Force
                $exe = Get-ChildItem $dossierOutil -Recurse -Filter $o.lancer -ErrorAction SilentlyContinue | Sort-Object { if ($_.FullName -match 'x64|64') { 0 } else { 1 } }, { $_.FullName.Length } | Select-Object -First 1
                if (-not $exe) { Log "  $($o.nom) : $($o.lancer) introuvable dans l'archive."; continue }
                $chemin = $exe.FullName.Substring($dest.TrimEnd('\').Length + 1)
            } else {
                Move-Item $tmp (Join-Path $dossierOutil $a.name) -Force
                $chemin = Join-Path $o.id $a.name
            }
            if ($o.id -eq 'clamav') { Maj-ClamAV (Split-Path (Join-Path $dest $chemin) -Parent) }
            $lic = ''
            try { $lic = [string](Invoke-RestMethod -Uri "https://api.github.com/repos/$($o.repo)" -Headers $entetes -TimeoutSec 30).license.spdx_id } catch { }
            $manif[$o.id] = [pscustomobject]@{ id = $o.id; nom = $o.nom; version = [string]$rel.tag_name; chemin = $chemin; type = $o.type; desc = $o.desc
                                               licence = $lic; repo = $o.repo; source = "https://github.com/$($o.repo)/tree/$($rel.tag_name)"; date = (Get-Date -Format 'yyyy-MM-dd') }
            Log "  $($o.nom) $($rel.tag_name) : installé ($verif, licence $lic)."
            $ok++; $maj++
        } catch {
            if ($manif[$o.id]) { Log "  $($o.nom) : pas de connexion à GitHub, la version $($manif[$o.id].version) déjà présente est conservée." }
            else { Log "  $($o.nom) : impossible de le télécharger ($($_.Exception.Message))." }
        }
    }
    # Signatures ClamAV : toujours rafraîchies (elles changent chaque jour)
    if ($manif['clamav']) { Maj-ClamAV (Split-Path (Join-Path $dest $manif['clamav'].chemin) -Parent) }

    # SDIO : pas sur GitHub. On passe par le paquet Chocolatey, vérifié par leurs modérateurs, qui donne l'adresse officielle et l'empreinte.
    if (-not $seulsPresents -or $manif['sdio']) { try {
        $nup = Join-Path $env:TEMP 'opc_sdio.nupkg'
        Invoke-WebRequest -Uri 'https://community.chocolatey.org/api/v2/package/sdio' -OutFile $nup -UseBasicParsing -TimeoutSec 120
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $z = [IO.Compression.ZipFile]::OpenRead($nup)
        $spec = $z.Entries | Where-Object { $_.FullName -like '*.nuspec' } | Select-Object -First 1
        $ver = ''; if ($spec) { $r = New-Object IO.StreamReader($spec.Open()); $xml = [xml]$r.ReadToEnd(); $r.Close(); $ver = [string]$xml.package.metadata.version }
        $inst = $z.Entries | Where-Object { $_.FullName -match 'chocolateyinstall\.ps1$' } | Select-Object -First 1
        $zipInterne = $z.Entries | Where-Object { $_.FullName -match '^tools/.*\.zip$' } | Select-Object -First 1
        $script = ''; if ($inst) { $r = New-Object IO.StreamReader($inst.Open()); $script = $r.ReadToEnd(); $r.Close() }
        $deja = $manif['sdio']
        if ($deja -and $deja.version -eq $ver -and (Test-Path (Join-Path $dest $deja.chemin))) { Log "  SDIO $ver : déjà à jour." }
        else {
            $tmpz = Join-Path $env:TEMP 'opc_sdio.zip'
            if ($zipInterne) {
                $s = $zipInterne.Open(); $f = [IO.File]::Create($tmpz); $s.CopyTo($f); $f.Close(); $s.Close()
                $verifS = 'fichier inclus dans le paquet Chocolatey vérifié'
            } else {
                $url = ''; $sum = ''
                if ($script -match "url(64bit)?\s*=\s*['""]([^'""]+)['""]") { $url = $Matches[2] }
                if ($script -match "checksum(64)?\s*=\s*['""]([0-9a-fA-F]{64})['""]") { $sum = $Matches[2].ToLower() }
                if (-not $url) { throw 'adresse de téléchargement introuvable dans le paquet' }
                Invoke-WebRequest -Uri $url -OutFile $tmpz -UseBasicParsing -UserAgent 'Wget' -TimeoutSec 600
                if ($sum) {
                    if ((Get-FileHash $tmpz -Algorithm SHA256).Hash.ToLower() -ne $sum) { Remove-Item $tmpz -Force; throw 'EMPREINTE INCORRECTE, fichier rejeté' }
                    $verifS = 'empreinte SHA-256 vérifiée'
                } else { $verifS = 'empreinte non publiée' }
            }
            $dSdio = Join-Path $dest 'sdio'
            if (Test-Path $dSdio) { Remove-Item $dSdio -Recurse -Force -ErrorAction SilentlyContinue }
            Expand-Archive -Path $tmpz -DestinationPath $dSdio -Force
            Remove-Item $tmpz -Force
            $exe = Get-ChildItem $dSdio -Recurse -Filter 'SDIO_x64*.exe' | Select-Object -First 1
            if (-not $exe) { $exe = Get-ChildItem $dSdio -Recurse -Filter 'SDIO*.exe' | Select-Object -First 1 }
            if ($exe) {
                $manif['sdio'] = [pscustomobject]@{ id = 'sdio'; nom = 'Snappy Driver Installer Origin'; version = $ver; chemin = $exe.FullName.Substring($dest.TrimEnd('\').Length + 1); type = 'exe'
                    desc = 'Dernier recours pour les pilotes introuvables par Windows Update. Télécharge seulement les packs dont ce PC a besoin (Internet nécessaire à ce moment-là).'
                    licence = 'GPL-3.0'; repo = 'sourceforge.net/projects/snappy-driver-installer-origin'; source = 'https://sourceforge.net/projects/snappy-driver-installer-origin/'; date = (Get-Date -Format 'yyyy-MM-dd') }
                Log "  SDIO $ver : installé ($verifS)."
            } else { Log '  SDIO : programme introuvable dans l''archive.' }
        }
        $z.Dispose(); Remove-Item $nup -Force -ErrorAction SilentlyContinue
    } catch { if ($manif['sdio']) { Log "  SDIO : pas de connexion, version $($manif['sdio'].version) conservée." } else { Log "  SDIO : impossible de le télécharger ($($_.Exception.Message))." } } }

    # --- Antivirus Live CD (4MLinux + ClamAV, GPLv3) : image « hybride » à écrire sur une clé USB
    if (-not $seulsPresents -or $manif['avlive']) { try {
        $rss = [xml](Invoke-WebRequest -Uri 'https://sourceforge.net/projects/antiviruslivecd/rss?path=/hybrid' -UseBasicParsing -TimeoutSec 60).Content
        $item = @($rss.rss.channel.item | Where-Object { $_.title.'#cdata-section' -match 'hybrid\.iso$' -or [string]$_.title -match 'hybrid\.iso$' }) | Select-Object -First 1
        if (-not $item) { throw 'image introuvable dans le flux SourceForge' }
        $md5 = ''; try { $md5 = [string]$item.content.hash.'#text' } catch { }
        if (-not $md5) { $m = [regex]::Match($rss.OuterXml, 'hybrid\.iso.{0,600}?algo="md5">([0-9a-f]{32})', 'Singleline'); if ($m.Success) { $md5 = $m.Groups[1].Value } }
        $ver = ([string]$item.pubDate).Trim()
        $deja = $manif['avlive']
        if ($deja -and $deja.version -eq $ver -and (Test-Path (Join-Path $dest $deja.chemin))) { Log "  Antivirus Live CD : déjà à jour."; $ok++ }
        else {
            Log '  Antivirus Live CD : téléchargement (environ 210 Mo)...'
            $tmpi = Join-Path $env:TEMP 'opc_avlive.iso'
            Invoke-WebRequest -Uri 'https://sourceforge.net/projects/antiviruslivecd/files/hybrid/hybrid.iso/download' -OutFile $tmpi -UseBasicParsing -UserAgent 'Wget/1.21.4' -TimeoutSec 1200
            if ((Get-Item $tmpi).Length -lt 50MB) { Remove-Item $tmpi -Force; throw 'fichier reçu trop petit (page web au lieu de l''image)' }
            $verifA = 'empreinte non publiée'
            if ($md5) { if ((Get-FileHash $tmpi -Algorithm MD5).Hash.ToLower() -ne $md5.ToLower()) { Remove-Item $tmpi -Force; throw 'EMPREINTE INCORRECTE, fichier rejeté' }; $verifA = 'empreinte MD5 SourceForge vérifiée' }
            $dA = Join-Path $dest 'avlive'
            if (Test-Path $dA) { Remove-Item $dA -Recurse -Force -ErrorAction SilentlyContinue }
            New-Item -ItemType Directory -Force -Path $dA | Out-Null
            Move-Item $tmpi (Join-Path $dA 'AntivirusLiveCD-hybrid.iso') -Force
            $manif['avlive'] = [pscustomobject]@{ id = 'avlive'; nom = 'Antivirus Live CD (4MLinux + ClamAV)'; version = $ver; chemin = 'avlive\AntivirusLiveCD-hybrid.iso'; type = 'iso'
                desc = 'Antivirus qui démarre depuis une clé USB, avant Windows : bouton « Clé ANTIVIRUS » de la page Secours.'
                licence = 'GPL-3.0'; repo = 'sourceforge.net/projects/antiviruslivecd'; source = 'https://sourceforge.net/projects/antiviruslivecd/'; date = (Get-Date -Format 'yyyy-MM-dd') }
            Log "  Antivirus Live CD : intégré ($verifA)."; $ok++; $maj++
        }
    } catch { if ($manif['avlive']) { Log "  Antivirus Live CD : pas de mise à jour ($($_.Exception.Message)), version actuelle conservée." } else { Log "  Antivirus Live CD : impossible de le télécharger ($($_.Exception.Message))." } } }

    @($manif.Values | Sort-Object nom) | ConvertTo-Json | Set-Content $fManif -Encoding UTF8
    $lignes = @('Outils open source fournis avec l''Optimiseur PC (Cédric Boboch).', 'Ils sont redistribués sans modification, sous leur propre licence.', 'Le code source de chaque version est disponible à l''adresse indiquée.', '')
    foreach ($m in ($manif.Values | Sort-Object nom)) { $lignes += "$($m.nom) $($m.version) — licence $($m.licence) — source : $($m.source)" }
    $lignes | Set-Content (Join-Path $dest 'LICENCES.txt') -Encoding UTF8
    Log "Boîte à outils : $ok outil(s) prêt(s), $maj mis à jour."
}

'OutilsListe' {
    $fManif = Join-Path $Dossier 'Outils\outils.json'
    if (-not (Test-Path $fManif)) { Log 'Aucun outil intégré pour l''instant : clique sur « Mettre à jour depuis GitHub ».'; D OUTILCOUNT 0; break }
    $liste = @(Lire-Manifeste $fManif)
    foreach ($m in $liste) {
        $plein = Join-Path (Join-Path $Dossier 'Outils') $m.chemin
        if (Test-Path $plein) { D OUTIL $m.id (Net $m.nom) (Net $m.version) (Net $m.desc) (Net $m.licence) $plein $m.type (Net $m.source) }
    }
    D OUTILCOUNT $liste.Count
}

# ------------------------------------------------- CLÉ DE SECOURS (Ventoy)
'UsbListe' {
    # ##USB|numéro|nom|taille|lettres
    $sys = (Get-Partition -DriveLetter C -ErrorAction SilentlyContinue).DiskNumber
    $n = 0
    Get-Disk | Where-Object { $_.BusType -eq 'USB' -and $_.Number -ne $sys -and $_.Size -gt 900MB } | ForEach-Object {
        $lettres = (@(Get-Partition -DiskNumber $_.Number -ErrorAction SilentlyContinue | Where-Object DriveLetter | ForEach-Object { "$($_.DriveLetter):" }) -join ' ')
        D USB $_.Number (Net $_.FriendlyName) ([string][double]$_.Size) (Net $lettres); $n++
    }
    D USBCOUNT $n
}

'CleSecours' {
    # Arg = "numéro|av" ou "numéro|clone" : écrit l'image directement sur la clé (comme Rufus en mode DD).
    # Aucune question, aucune fenêtre : la clé démarre ensuite telle quelle (Rescuezilla accepte le démarrage sécurisé).
    $parts = ([string]$Arg).Split('|'); $num = [int]$parts[0]; $mode = $parts[1]
    if ($mode -eq 'av') { $id = 'avlive'; $nomOutil = 'l''antivirus de secours' } else { $id = 'rescuezilla'; $nomOutil = 'Rescuezilla (clonage et sauvegarde)' }
    $iso = Chemin-Outil $id
    if (-not $iso) { Log "L'image de $nomOutil n'est pas intégrée à cette installation."; D CLEFIN 0 'Image manquante'; break }
    $d = Get-Disk -Number $num -ErrorAction SilentlyContinue
    $sys = (Get-Partition -DriveLetter C).DiskNumber
    if (-not $d -or $d.BusType -ne 'USB' -or $num -eq $sys -or $d.IsBoot -or $d.IsSystem) { Log 'Sécurité : ce disque n''est pas une clé USB, opération refusée.'; D CLEFIN 0 'Disque refusé'; break }
    $taille = (Get-Item $iso).Length
    if ($d.Size -lt ($taille + 16MB)) { Log "Clé trop petite : il faut au moins $([math]::Ceiling(($taille + 16MB) / 1GB)) Go."; D CLEFIN 0 'Clé trop petite'; break }

    D PCT 2 'Préparation de la clé...'
    Log "Préparation de « $($d.FriendlyName) » ($(Taille $d.Size))..."
    try { Set-Disk -Number $num -IsReadOnly $false -ErrorAction SilentlyContinue } catch { }
    try { Clear-Disk -Number $num -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop } catch { }
    Start-Sleep 2

    Add-Type -TypeDefinition @'
using System; using System.IO; using System.ComponentModel; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class DisqueBrut {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string n, uint acces, uint partage, IntPtr sa, uint creation, uint flags, IntPtr modele);
    public static FileStream Ouvrir(int num) {
        SafeFileHandle h = CreateFile(@"\\.\PhysicalDrive" + num, 0xC0000000, 3, IntPtr.Zero, 3, 0x80000000, IntPtr.Zero);
        if (h.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
        return new FileStream(h, FileAccess.ReadWrite, 4096);
    }
}
'@ -ErrorAction SilentlyContinue

    $bloc = 4MB
    $tampon = New-Object byte[] $bloc
    $ok = $true
    try {
        $src = [IO.File]::OpenRead($iso)
        $dst = [DisqueBrut]::Ouvrir($num)
        $ecrit = [long]0; $dernier = -1
        while (($lu = $src.Read($tampon, 0, $bloc)) -gt 0) {
            if ($lu % 4096 -ne 0) { $plein = [int]([math]::Ceiling($lu / 4096) * 4096); [Array]::Clear($tampon, $lu, $plein - $lu); $lu = $plein }
            $dst.Write($tampon, 0, $lu)
            $ecrit += $lu
            $pct = [int](5 + 85 * $ecrit / $taille)
            if ($pct -ne $dernier) { D PCT $pct "Écriture de $nomOutil : $([math]::Round($ecrit / 1MB)) / $([math]::Round($taille / 1MB)) Mo"; $dernier = $pct }
        }
        $dst.Flush()
        # Vérification : relecture de morceaux répartis sur toute l'image
        D PCT 92 'Vérification de la clé...'
        $lu1 = New-Object byte[] 1MB; $lu2 = New-Object byte[] 1MB
        $nb = [math]::Max(1, [int]($taille / 1MB))
        foreach ($k in 0, 1, [int]($nb / 4), [int]($nb / 2), [int]($nb * 3 / 4), ($nb - 2)) {
            if ($k -lt 0) { continue }
            $pos = [long]$k * 1MB
            $src.Position = $pos; $n1 = $src.Read($lu1, 0, 1MB)
            $dst.Position = $pos; [void]$dst.Read($lu2, 0, 1MB)
            for ($j = 0; $j -lt $n1; $j += 4093) { if ($lu1[$j] -ne $lu2[$j]) { $ok = $false; break } }
            if (-not $ok) { break }
        }
        $dst.Close(); $src.Close()
    } catch {
        $ok = $false
        Log "Écriture impossible : $($_.Exception.Message)"
        try { $dst.Close() } catch { }; try { $src.Close() } catch { }
    }
    # On retire les lettres des partitions Linux pour éviter les messages « formater le disque » de Windows
    Start-Sleep 3
    Update-HostStorageCache -ErrorAction SilentlyContinue
    Get-Partition -DiskNumber $num -ErrorAction SilentlyContinue | Where-Object DriveLetter | ForEach-Object {
        try { Remove-PartitionAccessPath -DiskNumber $num -PartitionNumber $_.PartitionNumber -AccessPath "$($_.DriveLetter):\" -ErrorAction SilentlyContinue } catch { }
    }
    if ($ok) {
        D PCT 100 'Clé prête !'
        Log "Clé prête : $nomOutil est installé sur « $($d.FriendlyName) »."
        D CLEFIN 1 $mode
    } else {
        Log 'La clé n''a pas pu être préparée correctement. Essaie une autre clé USB ou un autre port.'
        D CLEFIN 0 'Échec'
    }
}

# ------------------------------------------------- PILOTES INTROUVABLES (SDIO, invisible)
'PilotesSdio' {
    $manquants = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Error' })
    if ($manquants.Count -eq 0) { Log 'Aucun périphérique sans pilote : rien à faire de plus.'; break }
    Log "$($manquants.Count) périphérique(s) sans pilote correct : recherche automatique."
    $exe = Chemin-Outil 'sdio'
    if (-not $exe) { Log 'SDIO n''est pas intégré à cette installation.'; break }
    if ([Environment]::Is64BitOperatingSystem) { $x = Get-ChildItem (Split-Path $exe) -Filter 'SDIO_x64_R*.exe' | Select-Object -First 1; if ($x) { $exe = $x.FullName } }
    $base = Join-Path $env:ProgramData 'OptimiseurPC\SDIO'
    foreach ($s in 'drivers', 'indexes', 'logs', 'extract') { New-Item -ItemType Directory -Force -Path (Join-Path $base $s) | Out-Null }
    # Règle de pare-feu posée à l'avance : sinon Windows afficherait une fenêtre « Autoriser l'accès »
    try {
        if (-not (Get-NetFirewallRule -DisplayName 'Optimiseur PC - SDIO' -ErrorAction SilentlyContinue)) {
            New-NetFirewallRule -DisplayName 'Optimiseur PC - SDIO' -Direction Inbound -Program $exe -Action Allow -Profile Any -ErrorAction SilentlyContinue | Out-Null
            New-NetFirewallRule -DisplayName 'Optimiseur PC - SDIO (sortant)' -Direction Outbound -Program $exe -Action Allow -Profile Any -ErrorAction SilentlyContinue | Out-Null
        }
    } catch { }
    $script = Join-Path $base 'optimiseur.txt'
    @(
        '# Script automatique de l''Optimiseur PC (Cédric Boboch)',
        'verbose 384', "logdir $base\logs", 'logging on', "drpdir $base\drivers", "indexdir $base\indexes", "extractdir $base\extract",
        'enableinstall on', 'init', 'checkupdates', 'onerror goto :local', 'get indexes', 'init', ':local',
        'restorepoint Optimiseur PC - pilotes', 'select missing', 'install', 'end'
    ) | Set-Content $script -Encoding ASCII
    Log 'Recherche des pilotes manquants avec SDIO (en arrière-plan, sans fenêtre)...'
    Log 'Seuls les packs de pilotes utiles à ce PC sont téléchargés. Cela peut prendre 5 à 30 minutes.'
    $debut = Get-Date
    $p = Start-Process -FilePath $exe -ArgumentList "-script:`"$script`"" -WorkingDirectory (Split-Path $exe) -WindowStyle Hidden -PassThru
    Add-Type -Name Fen -Namespace Opc -MemberDefinition '[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);' -ErrorAction SilentlyContinue
    $vus = @{}
    while (-not $p.HasExited) {
        Start-Sleep 2
        try { $p.Refresh(); if ($p.MainWindowHandle -ne [IntPtr]::Zero) { [void][Opc.Fen]::ShowWindow($p.MainWindowHandle, 0) } } catch { }
        $journal = Get-ChildItem (Join-Path $base 'logs') -Filter *.txt -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $debut } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($journal) {
            try {
                $lignes = @(Get-Content $journal.FullName -ErrorAction Stop | Select-String -Pattern 'Install|Download|Restore|driver|pilote' | ForEach-Object { $_.Line.Trim() })
                foreach ($l in $lignes) { if (-not $vus.ContainsKey($l) -and $l.Length -lt 200) { $vus[$l] = 1; Log "  $l" } }
            } catch { }
        }
        if (((Get-Date) - $debut).TotalMinutes -gt 90) { Log 'SDIO dépasse 90 minutes : arrêt.'; try { $p.Kill() } catch { }; break }
    }
    $restants = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Error' })
    if ($restants.Count -eq 0) { Log 'Tous les périphériques ont un pilote qui fonctionne.' }
    else { Log "$($restants.Count) périphérique(s) encore sans pilote : utilise le bouton « TousLesDrivers » de la page Dépannage." }
    Log 'Un redémarrage peut être nécessaire pour terminer l''installation des pilotes.'
}

# ------------------------------------------------- AIDE À DISTANCE (RustDesk intégré)
'AideDemarrer' {
    $exe = Rd-Exe
    if (-not $exe) { D AIDE erreur 'RustDesk n''est pas intégré : utilise le plan B (Assistance rapide).'; break }
    Get-Process -Name 'rustdesk*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep 1
    Start-Process -FilePath $exe -WindowStyle Minimized
    Start-Sleep 6
    $pw = Rd-MotDePasse
    $rep = [string](Rd-Cmd $exe "--password $pw")
    # RustDesk portable refuse de fixer un mot de passe : la personne aidée clique alors sur « Accepter »
    if ($rep -match 'privileges|required|rror|denied') { $pw = 'Aucun : clique sur « Accepter et élever » (ou « Accepter ») quand la fenêtre apparaît' }
    $id = Rd-Id $exe
    if ($id) {
        D AIDE ok ($id -replace '(\d{3})(?=\d)', '$1 ') $pw
        Log "Aide à distance prête. Identifiant : $id"
        $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($admin) { Log 'Droits administrateur transmis : le réparateur pourra valider les fenêtres de sécurité Windows (UAC).' }
        else { Log 'Attention : sans droits administrateur, le réparateur ne verra pas les fenêtres de sécurité Windows. Clique sur « Accepter et élever ».' }
    } else {
        D AIDE erreur 'Codes introuvables : ils sont affichés dans la fenêtre RustDesk (en bas de l''écran).'
        Get-Process -Name 'rustdesk*' -ErrorAction SilentlyContinue | ForEach-Object { try { Add-Type -Name Fen2 -Namespace Opc -MemberDefinition '[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);' -ErrorAction SilentlyContinue; [void][Opc.Fen2]::ShowWindow($_.MainWindowHandle, 9) } catch { } }
    }
}

'AideArreter' {
    $exe = Rd-Exe
    if ($exe) { $null = Rd-Cmd $exe "--password $(Rd-MotDePasse)" }
    Get-Process -Name 'rustdesk*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Log 'Aide à distance terminée : RustDesk est fermé, plus personne ne peut se connecter.'
}

'AideConnecter' {
    $exe = Rd-Exe
    if (-not $exe) { Log 'RustDesk n''est pas intégré.'; break }
    $p = ([string]$Arg).Split('|'); $id = $p[0]; $pw = if ($p.Count -gt 1) { $p[1] } else { '' }
    $a = "--connect $id"; if ($pw) { $a += " --password $pw" }
    Start-Process -FilePath $exe -ArgumentList $a
    Log "Connexion au PC $id ... La fenêtre de ton ami va s'ouvrir (si un mot de passe est demandé, tape celui qu'il t'a lu)."
}

# ------------------------------------------------- ASSISTANT DE MISE À JOUR AUTOMATIQUE
'MajLogiciel' {
    # Arg = version actuelle (ex. 1.6). Vérifie le dépôt GitHub de l'Optimiseur et prépare la nouvelle version.
    $depot = 'Boboch49/Optimiseur-PC'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    # 1) Serveur de mises à jour (index signé)
    try {
        $hS = @{ 'User-Agent' = 'OptimiseurPC-CedricBoboch' }
        $app = @(Lire-Signe 'depot.json' $hS) | Where-Object { $_.app } | Select-Object -First 1
        if ($app) {
            $vS = ([string]$app.version).TrimStart('vV'); $plusS = $false
            try { $plusS = ([version]$vS) -gt ([version][string]$Arg) } catch { $plusS = $vS -ne [string]$Arg }
            if (-not $plusS) { D MAJ ajour $vS; break }
            $tmpS = Join-Path $Dossier 'OptimiseurPC.nouveau'
            Invoke-WebRequest -Uri ($UrlServeur + $app.fichier) -OutFile $tmpS -UseBasicParsing -Headers $hS -TimeoutSec 300
            # explication de la mise à jour (champ « notes » de l'index signé) : une ligne par correctif, séparées par \n
            $notes = ((([string]$app.notes) -replace '\|', ' ') -split '\r?\n' | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() }) -join '\n'
            if ((Get-FileHash $tmpS -Algorithm SHA256).Hash.ToLower() -eq ([string]$app.sha256).ToLower()) { D MAJ prete $vS $tmpS $notes; break }
            Remove-Item $tmpS -Force -ErrorAction SilentlyContinue
        }
    } catch { }
    # 2) Secours : GitHub
    try {
        $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$depot/releases/latest" -Headers @{ 'User-Agent' = 'OptimiseurPC-CedricBoboch' } -TimeoutSec 30
    } catch { D MAJ aucune 'Dépôt GitHub injoignable ou aucune version publiée'; break }
    $vNet = ([string]$rel.tag_name).TrimStart('vV')
    $vLoc = [string]$Arg
    $plusRecente = $false
    try { $plusRecente = ([version]$vNet) -gt ([version]$vLoc) } catch { $plusRecente = $vNet -ne $vLoc }
    if (-not $plusRecente) { D MAJ ajour $vNet; break }
    $a = @($rel.assets | Where-Object { $_.name -ieq 'OptimiseurPC.exe' }) | Select-Object -First 1
    if (-not $a) { D MAJ aucune "Version $vNet publiée sans fichier OptimiseurPC.exe"; break }
    $tmp = Join-Path $Dossier 'OptimiseurPC.nouveau'
    try {
        Invoke-WebRequest -Uri $a.browser_download_url -OutFile $tmp -UseBasicParsing -Headers @{ 'User-Agent' = 'OptimiseurPC-CedricBoboch' } -TimeoutSec 300
        if ($a.digest -and $a.digest -like 'sha256:*') {
            if ((Get-FileHash $tmp -Algorithm SHA256).Hash.ToLower() -ne $a.digest.Substring(7).ToLower()) { Remove-Item $tmp -Force; D MAJ aucune 'Empreinte incorrecte : mise à jour refusée'; break }
        }
        D MAJ prete $vNet $tmp
    } catch { D MAJ aucune "Téléchargement impossible : $($_.Exception.Message)" }
}

'MajSignatures' {
    # Mise à jour discrète des signatures antivirus (Defender + ClamAV intégré)
    try { Update-MpSignature -ErrorAction Stop; Log 'Defender : signatures à jour.' } catch { Log 'Defender : pas de mise à jour (autre antivirus actif ou pas de connexion).' }
    $c = Chemin-Outil 'clamav'
    if ($c) { Maj-ClamAV (Split-Path $c -Parent) }
}

'PreparerServeur' {
    # Arg = dossier de sortie. Une archive .zip par outil + depot.json (taille et empreinte SHA-256 de chaque archive).
    $src = Join-Path $Dossier 'Outils'; $out = $Arg
    New-Item -ItemType Directory -Force -Path $out | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $man = @((Get-Content (Join-Path $src 'outils.json') -Raw -Encoding UTF8 | ConvertFrom-Json) | ForEach-Object { $_ })
    $depot = @()
    foreach ($m in $man) {
        $d = Join-Path $src $m.id
        if (-not (Test-Path $d)) { continue }
        $zip = Join-Path $out "$($m.id).zip"; $marque = "$zip.version"
        if (-not ((Test-Path $zip) -and (Test-Path $marque) -and ((Get-Content $marque -Raw).Trim() -eq [string]$m.version))) {
            Log "  Archive $($m.id).zip ..."
            Remove-Item $zip -Force -ErrorAction SilentlyContinue
            [IO.Compression.ZipFile]::CreateFromDirectory($d, $zip, [IO.Compression.CompressionLevel]::Fastest, $false)
            Set-Content $marque ([string]$m.version)
        }
        $depot += [pscustomobject]@{ id = $m.id; nom = $m.nom; version = [string]$m.version; fichier = "$($m.id).zip"; taille = (Get-Item $zip).Length; sha256 = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower(); desc = $m.desc }
    }
    Copy-Item (Join-Path $src 'outils.json'), (Join-Path $src 'LICENCES.txt') $out -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText((Join-Path $out 'depot.json'), (ConvertTo-Json @($depot)), (New-Object Text.UTF8Encoding($false)))
    Log "Dossier serveur prêt : $($depot.Count) outil(s) dans $out"
}

'MajOutils' {
    # 1) Serveur de mises à jour (index signé) ; 2) sinon dépôts officiels GitHub
    # Seulement les outils que l'utilisateur a choisi d'installer
    $o = Join-Path $Dossier 'Outils'
    if (Maj-DepuisServeur $o) { break }
    $env:OPC_SEULS_PRESENTS = '1'
    & $PSCommandPath -Action OutilsTelecharger -Arg $o -Dossier $Dossier
    $env:OPC_SEULS_PRESENTS = $null
}

# ---------------------------------------------------------- VPN (serveurs bénévoles VPN Gate + client OpenVPN)
'VpnPays' {
    # Liste publique des serveurs VPN Gate (université de Tsukuba) : ##VPNPAYS|code|pays|nombre|vitesse Mbit/s
    $dos = Join-Path $env:ProgramData 'OptimiseurPC'
    $cache = Join-Path $dos 'vpngate.csv'; $echecs = Join-Path $dos 'vpn_echecs.txt'
    New-Item -ItemType Directory -Force $dos | Out-Null
    Log 'Récupération de la liste des serveurs VPN...'
    try { Invoke-WebRequest 'http://www.vpngate.net/api/iphone/' -OutFile $cache -UseBasicParsing -TimeoutSec 60 -Headers @{ 'User-Agent' = 'OptimiseurPC-CedricBoboch' } }
    catch { if (-not (Test-Path $cache)) { Log "Liste des serveurs injoignable : $($_.Exception.Message)"; D VPNPAYSCOUNT 0; break } else { Log 'Liste en ligne injoignable : utilisation de la dernière liste connue.' } }
    $l = @(Get-Content $cache -Encoding UTF8 | Where-Object { $_ -and $_ -notmatch '^\*' }); $l[0] = $l[0].TrimStart('#')
    $srv = @($l | ConvertFrom-Csv | Where-Object { $_.OpenVPN_ConfigData_Base64 -and $_.CountryShort -and $_.IP })
    # Pays dont aucun serveur n'a accepté le chiffrement fort ces 12 dernières heures : cachés
    $caches = @{}
    if (Test-Path $echecs) {
        foreach ($e in Get-Content $echecs -ErrorAction SilentlyContinue) { $x = $e.Split('|'); try { if ([datetime]::Parse($x[1]) -gt (Get-Date).AddHours(-12)) { $caches[$x[0]] = $true } } catch { } }
    }
    $n = 0
    $srv | Group-Object CountryShort | Where-Object { -not $caches.ContainsKey($_.Name) } | ForEach-Object {
        $v = ($_.Group | ForEach-Object { [double]$_.Speed } | Measure-Object -Maximum).Maximum
        [pscustomobject]@{ Code = $_.Name; Pays = $_.Group[0].CountryLong; Nb = $_.Count; Mbits = [math]::Round($v / 1e6) }
    } | Sort-Object Mbits -Descending | ForEach-Object { D VPNPAYS $_.Code (Net $_.Pays) $_.Nb $_.Mbits; $n++ }
    if ($caches.Count) { Log "$($caches.Count) pays cachés (aucun serveur avec chiffrement fort récemment)." }
    D VPNPAYSCOUNT $n
    Log "$($srv.Count) serveurs disponibles dans $n pays, classés du plus rapide au plus lent."
}

'VpnActiver' {
    # Arg = "code pays[;ks][;auto]". Chiffrement 256 bits uniquement (AES-256-GCM, sinon AES-256-CBC) ; essaie les meilleurs serveurs du pays.
    $pa = ([string]$Arg).Split(';'); $code = $pa[0].Trim().ToUpper(); $coupure = $pa -contains 'ks'; $auto = $pa -contains 'auto'
    $dos = Join-Path $env:ProgramData 'OptimiseurPC'
    $cache = Join-Path $dos 'vpngate.csv'; $etat = Join-Path $dos 'vpn.etat'; $echecs = Join-Path $dos 'vpn_echecs.txt'
    if (-not $auto) { Remove-Item $etat -Force -ErrorAction SilentlyContinue }
    if ($auto -and (-not (Test-Path $cache) -or (Get-Item $cache).LastWriteTime -lt (Get-Date).AddHours(-2))) {
        try { Invoke-WebRequest 'http://www.vpngate.net/api/iphone/' -OutFile $cache -UseBasicParsing -TimeoutSec 60 -Headers @{ 'User-Agent' = 'OptimiseurPC-CedricBoboch' } } catch { }
    }
    if (-not (Test-Path $cache)) { Log 'Charge d''abord la liste des pays.'; D VPN erreur 'Liste des pays absente'; break }
    $ovpnExe = Join-Path $env:ProgramFiles 'OpenVPN\bin\openvpn.exe'
    if (-not (Test-Path $ovpnExe)) {
        Log 'Installation du client OpenVPN (logiciel libre, une seule fois)...'
        $null = Winget-Installer 'OpenVPNTechnologies.OpenVPN'
        if (-not (Test-Path $ovpnExe)) { Log 'OpenVPN n''a pas pu être installé (winget absent ou pas de connexion).'; D VPN erreur 'OpenVPN non installé'; break }
    }
    Get-Process openvpn -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    $l = @(Get-Content $cache -Encoding UTF8 | Where-Object { $_ -and $_ -notmatch '^\*' }); $l[0] = $l[0].TrimStart('#')
    $liste = @($l | ConvertFrom-Csv | Where-Object { $_.CountryShort -eq $code -and $_.OpenVPN_ConfigData_Base64 -and $_.IP } | Sort-Object { [double]$_.Score } -Descending | Select-Object -First 10)
    if (-not $liste) { Log "Aucun serveur pour le pays $code."; D VPN erreur 'Aucun serveur dans ce pays'; break }
    # Coupure de sécurité dès maintenant : seuls les serveurs candidats sont joignables pendant la connexion
    if ($coupure) { try { $null = KS-Activer @($liste | ForEach-Object { $_.IP }) } catch { Log "Coupure de sécurité non installée : $($_.Exception.Message)"; $coupure = $false } }
    $conf = Join-Path $dos 'vpn.ovpn'; $journal = Join-Path $dos 'vpn.log'
    $ok = $false; $chiffre = ''
    # Sans DCO, OpenVPN a besoin d'une carte TAP : on la crée si elle manque (tapctl est fourni avec OpenVPN)
    $tap = [bool](Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -match 'TAP-Windows' })
    if (-not $tap) {
        $tapctl = Join-Path $env:ProgramFiles 'OpenVPN\bin\tapctl.exe'
        if (Test-Path $tapctl) { & $tapctl create --hwid root\tap0901 --name 'OptimiseurPC VPN' 2>&1 | Out-Null; Start-Sleep 2 }
        $tap = [bool](Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -match 'TAP-Windows' })
        if ($tap) { Log 'Carte réseau VPN (TAP) créée.' } else { Log 'Pas de carte TAP disponible : connexion avec le pilote DCO d''OpenVPN.' }
    }
    foreach ($sv in $liste) {
        Log "Connexion à $($sv.HostName) ($($sv.CountryLong))..."
        $txt = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($sv.OpenVPN_ConfigData_Base64))
        # Chiffrement 256 bits uniquement : AES-256-GCM si le serveur sait le négocier, sinon AES-256-CBC
        # (les serveurs VPN Gate / SoftEther anciens ne connaissent pas le GCM). Aucun chiffrement 128 bits accepté.
        # disable-dco : le pilote accéléré DCO d'OpenVPN 2.6+ échoue en TCP avec VPN Gate (« dco connect error »).
        # + pas de fuite DNS + reconnexion automatique
        $txt = ($txt -split "`r?`n" | Where-Object { $_ -notmatch '^\s*(cipher|data-ciphers|data-ciphers-fallback|ncp-ciphers|tls-cipher|block-outside-dns|ping|ping-restart|connect-retry-max|disable-dco)\b' }) -join "`r`n"
        $txt += $(if ($tap) { "`r`ndisable-dco" } else { '' }) + "`r`ndata-ciphers AES-256-GCM:AES-256-CBC`r`ndata-ciphers-fallback AES-256-CBC`r`ntls-cipher DEFAULT:@SECLEVEL=0`r`nblock-outside-dns`r`nping 10`r`nping-restart 60`r`nconnect-retry-max 2`r`n"
        [IO.File]::WriteAllText($conf, $txt, (New-Object Text.UTF8Encoding($false)))
        Remove-Item $journal -Force -ErrorAction SilentlyContinue
        $pr = Start-Process -FilePath $ovpnExe -ArgumentList "--config `"$conf`" --log `"$journal`"" -WindowStyle Hidden -PassThru
        for ($i = 0; $i -lt 30; $i++) {
            Start-Sleep 1
            $j = if (Test-Path $journal) { Get-Content $journal -Raw -ErrorAction SilentlyContinue } else { '' }
            if ($j -match 'Initialization Sequence Completed') { $ok = $true; break }
            if ($pr.HasExited -or $j -match 'AUTH_FAILED|TLS Error|Exiting due to fatal error|Connection refused|failed to negotiate|no shared cipher|OPTIONS ERROR|dco connect error|Connection timed out|SIGUSR1') { break }
        }
        if ($ok) {
            $m = [regex]::Match($j, "(?i)Data Channel:.*?cipher '([^']+)'")
            $chiffre = if ($m.Success) { $m.Groups[1].Value } else { 'AES-256' }
            if ($chiffre -and $chiffre -notmatch '256') { $ok = $false; Log "  chiffrement $chiffre trop faible, serveur ignoré" }
            else { break }
        }
        try { $pr.Kill() } catch { }
        Get-Process openvpn -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Log '  ce serveur ne répond pas ou n''accepte pas le chiffrement fort, essai du suivant...'
    }
    if (-not $ok) {
        Add-Content $echecs "$code|$(Get-Date -Format o)" -Encoding UTF8
        if (-not $auto) { KS-Retirer }
        Log 'Aucun serveur de ce pays n''a accepté une connexion chiffrée en AES-256. Essaie un autre pays.'
        D VPN erreur 'Aucun serveur disponible avec chiffrement fort'
        break
    }
    if ($coupure) { try { $null = KS-Activer @($sv.IP); Log 'Sécurité : si le VPN tombe, Internet est coupé (ton adresse réelle ne fuit pas) et l''Optimiseur se reconnecte tout seul.' } catch { Log "Coupure de sécurité : $($_.Exception.Message)" } }
    Start-Sleep 2
    $ip = ''; try { $ip = (Invoke-WebRequest 'https://api.ipify.org' -UseBasicParsing -TimeoutSec 15).Content.Trim() } catch { }
    Set-Content $etat "$code|$($sv.CountryLong)|$($sv.HostName)|$chiffre" -Encoding UTF8
    D VPN on $code (Net $sv.CountryLong) (Net $sv.HostName) $ip $chiffre
    Log "VPN actif : sortie Internet en $($sv.CountryLong) (adresse visible : $ip, chiffrement $chiffre)."
}

'VpnDesactiver' {
    Get-Process openvpn -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    KS-Retirer
    Remove-Item (Join-Path $env:ProgramData 'OptimiseurPC\vpn.etat') -Force -ErrorAction SilentlyContinue
    D VPN off
    Log 'VPN désactivé : connexion Internet normale.'
}

'VpnEtat' {
    $f = Join-Path $env:ProgramData 'OptimiseurPC\vpn.etat'
    if ((Get-Process openvpn -ErrorAction SilentlyContinue) -and (Test-Path $f)) { $e = (Get-Content $f -Raw).Trim().Split('|'); D VPN on $e[0] (Net $e[1]) (Net $e[2]) '' $(if ($e.Count -gt 3) { $e[3] } else { '' }) }
    elseif (Get-NetFirewallRule -Group $KsGroupe -ErrorAction SilentlyContinue) { D VPN coupe }
    else { D VPN off }
}

# ---------------------------------------------------------- ANTIVIRUS
'DefenderEtat' {
    $autres = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue | Where-Object { $_.displayName -notmatch 'Defender' } | ForEach-Object { $_.displayName } | Select-Object -Unique)
    if ($autres.Count -gt 0) { D AVAUTRE (Net ($autres -join ', ')) }
    try {
        $s = Get-MpComputerStatus -ErrorAction Stop
        $date = ''; if ($s.AntivirusSignatureLastUpdated) { $date = $s.AntivirusSignatureLastUpdated.ToString('dd/MM/yyyy HH:mm') }
        $scan = ''; if ($s.QuickScanEndTime) { $scan = $s.QuickScanEndTime.ToString('dd/MM/yyyy') }
        D AV ([string]$s.AMRunningMode) ([int][bool]$s.RealTimeProtectionEnabled) $date $scan
    } catch { D AV absent 0 '' '' }
}

'ProtectionActiver' {
    # Réglages « protection maximale » de Microsoft Defender, sans rien d'intrusif
    try { $st = Get-MpComputerStatus -ErrorAction Stop } catch { Log 'Microsoft Defender n''est pas disponible.'; break }
    if ([string]$st.AMRunningMode -ne 'Normal') { Log "Defender est en retrait (« $($st.AMRunningMode) ») : un autre antivirus est encore installé. Retire-le d'abord, puis redémarre le PC."; break }
    $r = @(
        @{ t = 'Protection en temps réel'; a = { Set-MpPreference -DisableRealtimeMonitoring $false } },
        @{ t = 'Protection dans le cloud (nouveaux virus détectés en quelques secondes)'; a = { Set-MpPreference -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples } },
        @{ t = 'Blocage des logiciels indésirables (PUA)'; a = { Set-MpPreference -PUAProtection Enabled } },
        @{ t = 'Protection réseau (sites dangereux)'; a = { Set-MpPreference -EnableNetworkProtection Enabled } },
        @{ t = 'Analyse des fichiers téléchargés et pièces jointes'; a = { Set-MpPreference -DisableIOAVProtection $false } },
        @{ t = 'Mise à jour des signatures toutes les 4 heures'; a = { Set-MpPreference -SignatureUpdateInterval 4 -CheckForSignaturesBeforeRunningScan $true } },
        @{ t = 'Analyse rapide automatique chaque jour à 12 h 30'; a = { Set-MpPreference -ScanParameters QuickScan -RemediationScheduleDay Everyday -ScanScheduleQuickScanTime 12:30:00 -ScanOnlyIfIdleEnabled $false } }
    )
    foreach ($x in $r) { try { $ErrorActionPreference = 'Stop'; & $x.a; Log "  ✔ $($x.t)" } catch { Log "  ✖ $($x.t) : $($_.Exception.Message)" } finally { $ErrorActionPreference = 'Continue' } }
    try { Update-MpSignature -ErrorAction Stop; Log '  ✔ Signatures mises à jour maintenant' } catch { Log '  ✖ Signatures : pas de connexion' }
    Log 'Microsoft Defender protège ce PC au maximum.'
}

'AutreAvRetirer' {
    # Désinstalle les antivirus tiers (McAfee, Norton, Avast...) pour laisser Defender reprendre la main
    $cles = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    # \b : sinon « ESET » attrape « Reset », « Preset », « Asset »... (-match ignore la casse) et ces logiciels seraient désinstallés en silence
    $motif = '\b(McAfee|Norton|Avast|AVG|Avira|Kaspersky|Bitdefender|ESET|Panda|Total ?AV|Webroot|Trend Micro)\b'
    $prod = @(Get-ItemProperty $cles -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $motif -and $_.UninstallString -and -not $_.SystemComponent } | Sort-Object DisplayName -Unique)
    if ($prod.Count -eq 0) { Log 'Aucun antivirus tiers trouvé dans les programmes installés.'; D AVRETIRE 0; break }
    foreach ($pr in $prod) {
        Log "Désinstallation de $($pr.DisplayName)..."
        $cmd = if ($pr.QuietUninstallString) { [string]$pr.QuietUninstallString } else { [string]$pr.UninstallString }
        try {
            if ($cmd -match 'msiexec') {
                $guid = [regex]::Match($cmd, '\{[0-9A-Fa-f\-]{36}\}').Value
                $p = Start-Process msiexec.exe -ArgumentList "/x $guid /qn /norestart" -Wait -PassThru
            } else {
                $exe = $cmd; $arg = ''
                if ($cmd -match '^"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; $arg = $Matches[2] } elseif ($cmd -match '^(\S+\.exe)\s*(.*)$') { $exe = $Matches[1]; $arg = $Matches[2] }
                if ($pr.DisplayName -match 'McAfee' -and $arg -notmatch '/s|-silent|/quiet') { $arg = ($arg + ' /s').Trim() }
                $p = Start-Process $exe -ArgumentList $arg -Wait -PassThru
            }
            Log "  terminé (code $($p.ExitCode))"
        } catch { Log "  impossible : $($_.Exception.Message)" }
    }
    $reste = @(Get-ItemProperty $cles -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $motif -and $_.UninstallString })
    if ($reste.Count -gt 0) { Log "Encore présent : $(($reste | ForEach-Object DisplayName) -join ', '). Termine sa désinstallation dans la fenêtre qui s'est ouverte, si elle en a ouvert une." }
    D AVRETIRE $prod.Count
    Log 'Redémarre le PC : Microsoft Defender se réactive tout seul au redémarrage, puis l''Optimiseur le règle au maximum.'
}

'DefenderMaj' {
    Log 'Mise à jour des signatures de Microsoft Defender...'
    try { Update-MpSignature -ErrorAction Stop; Log 'Signatures à jour.' } catch { Log "Échec : $($_.Exception.Message)" }
}

'DefenderScan' {
    try {
        if ($Arg -eq 'quick') { Log 'Analyse rapide en cours (quelques minutes)...'; Start-MpScan -ScanType QuickScan -ErrorAction Stop }
        elseif ($Arg -eq 'full') { Log 'Analyse complète en cours (peut durer plus d''une heure)...'; Start-MpScan -ScanType FullScan -ErrorAction Stop }
        else {
            # « E:\ » arrive en « E:" » (le \" final est lu comme un guillemet échappé sur la ligne de commande)
            $chemin = $Arg.TrimEnd('"'); if ($chemin -match '^[A-Za-z]:$') { $chemin += '\' }
            Log "Analyse de $chemin ..."; Start-MpScan -ScanType CustomScan -ScanPath $chemin -ErrorAction Stop
        }
        Log 'Analyse terminée.'
    } catch { Log "Analyse impossible : $($_.Exception.Message) (un autre antivirus remplace peut-être Defender)." }
}

'DefenderMenaces' {
    $n = 0
    try {
        $menaces = @{}; Get-MpThreat -ErrorAction Stop | ForEach-Object { $menaces[[string]$_.ThreatID] = $_ }
        Get-MpThreatDetection -ErrorAction Stop | Sort-Object InitialDetectionTime -Descending | Select-Object -First 30 | ForEach-Object {
            $t = $menaces[[string]$_.ThreatID]
            $nom = if ($t) { $t.ThreatName } else { "Menace $($_.ThreatID)" }
            $grav = if ($t) { [string]$t.SeverityID } else { '' }
            $res = @($_.Resources) -join ' ; '
            $etat = switch ([int]$_.ThreatStatusID) { 1 { 'détectée' } 2 { 'nettoyée' } 3 { 'en quarantaine' } 4 { 'supprimée' } 5 { 'autorisée' } 6 { 'bloquée' } default { 'à traiter' } }
            D MENACE (Net $nom) $grav (Net $res) $etat ($_.InitialDetectionTime.ToString('dd/MM/yyyy HH:mm')); $n++
        }
    } catch { }
    D MENACECOUNT $n
}

'DefenderNettoyer' {
    try { Remove-MpThreat -ErrorAction Stop; Log 'Menaces actives supprimées ou mises en quarantaine.' } catch { Log "Rien à nettoyer ou action impossible : $($_.Exception.Message)" }
}

'ClamMaj' {
    $c = Chemin-Outil 'clamav'
    if (-not $c) { Log 'ClamAV n''est pas intégré.'; break }
    Maj-ClamAV (Split-Path $c -Parent)
}

'ClamScan' {
    $c = Chemin-Outil 'clamav'
    if (-not $c) { Log 'ClamAV n''est pas intégré.'; break }
    $db = Join-Path (Split-Path $c -Parent) 'database'
    if (@(Get-ChildItem $db -Include *.cvd, *.cld -Recurse -ErrorAction SilentlyContinue).Count -lt 3) { Log 'Signatures ClamAV absentes : clique sur « Mettre à jour ClamAV » (Internet nécessaire).'; break }
    Log "ClamAV analyse $Arg (cela peut être long)..."
    $n = 0
    & $c --database="$db" --recursive --infected --stdout --max-filesize=200M --max-scansize=400M "$Arg" 2>&1 | ForEach-Object {
        $l = [string]$_
        if ($l -match '^(.*): (.+) FOUND$') { D CLAM (Net $Matches[1]) (Net $Matches[2]); $n++ }
        elseif ($l -match 'Scanned files|Infected files|Data scanned|Time:') { Log "  $($l.Trim())" }
    }
    D CLAMCOUNT $n
    if ($n -eq 0) { Log 'ClamAV : aucun fichier infecté trouvé.' } else { Log "ClamAV : $n fichier(s) suspect(s). Fais-les analyser aussi par Defender ou VirusTotal avant de supprimer." }
}

'ClamPua' {
    # Recherche des adwares / PUP (catégorie PUA de ClamAV) dans les dossiers où ils s'installent
    $c = Chemin-Outil 'clamav'
    if (-not $c) { Log 'ClamAV n''est pas intégré.'; D CLAMPUACOUNT -1; break }
    $db = Join-Path (Split-Path $c -Parent) 'database'
    if (@(Get-ChildItem $db -Include *.cvd, *.cld -Recurse -ErrorAction SilentlyContinue).Count -lt 3) { Log 'Signatures ClamAV absentes : mets ClamAV à jour (page Antivirus).'; D CLAMPUACOUNT -1; break }
    $cibles = @($env:LOCALAPPDATA, $env:APPDATA, $env:ProgramData, ${env:ProgramFiles(x86)}, $env:ProgramFiles, (Join-Path $env:USERPROFILE 'Downloads'), (Join-Path $env:USERPROFILE 'Desktop'), $env:TEMP) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique
    $liste = Join-Path $env:TEMP 'opc_pua_cibles.txt'
    $cibles | Set-Content $liste -Encoding Default
    Log "Analyse anti-adware ClamAV de $($cibles.Count) dossiers (10 à 40 minutes)..."
    $n = 0
    & $c --database="$db" --recursive --infected --stdout --detect-pua=yes --max-filesize=100M --max-scansize=200M --exclude-dir='\\WindowsApps\\' --exclude-dir='\\WinSxS\\' --file-list="$liste" 2>&1 | ForEach-Object {
        $l = [string]$_
        if ($l -match '^(.*): (.+) FOUND$') { D CLAMPUA (Net $Matches[1]) (Net $Matches[2]); $n++ }
        elseif ($l -match 'Scanned files|Infected files|Time:') { Log "  $($l.Trim())" }
    }
    D CLAMPUACOUNT $n
    if ($n -eq 0) { Log 'Aucun adware ni programme indésirable trouvé par ClamAV.' } else { Log "$n élément(s) indésirable(s) trouvé(s) : vérifie la liste, puis désinstalle le programme concerné avec Bulk Crap Uninstaller." }
}

# -------------------------------------------- DÉMARRAGE AVEC WINDOWS
'AutoDemarrage' {
    $nomTache = 'Optimiseur PC'
    $exe = Join-Path $Dossier 'OptimiseurPC.exe'
    if ($Arg -eq 'on') {
        $act = New-ScheduledTaskAction -Execute $exe -Argument '/reduit' -WorkingDirectory $Dossier
        $dec = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
        $dec.Delay = 'PT30S'
        $princ = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
        $param = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
        Register-ScheduledTask -TaskName $nomTache -Action $act -Trigger $dec -Principal $princ -Settings $param -Description 'Optimiseur PC (Cédric Boboch) : démarrage réduit près de l''horloge' -Force | Out-Null
        Log 'L''Optimiseur démarrera avec Windows, réduit près de l''horloge.'
        D AUTO on
    } elseif ($Arg -eq 'off') {
        Unregister-ScheduledTask -TaskName $nomTache -Confirm:$false -ErrorAction SilentlyContinue
        Log 'L''Optimiseur ne démarrera plus avec Windows.'
        D AUTO off
    } else {
        if (Get-ScheduledTask -TaskName $nomTache -ErrorAction SilentlyContinue) { D AUTO on } else { D AUTO off }
    }
}

# ---------------------------------------------------------- FAMILLE
'ComptesListe' {
    # Comptes Windows locaux actifs (sauf le compte qui utilise l'Optimiseur)
    $cfg = Join-Path $env:ProgramData 'OptimiseurPC\Taches\couvrefeu.json'
    $regles = @{}; if (Test-Path $cfg) { (Get-Content $cfg -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $regles[$_.Name] = $_.Value } }
    $admins = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction SilentlyContinue | ForEach-Object { ($_.Name -split '\\')[-1] })
    Get-LocalUser | Where-Object { $_.Enabled -and $_.Name -ne $env:USERNAME -and $_.SID -notlike '*-500' -and $_.SID -notlike '*-501' -and $_.SID -notlike '*-503' -and $_.SID -notlike '*-504' } | ForEach-Object {
        $r = $regles[$_.Name]; $txt = if ($r) { "$($r.SemDe)h-$($r.SemA)h / $($r.WeDe)h-$($r.WeA)h" } else { '' }
        D COMPTE (Net $_.Name) $(if ($admins -contains $_.Name) { 'admin' } else { '' }) $txt
    }
}

'Horaires' {
    # Arg = "compte;semDe;semA;weDe;weA" ou "compte;off"
    $p = ([string]$Arg).Split(';')
    $nom = $p[0]
    if (-not (Get-LocalUser -Name $nom -ErrorAction SilentlyContinue)) { Log "Compte introuvable : $nom"; break }
    if ($nom -eq $env:USERNAME) { Log 'Impossible de limiter le compte qui utilise l''Optimiseur (tu te bloquerais toi-même).'; break }
    $dos = Join-Path $env:ProgramData 'OptimiseurPC\Taches'
    New-Item -ItemType Directory -Force -Path $dos | Out-Null
    & icacls.exe $dos /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' 2>&1 | Out-Null
    $cfg = Join-Path $dos 'couvrefeu.json'
    $regles = @{}; if (Test-Path $cfg) { (Get-Content $cfg -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $regles[$_.Name] = $_.Value } }
    if ($p[1] -eq 'off') {
        & net.exe user $nom /times:all 2>&1 | Out-Null
        $regles.Remove($nom)
        Log "Plus de limite d'horaires pour $nom."
    } else {
        $sd = [int]$p[1]; $sa = [int]$p[2]; $wd = [int]$p[3]; $wa = [int]$p[4]
        if ($sa -le $sd -or $wa -le $wd) { Log 'L''heure de fin doit être après l''heure de début.'; break }
        # Contrôle par tâche système chaque minute (fonctionne quelle que soit la langue de Windows)
        $regles[$nom] = [pscustomobject]@{ SemDe = $sd; SemA = $sa; WeDe = $wd; WeA = $wa }
        Log "Horaires de $nom : en semaine de ${sd}h à ${sa}h, le week-end de ${wd}h à ${wa}h."
        Log 'En dehors de ces heures, la session est fermée automatiquement (message 5 minutes avant).'
    }
    ([pscustomobject]$regles) | ConvertTo-Json -Depth 3 | Set-Content $cfg -Encoding UTF8
    # Script de contrôle lancé toutes les 5 minutes par le système
    $scr = Join-Path $dos 'couvrefeu.ps1'
    @'
$cfg = Join-Path $PSScriptRoot 'couvrefeu.json'
if (-not (Test-Path $cfg)) { return }
$regles = Get-Content $cfg -Raw | ConvertFrom-Json
Add-Type -Namespace OPC -Name Wts -MemberDefinition @"
[DllImport("wtsapi32.dll")] public static extern bool WTSLogoffSession(System.IntPtr h, int id, bool wait);
[DllImport("wtsapi32.dll", CharSet = CharSet.Unicode)] public static extern bool WTSSendMessage(System.IntPtr h, int id, string titre, int lt, string msg, int lm, int style, int delai, out int rep, bool wait);
"@
$n = Get-Date; $we = $n.DayOfWeek -eq 'Saturday' -or $n.DayOfWeek -eq 'Sunday'
$min = $n.Hour * 60 + $n.Minute
foreach ($e in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'")) {
    $u = (Invoke-CimMethod -InputObject $e -MethodName GetOwner).User
    $r = $regles.$u; if (-not $r) { continue }
    $de = 60 * $(if ($we) { $r.WeDe } else { $r.SemDe }); $a = 60 * $(if ($we) { $r.WeA } else { $r.SemA })
    $rep = 0
    if ($min -lt $de -or $min -ge $a) { [OPC.Wts]::WTSLogoffSession([IntPtr]::Zero, $e.SessionId, $false) | Out-Null }
    elseif (($a - $min) -eq 5) { $t = 'Optimiseur PC'; $m = 'Ton temps sur l''ordinateur est presque fini : la session va se fermer dans 5 minutes. Enregistre ton travail.'; [OPC.Wts]::WTSSendMessage([IntPtr]::Zero, $e.SessionId, $t, $t.Length * 2, $m, $m.Length * 2, 0x40, 60, [ref]$rep, $false) | Out-Null }
}
'@ | Set-Content $scr -Encoding UTF8
    $nomTache = 'Optimiseur PC - Horaires'
    if ($regles.Count -gt 0) {
        $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scr`""
        $dec = New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Minutes 1)
        $princ = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
        $param = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew
        Register-ScheduledTask -TaskName $nomTache -Action $act -Trigger $dec -Principal $princ -Settings $param -Description 'Optimiseur PC (Cédric Boboch) : ferme la session en dehors des horaires autorisés' -Force | Out-Null
    } else {
        Unregister-ScheduledTask -TaskName $nomTache -Confirm:$false -ErrorAction SilentlyContinue
    }
}

'Sauvegarde' {
    # Arg = dossier de destination (disque externe, clé, dossier réseau)
    $dest = ([string]$Arg).Trim()
    if (-not $dest -or -not (Test-Path $dest)) { Log "Destination introuvable : $dest (disque débranché ?)"; D SAUV erreur; break }
    $racine = Join-Path $dest ("Sauvegarde_" + $env:COMPUTERNAME)
    $total = 0; $erreurs = 0
    Get-ChildItem 'C:\Users' -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin @('Public', 'Default', 'Default User', 'All Users', 'defaultuser0') } | ForEach-Object {
        $profil = $_
        foreach ($d in @('Documents', 'Pictures', 'Desktop', 'Videos', 'Music')) {
            $src = Join-Path $profil.FullName $d
            if (-not (Test-Path $src)) { continue }
            $cible = Join-Path (Join-Path $racine $profil.Name) $d
            Log "Sauvegarde de $($profil.Name)\$d..."
            & robocopy.exe $src $cible /E /XO /XJ /R:1 /W:1 /MT:8 /NP /NFL /NDL /NJH /NJS /XF desktop.ini thumbs.db | Out-Null
            if ($LASTEXITCODE -ge 8) { $erreurs++; Log "  certains fichiers n'ont pas pu être copiés (fichier ouvert ou disque plein ?)" } else { $total++ }
        }
    }
    Set-Content (Join-Path $racine 'derniere_sauvegarde.txt') (Get-Date -Format 'dd/MM/yyyy HH:mm') -Encoding UTF8 -ErrorAction SilentlyContinue
    Log "Sauvegarde terminée : $total dossier(s) copiés dans $racine."
    D SAUV ok (Get-Date -Format 'dd/MM/yyyy HH:mm') (Net $racine)
}

'SauvegardeAuto' {
    # Arg = "on;<destination>" / off / etat
    $nomTache = 'Optimiseur PC - Sauvegarde'
    $p = ([string]$Arg).Split(';', 2)
    if ($p.Count -gt 1) { $p[1] = $p[1].TrimEnd('\') }   # « E:\ » casserait les guillemets de la tâche
    if ($p[0] -eq 'on') {
        $scr = Copier-Moteur
        $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scr`" -Action Sauvegarde -Arg `"$($p[1])`" -Dossier `"$(Split-Path $scr)`""
        $dec = New-ScheduledTaskTrigger -Daily -At '19:30'
        $princ = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
        $param = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 4) -MultipleInstances IgnoreNew
        Register-ScheduledTask -TaskName $nomTache -Action $act -Trigger $dec -Principal $princ -Settings $param -Description "Optimiseur PC (Cédric Boboch) : sauvegarde des documents vers $($p[1])" -Force | Out-Null
        Log "Sauvegarde automatique chaque jour à 19 h 30 vers $($p[1]) (ou dès que le PC est allumé si l'heure est passée)."
        D SAUVAUTO on (Net $p[1])
    } elseif ($p[0] -eq 'off') {
        Unregister-ScheduledTask -TaskName $nomTache -Confirm:$false -ErrorAction SilentlyContinue
        Log 'Sauvegarde automatique arrêtée.'
        D SAUVAUTO off
    } else {
        $t = Get-ScheduledTask -TaskName $nomTache -ErrorAction SilentlyContinue
        if ($t) { $null = Copier-Moteur; $dst = if ($t.Actions[0].Arguments -match '-Arg "([^"]*)"') { $Matches[1] } else { '' }; D SAUVAUTO on (Net $dst) } else { D SAUVAUTO off }
    }
}

# ---------------------------------------------------------- ENTRETIEN, SANTÉ, ANNULATION
'Entretien' {
    # Arg = on / off / etat : entretien automatique chaque semaine, la nuit
    $nomTache = 'Optimiseur PC - Entretien'
    if ($Arg -eq 'on') {
        $scr = Copier-Moteur
        $dj = Join-Path (Split-Path $scr) 'entretien.log'
        # cmd /c : le moteur écrit directement sur la sortie standard (les redirections PowerShell ne la voient pas)
        $act = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scr`" -Action EntretienAuto -Dossier `"$Dossier`" > `"$dj`" 2>&1"
        $dec = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At '03:00'
        $princ = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
        $param = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -WakeToRun -RunOnlyIfNetworkAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 3) -MultipleInstances IgnoreNew
        Register-ScheduledTask -TaskName $nomTache -Action $act -Trigger $dec -Principal $princ -Settings $param -Description 'Optimiseur PC (Cédric Boboch) : nettoyage, mises à jour et analyse antivirus chaque semaine' -Force | Out-Null
        Log 'Entretien automatique : chaque dimanche à 3 h (ou au prochain allumage si le PC était éteint).'
        D ENTRETIEN on
    } elseif ($Arg -eq 'off') {
        Unregister-ScheduledTask -TaskName $nomTache -Confirm:$false -ErrorAction SilentlyContinue
        Log 'Entretien automatique arrêté.'
        D ENTRETIEN off
    } else {
        if (Get-ScheduledTask -TaskName $nomTache -ErrorAction SilentlyContinue) { $null = Copier-Moteur; D ENTRETIEN on } else { D ENTRETIEN off }
    }
}

'EntretienAuto' {
    Log "Entretien automatique du $(Get-Date -Format 'dd/MM/yyyy HH:mm')"
    $debutEntretien = Get-Date; $libreDebut = Libre
    # winget n'est pas dans le PATH du compte système : on le cherche
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        $wg = Get-ChildItem "$env:ProgramFiles\WindowsApps\Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe\winget.exe" -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -Last 1
        if ($wg) { $env:PATH += ';' + $wg.DirectoryName }
    }
    $lim = (Get-Date).AddDays(-2); $avant = Libre
    $dossiersTemp = @('C:\Windows\Temp') + @(Get-ChildItem 'C:\Users' -Directory -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'AppData\Local\Temp' })
    foreach ($t in $dossiersTemp) {
        if (Test-Path $t) { Get-ChildItem $t -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $lim } | Remove-Item -Force -ErrorAction SilentlyContinue }
    }
    Log "Fichiers temporaires : $(Taille ([math]::Max(0, (Libre) - $avant))) libérés."
    try { Update-MpSignature -ErrorAction Stop; Log 'Signatures antivirus à jour.' } catch { Log "Signatures antivirus : $($_.Exception.Message)" }
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Log 'Mise à jour des logiciels...'
        winget upgrade --all --include-unknown --silent --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Winget-Lignes
    }
    $c = Chemin-Outil 'clamav'; if ($c) { Maj-ClamAV (Split-Path $c -Parent) }
    try { & UsoClient.exe StartScan 2>&1 | Out-Null; Log 'Recherche des mises à jour Windows lancée.' } catch { }
    try { Start-MpScan -ScanType QuickScan -ErrorAction Stop; Log 'Analyse antivirus rapide terminée.' } catch { Log "Analyse antivirus : $($_.Exception.Message)" }
    Clear-DnsClientCache
    if (Test-Path $FlagRapport) { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script:MoteurChemin -Action Sante -Dossier $Dossier | Where-Object { $_ -notlike '##*' } | ForEach-Object { Log $_ } }
    # Résumé de la semaine, lu par l'Optimiseur (bulle près de l'horloge à la prochaine ouverture de session)
    try {
        $gagne = [math]::Max(0, (Libre) - $libreDebut)
        $menaces = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -gt $debutEntretien.AddDays(-7) }).Count
        $mauvais = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.HealthStatus -ne 'Healthy' }).Count
        $r = Join-Path $env:ProgramData 'OptimiseurPC\resume_entretien.txt'
        New-Item -ItemType Directory -Force -Path (Split-Path $r) | Out-Null
        ('{0}|{1}|{2}|{3}' -f (Get-Date -Format 'yyyyMMddHHmm'), [string][double]$gagne, $menaces, $mauvais) | Set-Content $r -Encoding ASCII
    } catch { }
    Log 'Entretien terminé.'
}

'Sante' {
    # Note de santé : une ligne par point contrôlé (ok / attention / mauvais)
    $pts = 100; $script:santeListe = @()
    $note = { param($niv, $lib, $det) D SANTE $niv $lib (Net $det); $script:santeListe += [pscustomobject]@{ niveau = $niv; libelle = $lib; detail = [string]$det }; if ($niv -eq 'warn') { $script:pts -= 12 } elseif ($niv -eq 'bad') { $script:pts -= 30 } }
    $c = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    $pct = [math]::Round(100 * $c.FreeSpace / $c.Size)
    & $note $(if ($pct -lt 10) { 'bad' } elseif ($pct -lt 20) { 'warn' } else { 'ok' }) 'Place libre sur C:' "$pct % libre ($(Taille $c.FreeSpace))"
    $dq = @(Get-PhysicalDisk -ErrorAction SilentlyContinue)
    if ($dq) {
        $mal = @($dq | Where-Object { $_.HealthStatus -ne 'Healthy' })
        $usure = @($dq | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue | Where-Object { $_.Wear -ge 80 })
        $tmp = @($dq | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue | Where-Object { $_.Temperature -gt 0 } | ForEach-Object { $_.Temperature })
        $det = if ($mal) { "$($mal[0].FriendlyName) : $($mal[0].HealthStatus) — sauvegarde tes fichiers" } elseif ($usure) { 'un SSD est usé à plus de 80 %' } else { "$($dq.Count) disque(s) en bon état" }
        if ($tmp) { $det += " — $(($tmp | Measure-Object -Maximum).Maximum) °C" }
        & $note $(if ($mal) { 'bad' } elseif ($usure -or ($tmp -and ($tmp | Measure-Object -Maximum).Maximum -ge 60)) { 'warn' } else { 'ok' }) 'Santé des disques' $det
    }
    try {
        $tz = @(Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | ForEach-Object { [math]::Round($_.CurrentTemperature / 10 - 273.15) } | Where-Object { $_ -gt 0 -and $_ -lt 120 })
        if ($tz) { $m = ($tz | Measure-Object -Maximum).Maximum; & $note $(if ($m -ge 90) { 'bad' } elseif ($m -ge 75) { 'warn' } else { 'ok' }) 'Température' "$m °C (capteur de la carte mère)" }
    } catch { }
    try {
        $plein = @(Get-CimInstance -Namespace root/wmi -ClassName BatteryFullChargedCapacity -ErrorAction Stop)
        $orig = @(Get-CimInstance -Namespace root/wmi -ClassName BatteryStaticData -ErrorAction Stop)
        if ($plein -and $orig -and $orig[0].DesignedCapacity -gt 0) {
            $b = [math]::Round(100 * $plein[0].FullChargedCapacity / $orig[0].DesignedCapacity)
            if ($b -gt 100) { $b = 100 }
            & $note $(if ($b -lt 50) { 'bad' } elseif ($b -lt 70) { 'warn' } else { 'ok' }) 'Batterie' "garde $b % de sa capacité d'origine"
        }
    } catch { }
    $hf = Get-HotFix -ErrorAction SilentlyContinue | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
    if ($hf) {
        $j = [int]((Get-Date) - $hf.InstalledOn).TotalDays
        & $note $(if ($j -gt 60) { 'bad' } elseif ($j -gt 35) { 'warn' } else { 'ok' }) 'Mises à jour Windows' $(if ($j -le 1) { 'installées récemment' } else { "dernière installée il y a $j jours" })
    }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { & $note 'warn' 'Redémarrage' 'Windows attend un redémarrage pour finir des mises à jour' }
    else {
        $up = [int]((Get-Date) - (Get-CimInstance Win32_OperatingSystem).LastBootUpTime).TotalDays
        & $note $(if ($up -gt 14) { 'warn' } else { 'ok' }) 'Redémarrage' $(if ($up -gt 14) { "PC pas redémarré depuis $up jours" } else { "dernier démarrage il y a $up jour(s)" })
    }
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $age = [int]$mp.AntivirusSignatureAge
        & $note $(if (-not $mp.RealTimeProtectionEnabled) { 'bad' } elseif ($age -gt 7) { 'warn' } else { 'ok' }) 'Antivirus' $(if (-not $mp.RealTimeProtectionEnabled) { 'protection en temps réel coupée' } else { "actif, signatures de $(if ($age -le 0) { 'moins d''un jour' } else { "$age jour(s)" })" })
    } catch { }
    if ($pts -lt 0) { $pts = 0 }
    D SANTENOTE $pts
    if (Test-Path $FlagRapport) {
        try {
            $guid = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Cryptography' -ErrorAction Stop).MachineGuid
            $id = -join ([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($guid)) | Select-Object -First 12 | ForEach-Object { $_.ToString('x2') })
            $os = Get-CimInstance Win32_OperatingSystem
            $dv = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).DisplayVersion
            $exe = Join-Path $Dossier 'OptimiseurPC.exe'
            $ver = if (Test-Path $exe) { (Get-Item $exe).VersionInfo.FileVersion -replace '\.0\.0$', '' } else { '' }
            $util = ((Get-CimInstance Win32_ComputerSystem).UserName -split '\\')[-1]
            $corps = [ordered]@{ id = $id; pc = $env:COMPUTERNAME; utilisateur = $util; windows = "$($os.Caption -replace 'Microsoft ', '') $dv"; version = $ver; note = $pts; sante = $script:santeListe } | ConvertTo-Json -Depth 4 -Compress
            $null = Invoke-WebRequest $UrlRapport -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($corps)) -ContentType 'application/json; charset=utf-8' -UseBasicParsing -TimeoutSec 15
            Log 'Rapport envoyé au dépanneur.'
        } catch { Log "Rapport non envoyé : $($_.Exception.Message)" }
    }
}

'DernierPoint' {
    # Dernier point de restauration (créé par l'Optimiseur ou non)
    $rp = Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Sort-Object SequenceNumber | Select-Object -Last 1
    if ($rp) { D POINT $rp.SequenceNumber ([Management.ManagementDateTimeConverter]::ToDateTime($rp.CreationTime).ToString('dd/MM/yyyy à HH:mm')) (Net $rp.Description) }
    else { D POINT 0 '' '' }
}

'AnnulerModifs' {
    # Arg = numéro du point de restauration : Windows redémarre et revient à cet état
    $n = [int]$Arg
    if ($n -le 0) { Log 'Aucun point de restauration.'; break }
    Log 'Retour au point de restauration : le PC va redémarrer (ça peut prendre 10 à 20 minutes, ne pas l''éteindre).'
    try { Restore-Computer -RestorePoint $n -Confirm:$false -ErrorAction Stop } catch { Log "Échec : $($_.Exception.Message)" }
}

'Filtre' {
    # Arg = pub / famille / off / etat. DNS AdGuard : pubs + traqueurs + sites dangereux (et sites adultes en mode famille).
    $f = Join-Path $Sauvegardes 'dns_avant_filtre.json'
    $FiltreMode = Join-Path $env:ProgramData 'OptimiseurPC\filtre.mode'
    $dnsPub = @('94.140.14.14', '94.140.15.15', '2a10:50c0::ad1:ff', '2a10:50c0::ad2:ff')
    $dnsFam = @('94.140.14.15', '94.140.15.16', '2a10:50c0::bad1:ff', '2a10:50c0::bad2:ff')
    $tous = $dnsPub + $dnsFam + @('1.1.1.3', '1.0.0.3', '2606:4700:4700::1113', '2606:4700:4700::1003')
    # Cartes réseau réelles : physiques, ou portant la passerelle Internet (ex. carte Hyper-V reliée au Wi-Fi)
    $idx = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -notmatch $VpnCartes } | ForEach-Object { $_.ifIndex })
    $idx += @(Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.IPv4DefaultGateway -and $_.InterfaceDescription -notmatch $VpnCartes } | ForEach-Object { $_.InterfaceIndex })
    $idx = @($idx | Sort-Object -Unique)
    if ($Arg -in 'pub', 'famille') {
        if (-not (Test-Path $f)) {
            @(foreach ($i in $idx) {
                $a = Get-NetAdapter -InterfaceIndex $i -ErrorAction SilentlyContinue
                $ns = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($a.InterfaceGuid)" -ErrorAction SilentlyContinue).NameServer
                [pscustomobject]@{ Index = $i; Auto = [bool](-not $ns); V4 = @(([string]$ns) -split '[ ,]' | Where-Object { $_ }) }
            }) | ConvertTo-Json -Depth 3 | Set-Content $f -Encoding UTF8
        }
        $srv = if ($Arg -eq 'famille') { $dnsFam } else { $dnsPub }
        foreach ($i in $idx) { Set-DnsClientServerAddress -InterfaceIndex $i -ServerAddresses $srv -ErrorAction SilentlyContinue }
        # v1.9.3 : la surveillance remet ce filtre sur toute nouvelle carte réseau ou si les DNS sont changés à la main
        New-Item -ItemType Directory -Force -Path (Split-Path $FiltreMode) | Out-Null
        Set-Content $FiltreMode $Arg -Encoding ASCII
        Clear-DnsClientCache
        D FILTRE $Arg
        if ($Arg -eq 'famille') { Log 'Bloqueur actif : publicités, traqueurs, sites dangereux et sites pour adultes sont bloqués sur tout le PC (AdGuard DNS Famille).' }
        else { Log 'Bloqueur actif : publicités, traqueurs et sites dangereux sont bloqués sur tout le PC (AdGuard DNS).' }
    } elseif ($Arg -eq 'off') {
        Remove-Item $FiltreMode -Force -ErrorAction SilentlyContinue
        foreach ($i in $idx) { Set-DnsClientServerAddress -InterfaceIndex $i -ResetServerAddresses -ErrorAction SilentlyContinue }
        if (Test-Path $f) {
            foreach ($a in @(Get-Content $f -Raw | ConvertFrom-Json)) {
                $v4 = @($a.V4 | Where-Object { $_ -and $tous -notcontains $_ })
                if (-not $a.Auto -and $v4) { Set-DnsClientServerAddress -InterfaceIndex $a.Index -ServerAddresses $v4 -ErrorAction SilentlyContinue }
            }
            Remove-Item $f -Force
        }
        Clear-DnsClientCache
        D FILTRE off
        Log 'Bloqueur désactivé : DNS d''origine remis.'
    } else {
        $m = 'off'
        foreach ($i in $idx) {
            $s = @((Get-DnsClientServerAddress -InterfaceIndex $i -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses)
            if ($s -contains '94.140.14.15' -or $s -contains '1.1.1.3') { $m = 'famille' } elseif ($s -contains '94.140.14.14' -and $m -eq 'off') { $m = 'pub' }
        }
        # Filtre activé par une version d'avant la 1.9.3 : on mémorise son mode pour la surveillance
        if ($m -ne 'off' -and -not (Test-Path $FiltreMode)) { New-Item -ItemType Directory -Force -Path (Split-Path $FiltreMode) | Out-Null; Set-Content $FiltreMode $m -Encoding ASCII }
        D FILTRE $m
    }
}

'ClamEtat' {
    $c = Chemin-Outil 'clamav'
    if (-not $c) { D CLAMETAT absent; break }
    $db = Join-Path (Split-Path $c -Parent) 'database'
    $fic = @(Get-ChildItem $db -Include *.cvd, *.cld -Recurse -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    $surv = [bool](Get-ScheduledTask -TaskName 'Optimiseur PC - Surveillance' -ErrorAction SilentlyContinue)
    $mode = if ((Test-Path (Join-Path $env:ProgramData 'OptimiseurPC\Taches\clamd.actif'))) { 'clamav' } else { 'defender' }
    D CLAMETAT $(if ($fic.Count -ge 3) { 'ok' } else { 'sanssig' }) $(if ($fic) { $fic[0].LastWriteTime.ToString('dd/MM/yyyy') } else { '' }) $(if ($surv) { $mode } else { 'off' })
}

'Surveillance' {
    # Arg = on / off / etat : surveillance permanente (clés USB, Téléchargements, Bureau, santé des disques, VPN, sauvegarde)
    $nomTache = 'Optimiseur PC - Surveillance'
    if ($Arg -eq 'on') {
        $scr = Copier-Moteur
        $dos = Split-Path $scr
        $clam = Chemin-Outil 'clamav'
        $q = Join-Path $env:ProgramData 'OptimiseurPC\Quarantaine'
        New-Item -ItemType Directory -Force -Path $q | Out-Null
        & icacls.exe $q /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' 2>&1 | Out-Null
        $ram = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
        $conf = Join-Path $dos 'clamd.conf'
        if ($clam -and $ram -ge 8) {
            $db = Join-Path (Split-Path $clam -Parent) 'database'
            "DatabaseDirectory $db`r`nTCPSocket 3310`r`nTCPAddr 127.0.0.1`r`nMaxFileSize 200M`r`nMaxScanSize 400M`r`nMaxThreads 4`r`nLogFile $dos\clamd.log`r`nLogFileMaxSize 2M`r`n" | Set-Content $conf -Encoding ASCII
            Set-Content (Join-Path $dos 'clamd.actif') 'on'
            Log "Surveillance ClamAV en mémoire (ce PC a $ram Go de RAM)."
        } else {
            Remove-Item (Join-Path $dos 'clamd.actif') -Force -ErrorAction SilentlyContinue
            Log "Surveillance avec Microsoft Defender (ce PC a $ram Go de RAM : ClamAV en mémoire le ralentirait)."
        }
        $script = Join-Path $dos 'surveillance.ps1'
        (@'
# Surveillance permanente de l'Optimiseur PC (compte système). Généré automatiquement. version 3
$ErrorActionPreference = 'SilentlyContinue'
$Dos = '__DOS__'; $Install = '__INSTALL__'; $Clam = '__CLAM__'; $Q = '__Q__'
$Moteur = Join-Path $Dos 'Moteur.ps1'
$Journal = Join-Path $Dos 'surveillance.log'
function J($t) { Add-Content $Journal ("{0:dd/MM HH:mm:ss} {1}" -f (Get-Date), $t) -Encoding UTF8; if ((Get-Item $Journal).Length -gt 1MB) { Move-Item $Journal "$Journal.ancien" -Force } }
Add-Type -Namespace OPC -Name Wts -MemberDefinition @"
[DllImport("wtsapi32.dll", CharSet = CharSet.Unicode)] public static extern bool WTSSendMessage(System.IntPtr h, int id, string titre, int lt, string msg, int lm, int style, int delai, out int rep, bool wait);
[DllImport("kernel32.dll")] public static extern int WTSGetActiveConsoleSessionId();
"@
function Alerte($m) { $t = 'Optimiseur PC'; $r = 0; $s = [OPC.Wts]::WTSGetActiveConsoleSessionId(); if ($s -ge 0) { [OPC.Wts]::WTSSendMessage([IntPtr]::Zero, $s, $t, $t.Length * 2, $m, $m.Length * 2, 0x30, 120, [ref]$r, $false) | Out-Null }; J "ALERTE : $m" }
function Moteur($a, $arg = '') { $x = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $Moteur, '-Action', $a, '-Dossier', $Install); if ($arg) { $x += @('-Arg', $arg) }; & powershell.exe @x 2>&1 | ForEach-Object { J "  $_" } }
$ClamdOk = $false
if ($Clam -and (Test-Path (Join-Path $Dos 'clamd.actif'))) {
    $cd = Join-Path (Split-Path $Clam) 'clamd.exe'
    Get-Process clamd -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Process $cd -ArgumentList "--config-file=`"$(Join-Path $Dos 'clamd.conf')`"" -WindowStyle Hidden
    J 'ClamAV démarré en mémoire.'
}
function Analyser($chemin) {
    # Renvoie la liste des fichiers infectés (et les met en quarantaine)
    $trouve = @()
    if ($script:ClamdOk) {
        $o = & (Join-Path (Split-Path $Clam) 'clamdscan.exe') "--config-file=$(Join-Path $Dos 'clamd.conf')" --no-summary --infected $chemin 2>&1
        foreach ($l in $o) { if ([string]$l -match '^(.*): (.+) FOUND$') { $trouve += [pscustomobject]@{ F = $Matches[1]; V = $Matches[2] } } }
    } else {
        Start-MpScan -ScanType CustomScan -ScanPath $chemin -ErrorAction SilentlyContinue
        $trouve += @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddMinutes(-10) } | ForEach-Object { [pscustomobject]@{ F = ($_.Resources -join ', '); V = 'Defender' } })
        return $trouve
    }
    foreach ($t in $trouve) {
        if (Test-Path -LiteralPath $t.F) {
            $dst = Join-Path $Q ("{0:yyyyMMdd_HHmmss}_{1}.quarantaine" -f (Get-Date), (Split-Path $t.F -Leaf))
            Move-Item -LiteralPath $t.F -Destination $dst -Force
            Set-Content ($dst + '.origine') $t.F -Encoding UTF8; Set-Content ($dst + '.origine.virus') $t.V -Encoding UTF8
            J "Quarantaine : $($t.F) ($($t.V))"
        }
    }
    return $trouve
}
$lecteurs = @{}; $vus = @{}
$debut = Get-Date; $dernierControle = (Get-Date).AddDays(-1); $derniereMaj = (Get-Date); $dernierFichier = Get-Date
$disqueSauv = Join-Path $Dos 'disque_sauvegarde.txt'
# Mode Jeu : il se coupe tout seul au redémarrage du PC
$mj = Join-Path $Install 'Sauvegardes\mode_jeu.json'
if ((Test-Path $mj) -and (Get-Item $mj).LastWriteTime -lt (Get-CimInstance Win32_OperatingSystem).LastBootUpTime) { J 'Mode Jeu coupé au redémarrage.'; Moteur 'ModeJeu' 'off' }
$FiltreFichier = Join-Path $env:ProgramData 'OptimiseurPC\filtre.mode'; $dernierFiltre = (Get-Date).AddDays(-1)
$CartesVpn = 'TAP-Windows|Wintun|OpenVPN|Data Channel'
while ($true) {
    if (-not $script:ClamdOk -and (Get-Process clamd -ErrorAction SilentlyContinue)) {
        $p = & (Join-Path (Split-Path $Clam) 'clamdscan.exe') "--config-file=$(Join-Path $Dos 'clamd.conf')" --version 2>&1
        if ([string]$p -match 'ClamAV') { $script:ClamdOk = $true; J 'ClamAV prêt.' }
    }
    # 1) Clés USB et disques externes branchés
    $usb = @(Get-Disk -ErrorAction SilentlyContinue | Where-Object { $_.BusType -eq 'USB' } | Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } )
    $actuels = @{}
    foreach ($p in $usb) {
        $l = "$($p.DriveLetter):\"; $actuels[$l] = $true
        if ($lecteurs.ContainsKey($l)) { continue }
        $vol = Get-Volume -DriveLetter $p.DriveLetter -ErrorAction SilentlyContinue
        if ((Get-Date) - $debut -lt [TimeSpan]::FromMinutes(2)) { continue }   # déjà branché au démarrage : on ne refait rien
        if ($p.Size -lt 64GB) {
            J "Clé branchée : $l ($([math]::Round($p.Size / 1GB)) Go) -> analyse"
            $inf = @(Analyser $l)
            if ($inf.Count -gt 0) { Alerte "Virus trouvé sur la clé $l et mis en quarantaine :`n$(($inf | Select-Object -First 5 | ForEach-Object { Split-Path $_.F -Leaf }) -join "`n")" }
        } else {
            $id = "$($vol.UniqueId)"
            $enreg = if (Test-Path $disqueSauv) { (Get-Content $disqueSauv -Raw).Trim() } else { '' }
            if (-not $enreg) { Set-Content $disqueSauv $id; $enreg = $id; J "Disque de sauvegarde enregistré : $l" }
            if ($enreg -eq $id) { J "Disque de sauvegarde branché : $l -> sauvegarde"; Moteur 'Sauvegarde' $l }
        }
    }
    foreach ($k in @($lecteurs.Keys)) { if (-not $actuels.ContainsKey($k)) { $lecteurs.Remove($k) } }
    foreach ($k in $actuels.Keys) { $lecteurs[$k] = $true }
    # 2) Nouveaux fichiers dans Téléchargements et sur le Bureau
    $maintenant = Get-Date
    $neufs = @(Get-ChildItem 'C:\Users\*\Downloads', 'C:\Users\*\Desktop', 'C:\Users\*\OneDrive*\Desktop', 'C:\Users\*\OneDrive*\Bureau' -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -gt $dernierFichier -and $_.LastWriteTime -lt $maintenant.AddSeconds(-8) -and $_.Length -lt 200MB -and $_.Extension -notmatch '^\.(tmp|crdownload|part|partial|lnk|ini)$' -and -not $vus.ContainsKey($_.FullName + $_.LastWriteTime.Ticks) })
    foreach ($fi in $neufs) {
        $vus[$fi.FullName + $fi.LastWriteTime.Ticks] = $true
        if ($script:ClamdOk) {
            $inf = @(Analyser $fi.FullName)
            if ($inf.Count -gt 0) { Alerte "Fichier dangereux bloqué et mis en quarantaine :`n$($fi.Name)`n($($inf[0].V))" }
        }
    }
    if ($neufs) { $dernierFichier = ($neufs | Sort-Object LastWriteTime | Select-Object -Last 1).LastWriteTime.AddSeconds(-1) }
    if ($vus.Count -gt 5000) { $vus.Clear() }
    # 3) VPN : si le VPN devait être actif mais s'est arrêté, on se reconnecte à un autre serveur du même pays
    $ve = Join-Path $env:ProgramData 'OptimiseurPC\vpn.etat'
    if ((Test-Path $ve) -and -not (Get-Process openvpn -ErrorAction SilentlyContinue)) {
        $e = (Get-Content $ve -Raw).Trim().Split('|')
        J "VPN tombé : reconnexion ($($e[0]))"
        Moteur 'VpnActiver' "$($e[0]);ks;auto"
    }
    # 4) Toutes les 6 heures : santé des disques ; toutes les 24 h : signatures ClamAV
    if ((Get-Date) - $dernierControle -gt [TimeSpan]::FromHours(6)) {
        $dernierControle = Get-Date
        $mal = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.HealthStatus -ne 'Healthy' -or $_.OperationalStatus -notmatch 'OK' })
        $use = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue | Where-Object { $_.Wear -ge 90 -or $_.ReadErrorsUncorrected -gt 0 })
        $marque = Join-Path $Dos 'alerte_disque.txt'
        if (($mal -or $use) -and -not ((Test-Path $marque) -and (Get-Item $marque).LastWriteTime -gt (Get-Date).AddDays(-1))) {
            Set-Content $marque (Get-Date)
            Alerte "ATTENTION : un disque de ce PC montre des signes de panne.`nSauvegarde tes photos et documents dès maintenant (branche ton disque de sauvegarde : la copie se lance toute seule)."
            foreach ($p in $usb) { if ($p.Size -ge 64GB) { Moteur 'Sauvegarde' "$($p.DriveLetter):\" } }
        }
    }
    if ($Clam -and (Get-Date) - $derniereMaj -gt [TimeSpan]::FromHours(24)) {
        $derniereMaj = Get-Date
        Moteur 'ClamMaj'
        if ($script:ClamdOk) { & (Join-Path (Split-Path $Clam) 'clamdscan.exe') "--config-file=$(Join-Path $Dos 'clamd.conf')" --reload 2>&1 | Out-Null }
    }
    # Bloqueur de publicités / filtre Famille : remis toutes les 2 minutes sur les cartes réseau qui l'ont perdu (nouvelle carte, DNS changés)
    if ((Get-Date) - $dernierFiltre -gt [TimeSpan]::FromMinutes(2)) {
        $dernierFiltre = Get-Date
        if (Test-Path $FiltreFichier) {
            $mode = (Get-Content $FiltreFichier -Raw).Trim()
            $srv = if ($mode -eq 'famille') { @('94.140.14.15', '94.140.15.16', '2a10:50c0::bad1:ff', '2a10:50c0::bad2:ff') } else { @('94.140.14.14', '94.140.15.15', '2a10:50c0::ad1:ff', '2a10:50c0::ad2:ff') }
            $idx = @(Get-NetAdapter -Physical | Where-Object { $_.InterfaceDescription -notmatch $CartesVpn } | ForEach-Object { $_.ifIndex })
            $idx += @(Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.InterfaceDescription -notmatch $CartesVpn } | ForEach-Object { $_.InterfaceIndex })
            $remis = 0
            foreach ($i in @($idx | Sort-Object -Unique)) {
                $s = @((Get-DnsClientServerAddress -InterfaceIndex $i -AddressFamily IPv4).ServerAddresses)
                if ($s -notcontains $srv[0]) { Set-DnsClientServerAddress -InterfaceIndex $i -ServerAddresses $srv; $remis++ }
            }
            if ($remis) { Clear-DnsClientCache; J "Filtre $mode remis sur $remis carte(s) réseau." }
        }
    }
    Start-Sleep 15
}
'@).Replace('__DOS__', $dos).Replace('__INSTALL__', $Dossier).Replace('__CLAM__', [string]$clam).Replace('__Q__', $q) | Set-Content $script -Encoding UTF8
        $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`""
        $princ = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
        $param = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -RestartCount 99 -RestartInterval (New-TimeSpan -Minutes 1) -Priority 7
        Register-ScheduledTask -TaskName $nomTache -Action $act -Trigger (New-ScheduledTaskTrigger -AtStartup) -Principal $princ -Settings $param -Description 'Optimiseur PC (Cédric Boboch) : clés USB, téléchargements, santé des disques, VPN et sauvegarde' -Force | Out-Null
        Stop-ScheduledTask -TaskName $nomTache -ErrorAction SilentlyContinue
        foreach ($x in @(Get-Process clamd -ErrorAction SilentlyContinue)) { & taskkill.exe /F /T /PID $x.Id 2>&1 | Out-Null }
        Start-ScheduledTask -TaskName $nomTache
        Log 'Surveillance permanente active : clés USB et disques externes, nouveaux fichiers, santé des disques, VPN, sauvegarde automatique.'
        D SURV on
    } elseif ($Arg -eq 'off') {
        Stop-ScheduledTask -TaskName $nomTache -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $nomTache -Confirm:$false -ErrorAction SilentlyContinue
        foreach ($x in @(Get-Process clamd -ErrorAction SilentlyContinue)) { & taskkill.exe /F /T /PID $x.Id 2>&1 | Out-Null }
        Log 'Surveillance permanente arrêtée.'
        D SURV off
    } else {
        if (Get-ScheduledTask -TaskName $nomTache -ErrorAction SilentlyContinue) {
            $null = Copier-Moteur
            $sc = Join-Path $env:ProgramData 'OptimiseurPC\Taches\surveillance.ps1'
            if (-not (Test-Path $sc) -or -not (Select-String -Path $sc -Pattern 'version 3' -Quiet)) {
                & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script:MoteurChemin -Action Surveillance -Arg on -Dossier $Dossier 2>&1 | ForEach-Object { [Console]::Out.WriteLine([string]$_) }
            } else { D SURV on }
        } else { D SURV off }
    }
}

'ConfigAuto' {
    # Arg = public / famille : tout est réglé d'office, sans question (installation « zéro prise de tête »)
    $ed = if ($Arg -eq 'famille') { 'famille' } else { 'public' }
    if ($Arg -eq 'correctif') { $ed = 'correctif' }
    Log "Configuration automatique (édition $ed)..."
    if ($ed -eq 'correctif') { $etapes = @(@('AutreAvRetirer', ''), @('ProtectionActiver', ''), @('ClamMaj', '')) } else { $etapes = @(
        @('PointRestauration', ''), @('AutreAvRetirer', ''), @('ProtectionActiver', ''),
        @('Filtre', $(if ($ed -eq 'famille') { 'famille' } else { 'pub' })),
        @('Entretien', 'on'), @('Surveillance', 'on'), @('ClamMaj', '')
    ) }
    if ($ed -eq 'famille') { $etapes += , @('Rapport', 'on') }
    foreach ($e in $etapes) {
        Log ''; Log "▶ $($e[0]) $($e[1])"
        # Un argument vide serait perdu par powershell.exe (« Missing an argument for parameter 'Arg' ») : -Arg seulement s'il y en a un
        $x = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $script:MoteurChemin, '-Action', $e[0], '-Dossier', $Dossier); if ($e[1]) { $x += @('-Arg', $e[1]) }
        & powershell.exe @x 2>&1 | ForEach-Object { [Console]::Out.WriteLine([string]$_) }
    }
    if ($ed -eq 'famille') {
        # Horaires par défaut sur les comptes non administrateurs (les enfants)
        $admins = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction SilentlyContinue | ForEach-Object { ($_.Name -split '\\')[-1] })
        Get-LocalUser | Where-Object { $_.Enabled -and $_.Name -ne $env:USERNAME -and $admins -notcontains $_.Name -and $_.SID -notmatch '-50[0-4]$' } | ForEach-Object {
            Log ''; Log "▶ Horaires $($_.Name)"
            & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script:MoteurChemin -Action Horaires -Arg "$($_.Name);7;21;8;22" -Dossier $Dossier 2>&1 | ForEach-Object { [Console]::Out.WriteLine([string]$_) }
        }
    }
    D CONFIGAUTO ok $ed
    Log ''
    Log 'Configuration automatique terminée : ce PC est protégé et s''entretient tout seul.'
}

'Protection' {
    # État de la protection : ##PROTECTION|ok/warn/bad|titre|détail  et  ##QUARCOUNT|n
    $niv = 'ok'; $titre = 'PC protégé'; $det = @()
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $mode = [string]$mp.AMRunningMode
        if ($mode -ne 'Normal' -and $mode -ne '') {
            $autre = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue | Where-Object { $_.displayName -notmatch 'Defender' } | ForEach-Object { $_.displayName })
            if ($autre) { $niv = 'warn'; $titre = "Protégé par $($autre[0])"; $det += 'Defender est en retrait : un autre antivirus est installé' }
            else { $niv = 'bad'; $titre = 'Protection coupée'; $det += "Microsoft Defender est arrêté ($mode)" }
        } elseif (-not $mp.RealTimeProtectionEnabled) { $niv = 'bad'; $titre = 'Protection coupée'; $det += 'la protection en temps réel est désactivée' }
        else {
            $age = [int]$mp.AntivirusSignatureAge
            if ($age -gt 3) { $niv = 'warn'; $titre = 'Protection à mettre à jour'; $det += "signatures antivirus de $age jours" }
            else { $det += 'Defender actif, signatures à jour' }
        }
    } catch { $niv = 'bad'; $titre = 'Protection coupée'; $det += 'Microsoft Defender ne répond pas' }
    $t = Get-ScheduledTask -TaskName 'Optimiseur PC - Surveillance' -ErrorAction SilentlyContinue
    if (-not $t) { if ($niv -eq 'ok') { $niv = 'warn'; $titre = 'Surveillance arrêtée' }; $det += 'surveillance des clés USB et téléchargements arrêtée' }
    elseif ($t.State -ne 'Running') { if ($niv -eq 'ok') { $niv = 'warn'; $titre = 'Surveillance arrêtée' }; $det += 'surveillance en pause' }
    else { $det += 'clés USB et téléchargements surveillés' }
    $q = Join-Path $env:ProgramData 'OptimiseurPC\Quarantaine'
    $nq = @(Get-ChildItem $q -Filter *.quarantaine -ErrorAction SilentlyContinue).Count
    $nd = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddDays(-30) }).Count
    D PROTECTION $niv (Net $titre) (Net ($det -join ' • '))
    D QUARCOUNT ($nq + $nd)
}

'ProtectionReparer' {
    Log 'Réparation de la protection...'
    # Mêmes réglages que « Protection maximale » (action déjà existante)
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script:MoteurChemin -Action ProtectionActiver -Dossier $Dossier 2>&1 | ForEach-Object { [Console]::Out.WriteLine([string]$_) }
    $t = Get-ScheduledTask -TaskName 'Optimiseur PC - Surveillance' -ErrorAction SilentlyContinue
    if (-not $t) { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script:MoteurChemin -Action Surveillance -Arg on -Dossier $Dossier 2>&1 | ForEach-Object { [Console]::Out.WriteLine([string]$_) } }
    elseif ($t.State -ne 'Running') { Start-ScheduledTask -TaskName 'Optimiseur PC - Surveillance'; Log '  ✔ surveillance relancée' }
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script:MoteurChemin -Action Protection -Dossier $Dossier 2>&1 | ForEach-Object { [Console]::Out.WriteLine([string]$_) }
}

'QuarantaineListe' {
    # ##QUAR|id|nom|date|origine|taille|source
    $q = Join-Path $env:ProgramData 'OptimiseurPC\Quarantaine'
    foreach ($f in @(Get-ChildItem $q -Filter *.quarantaine -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        $o = Join-Path $q ($f.Name + '.origine')
        $orig = if (Test-Path $o) { (Get-Content $o -Raw -ErrorAction SilentlyContinue).Trim() } else { '' }
        $virus = if (Test-Path ($o + '.virus')) { (Get-Content ($o + '.virus') -Raw).Trim() } else { '' }
        $nom = $f.Name -replace '^\d{8}_\d{6}_', '' -replace '\.quarantaine$', ''
        D QUAR (Net $f.Name) (Net $nom) ($f.LastWriteTime.ToString('dd/MM/yyyy HH:mm')) (Net $orig) ([string]$f.Length) (Net ("ClamAV" + $(if ($virus) { " : $virus" } else { '' })))
    }
    foreach ($d in @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddDays(-30) } | Sort-Object InitialDetectionTime -Descending)) {
        $nomMenace = (Get-MpThreat -ThreatID $d.ThreatID -ErrorAction SilentlyContinue).ThreatName
        $res = (@($d.Resources) -join ', ') -replace '^file:_', ''
        D QUAR ("defender:" + $d.ThreatID) (Net $(if ($res) { Split-Path $res -Leaf } else { $nomMenace })) ($d.InitialDetectionTime.ToString('dd/MM/yyyy HH:mm')) (Net $res) '0' (Net "Microsoft Defender : $nomMenace")
    }
}

'QuarantaineSuppr' {
    $q = Join-Path $env:ProgramData 'OptimiseurPC\Quarantaine'
    $f = Join-Path $q ([IO.Path]::GetFileName([string]$Arg))
    if ($Arg -like 'defender:*') { Log 'Les menaces bloquées par Defender sont gérées par Windows : Sécurité Windows > Protection contre les virus > Historique de protection.'; break }
    if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f, ($f + '.origine'), ($f + '.origine.virus') -Force -ErrorAction SilentlyContinue; Log "Supprimé définitivement : $Arg" } else { Log "Introuvable : $Arg" }
}

'QuarantaineRestaurer' {
    $q = Join-Path $env:ProgramData 'OptimiseurPC\Quarantaine'
    $f = Join-Path $q ([IO.Path]::GetFileName([string]$Arg))
    if (-not (Test-Path -LiteralPath $f)) { Log "Introuvable : $Arg"; break }
    $o = $f + '.origine'
    $dest = if (Test-Path $o) { (Get-Content $o -Raw).Trim() } else { '' }
    if (-not $dest -or -not (Test-Path (Split-Path $dest -Parent))) { $dest = Join-Path ([Environment]::GetFolderPath('Desktop')) (([IO.Path]::GetFileName($f)) -replace '^\d{8}_\d{6}_', '' -replace '\.quarantaine$', '') }
    if (Test-Path -LiteralPath $dest) { $dest = $dest + '.restaure' }
    Move-Item -LiteralPath $f -Destination $dest -Force
    Remove-Item ($o), ($o + '.virus') -Force -ErrorAction SilentlyContinue
    Log "Restauré : $dest"
}

'Rapport' {
    # Arg = on / off / etat : envoi de l'état du PC (note de santé) au serveur du dépanneur
    if ($Arg -eq 'on') { New-Item -ItemType Directory -Force -Path (Split-Path $FlagRapport) | Out-Null; Set-Content $FlagRapport 'on'; Log 'Ce PC enverra son état au dépanneur à chaque analyse et chaque entretien.'; D RAPPORT on }
    elseif ($Arg -eq 'off') { Remove-Item $FlagRapport -Force -ErrorAction SilentlyContinue; Log 'Ce PC n''envoie plus son état.'; D RAPPORT off }
    else { if (Test-Path $FlagRapport) { D RAPPORT on } else { D RAPPORT off } }
}

default { Log "Action inconnue : $Action" }
}
