// Sprint 4 · Búsqueda cross-platform (Flutter + Kotlin).
//
// Diagnóstico del esquema REAL de Firestore: lista las colecciones raíz y,
// para las colecciones compartidas, qué campos existen, con qué tipos y en
// cuántos documentos. Sirve para confirmar (con datos, no con suposiciones)
// por qué los registros creados desde una app no aparecen en la otra.
//
// Privacidad: NO imprime valores de los documentos (ni correos, ni nombres,
// ni ubicaciones). Solo nombres de campo, tipos, conteos y, para unos pocos
// campos de enumeración (status, platform, transitMode, eventType), sus
// valores distintos.
//
// Uso (mismas credenciales que los otros scripts de analytics/):
//   node analytics/inspect_shared_schema.js            -> imprime el informe
//   node analytics/inspect_shared_schema.js 500        -> muestra de 500 docs
//   node analytics/inspect_shared_schema.js 200 > SPRINT4_DELIVERY_GUIDES/01_FIREBASE_CROSS_PLATFORM_SEARCH/schema_report.md
const { initializeApp, applicationDefault } = require("firebase-admin/app");
const { getFirestore, Timestamp, GeoPoint, DocumentReference } = require("firebase-admin/firestore");

initializeApp({
  credential: applicationDefault(),
  projectId: "moviles-9132d"
});

const SAMPLE = Number(process.argv[2] || 200);
const SHARED = ["users", "meetings", "user_codes", "analytics_events"];
const ENUM_FIELDS = new Set(["status", "platform", "transitMode", "eventType"]);

function typeOf(value) {
  if (value === null || value === undefined) return "null";
  if (value instanceof Timestamp) return "timestamp";
  if (value instanceof GeoPoint) return "geopoint";
  if (value instanceof DocumentReference) return "reference";
  if (Array.isArray(value)) return "array";
  if (typeof value === "number") return Number.isInteger(value) ? "int" : "double";
  if (typeof value === "string") {
    if (/^\d{4}-\d{2}-\d{2}T/.test(value)) return "string(iso-date)";
    if (/[A-Z]/.test(value) && value.includes("@")) return "string(email-with-uppercase)";
    return "string";
  }
  return typeof value; // boolean, object (map)
}

function record(stats, field, value) {
  const entry = stats[field] || (stats[field] = { count: 0, types: {}, values: new Set() });
  entry.count++;
  const t = typeOf(value);
  entry.types[t] = (entry.types[t] || 0) + 1;
  if (ENUM_FIELDS.has(field) && typeof value === "string" && entry.values.size < 20) {
    entry.values.add(value);
  }
  // Correos de invitados con mayúsculas: las reglas comparan en minúsculas.
  if (Array.isArray(value) && field === "inviteeEmails") {
    const upper = value.filter(v => typeof v === "string" && /[A-Z]/.test(v)).length;
    if (upper) entry.types["array(contains-uppercase-emails)"] = (entry.types["array(contains-uppercase-emails)"] || 0) + 1;
  }
}

function table(title, total, stats) {
  const lines = [`### ${title} (${total} documentos en la muestra)`, "",
    "| Campo | Docs con el campo | Tipos observados | Valores (solo enumeraciones) |",
    "|---|---:|---|---|"];
  for (const [field, e] of Object.entries(stats).sort((a, b) => b[1].count - a[1].count)) {
    const types = Object.entries(e.types).map(([t, n]) => `${t}×${n}`).join(", ");
    const values = [...e.values].join(", ");
    lines.push(`| \`${field}\` | ${e.count} | ${types} | ${values} |`);
  }
  return lines.join("\n");
}

async function inspect(db, name) {
  const snap = await db.collection(name).limit(SAMPLE).get();
  // analytics_events se separa por plataforma; el resto, en un solo grupo.
  const groups = {};
  for (const doc of snap.docs) {
    const data = doc.data();
    const key = name === "analytics_events" ? `platform=${data.platform ?? "(sin platform)"}` : "todos";
    const g = groups[key] || (groups[key] = { total: 0, stats: {} });
    g.total++;
    for (const [field, value] of Object.entries(data)) record(g.stats, field, value);
  }
  const out = [`## Colección \`${name}\``, ""];
  if (!snap.size) out.push("_Sin documentos en la muestra._");
  for (const [key, g] of Object.entries(groups)) out.push(table(key, g.total, g.stats), "");

  if (name === "meetings") {
    let noOrganizer = 0, noInvitees = 0;
    for (const doc of snap.docs) {
      const d = doc.data();
      if (typeof d.organizerId !== "string") noOrganizer++;
      if (!Array.isArray(d.inviteeEmails)) noInvitees++;
    }
    out.push(`**Contrato de reglas:** ${noOrganizer} documento(s) sin \`organizerId\` (texto) y ` +
      `${noInvitees} sin \`inviteeEmails\` (lista). Esos documentos no se pueden listar ` +
      `desde las apps cuando expire la regla temporal \`match /{document=**}\`.`, "");
  }
  if (name === "users") {
    const codeFields = new Set();
    for (const doc of snap.docs) {
      for (const field of Object.keys(doc.data())) if (/code/i.test(field)) codeFields.add(field);
    }
    out.push(`**Campos que parecen código de amigo:** ${[...codeFields].join(", ") || "(ninguno)"}`, "");
  }
  return out.join("\n");
}

async function main() {
  const db = getFirestore();
  const roots = (await db.listCollections()).map(c => c.id).sort();
  const report = [
    "# Informe de esquema compartido (Sprint 4)",
    "",
    `Generado: ${new Date().toISOString()} · muestra máxima por colección: ${SAMPLE}`,
    "",
    "## Colecciones raíz",
    "",
    roots.map(r => `- \`${r}\`${SHARED.includes(r) ? "" : " _(no la usa la app Flutter)_"}`).join("\n"),
    ""
  ];
  for (const name of SHARED) {
    if (roots.includes(name)) report.push(await inspect(db, name));
  }
  console.log(report.join("\n"));
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
