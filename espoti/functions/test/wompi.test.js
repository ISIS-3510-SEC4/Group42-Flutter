// node --test functions/test   (no necesita instalar dependencias)
"use strict";
const test = require("node:test");
const assert = require("node:assert");
const w = require("../wompi");

test("integrity signature follows the documented formula", () => {
  const sig = w.integritySignature("ref-1", 500000, "COP", "test_integrity_x");
  assert.strictEqual(sig, w.sha256Hex("ref-1500000COPtest_integrity_x"));
  assert.match(sig, /^[0-9a-f]{64}$/);
});

test("checkout URL carries the required parameters", () => {
  const url = new URL(w.checkoutUrl({
    publicKey: "pub_test_abc", reference: "ref-1", amountInCents: 500000,
    currency: "COP", signature: "deadbeef"
  }));
  assert.strictEqual(url.origin + url.pathname, w.CHECKOUT_BASE);
  assert.strictEqual(url.searchParams.get("public-key"), "pub_test_abc");
  assert.strictEqual(url.searchParams.get("amount-in-cents"), "500000");
  assert.strictEqual(url.searchParams.get("signature:integrity"), "deadbeef");
  assert.strictEqual(url.searchParams.get("redirect-url"), null);
});

function signedEvent(secret, overrides = {}) {
  const data = { transaction: { id: "1234-1610641025-49201", status: "APPROVED", amount_in_cents: 4490000 } };
  const props = ["transaction.id", "transaction.status", "transaction.amount_in_cents"];
  const timestamp = 1530291411;
  const checksum = w.sha256Hex(`1234-1610641025-49201APPROVED4490000${timestamp}${secret}`);
  return { event: "transaction.updated", data, signature: { properties: props, checksum }, timestamp, ...overrides };
}

test("valid event checksum is accepted (upper or lower case)", () => {
  const e = signedEvent("test_events_s");
  assert.ok(w.verifyEventChecksum(e, "test_events_s"));
  e.signature.checksum = e.signature.checksum.toUpperCase();
  assert.ok(w.verifyEventChecksum(e, "test_events_s"));
});

test("tampered event or wrong secret is rejected", () => {
  const e = signedEvent("test_events_s");
  assert.strictEqual(w.verifyEventChecksum(e, "other"), false);
  e.data.transaction.status = "DECLINED";
  assert.strictEqual(w.verifyEventChecksum(e, "test_events_s"), false);
  assert.strictEqual(w.verifyEventChecksum({}, "test_events_s"), false);
});

test("amount validation mirrors the app limits", () => {
  assert.strictEqual(w.validateAmount(500000, "COP"), null);
  assert.ok(w.validateAmount(100, "COP"));
  assert.ok(w.validateAmount(500000, "USD"));
  assert.ok(w.validateAmount(5000.5, "COP"));
});

test("status transitions are idempotent", () => {
  assert.strictEqual(w.nextStatus("CHECKOUT_OPENED", "APPROVED"), "APPROVED");
  assert.strictEqual(w.nextStatus("APPROVED", "APPROVED"), null);      // duplicate
  assert.strictEqual(w.nextStatus("APPROVED", "DECLINED"), null);      // final stays
  assert.strictEqual(w.nextStatus("CREATED", "PENDING"), null);        // not final
  assert.strictEqual(w.nextStatus("CANCELLED", "APPROVED"), "APPROVED");
  assert.strictEqual(w.nextStatus("CANCELLED", "DECLINED"), null);
});
