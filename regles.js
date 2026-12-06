// Règles de value de methode.md. Utilisées par index.html et vérifiées par tests.html.
const SEUIL = 0.10;        // value minimum
const ECART_MAX = 8;       // points entre les deux modèles

// "4,70", "4.70", "21 %" → nombre ; vide → null ; illisible → NaN
function lireNombre(texte) {
  const t = String(texte == null ? '' : texte).replace(/[%\s]/g, '').replace(',', '.');
  return t === '' ? null : Number(t);
}

// labnrv donne soit une probabilité (21), soit des buts attendus (0,24)
function lireLabnrv(texte) {
  const n = lireNombre(texte);
  if (n === null) return null;
  if (!(n > 0 && n < 100)) return NaN;
  return n < 1 ? 100 * (1 - Math.exp(-n)) : n;
}

function lireCote(texte) {
  const n = lireNombre(texte);
  return n === null ? null : (n > 1 && n < 1000 ? n : NaN);
}

// Chances (en %) de marquer au moins n buts, à partir des chances d'en marquer au moins un (loi de Poisson).
// Contrôle sur 97 587 cas (2024-25 à décembre 2026) : 2 buts et plus 1 683 prévus, 1 628 réels ; 3 et plus 160 prévus, 189 réels.
function auMoins(p, n) {
  const l = -Math.log(1 - p / 100);
  let terme = Math.exp(-l), reste = 1 - terme;
  for (let k = 1; k < n; k++) { terme *= l / k; reste -= terme; }
  return 100 * reste;
}

// p et lab en %, profond = défenseur ou 3e-4e ligne
function evaluer({ p, lab, cote, profond }) {
  const deux = lab != null;
  const moyenne = deux ? (p + lab) / 2 : p;
  const bas = deux ? Math.min(p, lab) : p;
  const r = { p: moyenne, bas, coteMin: 100 * (1 + SEUIL) / (profond ? bas : moyenne), value: null, valueBasse: null, etat: 'sans-cote' };
  if (cote == null) return r;
  r.value = moyenne / 100 * cote - 1;
  r.valueBasse = bas / 100 * cote - 1;
  const atteint = v => v >= SEUIL - 1e-9;
  if (!atteint(r.value)) r.etat = 'sous';
  else if (deux && Math.abs(p - lab) > ECART_MAX) r.etat = 'desaccord';
  else if (profond && !atteint(r.valueBasse)) r.etat = 'fragile';
  else r.etat = deux ? 'dessus' : 'seul';
  return r;
}

const ETATS = {
  'sans-cote': '',
  sous: 'Sous le seuil',
  desaccord: 'Modèles en désaccord',
  fragile: 'Ne tient pas avec le chiffre bas',
  seul: 'Au-dessus, une seule source',
  dessus: 'Au-dessus du seuil'
};
