# Cotes Betclic pour le site en ligne, sans les rendre lisibles dans le dépôt public.
#   Sur le PC     : .\cotes-chiffrees.ps1 -Envoyer  chiffre cotes-betclic.txt, l'envoie sur GitHub et relance la mise à jour en ligne.
#   Chez GitHub   : ./cotes-chiffrees.ps1 -Ouvrir   redonne cotes-betclic.txt avant le calcul (clé : secret LUCARNE_COTES_CLE).
# AES-256-CBC puis HMAC-SHA256 : Windows PowerShell 5.1 n'a pas AES-GCM. Clé de 64 octets (32 pour AES, 32 pour HMAC), copie locale dans cle-cotes.txt.
param([switch]$Envoyer, [switch]$Ouvrir)
$ErrorActionPreference = 'Stop'
$ici = $PSScriptRoot
$utf8 = New-Object Text.UTF8Encoding $false
$clair = Join-Path $ici 'cotes-betclic.txt'; $chiffre = Join-Path $ici 'cotes-betclic.chiffre'

function Get-Cles([string]$texte) {
  # Ne garde que les caractères base64 : un BOM ou un retour à la ligne peut se glisser dans le secret
  $k = [Convert]::FromBase64String(($texte -replace '[^A-Za-z0-9+/=]', ''))
  if ($k.Length -ne 64) { throw 'Clé des cotes invalide (64 octets attendus).' }
  @{ Aes = [byte[]]$k[0..31]; Mac = [byte[]]$k[32..63] }
}
function Get-Mac([byte[]]$cle, [byte[]]$donnees) { $h = New-Object Security.Cryptography.HMACSHA256 (, $cle); try { $h.ComputeHash($donnees) } finally { $h.Dispose() } }
function New-Aes([byte[]]$cle) { $a = [Security.Cryptography.Aes]::Create(); $a.Mode = 'CBC'; $a.Padding = 'PKCS7'; $a.Key = $cle; $a }

if ($Envoyer) {
  $k = Get-Cles ([IO.File]::ReadAllText((Join-Path $ici 'cle-cotes.txt')))
  if (-not (Test-Path $clair)) { throw 'cotes-betclic.txt absent : rien à envoyer.' }
  $tete = ([IO.File]::ReadAllLines($clair, $utf8))[0].Trim()
  $donnees = [IO.File]::ReadAllBytes($clair)
  $aes = New-Aes $k.Aes; $aes.GenerateIV()
  $c = $aes.CreateEncryptor().TransformFinalBlock($donnees, 0, $donnees.Length)
  $mac = Get-Mac $k.Mac ([byte[]]($aes.IV + $c))
  $json = [ordered]@{ iv = [Convert]::ToBase64String($aes.IV); d = [Convert]::ToBase64String($c); mac = [Convert]::ToBase64String($mac) } | ConvertTo-Json -Compress
  [IO.File]::WriteAllText($chiffre, $json + "`n", $utf8)
  Write-Host "Cotes chiffrées ($tete)."

  $git = 'C:\Program Files\Git\cmd\git.exe'; $gh = 'C:\Program Files\GitHub CLI\gh.exe'
  Push-Location $ici
  try {
    & $git add -- cotes-betclic.chiffre
    & $git commit -q -m "Cotes Betclic du $tete" -m 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>' -- cotes-betclic.chiffre
    if ($LASTEXITCODE -ne 0) { throw 'git commit a échoué.' }
    & $git push -q origin main
    if ($LASTEXITCODE -ne 0) { throw 'git push a échoué.' }
    & $gh workflow run lucarne.yml --repo andjyeco-jpg/lucarne-nhl
    if ($LASTEXITCODE -ne 0) { throw 'Mise à jour en ligne non relancée.' }
    Write-Host 'Envoyées sur GitHub, mise à jour en ligne relancée.'
  }
  finally { Pop-Location }
}
elseif ($Ouvrir) {
  # Jamais bloquant : sans clé ou sans fichier, le site sort simplement sans cotes
  if ([string]::IsNullOrWhiteSpace($env:LUCARNE_COTES_CLE)) { Write-Host 'Pas de clé LUCARNE_COTES_CLE : site sans cotes Betclic.'; return }
  if (-not (Test-Path $chiffre)) { Write-Host 'Pas de cotes envoyées.'; return }
  try {
    $k = Get-Cles $env:LUCARNE_COTES_CLE
    $o = [IO.File]::ReadAllText($chiffre, $utf8) | ConvertFrom-Json
    $iv = [Convert]::FromBase64String($o.iv); $c = [Convert]::FromBase64String($o.d)
    if ([Convert]::ToBase64String((Get-Mac $k.Mac ([byte[]]($iv + $c)))) -ne $o.mac) { throw 'contrôle d''intégrité raté (clé différente ?)' }
    $aes = New-Aes $k.Aes; $aes.IV = $iv
    $donnees = $aes.CreateDecryptor().TransformFinalBlock($c, 0, $c.Length)
    [IO.File]::WriteAllBytes($clair, $donnees)
    Write-Host "Cotes Betclic ouvertes ($(([IO.File]::ReadAllLines($clair, $utf8))[0].Trim()))."
  }
  catch { Write-Host "Cotes Betclic illisibles : $($_.Exception.Message). Site sans cotes." }
}
else { Write-Host 'Préciser -Envoyer (sur le PC) ou -Ouvrir (chez GitHub).' }
