// server.js : point d'entrée de l'API PMB IUA (Express + PostgreSQL/Neon).
import express from "express";
import cors from "cors";
import helmet from "helmet";
import path from "node:path";
import { config, assertConfig } from "./config.js";
import { pool, tx } from "./db.js";
import { loadUser, enforcePasswordChange } from "./auth.js";
import { errorHandler } from "./errors.js";
import { rateLimit } from "./rate-limit.js";
import { runDailyProcessing } from "./circulation.js";
import authRoutes from "./routes/auth.js";
import userRoutes from "./routes/users.js";
import catalogueRoutes from "./routes/catalogue.js";
import circulationRoutes from "./routes/circulation.js";
import adminRoutes from "./routes/admin.js";
import fileRoutes from "./routes/files.js";
import reportRoutes from "./routes/reports.js";
import appRoutes from "./routes/app.js";
import lookupRoutes from "./routes/lookup.js";

assertConfig();

export const app = express();
app.set("trust proxy", config.trustProxy);
app.disable("x-powered-by");

app.use(helmet({ crossOriginResourcePolicy: { policy: "cross-origin" } }));
app.use(cors({
  origin: (origin, cb) => cb(null, !origin || config.corsOrigins.includes(origin)),
  methods: ["GET", "POST", "PUT", "DELETE", "OPTIONS"],
  allowedHeaders: ["Content-Type", "Authorization"],
  exposedHeaders: ["Content-Disposition", "X-Total-Count"],
  maxAge: 86400,
}));
app.use(express.json({ limit: "1mb" }));

const api = express.Router();
const test = process.env.NODE_ENV === "test" || process.env.RATE_LIMIT === "off"; // tests automatisés uniquement
// Limites par adresse IP (en plus du blocage par compte dans /login)
const authLimit = rateLimit({ windowMs: 15 * 60_000, max: test ? 10_000 : 200, message: "Trop de tentatives de connexion depuis cette adresse. Réessayez dans 15 minutes." });
const signupLimit = rateLimit({ windowMs: 60 * 60_000, max: test ? 10_000 : 60, message: "Trop d'inscriptions depuis cette adresse. Réessayez plus tard." });
const uploadLimit = rateLimit({ windowMs: 15 * 60_000, max: test ? 10_000 : 60 });
const globalLimit = rateLimit({ windowMs: 60_000, max: test ? 100_000 : 600 });
api.use(globalLimit);
api.post(["/login", "/sso"], authLimit);
api.post("/members", (req, res, next) => (req.headers.authorization ? next() : signupLimit(req, res, next)));
api.post(["/photo-upload", "/upload-memoire", "/import-lecteurs"], uploadLimit);
api.use(loadUser, enforcePasswordChange);

api.get("/health", async (_req, res) => {
  try {
    await pool.query("SELECT 1");
    res.json({ ok: true, database: "ok" });
  } catch {
    res.status(503).json({ ok: false, database: "indisponible" });
  }
});

api.use(authRoutes, userRoutes, catalogueRoutes, circulationRoutes, adminRoutes, fileRoutes, reportRoutes, appRoutes, lookupRoutes);

// Fichiers déposés : jamais exécutés, uniquement images et PDF
api.use("/uploads", (req, res, next) => {
  if (!/^\/(photos|memoires|documents)\/[A-Za-z0-9_.-]+\.(jpg|png|webp|pdf|epub)$/i.test(req.path)) return res.status(404).json({ error: "Fichier introuvable" });
  res.setHeader("X-Content-Type-Options", "nosniff");
  res.setHeader("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; sandbox");
  next();
}, express.static(path.resolve(config.uploadDir), { index: false, dotfiles: "deny", fallthrough: false }));

api.use((_req, res) => res.status(404).json({ error: "Route introuvable" }));
app.use("/api", api);
app.get("/", (_req, res) => res.json({ name: "PMB IUA API", docs: "/api/health" }));
app.use(errorHandler);

// ---------------------------------------------------------------- Traitement quotidien intégré (facultatif)
function scheduleDailyJob() {
  let lastRun = null;
  setInterval(async () => {
    const now = new Date(new Date().toLocaleString("en-US", { timeZone: config.timezone }));
    const today = now.toDateString();
    if (now.getHours() === config.cronHour && lastRun !== today) {
      lastRun = today;
      try {
        const out = await tx((t) => runDailyProcessing(t, null));
        console.log("[PMB IUA] " + out.message);
      } catch (e) {
        console.error("[PMB IUA] Échec du traitement quotidien :", e.message);
      }
    }
  }, 60_000).unref();
}

if (process.env.NODE_ENV !== "test") {
  app.listen(config.port, () => {
    console.log(`[PMB IUA] API démarrée sur http://localhost:${config.port}/api`);
    if (config.cronEnabled) {
      scheduleDailyJob();
      console.log(`[PMB IUA] Traitement quotidien activé (chaque jour à ${config.cronHour}h, ${config.timezone}).`);
    }
  });
}
