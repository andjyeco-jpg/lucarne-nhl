# Prépare le site en ligne (PowerShell 7) : les données sont chiffrées avec ton mot de passe avant de quitter GitHub.
# Sans le mot de passe, la page publiée n'affiche qu'un écran fermé. Même recette que page.html : PBKDF2-SHA256 puis AES-GCM 256.
param([string]$Sortie = 'public')
$ErrorActionPreference = 'Stop'
$mdp = $env:LUCARNE_MDP
if ([string]::IsNullOrWhiteSpace($mdp)) { throw "Mot de passe absent (secret LUCARNE_MDP) : rien n'est publié." }
$ici = $PSScriptRoot
$utf8 = [Text.UTF8Encoding]::new($false)
$n = 310000
$cle = [Security.Cryptography.Rfc2898DeriveBytes]::Pbkdf2($utf8.GetBytes($mdp), $utf8.GetBytes('lucarne-sel-2026'), $n, [Security.Cryptography.HashAlgorithmName]::SHA256, 32)
$clair = [IO.File]::ReadAllBytes((Join-Path $ici 'donnees.js'))
$iv = [Security.Cryptography.RandomNumberGenerator]::GetBytes(12)
$chiffre = [byte[]]::new($clair.Length); $tag = [byte[]]::new(16)
$aes = [Security.Cryptography.AesGcm]::new($cle, 16)
$aes.Encrypt($iv, $clair, $chiffre, $tag)
# Format attendu par WebCrypto : texte chiffré suivi de l'étiquette d'authentification
$js = 'window.CHIFFRE=' + ([ordered]@{ n = $n; iv = [Convert]::ToBase64String($iv); d = [Convert]::ToBase64String([byte[]]($chiffre + $tag)) } | ConvertTo-Json -Compress) + ";`n"

New-Item -ItemType Directory -Force $Sortie | Out-Null
$page = [IO.File]::ReadAllText((Join-Path $ici 'page.html'), $utf8)
$regles = [IO.File]::ReadAllText((Join-Path $ici 'regles.js'), $utf8)
foreach ($b in @('regles.js', $regles), @('donnees.js', $js)) {
  $balise = "<script src=`"$($b[0])`"></script>"
  if (-not $page.Contains($balise)) { throw "page.html : balise $($b[0]) introuvable." }
  $page = $page.Replace($balise, "<script>`n$($b[1])</script>")
}
[IO.File]::WriteAllText((Join-Path $Sortie 'index.html'), $page, $utf8)
[IO.File]::WriteAllText((Join-Path $Sortie 'donnees.js'), $js, $utf8)
Copy-Item -Recurse -Force (Join-Path $ici 'polices') $Sortie
[IO.File]::WriteAllText((Join-Path $Sortie 'robots.txt'), "User-agent: *`nDisallow: /`n", $utf8)

# Contrôle : rien de lisible ne doit sortir
foreach ($f in Get-ChildItem $Sortie -Filter *.* -File) { if ([IO.File]::ReadAllText($f.FullName) -match 'window\.DONNEES=|window\.RESULTATS=') { throw "$($f.Name) contient des données en clair." } }
Write-Host "Site chiffré prêt dans $Sortie."
