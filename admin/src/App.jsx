import React, { Suspense, lazy } from "react";
import { BrowserRouter, Routes, Route, Navigate } from "react-router-dom";
import { ThemeProvider } from "./context/ThemeContext";
import { AuthProvider, useAuth } from "./context/AuthContext";
import { NotificationProvider } from "./context/NotificationContext";
import ToastContainer from "./components/common/Toast";

const LoginPage = lazy(() => import("./pages/auth/LoginPage"));
const SsoCallbackPage = lazy(() => import("./pages/auth/SsoCallbackPage"));

import StaffShell from "./components/staff/StaffShell";
const LibrarianDashboard = lazy(() => import("./pages/librarian/LibrarianDashboard"));
const LoansManagementPage = lazy(() => import("./pages/librarian/LoansManagementPage"));
const ReturnsPage = lazy(() => import("./pages/librarian/ReturnsPage"));
const LoanRequestsPage = lazy(() => import("./pages/librarian/LoanRequestsPage"));
const ReservationsQueuePage = lazy(() => import("./pages/librarian/ReservationsQueuePage"));
const DelaysTrackerPage = lazy(() => import("./pages/librarian/DelaysTrackerPage"));
const BookManagementPage = lazy(() => import("./pages/librarian/BookManagementPage"));
const MembersManagementPage = lazy(() => import("./pages/librarian/MembersManagementPage"));

const AdminUsersPage = lazy(() => import("./pages/admin/AdminUsersPage"));
const TaxonomyPage = lazy(() => import("./pages/admin/TaxonomyPage"));
const DigitalResourcesAdminPage = lazy(() => import("./pages/admin/DigitalResourcesAdminPage"));
const ActivityLogsPage = lazy(() => import("./pages/admin/ActivityLogsPage"));
const ReportsPage = lazy(() => import("./pages/admin/ReportsPage"));
const SettingsPage = lazy(() => import("./pages/admin/SettingsPage"));

function PageLoader() {
  return (
    <div className="h-screen flex items-center justify-center bg-sky-wash dark:bg-[#07142E]" role="status" aria-label="Chargement">
      <div className="w-8 h-8 rounded-full border-2 border-sky-brand border-t-transparent animate-spin" />
    </div>
  );
}

// Personnel : la page n'est ouverte que si le rôle a le droit correspondant
function StaffRoute({ perm, children }) {
  const { isAuthenticated, isStaff, can } = useAuth();
  if (!isAuthenticated || !isStaff) return <Navigate to="/connexion" replace />;
  if (perm && !can(perm)) return <Navigate to="/" replace />;
  return <StaffShell>{children}</StaffShell>;
}

// Administrateurs uniquement
function AdminRoute({ children }) {
  const { isAuthenticated, isStaff, isAdmin } = useAuth();
  if (!isAuthenticated || !isStaff) return <Navigate to="/connexion" replace />;
  if (!isAdmin) return <Navigate to="/" replace />;
  return <StaffShell>{children}</StaffShell>;
}

const staff = (el, perm) => <StaffRoute perm={perm}>{el}</StaffRoute>;
const admin = (el) => <AdminRoute>{el}</AdminRoute>;

export default function App() {
  return (
    <ThemeProvider>
      <AuthProvider>
        <NotificationProvider>
          <BrowserRouter>
            <ToastContainer />
            <Suspense fallback={<PageLoader />}>
            <Routes>
              <Route path="/connexion" element={<LoginPage />} />
              <Route path="/sso-callback" element={<SsoCallbackPage />} />

              {/* Bibliothécaire et administrateur */}
              <Route path="/" element={staff(<LibrarianDashboard />)} />
              <Route path="/demandes" element={staff(<LoanRequestsPage />, "demandes")} />
              <Route path="/retours" element={staff(<ReturnsPage />, "retours")} />
              <Route path="/retards" element={staff(<DelaysTrackerPage />, "retards")} />
              <Route path="/reservations" element={staff(<ReservationsQueuePage />, "reservations")} />
              <Route path="/catalogue" element={staff(<BookManagementPage />, "catalogue")} />
              <Route path="/memoires" element={staff(<DigitalResourcesAdminPage />, "memoires")} />
              <Route path="/referentiels" element={staff(<TaxonomyPage />, "referentiels_lecture")} />
              <Route path="/rapports" element={staff(<ReportsPage />, "rapports")} />
              <Route path="/parametres" element={staff(<SettingsPage />, "parametres_lecture")} />

              {/* Administrateur (DSI) uniquement */}
              <Route path="/emprunts" element={admin(<LoansManagementPage />)} />
              <Route path="/adherents" element={admin(<MembersManagementPage />)} />
              <Route path="/visiteurs" element={admin(<MembersManagementPage />)} />
              <Route path="/utilisateurs" element={admin(<AdminUsersPage />)} />
              <Route path="/journal" element={admin(<ActivityLogsPage />)} />

              <Route path="*" element={<Navigate to="/" replace />} />
            </Routes>
            </Suspense>
          </BrowserRouter>
        </NotificationProvider>
      </AuthProvider>
    </ThemeProvider>
  );
}
