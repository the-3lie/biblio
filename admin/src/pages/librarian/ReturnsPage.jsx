import React, { useEffect, useMemo, useRef, useState } from "react";
import { Undo2, ScanLine, Search, CheckCircle2, XCircle, Smartphone, AlertTriangle, BookOpen } from "lucide-react";
import api from "../../services/api";
import { showToast } from "../../components/common/Toast";
import { useNotifications } from "../../context/NotificationContext";
import { frDateTime, frDate } from "../../lib/dates";

/**
 * Retours : le bibliothécaire confirme le dépôt des livres.
 *  - « Dépôts signalés » : le lecteur a indiqué dans l'appli qu'il a rendu le livre ; on vérifie puis on confirme
 *    (ou on conteste si le livre n'est pas là).
 *  - « En lecture » : tous les livres sortis, pour un retour au comptoir.
 * L'heure de dépôt du rapport est l'heure de la confirmation.
 */
export default function ReturnsPage() {
  const { refreshAlerts } = useNotifications();
  const [loans, setLoans] = useState([]);
  const [loading, setLoading] = useState(true);
  const [tab, setTab] = useState(null);
  const [search, setSearch] = useState("");
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(null);
  const [contest, setContest] = useState(null);
  const [motif, setMotif] = useState("");
  const scanRef = useRef(null);

  const load = async () => {
    setLoading(true);
    try {
      const data = await api.getLoans({ statut: "actifs" });
      setLoans(Array.isArray(data) ? data : []);
    } catch (e) {
      showToast(e.message || "Impossible de charger les prêts en cours", "error");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    load();
  }, []);

  const signales = useMemo(() => loans.filter((l) => l.retour_declare), [loans]);
  const current = tab ?? (signales.length ? "signales" : "lecture");
  const rows = (current === "signales" ? signales : loans).filter((l) => {
    if (!search.trim()) return true;
    const hay = `${l.user_name} ${l.user_prenom} ${l.user_matricule} ${l.titre} ${l.code_barre} ${l.cote}`.toLowerCase();
    return hay.includes(search.trim().toLowerCase());
  });

  const confirmReturn = async (loan) => {
    setBusy(loan.id);
    try {
      const out = await api.returnLoan(loan.id);
      showToast(
        `Dépôt confirmé : « ${loan.titre} »${out.jours_retard ? ` (${out.jours_retard} j de retard)` : ""}${out.reserve_pour ? ". Exemplaire mis de côté pour une réservation." : ""}`,
        "success"
      );
      setLoans((prev) => prev.filter((l) => l.id !== loan.id));
      refreshAlerts();
    } catch (e) {
      showToast(e.message || "Confirmation impossible", "error");
    } finally {
      setBusy(null);
    }
  };

  const scan = async (e) => {
    e.preventDefault();
    const value = code.trim();
    if (!value) return;
    setBusy("scan");
    try {
      const out = await api.checkinByBarcode(value);
      showToast(out.already ? `« ${out.titre} » était déjà rendu.` : `Dépôt confirmé : « ${out.titre} »`, out.already ? "info" : "success");
      setCode("");
      await load();
      refreshAlerts();
    } catch (err) {
      showToast(err.message || "Code-barres inconnu", "error");
    } finally {
      setBusy(null);
      scanRef.current?.focus();
    }
  };

  const sendContest = async (e) => {
    e.preventDefault();
    setBusy(contest.id);
    try {
      await api.contestReturn(contest.id, motif.trim());
      showToast("Dépôt contesté : le lecteur est prévenu.", "info");
      setContest(null);
      setMotif("");
      await load();
      refreshAlerts();
    } catch (err) {
      showToast(err.message || "Action impossible", "error");
    } finally {
      setBusy(null);
    }
  };

  return (
    <div className="space-y-6">
      <div className="flex flex-col lg:flex-row lg:items-end gap-4 justify-between">
        <div>
          <h1 className="text-2xl sm:text-3xl font-bold text-navy-900 dark:text-white">Retours</h1>
          <p className="mt-1 text-sm text-gray-500 dark:text-[#A9B8D3] max-w-2xl">
            Vérifiez les livres déposés puis confirmez : l'heure de confirmation devient l'heure de dépôt dans les rapports.
          </p>
        </div>
        <form onSubmit={scan} className="flex gap-2 w-full lg:w-auto">
          <label className="relative flex-1 lg:w-80">
            <span className="sr-only">Code-barres de l'exemplaire</span>
            <ScanLine size={16} className="absolute left-3 top-1/2 -translate-y-1/2 text-gray-400" aria-hidden />
            <input
              ref={scanRef}
              value={code}
              onChange={(e) => setCode(e.target.value)}
              placeholder="Scanner ou saisir le code-barres"
              className="w-full pl-9 pr-3 py-2.5 rounded-xl bg-white dark:bg-navy-900 border border-gray-200 dark:border-navy-700 text-sm outline-none focus:ring-2 focus:ring-sky-400"
            />
          </label>
          <button disabled={busy === "scan" || !code.trim()} className="px-4 py-2.5 rounded-xl bg-sky-brand hover:bg-sky-deep text-white text-sm font-semibold disabled:opacity-50">
            Confirmer le dépôt
          </button>
        </form>
      </div>

      <div className="flex flex-wrap items-center gap-2" role="tablist">
        {[
          { id: "signales", label: "Dépôts signalés", count: signales.length, icon: Smartphone },
          { id: "lecture", label: "Tous les livres en lecture", count: loans.length, icon: BookOpen },
        ].map((t) => (
          <button
            key={t.id}
            role="tab"
            aria-selected={current === t.id}
            onClick={() => setTab(t.id)}
            className={`flex items-center gap-2 px-4 py-2 rounded-xl text-sm font-semibold transition-colors ${
              current === t.id
                ? "bg-navy-900 text-white dark:bg-sky-light dark:text-navy-950"
                : "bg-white text-gray-600 ring-1 ring-gray-200 hover:bg-sky-pale dark:bg-navy-900 dark:text-[#C9D5EA] dark:ring-navy-700"
            }`}
          >
            <t.icon size={15} aria-hidden /> {t.label}
            <span className={`text-xs px-1.5 rounded-md ${current === t.id ? "bg-white/20" : "bg-gray-100 dark:bg-navy-800"}`}>{t.count}</span>
          </button>
        ))}
        <label className="relative ml-auto w-full sm:w-72">
          <span className="sr-only">Filtrer</span>
          <Search size={15} className="absolute left-3 top-1/2 -translate-y-1/2 text-gray-400" aria-hidden />
          <input
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Lecteur, matricule, titre…"
            className="w-full pl-9 pr-3 py-2 rounded-xl bg-white dark:bg-navy-900 border border-gray-200 dark:border-navy-700 text-sm outline-none focus:ring-2 focus:ring-sky-400"
          />
        </label>
      </div>

      <div className="bg-white dark:bg-navy-900 rounded-2xl ring-1 ring-gray-200 dark:ring-navy-800 overflow-hidden">
        {loading ? (
          <div className="p-6 space-y-3">{[0, 1, 2].map((i) => <div key={i} className="skeleton h-16 rounded-xl" />)}</div>
        ) : rows.length === 0 ? (
          <div className="p-12 text-center">
            <Undo2 size={28} className="mx-auto text-gray-300 dark:text-navy-700" aria-hidden />
            <p className="mt-3 font-semibold text-navy-900 dark:text-white">
              {current === "signales" ? "Aucun dépôt à confirmer" : "Aucun livre en lecture"}
            </p>
            <p className="text-sm text-gray-500 dark:text-[#A9B8D3] mt-1">
              {current === "signales" ? "Les dépôts signalés par les lecteurs depuis l'appli apparaîtront ici." : "Les livres remis aux lecteurs apparaîtront ici."}
            </p>
          </div>
        ) : (
          <ul className="divide-y divide-gray-100 dark:divide-navy-800">
            {rows.map((l) => {
              const late = l.statut === "en_retard";
              return (
                <li key={l.id} className={`p-4 sm:px-6 flex flex-col md:flex-row md:items-center gap-4 ${l.retour_declare ? "bg-sky-pale/50 dark:bg-navy-800/40" : ""}`}>
                  <div className="md:w-60 min-w-0">
                    <p className="font-semibold text-navy-900 dark:text-white truncate">{[l.user_prenom, l.user_name].filter(Boolean).join(" ")}</p>
                    <p className="text-xs text-gray-500 dark:text-[#A9B8D3] truncate">
                      {[l.user_matricule, l.user_filiere, l.user_classe].filter(Boolean).join(" · ") || l.user_email}
                    </p>
                  </div>
                  <div className="flex-1 min-w-0">
                    <p className="font-medium text-navy-900 dark:text-white truncate" title={l.titre}>{l.titre}</p>
                    <p className="text-xs text-gray-500 dark:text-[#A9B8D3]">
                      Code <span className="font-mono">{l.code_barre || l.cote || "—"}</span> · pris le {frDateTime(l.date_emprunt)} · retour prévu le {frDate(l.date_retour_prevue)}
                    </p>
                  </div>
                  <div className="flex flex-wrap items-center gap-2 md:justify-end">
                    {l.retour_declare && (
                      <span className="inline-flex items-center gap-1 text-xs font-semibold px-2 py-1 rounded-lg bg-white text-sky-deep ring-1 ring-blue-200 dark:bg-navy-900 dark:text-sky-light dark:ring-navy-700">
                        <Smartphone size={13} aria-hidden /> Signalé le {frDateTime(l.retour_declare)}
                      </span>
                    )}
                    {late && (
                      <span className="inline-flex items-center gap-1 text-xs font-semibold px-2 py-1 rounded-lg bg-red-50 text-red-700 dark:bg-red-950/40 dark:text-red-300">
                        <AlertTriangle size={13} aria-hidden /> {l.jours_retard} j de retard
                      </span>
                    )}
                    {l.retour_declare && (
                      <button
                        onClick={() => { setContest(l); setMotif(""); }}
                        disabled={busy === l.id}
                        className="px-3 py-2 rounded-xl text-sm font-semibold text-gray-600 ring-1 ring-gray-200 hover:bg-gray-50 dark:text-[#C9D5EA] dark:ring-navy-700 dark:hover:bg-navy-800"
                      >
                        <XCircle size={15} className="inline -mt-0.5 mr-1" aria-hidden />Livre absent
                      </button>
                    )}
                    <button
                      onClick={() => confirmReturn(l)}
                      disabled={busy === l.id}
                      className="px-3 py-2 rounded-xl text-sm font-semibold bg-sky-brand hover:bg-sky-deep text-white disabled:opacity-50"
                    >
                      <CheckCircle2 size={15} className="inline -mt-0.5 mr-1" aria-hidden />Confirmer le dépôt
                    </button>
                  </div>
                </li>
              );
            })}
          </ul>
        )}
      </div>

      {contest && (
        <div className="fixed inset-0 z-50 bg-navy-950/60 flex items-center justify-center p-4" role="dialog" aria-modal="true" aria-labelledby="contest-title">
          <form onSubmit={sendContest} className="w-full max-w-md bg-white dark:bg-navy-900 rounded-2xl p-6 ring-1 ring-gray-200 dark:ring-navy-700 space-y-4">
            <h2 id="contest-title" className="text-lg font-bold text-navy-900 dark:text-white">Le livre n'a pas été retrouvé</h2>
            <p className="text-sm text-gray-600 dark:text-[#C9D5EA]">
              Le dépôt de « {contest.titre} » signalé par {[contest.user_prenom, contest.user_name].filter(Boolean).join(" ")} sera annulé.
              Le prêt reste ouvert et le lecteur reçoit votre message.
            </p>
            <label className="block text-sm font-medium text-navy-900 dark:text-white">
              Message au lecteur
              <textarea
                value={motif}
                onChange={(e) => setMotif(e.target.value)}
                rows={3}
                maxLength={250}
                placeholder="Ex. : le livre n'est pas dans le bac de retour."
                className="mt-1 w-full px-3 py-2 rounded-xl bg-gray-50 dark:bg-navy-950 border border-gray-200 dark:border-navy-700 text-sm outline-none focus:ring-2 focus:ring-sky-400"
              />
            </label>
            <div className="flex justify-end gap-2">
              <button type="button" onClick={() => setContest(null)} className="px-4 py-2 rounded-xl text-sm font-semibold text-gray-600 hover:bg-gray-100 dark:text-[#C9D5EA] dark:hover:bg-navy-800">Annuler</button>
              <button disabled={busy === contest.id} className="px-4 py-2 rounded-xl text-sm font-semibold bg-red-600 hover:bg-red-700 text-white disabled:opacity-50">Contester le dépôt</button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
}
