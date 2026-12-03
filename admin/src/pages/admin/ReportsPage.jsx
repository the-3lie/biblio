import React, { useEffect, useState } from "react";
import { FileSpreadsheet, ChevronLeft, ChevronRight, Loader2 } from "lucide-react";
import api from "../../services/api";
import { showToast } from "../../components/common/Toast";
import { frDate, frDateTime, todayIso } from "../../lib/dates";

const PERIODES = [
  { id: "jour", label: "Jour" },
  { id: "semaine", label: "Semaine" },
  { id: "mois", label: "Mois" },
  { id: "annee", label: "Année" },
];
const STATUTS = { en_cours: "En lecture", en_retard: "En retard", retourne: "Déposé" };

/** Décale une date AAAA-MM-JJ d'une période entière. */
function shift(iso, periode, sens) {
  const d = new Date(`${iso}T12:00:00`);
  if (periode === "jour") d.setDate(d.getDate() + sens);
  if (periode === "semaine") d.setDate(d.getDate() + 7 * sens);
  if (periode === "mois") d.setMonth(d.getMonth() + sens, 1);
  if (periode === "annee") d.setFullYear(d.getFullYear() + sens, 0, 1);
  return d.toISOString().slice(0, 10);
}

function titrePeriode(rep) {
  if (!rep) return "";
  const debut = rep.debut, fin = rep.fin;
  if (rep.periode === "jour") return `Journée du ${frDate(debut)}`;
  if (rep.periode === "semaine") {
    const f = new Date(`${fin.slice(0, 10)}T12:00:00`);
    f.setDate(f.getDate() - 1);
    return `Semaine du ${frDate(debut)} au ${frDate(f.toISOString().slice(0, 10))}`;
  }
  const d = new Date(`${debut.slice(0, 10)}T12:00:00`);
  if (rep.periode === "mois") return d.toLocaleDateString("fr-FR", { month: "long", year: "numeric" }).replace(/^./, (c) => c.toUpperCase());
  return `Année ${d.getFullYear()}`;
}

/**
 * Rapports de circulation : qui a pris quel livre, quand, et quand il l'a déposé.
 * Exportables en Excel (une feuille « Mouvements », une feuille « Synthèse »).
 */
export default function ReportsPage() {
  const [periode, setPeriode] = useState("jour");
  const [date, setDate] = useState(todayIso());
  const [rep, setRep] = useState(null);
  const [loading, setLoading] = useState(true);
  const [exporting, setExporting] = useState(false);

  useEffect(() => {
    let alive = true;
    setLoading(true);
    api.getCirculationReport({ periode, date })
      .then((r) => alive && setRep(r))
      .catch((e) => alive && showToast(e.message || "Rapport indisponible", "error"))
      .finally(() => alive && setLoading(false));
    return () => { alive = false; };
  }, [periode, date]);

  const exporter = async () => {
    setExporting(true);
    try {
      const name = await api.downloadCirculationReport({ periode, date });
      showToast(`Rapport exporté : ${name}`, "success");
    } catch (e) {
      showToast(e.message || "Export impossible", "error");
    } finally {
      setExporting(false);
    }
  };

  const s = rep?.synthese || {};
  const tiles = [
    ["Livres pris", s.prets],
    ["Livres déposés", s.retours],
    ["Encore en lecture", s.en_cours],
    ["En retard", s.en_retard],
    ["Lecteurs", s.lecteurs],
  ];

  return (
    <div className="space-y-6">
      <div className="flex flex-col lg:flex-row lg:items-end justify-between gap-4">
        <div>
          <h1 className="text-2xl sm:text-3xl font-bold text-navy-900 dark:text-white">Rapports</h1>
          <p className="mt-1 text-sm text-gray-500 dark:text-[#A9B8D3]">
            Chaque livre pris ou déposé sur la période, avec le lecteur et les heures de prise et de dépôt.
          </p>
        </div>
        <button
          onClick={exporter}
          disabled={exporting || loading}
          className="inline-flex items-center justify-center gap-2 px-4 py-2.5 rounded-xl bg-[#15803D] hover:bg-[#166534] text-white text-sm font-semibold disabled:opacity-50 self-start lg:self-auto"
        >
          {exporting ? <Loader2 size={16} className="animate-spin" aria-hidden /> : <FileSpreadsheet size={16} aria-hidden />}
          Exporter en Excel
        </button>
      </div>

      <div className="flex flex-wrap items-center gap-3">
        <div className="inline-flex p-1 rounded-xl bg-white ring-1 ring-gray-200 dark:bg-navy-900 dark:ring-navy-700" role="tablist" aria-label="Période">
          {PERIODES.map((p) => (
            <button
              key={p.id}
              role="tab"
              aria-selected={periode === p.id}
              onClick={() => setPeriode(p.id)}
              className={`px-4 py-1.5 rounded-lg text-sm font-semibold transition-colors ${
                periode === p.id ? "bg-sky-brand text-white dark:bg-sky-light dark:text-navy-950" : "text-gray-600 hover:bg-sky-pale dark:text-[#C9D5EA] dark:hover:bg-navy-800"
              }`}
            >
              {p.label}
            </button>
          ))}
        </div>
        <div className="flex items-center gap-1">
          <button onClick={() => setDate(shift(date, periode, -1))} className="p-2 rounded-lg hover:bg-white dark:hover:bg-navy-800" aria-label="Période précédente">
            <ChevronLeft size={18} />
          </button>
          <input
            type="date"
            value={date}
            onChange={(e) => e.target.value && setDate(e.target.value)}
            className="px-3 py-1.5 rounded-lg bg-white dark:bg-navy-900 ring-1 ring-gray-200 dark:ring-navy-700 text-sm dark:[color-scheme:dark]"
            aria-label="Date de référence"
          />
          <button onClick={() => setDate(shift(date, periode, 1))} className="p-2 rounded-lg hover:bg-white dark:hover:bg-navy-800" aria-label="Période suivante">
            <ChevronRight size={18} />
          </button>
        </div>
        <p className="text-sm font-semibold text-navy-900 dark:text-white">{titrePeriode(rep)}</p>
      </div>

      <div className="grid grid-cols-2 sm:grid-cols-5 gap-3">
        {tiles.map(([label, value]) => (
          <div key={label} className="rounded-2xl bg-white dark:bg-navy-900 ring-1 ring-gray-200 dark:ring-navy-800 px-4 py-3">
            <p className="text-xs text-gray-500 dark:text-[#A9B8D3]">{label}</p>
            <p className="text-2xl font-display font-bold text-navy-900 dark:text-white tabular-nums">{loading ? "…" : value ?? 0}</p>
          </div>
        ))}
      </div>

      <div className="space-y-6">
        <div className="bg-white dark:bg-navy-900 rounded-2xl ring-1 ring-gray-200 dark:ring-navy-800 overflow-hidden">
          <div className="overflow-x-auto">
            <table className="w-full text-sm text-left">
              <thead className="bg-sky-pale/60 dark:bg-navy-800 text-navy-900 dark:text-white">
                <tr>
                  {["Nom", "Prénom", "Email", "Matricule", "Filière", "Classe", "Code du livre", "Titre du livre", "Heure de prise", "Heure de dépôt"].map((h) => (
                    <th key={h} scope="col" className="px-3 py-2.5 font-semibold whitespace-nowrap">{h}</th>
                  ))}
                </tr>
              </thead>
              <tbody className="divide-y divide-gray-100 dark:divide-navy-800 text-gray-700 dark:text-[#C9D5EA]">
                {loading ? (
                  <tr><td colSpan={10} className="p-6"><div className="skeleton h-24 rounded-xl" /></td></tr>
                ) : rep?.lignes?.length ? (
                  rep.lignes.map((l, i) => (
                    <tr key={i} className="hover:bg-sky-wash dark:hover:bg-navy-800/50">
                      <td className="px-3 py-2 font-medium text-navy-900 dark:text-white whitespace-nowrap">{l.nom}</td>
                      <td className="px-3 py-2 whitespace-nowrap">{l.prenom}</td>
                      <td className="px-3 py-2">{l.email}</td>
                      <td className="px-3 py-2 font-mono text-xs whitespace-nowrap">{l.matricule}</td>
                      <td className="px-3 py-2 min-w-[9rem]">{l.filiere}</td>
                      <td className="px-3 py-2 whitespace-nowrap">{l.classe}</td>
                      <td className="px-3 py-2 font-mono text-xs whitespace-nowrap">{l.code_livre}</td>
                      <td className="px-3 py-2 min-w-[14rem]">{l.titre}</td>
                      <td className="px-3 py-2 whitespace-nowrap">{frDateTime(l.heure_prise)}</td>
                      <td className="px-3 py-2 whitespace-nowrap">
                        {l.heure_depot ? frDateTime(l.heure_depot) : (
                          <span className={l.statut === "en_retard" ? "text-red-600 dark:text-red-300 font-semibold" : "text-gray-500"}>
                            {STATUTS[l.statut]}{l.retour_declare ? " (dépôt signalé)" : ""}
                          </span>
                        )}
                      </td>
                    </tr>
                  ))
                ) : (
                  <tr><td colSpan={10} className="p-10 text-center text-gray-500">Aucun livre pris ni déposé sur cette période.</td></tr>
                )}
              </tbody>
            </table>
          </div>
        </div>

        <aside className="grid md:grid-cols-3 gap-4 items-start">
          {[["Par filière", rep?.par_filiere], ["Par classe", rep?.par_classe], ["Livres les plus pris", rep?.par_titre]].map(([titre, list]) => (
            <section key={titre} className="bg-white dark:bg-navy-900 rounded-2xl ring-1 ring-gray-200 dark:ring-navy-800 p-4">
              <h2 className="text-sm font-bold text-navy-900 dark:text-white mb-2">{titre}</h2>
              {list?.length ? (
                <ul className="space-y-1.5 text-sm">
                  {list.slice(0, 6).map((x) => (
                    <li key={x.nom} className="flex justify-between gap-3">
                      <span className="truncate text-gray-700 dark:text-[#C9D5EA]" title={x.nom}>{x.nom}</span>
                      <span className="font-semibold tabular-nums text-navy-900 dark:text-white">{x.total}</span>
                    </li>
                  ))}
                </ul>
              ) : (
                <p className="text-sm text-gray-500">—</p>
              )}
            </section>
          ))}
        </aside>
      </div>
    </div>
  );
}
