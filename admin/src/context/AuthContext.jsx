import React, { createContext, useContext, useState, useEffect } from "react";
import api from "../services/api";

const STAFF = ["admin", "bibliothecaire"];

// Droits du bibliothécaire (identiques à ceux vérifiés par l'API, voir api/src/auth.js).
// L'administrateur (DSI) a tous les droits.
export const LIBRARIAN_PERMISSIONS = [
  "tableau_de_bord", "demandes", "retours", "retards", "reservations",
  "catalogue", "memoires", "referentiels_lecture", "rapports", "parametres_lecture",
];
export const MOBILE_APP_URL =
  (typeof window !== "undefined" && window.pmbDesktop?.config?.mobileUrl) || import.meta.env.VITE_MOBILE_URL || "http://localhost:5174";

// L'appli admin n'accepte que le personnel : un lecteur est renvoyé vers l'appli mobile
function assertStaff(user) {
  if (!STAFF.includes(user?.role)) {
    const err = new Error("Cet espace est réservé au personnel de la bibliothèque. Les lecteurs se connectent depuis l'application mobile.");
    err.notStaff = true;
    throw err;
  }
}

const AuthContext = createContext();

export function AuthProvider({ children }) {
  const [user, setUser] = useState(() => {
    try {
      const savedUser = localStorage.getItem("user");
      return savedUser ? JSON.parse(savedUser) : null;
    } catch (e) {
      return null;
    }
  });

  const [token, setToken] = useState(() => localStorage.getItem("token") || null);
  const [loading, setLoading] = useState(false);

  const login = async (email, password) => {
    setLoading(true);
    try {
      const data = await api.login(email, password);
      assertStaff(data.user);
      localStorage.setItem("token", data.token);
      localStorage.setItem("user", JSON.stringify(data.user));
      setToken(data.token);
      setUser(data.user);
      return data.user;
    } finally {
      setLoading(false);
    }
  };

  const loginSSO = async (idToken, nonce) => {
    setLoading(true);
    try {
      const data = await api.loginSSO(idToken, nonce);
      assertStaff(data.user);
      localStorage.setItem("token", data.token);
      localStorage.setItem("user", JSON.stringify(data.user));
      setToken(data.token);
      setUser(data.user);
      return data.user;
    } finally {
      setLoading(false);
    }
  };

  // Au démarrage : profil à jour (rôle, droits) ; une session fermée côté serveur renvoie vers la connexion
  useEffect(() => {
    if (!token) return;
    api.getMe().then((me) => {
      if (!STAFF.includes(me?.role)) return;
      localStorage.setItem("user", JSON.stringify(me));
      setUser(me);
    }).catch(() => {});
  }, [token]);

  const logout = () => {
    localStorage.removeItem("token");
    localStorage.removeItem("user");
    setToken(null);
    setUser(null);
  };

  const updateUser = (updatedFields) => {
    const updated = { ...user, ...updatedFields };
    localStorage.setItem("user", JSON.stringify(updated));
    setUser(updated);
  };

  const role = user?.role || "visiteur";
  const isAuthenticated = !!token && !!user;
  const isAdmin = role === "admin";
  const isLibrarian = role === "bibliothecaire";
  const isStaff = isAdmin || isLibrarian;
  const isAdherent = role === "adherent";
  /** Le membre du personnel connecté a-t-il ce droit ? */
  const can = (permission) => isAdmin || (isLibrarian && LIBRARIAN_PERMISSIONS.includes(permission));

  return (
    <AuthContext.Provider
      value={{
        user,
        token,
        role,
        isAuthenticated,
        isAdmin,
        isLibrarian,
        isStaff,
        isAdherent,
        can,
        loading,
        login,
        loginSSO,
        logout,
        updateUser,
      }}
    >
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth() {
  const context = useContext(AuthContext);
  if (!context) {
    throw new Error("useAuth doit être utilisé au sein d'un AuthProvider");
  }
  return context;
}
