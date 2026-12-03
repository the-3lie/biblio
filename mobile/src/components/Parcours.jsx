import React from "react";
import { Check } from "lucide-react";
import { dateTime } from "../lib/format";

/**
 * Parcours d'un livre emprunté : Demandé → En lecture → Déposé.
 * « depot_signale » : le lecteur a indiqué avoir déposé le livre, la bibliothèque doit confirmer.
 */
export const ETAPES = {
  demande: { label: "Demande envoyée", tone: "text-ochre" },
  lecture: { label: "En cours de lecture", tone: "text-brand" },
  depot_signale: { label: "Dépôt signalé, en vérification", tone: "text-brand" },
  depose: { label: "Déposé", tone: "text-ok" },
  refusee: { label: "Demande refusée", tone: "text-late" },
};

export default function Parcours({ item }) {
  const e = item.etape;
  if (e === "refusee") return null;
  const steps = [
    { key: "demande", label: "Demandé", date: item.date_demande, done: true },
    { key: "lecture", label: "En lecture", date: item.date_emprunt, done: ["lecture", "depot_signale", "depose"].includes(e) },
    {
      key: "depose",
      label: e === "depot_signale" ? "Dépôt signalé" : "Déposé",
      date: item.date_retour_reelle || item.retour_declare,
      done: e === "depose",
      pending: e === "depot_signale",
    },
  ];
  const current = e === "demande" ? 0 : e === "lecture" ? 1 : 2;

  return (
    <ol className="mt-3 grid grid-cols-3" aria-label={`Étape : ${ETAPES[e]?.label || ""}`}>
      {steps.map((s, i) => {
        const active = i === current;
        return (
          <li key={s.key} className="relative flex flex-col items-start" aria-current={active ? "step" : undefined}>
            {i < steps.length - 1 && (
              <span aria-hidden className={`absolute left-3 right-0 top-[11px] h-0.5 ${steps[i + 1].done || steps[i + 1].pending ? "bg-brand" : "bg-line"}`} />
            )}
            <span
              className={`relative z-10 w-6 h-6 rounded-full grid place-items-center text-[11px] font-bold ${
                s.done ? (s.key === "depose" ? "bg-ok text-white" : "bg-brand text-white")
                  : s.pending ? "bg-surface ring-2 ring-brand text-brand animate-pulse"
                  : active ? "bg-surface ring-2 ring-ochre text-ochre"
                  : "bg-surface ring-1 ring-line text-muted"
              }`}
            >
              {s.done ? <Check size={14} strokeWidth={3} /> : i + 1}
            </span>
            <span className={`mt-1.5 text-xs font-semibold ${s.done || active || s.pending ? "text-ink" : "text-muted"}`}>{s.label}</span>
            {(s.done || s.pending) && s.date && <span className="text-[11px] text-muted leading-tight">{dateTime(s.date)}</span>}
          </li>
        );
      })}
    </ol>
  );
}
