// Verdict « ça se tente » de methode.md (foot et hockey depuis le 13/12/2026). Utilisé par index.html et vérifié par tests.html.
// Juste prix = 1 / P. Oui : cote au juste prix ou au-dessus, à 5 % près. Limite : jusqu'à 10 % sous. Non : plus bas.
const OUI = -0.05, LIMITE = -0.10;
const ECART_MAX = 8;       // points d'écart au-delà desquels Lucarne et labnrv ne sont plus d'accord
const GROSSE_COTE = 20;    // sous 20 % de chances : à jouer seulement pour une raison concrète (rôle, erreur de cote)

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

// p et lab en % ; P = moyenne des deux sources quand labnrv est là
function evaluer({ p, lab, cote }) {
  const deux = lab != null;
  const moyenne = deux ? (p + lab) / 2 : p, bas = deux ? Math.min(p, lab) : p;
  const r = { p: moyenne, bas, juste: 100 / moyenne, coteMin: 100 * (1 + OUI) / moyenne, value: null, valueBasse: null, etat: 'sans-cote',
    seul: !deux, desaccord: deux && Math.abs(p - lab) > ECART_MAX, grosse: moyenne < GROSSE_COTE };
  if (cote == null) return r;
  r.value = moyenne / 100 * cote - 1;
  r.valueBasse = bas / 100 * cote - 1;
  r.etat = r.value >= OUI - 1e-9 ? 'tente' : r.value >= LIMITE - 1e-9 ? 'limite' : 'non';
  return r;
}

const ETATS = { 'sans-cote': '', tente: 'Ça se tente', limite: 'Limite', non: 'Non' };
