// Sprint 4 · BQ tipo 4 (Laura Sofia Vallejo):
// "What is the contribution behavior of Espoti users, and how does it
//  evolve over time?"
//
// Fuente de verdad: coffee_contributions (estados escritos por el backend
// tras verificar con Wompi: verifiedBy == "wompi-webhook") + eventos del
// embudo en analytics_events (vistas, montos elegidos, iniciadas,
// canceladas). Mismas reglas que lib/core/analytics/coffee_aggregator.dart.
//
// Escribe:
//  - analytics_results/coffee_contributions_ALL          (resumen + series)
//  - analytics_results/coffee_contributions_ALL/monthly/{YYYY-MM}
//  - analytics_results/coffee_contributions_ALL/daily/{YYYY-MM-DD}
// Las subcolecciones son filas planas (una por mes/día) para conectar
// fácilmente Looker Studio (ver 03_COFFEE_BUSINESS_QUESTION/README.md).
//
// Uso (mismas credenciales que los otros scripts):
//   node analytics/coffee_contributions.js
const { initializeApp, applicationDefault } = require("firebase-admin/app");
const { getFirestore, FieldValue, Timestamp } = require("firebase-admin/firestore");

initializeApp({ credential: applicationDefault(), projectId: "moviles-9132d" });

const BUCKETS = [3000, 5000, 10000, 20000];
const FUNNEL = ["COFFEE_SUPPORT_VIEWED", "COFFEE_AMOUNT_SELECTED", "COFFEE_PAYMENT_INITIATED", "COFFEE_PAYMENT_CANCELLED"];
const BOGOTA_MS = -5 * 60 * 60 * 1000;

const ms = v => (v instanceof Timestamp ? v.toMillis() : typeof v === "number" ? v : null);
function keys(millis) {
  const d = new Date(millis + BOGOTA_MS); // UTC fields = hora de Bogotá
  const mm = String(d.getUTCMonth() + 1).padStart(2, "0");
  const dd = String(d.getUTCDate()).padStart(2, "0");
  return { month: `${d.getUTCFullYear()}-${mm}`, day: `${d.getUTCFullYear()}-${mm}-${dd}` };
}
const rate = (a, b) => (b ? a / b : 0);

async function main() {
  const db = getFirestore();
  const contributions = await db.collection("coffee_contributions").get();
  const funnel = await db.collection("analytics_events").where("eventType", "in", FUNNEL).get();

  let views = 0, selections = 0;
  const viewers = new Set();
  for (const doc of funnel.docs) {
    const e = doc.data();
    if (e.eventType === "COFFEE_SUPPORT_VIEWED") { views++; if (e.userId) viewers.add(e.userId); }
    if (e.eventType === "COFFEE_AMOUNT_SELECTED") selections++;
  }

  const counts = { successful: 0, failed: 0, cancelled: 0, pending: 0 };
  const amounts = [];
  const distribution = Object.fromEntries([...BUCKETS.map(b => [String(b), 0]), ["other", 0]]);
  const byUser = {};
  const monthly = {}, daily = {};
  const row = (map, key) => (map[key] ||= { initiated: 0, successful: 0, failed: 0, cancelled: 0, totalCop: 0 });
  let unverified = 0;

  for (const doc of contributions.docs) {
    const c = doc.data();
    const cop = typeof c.amountCop === "number" ? c.amountCop : Math.round((c.amountInCents || 0) / 100);
    const created = ms(c.createdAt) ?? c.createdAtClient ?? null;
    const verified = c.verifiedBy === "wompi-webhook";
    let result = "pending";
    if (verified && c.status === "APPROVED") result = "successful";
    else if (verified && ["DECLINED", "VOIDED", "ERROR"].includes(c.status)) result = "failed";
    else if (c.status === "CANCELLED") result = "cancelled";
    else if (!verified && ["APPROVED", "DECLINED", "VOIDED", "ERROR"].includes(c.status)) unverified++;
    counts[result]++;

    if (created != null) {
      const k = keys(created);
      row(monthly, k.month).initiated++;
      row(daily, k.day).initiated++;
    }
    if (result === "pending") continue;
    const when = ms(c.verifiedAt) ?? ms(c.updatedAt) ?? created;
    if (when == null) continue;
    const k = keys(when);
    row(monthly, k.month)[result]++;
    row(daily, k.day)[result]++;
    if (result === "successful") {
      amounts.push(cop);
      row(monthly, k.month).totalCop += cop;
      row(daily, k.day).totalCop += cop;
      distribution[BUCKETS.includes(cop) ? String(cop) : "other"]++;
      if (c.userId) byUser[c.userId] = (byUser[c.userId] || 0) + 1;
    }
  }

  amounts.sort((a, b) => a - b);
  const total = amounts.reduce((a, b) => a + b, 0);
  const n = amounts.length;
  const median = n === 0 ? 0 : n % 2 ? amounts[(n - 1) / 2] : Math.round((amounts[n / 2 - 1] + amounts[n / 2]) / 2);
  const initiated = contributions.size;

  const summary = {
    question: "What is the contribution behavior of Espoti users, and how does it evolve over time?",
    type: 4,
    views, viewers: viewers.size, amountSelections: selections, initiated,
    ...counts,
    successRate: rate(counts.successful, initiated), failedRate: rate(counts.failed, initiated),
    cancelledRate: rate(counts.cancelled, initiated), pendingRate: rate(counts.pending, initiated),
    viewToInitiateRate: rate(initiated, views),
    totalCop: total, averageCop: n ? Math.round(total / n) : 0, medianCop: median,
    distribution,
    contributors: Object.keys(byUser).length,
    repeatContributors: Object.values(byUser).filter(v => v > 1).length,
    ignoredUnverified: unverified,
    monthly: Object.keys(monthly).sort().map(month => ({ month, ...monthly[month] })),
    updatedAt: FieldValue.serverTimestamp()
  };

  const target = db.collection("analytics_results").doc("coffee_contributions_ALL");
  await target.set(summary);
  const batch = db.batch();
  for (const [month, r] of Object.entries(monthly)) batch.set(target.collection("monthly").doc(month), { month, ...r });
  for (const [day, r] of Object.entries(daily)) batch.set(target.collection("daily").doc(day), { day, ...r });
  await batch.commit();

  console.log(`Contribuciones: ${initiated} · verificadas: ${counts.successful} · total ${total} COP`);
  console.log("Resultado guardado en analytics_results/coffee_contributions_ALL (+ monthly/, daily/)");
}

main().catch(error => { console.error(error); process.exitCode = 1; });
