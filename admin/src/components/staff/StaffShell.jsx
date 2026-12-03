import React, { useState } from "react";
import { Link, useNavigate, useLocation } from "react-router-dom";
import {
  LayoutDashboard, BookOpen, Users, ScanLine, Bookmark, Clock, BarChart3, LogOut, User,
  GraduationCap, Layers, Inbox, AlertTriangle, Settings, ShieldCheck, Menu, X, Undo2, Sun, Moon,
} from "lucide-react";
import { useAuth } from "../../context/AuthContext";
import { useNotifications } from "../../context/NotificationContext";
import { useTheme } from "../../context/ThemeContext";
import { API_BASE_URL } from "../../services/api";

/**
 * Cadre de l'espace du personnel.
 * Thème clair : barre latérale bleu ciel, contenu blanc. Thème sombre : bleu nuit et blanc.
 * Les menus affichés dépendent des droits (le serveur vérifie de son côté chaque action).
 */
export default function StaffShell({ children }) {
  const { user, isAdmin, can, logout } = useAuth();
  const { alerts } = useNotifications();
  const { isDark, toggleTheme } = useTheme();
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const location = useLocation();
  const navigate = useNavigate();

  const sections = [
    {
      group: "Circulation",
      items: [
        { path: "/", label: "Tableau de bord", icon: LayoutDashboard, perm: "tableau_de_bord" },
        { path: "/demandes", label: "Demandes", icon: Inbox, perm: "demandes", badge: alerts.demandes_en_attente, tone: "sky" },
        { path: "/retours", label: "Retours", icon: Undo2, perm: "retours", badge: alerts.depots_signales, tone: "sky" },
        { path: "/retards", label: "Retards", icon: AlertTriangle, perm: "retards", badge: alerts.retards_critiques, tone: "red" },
        { path: "/reservations", label: "Réservations", icon: Bookmark, perm: "reservations" },
      ],
    },
    {
      group: "Fonds documentaire",
      items: [
        { path: "/catalogue", label: "Livres et exemplaires", icon: BookOpen, perm: "catalogue" },
        { path: "/memoires", label: "Mémoires et thèses", icon: GraduationCap, perm: "memoires" },
        { path: "/referentiels", label: "Référentiels et codes", icon: Layers, perm: "referentiels_lecture" },
      ],
    },
    {
      group: "Suivi",
      items: [
        { path: "/rapports", label: "Rapports", icon: BarChart3, perm: "rapports" },
        { path: "/parametres", label: "Paramètres", icon: Settings, perm: "parametres_lecture" },
      ],
    },
    {
      group: "Administration (DSI)",
      items: [
        { path: "/emprunts", label: "Prêt direct au comptoir", icon: ScanLine, perm: "admin" },
        { path: "/adherents", label: "Adhérents", icon: Users, perm: "admin" },
        { path: "/visiteurs", label: "Visiteurs", icon: User, perm: "admin" },
        { path: "/utilisateurs", label: "Comptes du personnel", icon: ShieldCheck, perm: "admin" },
        { path: "/journal", label: "Journal d'activité", icon: Clock, perm: "admin" },
      ],
    },
  ]
    .map((s) => ({ ...s, items: s.items.filter((i) => (i.perm === "admin" ? isAdmin : can(i.perm))) }))
    .filter((s) => s.items.length);

  const isActive = (path) => (path === "/" ? location.pathname === "/" : location.pathname.startsWith(path));
  const photoUrl = user?.photo ? `${API_BASE_URL}/${user.photo}` : null;
  const initials = `${user?.prenom?.[0] || ""}${user?.nom?.[0] || ""}`.toUpperCase() || "IUA";
  const roleLabel = isAdmin ? "Administrateur · DSI" : "Bibliothécaire";

  const handleLogout = () => {
    logout();
    navigate("/connexion");
  };

  return (
    <div className="h-screen flex overflow-hidden bg-sky-wash dark:bg-[#07142E] text-gray-900 dark:text-white">
      {sidebarOpen && (
        <div className="fixed inset-0 z-40 bg-navy-950/50 md:hidden animate-fade-in" onClick={() => setSidebarOpen(false)} />
      )}

      <aside
        aria-label="Menu principal"
        className={`fixed md:static inset-y-0 left-0 z-50 w-[17rem] flex-shrink-0 flex flex-col
          bg-gradient-to-b from-[#DDF1FD] via-[#E8F6FE] to-[#F4FAFF] border-r border-[#C6E3F6]
          dark:from-navy-900 dark:via-navy-900 dark:to-navy-950 dark:border-navy-800
          transition-transform duration-300 ease-out ${sidebarOpen ? "translate-x-0" : "-translate-x-full md:translate-x-0"}`}
      >
        <div className="flex items-center gap-3 px-5 pt-5 pb-4">
          <img src="/logo-iua.png" alt="" className="w-10 h-10 object-contain rounded-xl bg-white p-1 shadow-sm ring-1 ring-[#C6E3F6] dark:ring-navy-700" />
          <div className="min-w-0">
            <p className="font-display font-bold text-[15px] leading-tight text-navy-900 dark:text-white">Bibliothèque IUA</p>
            <p className="text-xs text-sky-deep dark:text-sky-light font-medium truncate">{isAdmin ? "Administration" : "Espace bibliothécaire"}</p>
          </div>
          <button onClick={() => setSidebarOpen(false)} className="md:hidden ml-auto p-1.5 rounded-lg text-gray-500 dark:text-gray-300 hover:bg-white/70 dark:hover:bg-navy-800" aria-label="Fermer le menu">
            <X size={18} />
          </button>
        </div>

        <nav className="flex-1 overflow-y-auto px-3 pb-3 space-y-5">
          {sections.map((section) => (
            <div key={section.group}>
              <p className="px-3 mb-1 text-xs font-semibold text-[#3B6386] dark:text-[#8FA6CC]">{section.group}</p>
              <div className="space-y-0.5">
                {section.items.map((item) => {
                  const Icon = item.icon;
                  const active = isActive(item.path);
                  return (
                    <Link
                      key={item.path}
                      to={item.path}
                      onClick={() => setSidebarOpen(false)}
                      aria-current={active ? "page" : undefined}
                      className={`flex items-center gap-3 px-3 py-2 rounded-xl text-sm transition-colors ${
                        active
                          ? "bg-white text-sky-deep font-semibold shadow-sm ring-1 ring-[#C6E3F6] dark:bg-navy-800 dark:text-white dark:ring-navy-700"
                          : "text-navy-900/80 hover:bg-white/70 hover:text-navy-900 dark:text-[#C9D5EA] dark:hover:bg-navy-800/70 dark:hover:text-white"
                      }`}
                    >
                      <Icon size={17} className={active ? "text-sky-brand dark:text-sky-light" : "opacity-70"} aria-hidden />
                      <span className="flex-1 truncate">{item.label}</span>
                      {item.badge > 0 && (
                        <span className={`min-w-[1.4rem] text-center text-[11px] font-bold px-1.5 py-0.5 rounded-full text-white ${item.tone === "red" ? "bg-red-600" : "bg-sky-brand dark:bg-sky-light dark:text-navy-950"}`}>
                          {item.badge}
                        </span>
                      )}
                    </Link>
                  );
                })}
              </div>
            </div>
          ))}
        </nav>

        <div className="m-3 p-3 rounded-2xl bg-white/80 ring-1 ring-[#C6E3F6] dark:bg-navy-800/70 dark:ring-navy-700 flex items-center gap-3">
          <div className="w-10 h-10 rounded-xl overflow-hidden flex-shrink-0 bg-sky-pale dark:bg-navy-700 flex items-center justify-center">
            {photoUrl ? <img src={photoUrl} alt="" className="w-full h-full object-cover" /> : <span className="text-sky-deep dark:text-sky-light font-bold text-sm">{initials}</span>}
          </div>
          <div className="flex-1 min-w-0">
            <p className="text-sm font-semibold truncate text-navy-900 dark:text-white">{[user?.prenom, user?.nom].filter(Boolean).join(" ")}</p>
            <p className="text-xs text-gray-500 dark:text-[#A9B8D3] truncate">{roleLabel}</p>
          </div>
          <button onClick={handleLogout} title="Se déconnecter" aria-label="Se déconnecter" className="p-2 rounded-lg text-gray-500 hover:text-red-600 hover:bg-red-50 dark:text-[#A9B8D3] dark:hover:bg-red-950/40 dark:hover:text-red-300">
            <LogOut size={16} />
          </button>
        </div>
      </aside>

      <div className="flex-1 flex flex-col min-w-0 overflow-hidden">
        <header className="flex items-center gap-3 px-5 lg:px-8 py-3 bg-white/90 dark:bg-navy-900/90 backdrop-blur border-b border-gray-200 dark:border-navy-800">
          <button onClick={() => setSidebarOpen(true)} className="md:hidden p-2 rounded-lg text-gray-600 dark:text-gray-200 hover:bg-gray-100 dark:hover:bg-navy-800" aria-label="Ouvrir le menu">
            <Menu size={19} />
          </button>
          <p className="hidden sm:block text-sm text-gray-500 dark:text-[#A9B8D3] truncate">
            Institut Universitaire d'Abidjan — Système de gestion de la bibliothèque
          </p>
          <div className="ml-auto flex items-center gap-2">
            {can("demandes") && alerts.demandes_en_attente > 0 && (
              <Link to="/demandes" className="hidden sm:flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-sky-pale text-sky-deep text-xs font-semibold hover:bg-blue-100 dark:bg-navy-800 dark:text-sky-light">
                <Inbox size={14} aria-hidden /> {alerts.demandes_en_attente} demande{alerts.demandes_en_attente > 1 ? "s" : ""}
              </Link>
            )}
            {can("retours") && alerts.depots_signales > 0 && (
              <Link to="/retours" className="hidden sm:flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-sky-pale text-sky-deep text-xs font-semibold hover:bg-blue-100 dark:bg-navy-800 dark:text-sky-light">
                <Undo2 size={14} aria-hidden /> {alerts.depots_signales} dépôt{alerts.depots_signales > 1 ? "s" : ""} à confirmer
              </Link>
            )}
            {can("retards") && alerts.retards_critiques > 0 && (
              <Link to="/retards" className="hidden sm:flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-red-50 text-red-700 text-xs font-semibold hover:bg-red-100 dark:bg-red-950/40 dark:text-red-300">
                <AlertTriangle size={14} aria-hidden /> {alerts.retards_critiques} retard{alerts.retards_critiques > 1 ? "s" : ""}
              </Link>
            )}
            <button
              onClick={toggleTheme}
              className="p-2 rounded-xl text-gray-600 hover:bg-gray-100 dark:text-sky-light dark:hover:bg-navy-800"
              title={isDark ? "Thème clair (bleu ciel)" : "Thème sombre (bleu nuit)"}
              aria-label={isDark ? "Passer au thème clair" : "Passer au thème sombre"}
            >
              {isDark ? <Sun size={18} /> : <Moon size={18} />}
            </button>
          </div>
        </header>

        <main className="flex-1 overflow-y-auto px-4 py-5 lg:px-8 lg:py-7">
          <div key={location.pathname} className="max-w-7xl mx-auto page-transition">{children}</div>
        </main>
      </div>
    </div>
  );
}
