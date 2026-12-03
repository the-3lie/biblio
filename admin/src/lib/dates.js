// Dates renvoyées par l'API : « AAAA-MM-JJ HH:MM:SS » (heure de la bibliothèque, Abidjan).
// On les affiche telles quelles, sans conversion de fuseau.
const pad = (n) => String(n).padStart(2, "0");

export function frDate(v) {
  if (!v) return "";
  const [d] = String(v).split(/[ T]/);
  const [y, m, j] = d.split("-");
  return `${j}/${m}/${y}`;
}

export function frTime(v) {
  if (!v) return "";
  const t = String(v).split(/[ T]/)[1] || "";
  return t.slice(0, 5).replace(":", " h ");
}

export function frDateTime(v) {
  if (!v) return "";
  return `${frDate(v)} à ${frTime(v)}`;
}

/** Date du jour au format AAAA-MM-JJ (fuseau du poste). */
export function todayIso() {
  const d = new Date();
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}
