// Rapports de circulation : jour, semaine, mois, année — consultation et export Excel.
//  Une ligne = un livre pris par un lecteur pendant la période (ou rendu pendant la période) :
//  nom, prénom, email, matricule, filière, classe, code du livre, titre, heure de prise, heure de dépôt.
import { Router } from "express";
import ExcelJS from "exceljs";
import { db } from "../db.js";
import { ah, fail } from "../errors.js";
import { requirePermission } from "../auth.js";
import { logActivity } from "../logger.js";
import { markOverdueLoans } from "../circulation.js";

const r = Router();
const PERIODES = { jour: "day", semaine: "week", mois: "month", annee: "year" };
const LIBELLES = { jour: "Journalier", semaine: "Hebdomadaire", mois: "Mensuel", annee: "Annuel" };

async function buildReport(query) {
  const periode = PERIODES[query.periode] ? query.periode : "jour";
  const date = /^\d{4}-\d{2}-\d{2}$/.test(String(query.date || "")) ? String(query.date) : null;
  const unit = PERIODES[periode];

  // Bornes de la période (la semaine commence le lundi)
  const bornes = await db.one(
    `SELECT date_trunc('${unit}', COALESCE(?::date, app_now()::date))::timestamp(0) AS debut,
            (date_trunc('${unit}', COALESCE(?::date, app_now()::date)) + interval '1 ${unit}')::timestamp(0) AS fin`,
    [date, date]
  );
  await markOverdueLoans(db);

  const lignes = await db.all(
    `SELECT u.nom, COALESCE(u.prenom, '') AS prenom, u.email, COALESCE(u.matricule, '') AS matricule,
            COALESCE(u.filiere, '') AS filiere, COALESCE(u.classe, '') AS classe,
            COALESCE(c.code_barre, d.cote, '') AS code_livre, d.cote, d.titre,
            l.date_emprunt AS heure_prise, l.date_retour_reelle AS heure_depot, l.retour_declare,
            l.date_retour_prevue, l.statut,
            GREATEST(0, COALESCE(l.date_retour_reelle, app_now())::date - l.date_retour_prevue::date) AS jours_retard
     FROM loans l
     JOIN users u ON u.id = l.user_id
     JOIN documents d ON d.id = l.document_id
     LEFT JOIN document_copies c ON c.id = l.copy_id
     WHERE (l.date_emprunt >= ? AND l.date_emprunt < ?)
        OR (l.date_retour_reelle >= ? AND l.date_retour_reelle < ?)
     ORDER BY l.date_emprunt ASC, l.id ASC`,
    [bornes.debut, bornes.fin, bornes.debut, bornes.fin]
  );

  const dansPeriode = (v) => v && v >= bornes.debut && v < bornes.fin;
  const synthese = {
    prets: lignes.filter((l) => dansPeriode(l.heure_prise)).length,
    retours: lignes.filter((l) => dansPeriode(l.heure_depot)).length,
    en_cours: lignes.filter((l) => l.statut !== "retourne").length,
    en_retard: lignes.filter((l) => l.statut === "en_retard" || (l.statut === "retourne" && l.jours_retard > 0)).length,
    lecteurs: new Set(lignes.map((l) => l.email)).size,
  };
  const compte = (key) => Object.entries(lignes.reduce((acc, l) => ((acc[l[key] || "Non renseigné"] = (acc[l[key] || "Non renseigné"] || 0) + 1), acc), {}))
    .map(([nom, total]) => ({ nom, total }))
    .sort((a, b) => b.total - a.total);
  return {
    periode, libelle: LIBELLES[periode], debut: bornes.debut, fin: bornes.fin, lignes, synthese,
    par_filiere: compte("filiere"), par_classe: compte("classe"), par_titre: compte("titre").slice(0, 10),
  };
}

r.get("/reports/circulation", ah(async (req, res) => {
  requirePermission(req, "rapports");
  res.json(await buildReport(req.query));
}));

// ---------------------------------------------------------------- Export Excel
const fr = (v) => {
  if (!v) return "";
  const [d, t = ""] = String(v).split(" ");
  const [y, m, j] = d.split("-");
  return `${j}/${m}/${y}${t ? " " + t.slice(0, 5) : ""}`;
};
const STATUTS = { en_cours: "En lecture", en_retard: "En retard", retourne: "Déposé" };

r.get("/reports/circulation.xlsx", ah(async (req, res) => {
  const me = requirePermission(req, "rapports");
  const rep = await buildReport(req.query);
  if (rep.lignes.length > 50_000) fail("Période trop chargée pour un export : choisissez une période plus courte.");

  const wb = new ExcelJS.Workbook();
  wb.creator = "Bibliothèque IUA";
  wb.created = new Date();
  const NAVY = "FF0B1B3F", SKY = "FFE0F2FE";

  // Feuille 1 : mouvements
  const ws = wb.addWorksheet("Mouvements", { views: [{ state: "frozen", ySplit: 4 }], pageSetup: { orientation: "landscape", fitToPage: true, fitToWidth: 1 } });
  ws.mergeCells("A1:L1");
  ws.getCell("A1").value = `Bibliothèque IUA — Rapport ${rep.libelle.toLowerCase()} de circulation`;
  ws.getCell("A1").font = { bold: true, size: 14, color: { argb: NAVY } };
  ws.mergeCells("A2:L2");
  ws.getCell("A2").value = `Du ${fr(rep.debut).slice(0, 10)} au ${fr(rep.fin).slice(0, 10)} (exclu) — ${rep.synthese.prets} prise(s), ${rep.synthese.retours} dépôt(s) — édité le ${new Date().toLocaleString("fr-FR", { timeZone: "Africa/Abidjan" })} par ${[me.prenom, me.nom].filter(Boolean).join(" ")}`;
  ws.getCell("A2").font = { size: 10, color: { argb: "FF475569" } };

  const cols = [
    ["Nom", 18], ["Prénom", 18], ["Email", 28], ["Matricule", 14], ["Filière", 22], ["Classe", 14],
    ["Code du livre", 16], ["Titre du livre", 44], ["Heure de prise", 18], ["Heure de dépôt", 18], ["Statut", 12], ["Jours de retard", 10],
  ];
  ws.columns = cols.map(([, width]) => ({ width }));
  const head = ws.getRow(4);
  head.values = cols.map(([h]) => h);
  head.height = 22;
  head.eachCell((c) => {
    c.font = { bold: true, color: { argb: "FFFFFFFF" } };
    c.fill = { type: "pattern", pattern: "solid", fgColor: { argb: NAVY } };
    c.alignment = { vertical: "middle", wrapText: true };
  });
  rep.lignes.forEach((l, i) => {
    const row = ws.addRow([
      l.nom, l.prenom, l.email, l.matricule, l.filiere, l.classe, l.code_livre, l.titre,
      fr(l.heure_prise), l.heure_depot ? fr(l.heure_depot) : (l.retour_declare ? `Signalé ${fr(l.retour_declare)}` : "Non rendu"),
      STATUTS[l.statut] || l.statut, l.jours_retard || 0,
    ]);
    if (i % 2) row.eachCell((c) => { c.fill = { type: "pattern", pattern: "solid", fgColor: { argb: SKY } }; });
    if (l.statut === "en_retard") row.getCell(11).font = { bold: true, color: { argb: "FFB91C1C" } };
  });
  if (rep.lignes.length) ws.autoFilter = { from: "A4", to: `L${rep.lignes.length + 4}` };
  else ws.addRow(["Aucun mouvement sur cette période."]);

  // Feuille 2 : synthèse
  const sy = wb.addWorksheet("Synthèse");
  sy.columns = [{ width: 34 }, { width: 14 }];
  sy.addRow([`Rapport ${rep.libelle.toLowerCase()}`, ""]).font = { bold: true, size: 13, color: { argb: NAVY } };
  sy.addRow([`Du ${fr(rep.debut).slice(0, 10)} au ${fr(rep.fin).slice(0, 10)} (exclu)`]);
  sy.addRow([]);
  for (const [k, v] of [["Livres pris", rep.synthese.prets], ["Livres déposés", rep.synthese.retours], ["Encore en lecture", rep.synthese.en_cours],
    ["En retard", rep.synthese.en_retard], ["Lecteurs différents", rep.synthese.lecteurs]]) sy.addRow([k, v]);
  const block = (titre, rows) => {
    sy.addRow([]);
    const h = sy.addRow([titre, "Mouvements"]);
    h.eachCell((c) => { c.font = { bold: true, color: { argb: "FFFFFFFF" } }; c.fill = { type: "pattern", pattern: "solid", fgColor: { argb: NAVY } }; });
    rows.forEach((x) => sy.addRow([x.nom, x.total]));
  };
  block("Par filière", rep.par_filiere);
  block("Par classe", rep.par_classe);
  block("Livres les plus demandés", rep.par_titre);

  const buf = await wb.xlsx.writeBuffer();
  await logActivity(db, req, `Export Excel du rapport ${rep.libelle.toLowerCase()} (${rep.lignes.length} ligne(s))`, { cibleType: "rapport" });
  const name = `rapport-${rep.periode}-${String(rep.debut).slice(0, 10)}.xlsx`;
  res.setHeader("Content-Type", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");
  res.setHeader("Content-Disposition", `attachment; filename="${name}"`);
  res.setHeader("Cache-Control", "no-store");
  res.send(Buffer.from(buf));
}));

export default r;
