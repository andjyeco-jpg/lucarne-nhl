# Met à jour les projections : stats officielles NHL + compositions NHL.com, puis écrit donnees.js
param([string]$Jour, [string]$Sortie)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
$ici = Split-Path -Parent $MyInvocation.MyCommand.Path
$cache = Join-Path $ici 'cache'
if (-not (Test-Path $cache)) { New-Item -ItemType Directory $cache | Out-Null }
if (-not $Sortie) { $Sortie = Join-Path $ici 'donnees.js' }
$utf8 = New-Object Text.UTF8Encoding($false)
# Une seule mise à jour à la fois (tâche automatique et double-clic peuvent tomber ensemble)
$verrou = New-Object Threading.Mutex($false, 'Lucarne-mise-a-jour')
try { if (-not $verrou.WaitOne(180000)) { throw 'Une autre mise à jour est déjà en cours.' } } catch [Threading.AbandonedMutexException] { }
$ci = [Globalization.CultureInfo]::InvariantCulture

function Get-Texte([string]$url, [int]$essais = 6) {
  for ($i = 1; ; $i++) {
    try { $w = New-Object Net.WebClient; $w.Encoding = [Text.Encoding]::UTF8; return $w.DownloadString($url) }
    catch {
      $rep = $_.Exception.InnerException.Response
      $code = if ($rep) { [int]$rep.StatusCode } else { 0 }
      if ($code -eq 404 -or $i -ge $essais) { throw }
      # 429 : l'API NHL demande de ralentir (arrive surtout au premier passage en ligne, quand toute la saison est téléchargée)
      Start-Sleep -Seconds $(if ($code -eq 429) { 15 * $i } else { 2 * $i })
    }
  }
}
# PowerShell 7 (mise à jour en ligne) transformerait les dates en objets : on les garde en texte, comme Windows PowerShell 5.1
function Get-Json([string]$url) { if ($PSVersionTable.PSVersion.Major -ge 7) { ConvertFrom-Json (Get-Texte $url) -DateKind String } else { ConvertFrom-Json (Get-Texte $url) } }
function Save-Texte([string]$chemin, [string]$texte) {
  $tmp = "$chemin.tmp"; [IO.File]::WriteAllText($tmp, $texte, $utf8); Move-Item -Force $tmp $chemin
}
function Format-Nombre($x) { if ($null -eq $x) { '0' } else { ([double]$x).ToString('0.####', $ci) } }
function Get-Cle([string]$s) {
  $sb = New-Object Text.StringBuilder
  foreach ($c in $s.Normalize('FormD').ToCharArray()) { if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($c) -ne 'NonSpacingMark') { [void]$sb.Append($c) } }
  # \s d'abord : NHL.com écrit parfois « Sebastian&nbsp;Aho », l'espace insécable doit rester un espace
  ($sb.ToString().ToLower() -replace '\s+', ' ' -replace '[^a-z\- ]', '' -replace ' +', ' ').Trim()
}
# Depuis le 17/12/2026, l'API refuse les demandes qui ne ressemblent pas à celles de nhl.com : isAggregate et isGame obligatoires,
# 100 lignes au plus par page, filtre dans l'ordre « gameDate<= puis gameDate>= puis gameTypeId= » ou « gameTypeId= puis seasonId<= puis seasonId>= ».
function Get-Stats([string]$filtre, [string]$options) {
  $lu = 0
  do {
    $r = Get-Json "https://api.nhle.com/stats/rest/en/skater/summary?$options&start=$lu&limit=100&cayenneExp=$([uri]::EscapeDataString($filtre))"
    $r.data; $lu += @($r.data).Count
  } while (@($r.data).Count -gt 0 -and $lu -lt $r.total)
  if ($lu -ne $r.total) { throw "Stats NHL incomplètes ($lu lignes sur $($r.total))." }
}

# 1. Quelle soirée ? La première qui a encore un match à jouer (heure de New York).
$est = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::UtcNow, 'UTC', 'Eastern Standard Time')
$depart = if ($Jour) { $Jour } else { $est.AddDays(-1).ToString('yyyy-MM-dd') }
$cal = Get-Json "https://api-web.nhle.com/v1/schedule/$depart"
$matchs = $null
for ($tour = 0; $tour -lt 2 -and -not $matchs; $tour++) {
  foreach ($j in $cal.gameWeek) {
    $liste = @($j.games | Where-Object { $_.gameType -in 2, 3 -and $_.gameScheduleState -eq 'OK' })
    $restants = @($liste | Where-Object { $_.gameState -notin 'FINAL', 'OFF', 'OVER' })
    if ($liste.Count -and ($Jour -or $restants.Count)) { $matchs = $liste; $Jour = $j.date; break }
  }
  if (-not $matchs) { if (-not $cal.nextStartDate) { break }; $cal = Get-Json "https://api-web.nhle.com/v1/schedule/$($cal.nextStartDate)" }
}
if (-not $matchs) { throw 'Aucun match NHL à venir dans le calendrier.' }
Write-Host "Soirée du $Jour : $($matchs.Count) matchs"

# 2. Stats match par match de la saison (seules les nouvelles soirées sont téléchargées)
$dj = [datetime]::ParseExact($Jour, 'yyyy-MM-dd', $ci)
$an = if ($dj.Month -ge 8) { $dj.Year } else { $dj.Year - 1 }
$fichier = Join-Path $cache "matchs_$an.tsv"
$garde = @(); $de = [datetime]::ParseExact($cal.regularSeasonStartDate, 'yyyy-MM-dd', $ci)
if (Test-Path $fichier) {
  $tout = [IO.File]::ReadAllLines($fichier, $utf8)
  # Fichier d'avant le 25/12/2026, sans les passes décisives (12e colonne) : la saison est retéléchargée, une seule fois
  if ($tout.Count -and $tout[0].Split("`t").Count -lt 12) { Write-Host 'Stats sans les passes décisives : la saison est retéléchargée, une seule fois.'; $tout = @() }
  if ($tout.Count) {
    $max = ($tout | ForEach-Object { $_.Split("`t")[1] } | Sort-Object)[-1]
    $de = [datetime]::ParseExact($max, 'yyyy-MM-dd', $ci).AddDays(-2); $lim = $de.ToString('yyyy-MM-dd')
    $garde = @($tout | Where-Object { [string]::CompareOrdinal($_.Split("`t")[1], $lim) -lt 0 })
  }
}
$hier = $est.Date.AddDays(-1); if ($dj.AddDays(-1) -gt $hier) { $hier = $dj.AddDays(-1) }
$neuf = New-Object 'System.Collections.Generic.List[string]'
$tri = 'sort=' + [uri]::EscapeDataString('[{"property":"gameId","direction":"ASC"},{"property":"playerId","direction":"ASC"}]')
while ($de -le $hier) {
  $a = $de.AddDays(3); if ($a -gt $hier) { $a = $hier }
  Write-Host "Stats du $($de.ToString('dd/MM')) au $($a.ToString('dd/MM'))"
  foreach ($x in (2, 3 | ForEach-Object { Get-Stats "gameDate<=`"$($a.ToString('yyyy-MM-dd')) 23:59:59`" and gameDate>=`"$($de.ToString('yyyy-MM-dd'))`" and gameTypeId=$_" "isAggregate=false&isGame=true&$tri" })) {
    $neuf.Add(($x.gameId, $x.gameDate.Substring(0, 10), $x.playerId, $x.skaterFullName, $x.teamAbbrev, $x.opponentTeamAbbrev, $x.homeRoad, $x.positionCode, (Format-Nombre $x.goals), (Format-Nombre $x.shots), (Format-Nombre $x.timeOnIcePerGame), (Format-Nombre $x.assists)) -join "`t")
  }
  $de = $a.AddDays(1)
  if ($de -le $hier) { Start-Sleep -Seconds 2 } # sans cache, toute la saison défile : on ménage l'API
}
Save-Texte $fichier ((@($garde) + $neuf.ToArray()) -join "`n")

# 3. Deux saisons précédentes (une seule fois)
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $ici 'modele.cs'), $utf8))
$passes = New-Object 'System.Collections.Generic.Dictionary[int,Passe]'
foreach ($k in 1, 2) {
  $f = Join-Path $cache "saison_$($an - $k).tsv"
  # Fichier d'avant le 25/12/2026, sans les passes décisives (6e colonne) : il est retéléchargé, une seule fois
  $complet = (Test-Path $f) -and (@([IO.File]::ReadAllLines($f, $utf8))[0] -split "`t").Count -ge 6
  if (-not $complet) {
    $s = "$($an - $k)$($an - $k + 1)"
    $l = Get-Stats "gameTypeId=2 and seasonId<=$s and seasonId>=$s" ('isAggregate=false&isGame=false&sort=' + [uri]::EscapeDataString('[{"property":"playerId","direction":"ASC"}]')) | ForEach-Object { ($_.playerId, $_.gamesPlayed, (Format-Nombre $_.goals), (Format-Nombre $_.shots), (Format-Nombre $_.timeOnIcePerGame), (Format-Nombre $_.assists)) -join "`t" }
    Save-Texte $f ($l -join "`n")
  }
  [Modele]::LirePasse($f, $passes, ($k -eq 1))
}

# 4. Modèle. Le bilan ne compte que des matchs qui n'ont pas servi au réglage.
$rangees = [Modele]::Lire($fichier)
$debut = [datetime]::ParseExact($cal.regularSeasonStartDate, 'yyyy-MM-dd', $ci).AddDays(14).ToString('yyyy-MM-dd')
# Passeurs et points : réglés sur les saisons précédentes, donc contrôlés sur toute la saison, deux semaines après son début
$debutPasses = $debut
if ([string]::CompareOrdinal($debut, '2026-11-12') -lt 0) { $debut = '2026-11-12' }
# Scores des matchs finis depuis le début du bilan, pour contrôler les scores exacts (gardés en cache, seules les dernières semaines sont relues)
$fs = Join-Path $cache "scores_$an.tsv"; $connus = [ordered]@{}
if (Test-Path $fs) { foreach ($l in [IO.File]::ReadAllLines($fs, $utf8)) { if ($l) { $connus[$l.Split("`t")[0]] = $l } } }
try {
  $vus = @($connus.Values | ForEach-Object { $_.Split("`t")[1] } | Sort-Object)
  $sem = if ($vus.Count) { [datetime]::ParseExact($vus[-1], 'yyyy-MM-dd', $ci).AddDays(-2).ToString('yyyy-MM-dd') } else { $debut }
  if ([string]::CompareOrdinal($sem, $debut) -lt 0) { $sem = $debut }
  while ($sem -and [string]::CompareOrdinal($sem, $Jour) -lt 0) {
    $s = Get-Json "https://api-web.nhle.com/v1/schedule/$sem"
    foreach ($j in $s.gameWeek) { foreach ($x in $j.games) { if ($x.gameType -in 2, 3 -and $x.gameState -in 'OFF', 'FINAL' -and $x.gameOutcome.lastPeriodType) { $connus["$($x.id)"] = ($x.id, $j.date, $x.homeTeam.score, $x.awayTeam.score, $x.gameOutcome.lastPeriodType) -join "`t" } } }
    $sem = $s.nextStartDate
  }
  Save-Texte $fs (@($connus.Values) -join "`n")
}
catch { Write-Host "Scores des matchs passés indisponibles : $($_.Exception.Message)" }
$resultats = New-Object 'System.Collections.Generic.Dictionary[long,int[]]'
foreach ($l in $connus.Values) { $c = $l.Split("`t"); $resultats[[long]$c[0]] = [int[]]@([int]$c[2], [int]$c[3], [int]($c[4] -ne 'REG')) }
$m = [Modele]::Construire($rangees, $passes, $Jour, $debut, $resultats, $debutPasses)
$veille = [Modele]::JourAvant($Jour) # une équipe qui a joué la veille marque moins contre une équipe reposée (voir modele.cs)

$dernier = @{}
foreach ($r in $rangees) {
  if ([string]::CompareOrdinal($r.Date, $Jour) -ge 0) { continue }
  if (-not $dernier[$r.Equipe] -or $dernier[$r.Equipe].Match -ne $r.Match) { $dernier[$r.Equipe] = @{Match = $r.Match; Joueurs = @{} } }
  $dernier[$r.Equipe].Joueurs[$r.Id] = $r
}

# Chiffres labnrv de la soirée (facultatif) : 1re ligne = date, puis Nom;buts attendus
$lab = @{}; $fl = Join-Path $ici 'labnrv.txt'
if (Test-Path $fl) {
  $x = @([IO.File]::ReadAllLines($fl, $utf8))
  if ($x.Count -and $x[0].Trim() -eq $Jour) {
    foreach ($y in ($x | Select-Object -Skip 1 | Where-Object { $_ -match ';' })) { $a, $b = $y.Split(';'); $lab[(Get-Cle $a)] = [math]::Round(100 * (1 - [math]::Exp(-[double]::Parse($b.Trim().Replace(',', '.'), $ci))), 1) }
  }
}

# Cotes Betclic de la soirée (facultatif, relevées dans le navigateur) : 1re ligne = date et heure de lecture, puis Nom;buteur;2 buts ou plus
$bc = @{}; $bcInit = @{}; $bcLu = $null; $bcVus = @{}; $fb = Join-Path $ici 'cotes-betclic.txt'
function Read-Cote([string]$s) { if ($s -and $s.Trim()) { [double]::Parse($s.Trim().Replace(',', '.'), $ci) } else { $null } }
if (Test-Path $fb) {
  $x = @([IO.File]::ReadAllLines($fb, $utf8))
  $tete = if ($x.Count) { $x[0].Trim() -split '\s+', 2 } else { @('') }
  if ($tete[0] -eq $Jour) {
    $bcLu = if ($tete.Count -gt 1) { $tete[1] } else { $null }
    foreach ($y in ($x | Select-Object -Skip 1 | Where-Object { $_ -match ';' })) {
      $c = $y.Split(';'); $k = Get-Cle $c[0]
      $bc[$k] = @{ Un = (Read-Cote $c[1]); Deux = $(if ($c.Count -gt 2) { Read-Cote $c[2] } else { $null }); Nom = $c[0].Trim() }
      if ($k.Contains(' ')) { $ki = $k.Substring(0, 1) + '|' + $k.Substring($k.IndexOf(' ') + 1); if ($bcInit.ContainsKey($ki)) { $bcInit[$ki] = $null } else { $bcInit[$ki] = $k } }
    }
  }
}
# Même nom, sinon même initiale et même nom de famille (Betclic écrit parfois le prénom autrement)
function Find-Cote([string]$nom) {
  $k = Get-Cle $nom
  if (-not $bc.ContainsKey($k) -and $k.Contains(' ')) { $alt = $bcInit[$k.Substring(0, 1) + '|' + $k.Substring($k.IndexOf(' ') + 1)]; if ($alt) { $k = $alt } }
  if ($bc.ContainsKey($k)) { $bcVus[$k] = $true; $bc[$k] }
}

# 5. Compositions annoncées
$en = [Globalization.CultureInfo]::GetCultureInfo('en-US')
$sortieMatchs = @(); $joueurs = New-Object 'System.Collections.Generic.List[object]'
foreach ($g in $matchs) {
  $cotes = @(@{E = $g.awayTeam; Dom = $false; Adv = $g.homeTeam.abbrev }, @{E = $g.homeTeam; Dom = $true; Adv = $g.awayTeam.abbrev })
  $slug = ((Get-Cle "$($g.awayTeam.placeName.default) $($g.awayTeam.commonName.default) $($g.homeTeam.placeName.default) $($g.homeTeam.commonName.default)") -replace ' ', '-')
  $lien = "https://www.nhl.com/news/$slug-game-preview-$($dj.ToString('MMMM-d-yyyy', $en).ToLower())"
  $blocs = @()
  try {
    $h = Get-Texte $lien
    $h = [Net.WebUtility]::HtmlDecode(($h -replace '(?s)<script.*?</script>', '' -replace '(?s)<style.*?</style>', '' -replace '</p>|<br ?/?>|</h\d>', "`n" -replace '<[^>]+>', ''))
    $blocs = @([regex]::Split($h, '(?i)projected lineup\s*\n') | Select-Object -Skip 1 | ForEach-Object { [regex]::Split($_, '(?i)status report')[0] })
    if ($blocs.Count -lt 2) { $lien = $null } # NHL.com répond une page d'erreur tant que l'article n'existe pas
  }
  catch { $lien = $null }
  $infos = @{}
  for ($c = 0; $c -lt 2; $c++) {
    $eq = $cotes[$c].E.abbrev
    $ro = Get-Json "https://api-web.nhle.com/v1/roster/$eq/current"
    $parNom = @{}; $parInit = @{}; $gardiens = @{}
    foreach ($p in @($ro.forwards) + @($ro.defensemen)) {
      $k = Get-Cle "$($p.firstName.default) $($p.lastName.default)"; $o = [pscustomobject]@{Id = [int]$p.id; Nom = "$($p.firstName.default) $($p.lastName.default)"; Def = ($p.positionCode -eq 'D') }
      $parNom[$k] = $o; $ki = $k.Substring(0, 1) + '|' + (Get-Cle $p.lastName.default)
      if ($parInit.ContainsKey($ki)) { $parInit[$ki] = $null } else { $parInit[$ki] = $o }
    }
    foreach ($p in $ro.goalies) { $gardiens[(Get-Cle "$($p.firstName.default) $($p.lastName.default)")] = "$($p.firstName.default) $($p.lastName.default)" }
    $trouve = @{}; $inconnus = @(); $gardien = $null; $absents = $null; $retires = ''
    if ($blocs.Count -ge 2) {
      $trio = 0; $paire = 0
      foreach ($ligne in ($blocs[$c] -split "`n")) {
        $t = $ligne.Trim(); if (-not $t) { continue }
        if ($t -match '^Injured:\s*(.+)$') { $absents = (($Matches[1] -replace '\s*\([^)]*\)', '') -replace '(?i)^none$', '').Trim(); continue }
        if ($t -match '^(?:Scratched|Suspended):?\s*(.*)$') { $retires += ',' + ($Matches[1] -replace '\s*\([^)]*\)', ''); continue }
        $noms = @($t -split '\s*--\s*|\s+[\u2013\u2014]\s+' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($noms.Count -eq 1 -and $gardiens.ContainsKey((Get-Cle $t))) { if (-not $gardien) { $gardien = $gardiens[(Get-Cle $t)] }; continue }
        if ($noms.Count -gt 3 -or ($noms.Count -eq 1 -and $gardien)) { continue }
        $os = @(foreach ($n in $noms) {
            $k = Get-Cle $n; $o = $parNom[$k]
            if (-not $o -and $k.Contains(' ')) { $o = $parInit[$k.Substring(0, 1) + '|' + $k.Substring($k.IndexOf(' ') + 1)] }
            if ($o) { $o } elseif ($noms.Count -gt 1) { $inconnus += $n }
          })
        if (-not $os.Count) { continue }
        $defense = @($os | Where-Object Def).Count * 2 -gt $os.Count
        if ($noms.Count -eq 1) { $lib = if ($defense) { 'D4' } else { 'L4' } }
        elseif ($defense) { $paire++; $lib = "D$paire" } else { $trio++; $lib = "L$trio" }
        foreach ($o in $os) { if (-not $trouve.ContainsKey($o.Id)) { $trouve[$o.Id] = @{O = $o; L = $lib } } }
      }
    }
    $confirme = $trouve.Count -ge 15
    if (-not $confirme) {
      $trouve = @{}; $inconnus = @(); $gardien = $null
      if ($dernier[$eq]) { foreach ($r in $dernier[$eq].Joueurs.Values) { $trouve[$r.Id] = @{O = [pscustomobject]@{Id = $r.Id; Nom = $r.Nom; Def = $r.Def }; L = $(if ($r.Def) { 'D' } else { '' }) } } }
    }
    elseif ($trouve.Count -lt 18 -and $dernier[$eq]) {
      # Compo NHL.com incomplète (le 21/12, Stone oublié et Bowman écrit deux fois) : on reprend, poste par poste,
      # les joueurs du dernier match ni blessés ni écartés, seulement s'il y en a juste assez pour boucher le trou
      $exclus = @{}; foreach ($n in "$absents$retires".Split(',')) { $k = Get-Cle $n; if ($k) { $exclus[$k] = $true } }
      foreach ($def in $false, $true) {
        $manque = $(if ($def) { 6 } else { 12 }) - @($trouve.Values | Where-Object { $_.O.Def -eq $def }).Count
        $candidats = @($dernier[$eq].Joueurs.Values | Where-Object { $_.Def -eq $def -and -not $trouve.ContainsKey($_.Id) -and -not $exclus[(Get-Cle $_.Nom)] })
        if ($manque -le 0 -or $candidats.Count -eq 0 -or $candidats.Count -gt $manque) { continue }
        foreach ($r in $candidats) { $trouve[$r.Id] = @{O = [pscustomobject]@{Id = $r.Id; Nom = $r.Nom; Def = $r.Def }; L = $(if ($r.Def) { 'D' } else { '' }) } }
        Write-Host "  $eq : compo NHL.com incomplète, ajouté depuis le dernier match : $(($candidats | ForEach-Object { $_.Nom }) -join ', ')"
      }
    }
    $fat = $m.AJoueLe($eq, $veille); $fatAdv = $m.AJoueLe($cotes[$c].Adv, $veille)
    $infos[$c] = [ordered]@{equipe = $eq; confirme = $confirme; gardien = $gardien; absents = $absents; inconnus = @($inconnus); veille = $fat }
    $buts = 0.0
    foreach ($v in $trouve.Values) {
      $p = $m.Projeter($v.O.Id, $v.O.Def, $cotes[$c].Adv, $cotes[$c].Dom, $fat, $fatAdv)
      $buts -= [math]::Log(1 - $p.P)
      $cb = Find-Cote $v.O.Nom
      # Sa fiche (page seulement, aucun calcul n'en dépend) : ses 10 derniers matchs, ses totaux à domicile, à l'extérieur et contre l'adversaire du soir
      $fj = [Modele]::FicheDe($rangees, $v.O.Id, $cotes[$c].Adv, $Jour, 10)
      $joueurs.Add([ordered]@{id = $v.O.Id; nom = $v.O.Nom; eq = $eq; m = $g.id; l = $v.L; d = [bool]$v.O.Def; p = [math]::Round(100 * $p.P, 1); toi = [math]::Round($p.Toi, 1); t = [math]::Round($p.Tirs, 1); b = $p.Buts; mj = $p.Matchs; b5 = $p.Buts5; lab = $lab[(Get-Cle $v.O.Nom)]; bc = $cb.Un; bc2 = $cb.Deux
          # Passe décisive et point : au moins un, au moins deux ; passes de la saison et des 5 derniers matchs
          pa = [math]::Round(100 * $p.PPasse, 1); pt = [math]::Round(100 * $p.PPoint, 1); pa2 = [math]::Round(100 * $p.PPasse2, 1); pt2 = [math]::Round(100 * $p.PPoint2, 1); a = $p.Passes; a5 = $p.Passes5; der = $fj.Der; lieu = $fj.Lieu; face = $fj.Face })
    }
    # Joueur non reconnu dans la composition : compté comme un débutant moyen à son poste
    $defs = @($trouve.Values | Where-Object { $_.O.Def }).Count
    for ($x = $trouve.Count; $x -lt 18 -and $trouve.Count; $x++) { $buts -= [math]::Log(1 - $m.Projeter(0, ($defs -lt 6), $cotes[$c].Adv, $cotes[$c].Dom, $fat, $fatAdv).P); $defs++ }
    $infos[$c].buts = [math]::Round($buts, 2)
  }
  $scores = @{}
  if ($infos[0].buts -and $infos[1].buts) {
    foreach ($fin in $true, $false) { $scores[$fin] = @([Scores]::Top($infos[1].buts, $infos[0].buts, $fin, 3) | ForEach-Object { [ordered]@{d = $_.Dom; e = $_.Ext; p = [math]::Round(100 * $_.P, 1) } }) }
  }
  $ok = if ($infos[0].confirme -and $infos[1].confirme) { 'compo annoncée' } else { 'compo non publiée' }
  Write-Host "$($g.awayTeam.abbrev) @ $($g.homeTeam.abbrev) : $ok"
  $sortieMatchs += [ordered]@{id = $g.id; debut = $g.startTimeUTC; ext = $infos[0]; dom = $infos[1]; lien = $lien; final = @($scores[$true]); fin60 = @($scores[$false]) }
}

if ($bc.Count) {
  $seuls = @($bc.Keys | Where-Object { -not $bcVus[$_] } | ForEach-Object { $bc[$_].Nom })
  Write-Host "Cotes Betclic ($bcLu) : $($bcVus.Count) joueurs sur $($bc.Count) retrouvés$(if ($seuls.Count) { ' ; absents des compositions : ' + ($seuls -join ', ') })"
}
# Contrôle des passeurs ou des points : même forme que le bilan des buteurs, plus le total « 2 et plus »
function Get-Controle($un, $deux) {
  [ordered]@{depuis = $debutPasses; cas = $un.Cas; prevus = [math]::Round($un.Prevus); reels = $un.Reels; prevus2 = [math]::Round($deux.Prevus); reels2 = $deux.Reels
    tranches = @($un.Tranches() | ForEach-Object { [ordered]@{nom = $_.Nom; n = $_.N; prevu = [math]::Round(100 * $_.Prevu, 1); reel = [math]::Round(100 * $_.Reel, 1) } }) }
}
$d = [ordered]@{
  jour = $Jour; maj = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'); matchs = $sortieMatchs; joueurs = $joueurs.ToArray()
  cotes = $(if ($bcVus.Count) { [ordered]@{ bk = 'Betclic'; lu = $bcLu } } else { $null })
  bilan = [ordered]@{depuis = $debut; cas = $m.Cas; prevus = [math]::Round($m.ButeursPrevus); reels = $m.ButeursReels
    tranches = @($m.Bilan | ForEach-Object { [ordered]@{nom = $_.Nom; n = $_.N; prevu = [math]::Round(100 * $_.Prevu, 1); reel = [math]::Round(100 * $_.Reel, 1) } })
    scores = [ordered]@{matchs = $m.Exacts.Matchs; nulsPrevus = [math]::Round($m.Exacts.NulsPrevus, 1); nulsReels = $m.Exacts.NulsReels
      final = @(0..2 | ForEach-Object { [ordered]@{prevu = [math]::Round($m.Exacts.PrevuFinal[$_], 2); reel = $m.Exacts.ReelFinal[$_] } })
      fin60 = @(0..2 | ForEach-Object { [ordered]@{prevu = [math]::Round($m.Exacts.PrevuFin60[$_], 2); reel = $m.Exacts.ReelFin60[$_] } }) }
    passes = (Get-Controle $m.BilanPasses $m.BilanPasses2); points = (Get-Controle $m.BilanPoints $m.BilanPoints2) }
  veille = [ordered]@{date = $m.DateVeille; joueurs = @($m.DerniereSoiree | ForEach-Object { [ordered]@{nom = $_.Nom; eq = $_.Equipe; adv = $_.Adv; p = [math]::Round(100 * $_.P, 1); buts = $_.Buts } }) }
}
$res = [Modele]::Resultats($rangees, $dj.AddDays(-60).ToString('yyyy-MM-dd'), $Jour)
$js = "window.DONNEES=" + ($d | ConvertTo-Json -Depth 8 -Compress) + ";`nwindow.RESULTATS=$res;`n"
# index.html contient tout (page, règles, données) : il s'ouvre seul, partout
$page = [IO.File]::ReadAllText((Join-Path $ici 'page.html'), $utf8)
$regles = [IO.File]::ReadAllText((Join-Path $ici 'regles.js'), $utf8)
foreach ($b in @('regles.js', $regles), @('donnees.js', $js)) {
  $balise = "<script src=`"$($b[0])`"></script>"
  if (-not $page.Contains($balise)) { throw "page.html : balise $($b[0]) introuvable." }
  $page = $page.Replace($balise, "<script>`n$($b[1])</script>")
}
Save-Texte (Join-Path (Split-Path -Parent $Sortie) 'index.html') $page
Save-Texte $Sortie $js # en dernier : signale aux pages ouvertes qu'elles peuvent se recharger
Write-Host "Terminé : $($joueurs.Count) joueurs."
