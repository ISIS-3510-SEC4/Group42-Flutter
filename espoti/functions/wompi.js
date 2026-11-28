// Sprint 4 · Buy Me a Coffee — lógica pura de Wompi (sin red ni Firebase),
// para poder probarla con `node --test` sin credenciales.
//
// Referencias (documentación oficial de Wompi Colombia):
//  - Web Checkout: https://docs.wompi.co/docs/colombia/widget-checkout-web/
//    La firma de integridad es obligatoria y se calcula en el servidor:
//    SHA256("<Referencia><MontoEnCentavos><Moneda><SecretoIntegridad>").
//  - Eventos: https://docs.wompi.co/docs/colombia/eventos/
//    checksum = SHA256(valores de signature.properties en orden + timestamp
//    + secreto de eventos). Responder HTTP 200; Wompi reintenta si no.
//  - Ambientes: sandbox https://sandbox.wompi.co/v1 (transacciones falsas,
//    gratis) y producción https://production.wompi.co/v1 (dinero real).
"use strict";

const crypto = require("crypto");

const CHECKOUT_BASE = "https://checkout.wompi.co/p/";
const MIN_CENTS = 2000 * 100;    // mismos límites que la app y firestore.rules
const MAX_CENTS = 200000 * 100;
const FINAL_STATUSES = new Set(["APPROVED", "DECLINED", "VOIDED", "ERROR", "CANCELLED"]);
const PROVIDER_FINAL = new Set(["APPROVED", "DECLINED", "VOIDED", "ERROR"]);

function sha256Hex(text) {
  return crypto.createHash("sha256").update(text, "utf8").digest("hex");
}

function integritySignature(reference, amountInCents, currency, integritySecret) {
  return sha256Hex(`${reference}${amountInCents}${currency}${integritySecret}`);
}

function checkoutUrl({ publicKey, reference, amountInCents, currency, signature, redirectUrl }) {
  const params = new URLSearchParams({
    "public-key": publicKey,
    currency,
    "amount-in-cents": String(amountInCents),
    reference,
    "signature:integrity": signature
  });
  if (redirectUrl) params.set("redirect-url", redirectUrl);
  return `${CHECKOUT_BASE}?${params.toString()}`;
}

// Lee "transaction.id" dentro de event.data.
function readPath(obj, path) {
  return path.split(".").reduce((o, k) => (o == null ? undefined : o[k]), obj);
}

// Verifica el checksum de un evento de Wompi. Comparación en tiempo constante.
function verifyEventChecksum(event, eventsSecret) {
  const props = event && event.signature && event.signature.properties;
  const received = event && event.signature && event.signature.checksum;
  if (!Array.isArray(props) || typeof received !== "string" || event.timestamp == null) {
    return false;
  }
  const values = props.map(p => {
    const v = readPath(event.data, p);
    return v == null ? "" : String(v);
  }).join("");
  const expected = sha256Hex(`${values}${event.timestamp}${eventsSecret}`);
  const a = Buffer.from(expected.toLowerCase());
  const b = Buffer.from(received.toLowerCase());
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

function validateAmount(amountInCents, currency) {
  if (currency !== "COP") return "Only COP is accepted";
  if (!Number.isInteger(amountInCents)) return "amountInCents must be an integer";
  if (amountInCents < MIN_CENTS || amountInCents > MAX_CENTS) return "Amount out of range";
  return null;
}

// Decide el estado a guardar. Idempotente: un resultado final nunca cambia
// (respuestas duplicadas o tardías no hacen nada), salvo que un pago
// realmente APROBADO llegue después de que el usuario canceló en la app.
function nextStatus(current, providerStatus) {
  const incoming = String(providerStatus || "").toUpperCase();
  if (!PROVIDER_FINAL.has(incoming)) return null;          // PENDING u otro: no se escribe
  if (current === incoming) return null;                   // duplicado
  if (current === "CANCELLED" && incoming === "APPROVED") return incoming;
  if (FINAL_STATUSES.has(current)) return null;            // ya cerrado
  return incoming;
}

module.exports = {
  CHECKOUT_BASE, MIN_CENTS, MAX_CENTS,
  sha256Hex, integritySignature, checkoutUrl, verifyEventChecksum, validateAmount, nextStatus
};
