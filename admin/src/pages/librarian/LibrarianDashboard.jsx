import React, { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { Inbox, Undo2, AlertTriangle, Bookmark, ArrowRight, BookOpen, GraduationCap, Users, Layers } from "lucide-react";
import { BarChart, Bar, XAxis, YAxis, Tooltip, ResponsiveContainer, CartesianGrid, Legend } from "recharts";
import api from "../../services/api";
import { useAuth } from "../../context/AuthContext";
import { useNotifications } from "../../context/NotificationContext";
import { useTheme } from "../../context/ThemeContext";
import { frTime } from "../../lib/dates";

const nf = (n) => Number(n || 0).toLocaleString("fr-FR");
const EVENTS = {
  demande: "a demandé",
  emprunt: "a pris",
  depot: "a signalé le dépôt de",
  retour: "a déposé",
};

/**
 * Tableau de bord du personnel : d'abord ce qui attend une action (demandes, dépôts, retards,
 * réservations prêtes), puis l'activité du jour et l'état du fonds.
 */
export default function LibrarianDashboard() {
  const { user, can } = useAuth();
  const { alerts } = useNotifications();
  const { isDark } = useTheme();
  const [stats, setStats] = useState(null);

  useEffect(() => {
    api.getDashboardStats().then(setStats).catch(() => setStats({}));
  }, [alerts.demandes_en_attente, alerts.depots_signales]);

  const s = stats || {};
  const today = new Date().toLocaleDateString("fr-FR", { weekday: "long", day: "numeric", month: "long", year: "numeric" });

  const queue = [
    { perm: "demandes", to: "/demandes", icon: Inbox, n: s.demandes_en_attente, label: "Demandes à valider", hint: "Valider = remettre le livre au lecteur" },
    { perm: "retours", to: "/retours", icon: Undo2, n: s.depots_signales, label: "Dépôts à confirmer", hint: "Signalés par les lecteurs dans l'appli" },
    { perm: "retards", to: "/retards", icon: AlertTriangle, n: s.retards, label: "Livres en retard", hint: "Relancer les lecteurs concernés", danger: true },
    { perm: "reservations", to: "/reservations", icon: Bookmark, n: s.reservations_pretes, label: "Réservations prêtes", hint: "Livres mis de côté à remettre" },
  ].filter((q) => can(q.perm));

  const mois = (s.mouvements || []).map((m) => ({
    mois: new Date(`${m.mois}-15T12:00:00`).toLocaleDateString("fr-FR", { month: "short" }),
    Prises: Number(m.prises),
    Dépôts: Number(m.depots),
  }));
  const axis = isDark ? "#A9B8D3" : "#5B6B82";

  return (
    <div className="space-y-8">
      <header>
        <p className="text-sm text-gray-500 dark:text-[#A9B8D3] first-letter:uppercase">{today}</p>
        <h1 className="text-2xl sm:text-3xl font-bold text-navy-900 dark:text-white">
          Bonjour{user?.prenom ? `, ${user.prenom}` : ""}
        </h1>
      </header>

      <section aria-labelledby="a-traiter">
        <h2 id="a-traiter" className="text-sm font-semibold text-gray-500 dark:text-[#A9B8D3] mb-3">À traiter</h2>
        <div className="grid sm:grid-cols-2 xl:grid-cols-4 gap-3">
          {queue.map((q) => {
            const busy = Number(q.n) > 0;
            const Icon = q.icon;
            return (
              <Link
                key={q.to}
                to={q.to}
                className={`group relative rounded-2xl p-5 transition-colors ring-1 ${
                  busy
                    ? q.danger
                      ? "bg-white ring-red-200 hover:ring-red-300 dark:bg-navy-900 dark:ring-red-900/60"
                      : "bg-gradient-to-br from-[#E0F2FE] to-white ring-[#B9E0F8] hover:ring-sky-400 dark:from-navy-800 dark:to-navy-900 dark:ring-navy-700 dark:hover:ring-sky-light/60"
                    : "bg-white ring-gray-200 hover:ring-gray-300 dark:bg-navy-900 dark:ring-navy-800"
                }`}
              >
                <div className="flex items-start justify-between">
                  <Icon size={20} className={busy ? (q.danger ? "text-red-600 dark:text-red-300" : "text-sky-brand dark:text-sky-light") : "text-gray-400"} aria-hidden />
                  <ArrowRight size={16} className="text-gray-300 group-hover:text-sky-brand dark:text-navy-700 dark:group-hover:text-sky-light transition-colors" aria-hidden />
                </div>
                <p className={`mt-3 font-display text-4xl font-bold tabular-nums ${busy ? (q.danger ? "text-red-700 dark:text-red-300" : "text-navy-900 dark:text-white") : "text-gray-300 dark:text-navy-700"}`}>
                  {stats ? nf(q.n) : "…"}
                </p>
                <p className="mt-1 font-semibold text-navy-900 dark:text-white">{q.label}</p>
                <p className="text-xs text-gray-500 dark:text-[#A9B8D3]">{busy ? q.hint : "Rien en attente"}</p>
              </Link>
            );
          })}
        </div>
      </section>

      <div className="grid lg:grid-cols-[1fr_22rem] gap-6 items-start">
        <section className="rounded-2xl bg-white dark:bg-navy-900 ring-1 ring-gray-200 dark:ring-navy-800 p-5">
          <div className="flex flex-wrap items-baseline justify-between gap-2 mb-4">
            <h2 className="text-lg font-bold text-navy-900 dark:text-white">Prises et dépôts, 6 derniers mois</h2>
            <p className="text-sm text-gray-500 dark:text-[#A9B8D3]">
              Aujourd'hui : <strong className="text-navy-900 dark:text-white">{nf(s.prets_du_jour)}</strong> prise{s.prets_du_jour > 1 ? "s" : ""},{" "}
              <strong className="text-navy-900 dark:text-white">{nf(s.retours_du_jour)}</strong> dépôt{s.retours_du_jour > 1 ? "s" : ""}
            </p>
          </div>
          <div className="h-64" role="img" aria-label="Histogramme des livres pris et déposés par mois">
            <ResponsiveContainer width="100%" height="100%">
              <BarChart data={mois} barGap={4}>
                <CartesianGrid strokeDasharray="3 3" vertical={false} stroke={isDark ? "#1A3768" : "#E6F2FC"} />
                <XAxis dataKey="mois" tick={{ fill: axis, fontSize: 12 }} axisLine={false} tickLine={false} />
                <YAxis allowDecimals={false} tick={{ fill: axis, fontSize: 12 }} axisLine={false} tickLine={false} width={32} />
                <Tooltip
                  cursor={{ fill: isDark ? "rgba(56,189,248,0.08)" : "rgba(2,119,182,0.06)" }}
                  contentStyle={{ borderRadius: 12, border: "none", background: isDark ? "#0F2550" : "#fff", color: isDark ? "#fff" : "#0B1F44", boxShadow: "0 8px 24px rgba(10,26,58,.15)" }}
                />
                <Legend wrapperStyle={{ fontSize: 12, color: axis }} />
                <Bar dataKey="Prises" fill={isDark ? "#38BDF8" : "#0277B6"} radius={[6, 6, 0, 0]} />
                <Bar dataKey="Dépôts" fill={isDark ? "#1E4E8C" : "#93D2F5"} radius={[6, 6, 0, 0]} />
              </BarChart>
            </ResponsiveContainer>
          </div>
        </section>

        <section className="rounded-2xl bg-white dark:bg-navy-900 ring-1 ring-gray-200 dark:ring-navy-800 p-5">
          <h2 className="text-lg font-bold text-navy-900 dark:text-white mb-3">Dernières 24 heures</h2>
          {alerts.last_events?.length ? (
            <ol className="space-y-3">
              {alerts.last_events.map((e) => (
                <li key={`${e.type}-${e.id}-${e.date_event}`} className="flex gap-3 text-sm">
                  <span className="w-12 flex-shrink-0 text-xs tabular-nums text-gray-500 dark:text-[#A9B8D3] pt-0.5">{frTime(e.date_event)}</span>
                  <p className="text-gray-700 dark:text-[#C9D5EA] min-w-0">
                    <span className="font-semibold text-navy-900 dark:text-white">{[e.user_prenom, e.user_nom].filter(Boolean).join(" ")}</span>{" "}
                    {EVENTS[e.type] || ""} <span className="italic">« {e.titre} »</span>
                  </p>
                </li>
              ))}
            </ol>
          ) : (
            <p className="text-sm text-gray-500 dark:text-[#A9B8D3]">Aucun mouvement depuis hier.</p>
          )}
        </section>
      </div>

      <section aria-labelledby="fonds">
        <h2 id="fonds" className="text-sm font-semibold text-gray-500 dark:text-[#A9B8D3] mb-3">Fonds documentaire</h2>
        <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
          {[
            { icon: BookOpen, label: "Notices au catalogue", value: s.total_documents, to: can("catalogue") ? "/catalogue" : null },
            { icon: Layers, label: "Exemplaires disponibles", value: s.copies_disponibles, extra: s.total_copies ? `sur ${nf(s.total_copies)}` : "" },
            { icon: GraduationCap, label: "Mémoires et thèses", value: s.total_memoires, to: can("memoires") ? "/memoires" : null },
            { icon: Users, label: "Lecteurs inscrits", value: s.total_adherents },
          ].map((c) => {
            const body = (
              <>
                <c.icon size={18} className="text-sky-brand dark:text-sky-light" aria-hidden />
                <p className="mt-2 text-2xl font-display font-bold text-navy-900 dark:text-white tabular-nums">
                  {stats ? nf(c.value) : "…"} {c.extra && <span className="text-sm font-normal text-gray-500 dark:text-[#A9B8D3]">{c.extra}</span>}
                </p>
                <p className="text-sm text-gray-500 dark:text-[#A9B8D3]">{c.label}</p>
              </>
            );
            const cls = "block rounded-2xl bg-white dark:bg-navy-900 ring-1 ring-gray-200 dark:ring-navy-800 p-4";
            return c.to ? <Link key={c.label} to={c.to} className={`${cls} hover:ring-sky-300 dark:hover:ring-navy-700`}>{body}</Link> : <div key={c.label} className={cls}>{body}</div>;
          })}
        </div>
      </section>

      {s.top_documents?.some((d) => Number(d.nb_prets) > 0) && (
        <section className="rounded-2xl bg-white dark:bg-navy-900 ring-1 ring-gray-200 dark:ring-navy-800 p-5">
          <h2 className="text-lg font-bold text-navy-900 dark:text-white mb-3">Livres les plus empruntés</h2>
          <ol className="divide-y divide-gray-100 dark:divide-navy-800">
            {s.top_documents.filter((d) => Number(d.nb_prets) > 0).map((d, i) => (
              <li key={d.id} className="flex items-center gap-4 py-2.5 text-sm">
                <span className="w-5 text-gray-400 tabular-nums">{i + 1}</span>
                <span className="flex-1 min-w-0">
                  <span className="block font-medium text-navy-900 dark:text-white truncate">{d.titre}</span>
                  <span className="block text-xs text-gray-500 dark:text-[#A9B8D3] truncate">{d.auteur}</span>
                </span>
                <span className="font-semibold tabular-nums text-navy-900 dark:text-white">{d.nb_prets} prêt{d.nb_prets > 1 ? "s" : ""}</span>
              </li>
            ))}
          </ol>
        </section>
      )}
    </div>
  );
}
