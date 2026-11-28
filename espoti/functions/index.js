// Sprint 4 · Buy Me a Coffee — backend de verificación (Cloud Functions v2).
//
// ESTADO: código preparado, NO desplegado ni probado contra Wompi. Desplegar
// Cloud Functions exige el plan Blaze del proyecto de Firebase (ver
// SPRINT4_DELIVERY_GUIDES/02_BUY_ME_A_COFFEE/README.md). Sin este backend la
// app funciona en modo prototipo y nunca marca un pago como exitoso.
//
// Endpoints:
//  1) createCoffeeCheckout (POST, Authorization: Bearer <Firebase ID token>)
//     body {contributionId, amountInCents, currency}
//     -> {checkoutUrl}. Calcula la firma de integridad con el secreto (que
//     nunca llega a la app). Idempotente: la referencia de Wompi es el id de
//     la contribución, así que repetir la llamada no crea otro pago.
//  2) wompiWebhook (POST desde Wompi, URL de eventos del comercio)
//     Verifica el checksum, vuelve a consultar la transacción en la API de
//     Wompi, comprueba referencia/monto/moneda y actualiza el estado una
//     sola vez (los eventos duplicados no hacen nada).
//
// Secretos (Firebase Secret Manager, NUNCA en el repositorio):
//   firebase functions:secrets:set WOMPI_INTEGRITY_SECRET
//   firebase functions:secrets:set WOMPI_EVENTS_SECRET
// Parámetros no secretos (.env.<proyecto> o al desplegar):
//   WOMPI_PUBLIC_KEY=pub_test_...   WOMPI_API_BASE=https://sandbox.wompi.co/v1
"use strict";

const { onRequest } = require("firebase-functions/v2/https");
const { defineSecret, defineString } = require("firebase-functions/params");
const logger = require("firebase-functions/logger");
const { initializeApp } = require("firebase-admin/app");
const { getAuth } = require("firebase-admin/auth");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const wompi = require("./wompi");

initializeApp();
const db = getFirestore();

const WOMPI_INTEGRITY_SECRET = defineSecret("WOMPI_INTEGRITY_SECRET");
const WOMPI_EVENTS_SECRET = defineSecret("WOMPI_EVENTS_SECRET");
const WOMPI_PUBLIC_KEY = defineString("WOMPI_PUBLIC_KEY");
const WOMPI_API_BASE = defineString("WOMPI_API_BASE", { default: "https://sandbox.wompi.co/v1" });

const COLLECTION = "coffee_contributions";

async function uidFromRequest(req) {
  const header = req.get("Authorization") || "";
  const match = header.match(/^Bearer (.+)$/);
  if (!match) return null;
  try {
    return (await getAuth().verifyIdToken(match[1])).uid;
  } catch (_) {
    return null;
  }
}

exports.createCoffeeCheckout = onRequest(
  { secrets: [WOMPI_INTEGRITY_SECRET], cors: false, maxInstances: 2 },
  async (req, res) => {
    if (req.method !== "POST") return res.status(405).json({ error: "POST only" });
    const uid = await uidFromRequest(req);
    if (!uid) return res.status(401).json({ error: "Unauthenticated" });

    const { contributionId, amountInCents, currency } = req.body || {};
    if (typeof contributionId !== "string" || !/^[0-9a-f-]{36}$/i.test(contributionId)) {
      return res.status(400).json({ error: "Invalid contributionId" });
    }
    const amountError = wompi.validateAmount(amountInCents, currency);
    if (amountError) return res.status(400).json({ error: amountError });

    const ref = db.collection(COLLECTION).doc(contributionId);
    try {
      await db.runTransaction(async tx => {
        const snap = await tx.get(ref);
        if (snap.exists) {
          const d = snap.data();
          // Same contribution only: same owner and same amount.
          if (d.userId !== uid || d.amountInCents !== amountInCents || d.currency !== "COP") {
            throw Object.assign(new Error("Mismatch"), { http: 409 });
          }
          if (!["CREATED", "CHECKOUT_OPENED"].includes(d.status)) {
            throw Object.assign(new Error("Already closed"), { http: 409 });
          }
          tx.update(ref, { status: "CHECKOUT_OPENED", checkoutCreatedAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp() });
        } else {
          // The app's outbox may not have uploaded it yet: create it here
          // (the outbox's createOnce will then do nothing).
          tx.set(ref, {
            id: contributionId, userId: uid, amountInCents, amountCop: amountInCents / 100,
            currency: "COP", provider: "WOMPI_SANDBOX", reference: contributionId,
            platform: "FLUTTER", status: "CHECKOUT_OPENED",
            createdAt: FieldValue.serverTimestamp(), checkoutCreatedAt: FieldValue.serverTimestamp(),
            updatedAt: FieldValue.serverTimestamp()
          });
        }
      });
    } catch (e) {
      if (e.http) return res.status(e.http).json({ error: e.message });
      logger.error("createCoffeeCheckout failed", e);
      return res.status(500).json({ error: "Internal error" });
    }

    const signature = wompi.integritySignature(contributionId, amountInCents, "COP", WOMPI_INTEGRITY_SECRET.value());
    const checkoutUrl = wompi.checkoutUrl({
      publicKey: WOMPI_PUBLIC_KEY.value(), reference: contributionId,
      amountInCents, currency: "COP", signature
    });
    return res.status(200).json({ checkoutUrl });
  }
);

exports.wompiWebhook = onRequest(
  { secrets: [WOMPI_EVENTS_SECRET], cors: false, maxInstances: 2 },
  async (req, res) => {
    if (req.method !== "POST") return res.status(405).send("POST only");
    const event = req.body;
    if (!wompi.verifyEventChecksum(event, WOMPI_EVENTS_SECRET.value())) {
      logger.warn("Wompi event with invalid checksum ignored");
      return res.status(401).send("invalid checksum");
    }
    if (event.event !== "transaction.updated") return res.status(200).send("ignored");

    const txId = event.data && event.data.transaction && event.data.transaction.id;
    if (!txId) return res.status(200).send("no transaction");

    // Defense in depth: ask Wompi for the transaction instead of trusting
    // only the event body.
    let tx;
    try {
      const r = await fetch(`${WOMPI_API_BASE.value()}/transactions/${encodeURIComponent(txId)}`);
      if (!r.ok) throw new Error(`Wompi ${r.status}`);
      tx = (await r.json()).data;
    } catch (e) {
      logger.error("Transaction lookup failed (Wompi will retry)", e);
      return res.status(500).send("lookup failed");
    }

    const ref = db.collection(COLLECTION).doc(String(tx.reference || ""));
    try {
      await db.runTransaction(async t => {
        const snap = await t.get(ref);
        if (!snap.exists) { logger.warn(`Unknown reference ${tx.reference}`); return; }
        const d = snap.data();
        if (d.amountInCents !== tx.amount_in_cents || tx.currency !== "COP") {
          logger.error(`Amount/currency mismatch for ${tx.reference}`);
          return;
        }
        const next = wompi.nextStatus(d.status, tx.status);
        if (!next) return; // duplicate, late or non-final: idempotent no-op
        t.update(ref, {
          status: next, transactionId: tx.id, verifiedBy: "wompi-webhook",
          verifiedAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp()
        });
        // Sprint 4 · coffee BQ: the verified result as an analytics event.
        // Deterministic id = at most one result event per contribution; the
        // clients cannot create these event types (firestore.rules).
        const eventId = `coffee_${ref.id}_result`;
        t.set(db.collection("analytics_events").doc(eventId), {
          id: eventId,
          eventType: next === "APPROVED" ? "COFFEE_PAYMENT_SUCCESS" : "COFFEE_PAYMENT_FAILED",
          userId: d.userId,
          timestamp: FieldValue.serverTimestamp(),
          sessionId: "server",
          platform: d.platform === "KOTLIN" ? "KOTLIN" : "FLUTTER",
          meetingId: null, placeId: null, step: null, durationMs: null,
          metadata: {
            contributionId: ref.id,
            amountCop: Math.round(d.amountInCents / 100),
            status: next,
            provider: d.provider || "WOMPI_SANDBOX",
            verifiedBy: "wompi-webhook"
          }
        });
      });
    } catch (e) {
      logger.error("Contribution update failed (Wompi will retry)", e);
      return res.status(500).send("update failed");
    }
    return res.status(200).send("ok");
  }
);
