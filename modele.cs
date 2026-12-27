// Modele buteur NHL : lambda = temps de glace x tirs par minute x reussite au tir x adversaire x domicile x fatigue
// Probabilite de marquer au moins un but = 1 - exp(-lambda)
// Reglages choisis sur les matchs du 12/10 au 11/11/2026, controles sur les matchs suivants.
// Fatigue : une equipe qui a joue la veille contre une equipe reposee marque moins (x 0,925), son adversaire plus (x 1,044).
// Reglage sur les 568 matchs de ce type des saisons 2024-25 et 2025-26 (buts par equipe, domicile et exterieur separes), controle sur 2026-27.
// Passeur (au moins une passe decisive) et point (but ou passe) : meme recette, voir « Passeur et point » plus bas. Les chances de but n'en dependent pas.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;

public class Rangee {
    public string Date, Equipe, Adv, Nom; public long Match; public int Id, Buts, Tirs, Passes; public bool Dom, Def; public double Toi;
}
// Saison passee d'un joueur : buts (G), tirs (S), minutes (T), passes decisives (A). 1 = la derniere saison, 2 = celle d'avant.
public class Passe { public double G1, S1, T1, A1, G2, S2, T2, A2; }
public class Projection {
    public double P, Toi, Tirs; public int Buts, Matchs, Buts5;
    // Passe decisive et point : chances d'au moins un, d'au moins deux ; passes de la saison et des 5 derniers matchs.
    // PasseBrute : chances de passe avant le niveau de la saison (sert a le calculer).
    public double PPasse, PPoint, PPasse2, PPoint2, PasseBrute; public int Passes, Passes5;
}
public class Tranche { public string Nom; public int N; public double Prevu, Reel; }
// Controle d'un calcul, tranche par tranche : chances annoncees (somme des probabilites) contre cas reels
public class Controle {
    readonly double[] borne; readonly string[] nom; readonly double[] sp; readonly int[] sy, n;
    public double Prevus; public int Reels, Cas;
    public Controle(double[] borne, string[] nom) { this.borne = borne; this.nom = nom; sp = new double[nom.Length]; sy = new int[nom.Length]; n = new int[nom.Length]; }
    public void Noter(double p, bool vrai) {
        int k = 0; while (p >= borne[k + 1]) k++;
        sp[k] += p; n[k]++; Prevus += p; Cas++; if (vrai) { sy[k]++; Reels++; }
    }
    public List<Tranche> Tranches() {
        List<Tranche> l = new List<Tranche>();
        for (int k = 0; k < nom.Length; k++) if (n[k] > 0) l.Add(new Tranche { Nom = nom[k], N = n[k], Prevu = sp[k] / n[k], Reel = (double)sy[k] / n[k] });
        return l;
    }
}
public class Veille { public int Id; public string Nom, Equipe, Adv; public double P; public int Buts; }
// Fiche d'un joueur, pour la page : ce qu'il a fait cette saison avant le soir regarde. Affichage seulement : aucun calcul n'en depend.
public class Fiche {
    // Ses derniers matchs, le plus recent d'abord. Une ligne : jour (mois x 100 + jour du mois), adversaire, 1 s'il jouait a domicile,
    // buts, passes decisives, tirs, minutes de glace.
    public object[][] Der;
    // Lieu : matchs, buts, passes decisives a domicile, puis les memes a l'exterieur. Face : matchs, buts, passes decisives contre l'adversaire du soir.
    public int[] Lieu = new int[6], Face = new int[3];
}

public class Score { public int Dom, Ext; public double P; }
// Controle des scores exacts : pour les 3 scores affiches (final et apres 60 minutes), sorties prevues (somme des probabilites) et reelles
public class BilanScores {
    public int Matchs, NulsReels; public double NulsPrevus;
    public double[] PrevuFinal = new double[3], PrevuFin60 = new double[3];
    public int[] ReelFinal = new int[3], ReelFin60 = new int[3];
}

// Score exact a partir des buts attendus de chaque equipe (somme des joueurs alignes).
// Poisson, corrige selon l'ecart (0, 1, 2, 3 et plus) : reglage sur les 2 624 matchs des saisons 2024-25 et 2025-26.
public static class Scores {
    const int Max = 11;
    static readonly double[] Correction = { 2.313, 1, 1.43, 2.216 };

    public static double[,] Fin60(double dom, double ext) {
        double[,] g = new double[Max + 1, Max + 1]; double total = 0, pi = Math.Exp(-dom);
        for (int i = 0; i < Max; i++) {
            double pj = Math.Exp(-ext);
            for (int j = 0; j < Max; j++) { g[i, j] = pi * pj * Correction[Math.Min(3, Math.Abs(i - j))]; total += g[i, j]; pj *= ext / (j + 1); }
            pi *= dom / (i + 1);
        }
        for (int i = 0; i < Max; i++) for (int j = 0; j < Max; j++) g[i, j] /= total;
        return g;
    }

    // Prolongation ou tirs au but : un match nul devient une victoire d'un but
    public static double[,] Final(double dom, double ext) {
        double[,] g = Fin60(dom, ext); double part = dom / (dom + ext);
        for (int i = Max - 1; i >= 0; i--) { double p = g[i, i]; g[i, i] = 0; g[i + 1, i] += p * part; g[i, i + 1] += p * (1 - part); }
        return g;
    }

    // Les n scores les plus probables
    public static Score[] Top(double dom, double ext, bool final, int n) {
        double[,] g = final ? Final(dom, ext) : Fin60(dom, ext);
        List<Score> l = new List<Score>();
        for (int i = 0; i <= Max; i++) for (int j = 0; j <= Max; j++) l.Add(new Score { Dom = i, Ext = j, P = g[i, j] });
        return l.OrderByDescending(s => s.P).Take(n).ToArray();
    }
}

public class Modele {
    const double DemiVieToi = 8, DemiVieTirs = 40, MinPasse = 500, PoidsMoyenneTir = 80, PoidsAdv = 50, Domicile = 1.03, Echelle = 0.988, Fatigue = 0.925, AdvFatigue = 1.044;

    // Passeur et point.
    // Passeur : lambda = EchellePasse x (temps de glace x passes par minute x adversaire x domicile x fatigue) ^ PuissancePasse x niveau de la saison.
    // Passes par minute : les matchs de la saison (les recents pesent plus : moitie moins tous les 40 matchs), les deux saisons precedentes (x 0,35 et x 0,17)
    // et 600 minutes au rythme moyen du poste. Un but compte pour 0,37 passe : celui qui marque beaucoup est aussi plus souvent passeur.
    // Niveau de la saison : passeurs reels / passeurs prevus depuis le premier match, amorti par 1 000 cas. Il suit une ligue qui marque plus ou moins qu'avant.
    // Point : lambda = EchellePoint x somme x min(somme, 1) ^ 0,09, ou somme = lambda but + lambda passe ; jamais sous la plus grande des deux chances, jamais au-dessus de leur total.
    // Deux passes et plus : loi de Poisson sur le lambda passe. Deux points et plus : loi de Poisson sur la somme.
    // Reglages choisis sur les saisons 2024-25 et 2025-26 (88 442 cas), controles sur 2026-27, qui n'a pas servi au reglage.
    const double DemiViePasse = 40, PasseSaison1 = 0.35, PasseSaison2 = 0.17, PoidsPasse = 600, PassesAttaquant = 0.0144, PassesDefenseur = 0.0132, ButEnPasse = 0.37,
        EchellePasse = 1.06, PuissancePasse = 1.15, AmortiNiveau = 1000, EchellePoint = 1.05, PuissancePoint = 1.09, PlafondPoint = 1;

    class Etat { public double wToi, wN, S, T, EA, EG, ET; public int G, Tirs, N, A; public List<int> Derniers = new List<int>(), DerniersA = new List<int>(); }
    readonly Dictionary<int, Etat> etats = new Dictionary<int, Etat>();
    double passeursPrevus; int passeursVus;
    readonly Dictionary<string, double> encaisses = new Dictionary<string, double>();
    readonly Dictionary<string, HashSet<long>> joues = new Dictionary<string, HashSet<long>>();
    readonly Dictionary<int, Passe> passes;
    double totalButs; int totalMatchs;

    public List<Tranche> Bilan = new List<Tranche>();
    public double ButeursPrevus; public int ButeursReels, Cas;
    public string DateVeille = ""; public List<Veille> DerniereSoiree = new List<Veille>();
    public BilanScores Exacts = new BilanScores();
    // Controle des passeurs et des points (au moins un, puis au moins deux), comme le bilan des buteurs
    public Controle BilanPasses = new Controle(new double[] { 0, 0.10, 0.20, 0.30, 0.40, 0.50, 1.01 }, new string[] { "Moins de 10 %", "10 à 20 %", "20 à 30 %", "30 à 40 %", "40 à 50 %", "Plus de 50 %" });
    public Controle BilanPoints = new Controle(new double[] { 0, 0.20, 0.30, 0.40, 0.50, 0.60, 0.70, 1.01 }, new string[] { "Moins de 20 %", "20 à 30 %", "30 à 40 %", "40 à 50 %", "50 à 60 %", "60 à 70 %", "Plus de 70 %" });
    public Controle BilanPasses2 = new Controle(new double[] { 0, 1.01 }, new string[] { "Tous" }), BilanPoints2 = new Controle(new double[] { 0, 1.01 }, new string[] { "Tous" });
    // Date du dernier match de chaque equipe (avant "jour") : sert a savoir qui a joue la veille
    public readonly Dictionary<string, string> DernierMatch = new Dictionary<string, string>();

    Modele(Dictionary<int, Passe> p) { passes = p; }

    static double Num(string s) { return string.IsNullOrEmpty(s) ? 0 : double.Parse(s, CultureInfo.InvariantCulture); }

    public static Rangee[] Lire(string fichier) {
        return File.ReadAllLines(fichier, Encoding.UTF8).Where(l => l.Length > 0).Select(l => {
            string[] c = l.Split('\t');
            return new Rangee { Match = long.Parse(c[0]), Date = c[1], Id = int.Parse(c[2]), Nom = c[3], Equipe = c[4], Adv = c[5], Dom = c[6] == "H", Def = c[7] == "D", Buts = (int)Num(c[8]), Tirs = (int)Num(c[9]), Toi = Num(c[10]) / 60, Passes = c.Length > 11 ? (int)Num(c[11]) : 0 };
        }).OrderBy(r => r.Date, StringComparer.Ordinal).ThenBy(r => r.Match).ToArray();
    }

    // Fichier saison passee : id, matchs, buts, tirs, secondes par match, passes decisives
    public static void LirePasse(string fichier, Dictionary<int, Passe> sortie, bool derniere) {
        foreach (string l in File.ReadAllLines(fichier, Encoding.UTF8)) {
            if (l.Length == 0) continue;
            string[] c = l.Split('\t'); int id = int.Parse(c[0]); Passe p;
            if (!sortie.TryGetValue(id, out p)) { p = new Passe(); sortie[id] = p; }
            double t = Num(c[1]) * Num(c[4]) / 60, a = c.Length > 5 ? Num(c[5]) : 0;
            if (derniere) { p.G1 = Num(c[2]); p.S1 = Num(c[3]); p.T1 = t; p.A1 = a; } else { p.G2 = Num(c[2]); p.S2 = Num(c[3]); p.T2 = t; p.A2 = a; }
        }
    }

    public static string JourAvant(string jour) { return DateTime.ParseExact(jour, "yyyy-MM-dd", CultureInfo.InvariantCulture).AddDays(-1).ToString("yyyy-MM-dd"); }
    public bool AJoueLe(string equipe, string date) { string d; return DernierMatch.TryGetValue(equipe, out d) && d == date; }

    public Projection Projeter(int id, bool def, string adv, bool dom) { return Projeter(id, def, adv, dom, false, false); }
    // fatigue : l'equipe du joueur a joue la veille ; advFatigue : son adversaire a joue la veille. Les deux a la fois : rien ne change.
    public Projection Projeter(int id, bool def, string adv, bool dom, bool fatigue, bool advFatigue) {
        Etat s; if (!etats.TryGetValue(id, out s)) s = new Etat();
        Passe q; if (!passes.TryGetValue(id, out q)) q = new Passe();
        double tirsPoste = def ? 0.0750 : 0.1200, reussitePoste = def ? 0.058 : 0.125;
        double tirsPasse = (q.S1 + 0.5 * q.S2 + 300 * tirsPoste) / (q.T1 + 0.5 * q.T2 + 300);
        double tirsMin = (s.S + MinPasse * tirsPasse) / (s.T + MinPasse);
        double toi = (s.wToi + 0.5 * (def ? 17.0 : 13.0)) / (s.wN + 0.5);
        double reussite = (s.G + 0.7 * q.G1 + 0.4 * q.G2 + PoidsMoyenneTir * reussitePoste) / (s.Tirs + 0.7 * q.S1 + 0.4 * q.S2 + PoidsMoyenneTir);
        double fAdv = 1, e;
        if (totalMatchs > 60 && encaisses.TryGetValue(adv, out e)) { double moy = totalButs / totalMatchs; fAdv = (e + PoidsAdv * moy) / (joues[adv].Count + PoidsAdv) / moy; }
        double fFatigue = fatigue == advFatigue ? 1 : fatigue ? Fatigue : AdvFatigue;
        double lambda = toi * tirsMin * reussite * fAdv * (dom ? Domicile : 1 / Domicile) * fFatigue * Echelle;
        // Passeur et point (voir les reglages en haut de la classe) : rien ci-dessous ne touche au lambda du but
        double passesMin = (s.EA + ButEnPasse * s.EG + PasseSaison1 * (q.A1 + ButEnPasse * q.G1) + PasseSaison2 * (q.A2 + ButEnPasse * q.G2) + PoidsPasse * (def ? PassesDefenseur : PassesAttaquant))
            / (s.ET + PasseSaison1 * q.T1 + PasseSaison2 * q.T2 + PoidsPasse);
        double brut = EchellePasse * Math.Pow(toi * passesMin * fAdv * (dom ? Domicile : 1 / Domicile) * fFatigue, PuissancePasse);
        double lambdaPasse = brut * (AmortiNiveau + passeursVus) / (AmortiNiveau + passeursPrevus), somme = lambda + lambdaPasse;
        double pBut = 1 - Math.Exp(-lambda), pPasse = 1 - Math.Exp(-lambdaPasse);
        double pPoint = 1 - Math.Exp(-EchellePoint * somme * Math.Pow(Math.Min(somme, PlafondPoint), PuissancePoint - 1));
        pPoint = Math.Min(pBut + pPasse, Math.Max(Math.Max(pBut, pPasse), pPoint));
        return new Projection { P = 1 - Math.Exp(-lambda), Toi = toi, Tirs = toi * tirsMin, Buts = s.G, Matchs = s.N, Buts5 = s.Derniers.Sum(),
            PPasse = pPasse, PPoint = pPoint, PPasse2 = 1 - Math.Exp(-lambdaPasse) * (1 + lambdaPasse), PPoint2 = 1 - Math.Exp(-somme) * (1 + somme),
            PasseBrute = 1 - Math.Exp(-brut), Passes = s.A, Passes5 = s.DerniersA.Sum() };
    }

    void Ajouter(Rangee r) {
        Etat s; if (!etats.TryGetValue(r.Id, out s)) { s = new Etat(); etats[r.Id] = s; }
        double a = Math.Pow(0.5, 1 / DemiVieToi), b = Math.Pow(0.5, 1 / DemiVieTirs);
        s.wToi = s.wToi * a + r.Toi; s.wN = s.wN * a + 1; s.S = s.S * b + r.Tirs; s.T = s.T * b + r.Toi;
        s.G += r.Buts; s.Tirs += r.Tirs; s.N++;
        s.Derniers.Add(r.Buts); if (s.Derniers.Count > 5) s.Derniers.RemoveAt(0);
        double c = Math.Pow(0.5, 1 / DemiViePasse);
        s.EA = s.EA * c + r.Passes; s.EG = s.EG * c + r.Buts; s.ET = s.ET * c + r.Toi;
        s.A += r.Passes; s.DerniersA.Add(r.Passes); if (s.DerniersA.Count > 5) s.DerniersA.RemoveAt(0);
        if (!encaisses.ContainsKey(r.Adv)) { encaisses[r.Adv] = 0; joues[r.Adv] = new HashSet<long>(); }
        encaisses[r.Adv] += r.Buts; totalButs += r.Buts; if (joues[r.Adv].Add(r.Match)) totalMatchs++;
        DernierMatch[r.Equipe] = r.Date;
    }

    // Construit le modele avec les seuls matchs joues avant "jour" ; le bilan compare chaque prevision au resultat reel.
    // resultats (facultatif) : id du match -> { buts domicile, buts exterieur, 1 si prolongation ou tirs au but }
    public static Modele Construire(Rangee[] rangees, Dictionary<int, Passe> passes, string jour, string debutBilan) { return Construire(rangees, passes, jour, debutBilan, null); }
    public static Modele Construire(Rangee[] rangees, Dictionary<int, Passe> passes, string jour, string debutBilan, Dictionary<long, int[]> resultats) { return Construire(rangees, passes, jour, debutBilan, resultats, debutBilan); }
    // debutPasses : debut du controle des passeurs et des points. Leurs reglages viennent des saisons precedentes : toute la saison en cours sert de controle.
    public static Modele Construire(Rangee[] rangees, Dictionary<int, Passe> passes, string jour, string debutBilan, Dictionary<long, int[]> resultats, string debutPasses) {
        Modele m = new Modele(passes);
        double[] borne = { 0, 0.10, 0.20, 0.30, 0.40, 1.01 }; string[] nom = { "Moins de 10 %", "10 à 20 %", "20 à 30 %", "30 à 40 %", "Plus de 40 %" };
        double[] sp = new double[5]; int[] sy = new int[5], n = new int[5];
        Rangee[] avant = rangees.Where(r => string.CompareOrdinal(r.Date, jour) < 0).ToArray();
        string derniere = avant.Length > 0 ? avant[avant.Length - 1].Date : "";
        foreach (IGrouping<string, Rangee> g in avant.GroupBy(r => r.Date)) {
            bool bilan = string.CompareOrdinal(g.Key, debutBilan) >= 0, bilanPasses = string.CompareOrdinal(g.Key, debutPasses) >= 0;
            // Buts attendus de chaque equipe : somme des joueurs alignes, comme pour les matchs du soir
            Dictionary<long, double[]> attendus = new Dictionary<long, double[]>();
            string veille = JourAvant(g.Key);
            double prevusSoir = 0; int vusSoir = 0;
            foreach (Rangee r in g) {
                Projection pr = m.Projeter(r.Id, r.Def, r.Adv, r.Dom, m.AJoueLe(r.Equipe, veille), m.AJoueLe(r.Adv, veille));
                // Passeurs : chaque soiree compte pour le niveau de la saison ; le controle commence a debutPasses
                prevusSoir += pr.PasseBrute; if (r.Passes > 0) vusSoir++;
                if (bilanPasses) {
                    m.BilanPasses.Noter(pr.PPasse, r.Passes > 0); m.BilanPoints.Noter(pr.PPoint, r.Buts + r.Passes > 0);
                    m.BilanPasses2.Noter(pr.PPasse2, r.Passes > 1); m.BilanPoints2.Noter(pr.PPoint2, r.Buts + r.Passes > 1);
                }
                if (!bilan && g.Key != derniere) continue;
                double p = pr.P; int y = r.Buts > 0 ? 1 : 0;
                if (bilan) {
                    int k = 0; while (p >= borne[k + 1]) k++;
                    sp[k] += p; sy[k] += y; n[k]++; m.ButeursPrevus += p; m.ButeursReels += y; m.Cas++;
                    double[] a; if (!attendus.TryGetValue(r.Match, out a)) { a = new double[2]; attendus[r.Match] = a; }
                    a[r.Dom ? 0 : 1] -= Math.Log(1 - p);
                }
                if (g.Key == derniere) m.DerniereSoiree.Add(new Veille { Id = r.Id, Nom = r.Nom, Equipe = r.Equipe, Adv = r.Adv, P = p, Buts = r.Buts });
            }
            if (resultats != null) foreach (KeyValuePair<long, double[]> a in attendus) { int[] s; if (resultats.TryGetValue(a.Key, out s)) m.NoterScore(a.Value[0], a.Value[1], s); }
            foreach (Rangee r in g) m.Ajouter(r);
            m.passeursPrevus += prevusSoir; m.passeursVus += vusSoir;
        }
        for (int k = 0; k < 5; k++) if (n[k] > 0) m.Bilan.Add(new Tranche { Nom = nom[k], N = n[k], Prevu = sp[k] / n[k], Reel = (double)sy[k] / n[k] });
        m.DateVeille = derniere;
        m.DerniereSoiree = m.DerniereSoiree.OrderByDescending(v => v.P).Take(20).ToList();
        return m;
    }

    // Compare les 3 scores affiches au score reel. Apres une prolongation, le score a 60 minutes etait un nul (celui du perdant).
    void NoterScore(double dom, double ext, int[] s) {
        if (dom <= 0 || ext <= 0) return;
        int d60 = s[0], e60 = s[1];
        if (s[2] == 1) d60 = e60 = Math.Min(s[0], s[1]);
        Score[] f = Scores.Top(dom, ext, true, 3), h = Scores.Top(dom, ext, false, 3);
        for (int k = 0; k < 3; k++) {
            Exacts.PrevuFinal[k] += f[k].P; if (f[k].Dom == s[0] && f[k].Ext == s[1]) Exacts.ReelFinal[k]++;
            Exacts.PrevuFin60[k] += h[k].P; if (h[k].Dom == d60 && h[k].Ext == e60) Exacts.ReelFin60[k]++;
        }
        double[,] g = Scores.Fin60(dom, ext);
        for (int i = 0; i < g.GetLength(0); i++) Exacts.NulsPrevus += g[i, i];
        if (s[2] == 1) Exacts.NulsReels++;
        Exacts.Matchs++;
    }

    // {"2026-12-02":{"8478398":1,...}} : buts de chaque joueur aligne, pour remplir les resultats
    public static string Resultats(Rangee[] rangees, string depuis, string jour) {
        StringBuilder sb = new StringBuilder("{"); bool premier = true;
        foreach (IGrouping<string, Rangee> g in rangees.Where(r => string.CompareOrdinal(r.Date, depuis) >= 0 && string.CompareOrdinal(r.Date, jour) < 0).GroupBy(r => r.Date)) {
            if (!premier) sb.Append(','); premier = false;
            sb.Append('"').Append(g.Key).Append("\":{").Append(string.Join(",", g.Select(r => "\"" + r.Id + "\":" + r.Buts))).Append('}');
        }
        return sb.Append('}').ToString();
    }

    // Fiche d'un joueur (voir la classe Fiche) : ses "combien" derniers matchs joues avant "jour", ses totaux a domicile, a l'exterieur et contre "adv".
    // Les rangees sont deja dans l'ordre des matchs (voir Lire) : on les remonte depuis la fin.
    public static Fiche FicheDe(Rangee[] rangees, int id, string adv, string jour, int combien) {
        Fiche f = new Fiche(); List<object[]> der = new List<object[]>();
        for (int i = rangees.Length - 1; i >= 0; i--) {
            Rangee r = rangees[i];
            if (r.Id != id || string.CompareOrdinal(r.Date, jour) >= 0) continue;
            if (der.Count < combien) der.Add(new object[] { int.Parse(r.Date.Substring(5, 2)) * 100 + int.Parse(r.Date.Substring(8, 2)), r.Adv, r.Dom ? 1 : 0, r.Buts, r.Passes, r.Tirs, Math.Round(r.Toi, 1) });
            int k = r.Dom ? 0 : 3; f.Lieu[k]++; f.Lieu[k + 1] += r.Buts; f.Lieu[k + 2] += r.Passes;
            if (r.Adv == adv) { f.Face[0]++; f.Face[1] += r.Buts; f.Face[2] += r.Passes; }
        }
        f.Der = der.ToArray();
        return f;
    }
}
