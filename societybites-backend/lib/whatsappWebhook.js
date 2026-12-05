const crypto = require("crypto");
const logger = require("./logger");

function tokensEqual(leftValue, rightValue) {
  const left = Buffer.from(String(leftValue || ""));
  const right = Buffer.from(String(rightValue || ""));
  if (left.length === 0 || left.length !== right.length) return false;
  return crypto.timingSafeEqual(left, right);
}

function verifySubscription({ mode, token, challenge, expectedToken }) {
  if (String(mode || "") !== "subscribe") {
    return { ok: false };
  }
  if (!tokensEqual(token, expectedToken)) {
    return { ok: false };
  }
  return { ok: true, challenge: String(challenge ?? "") };
}

function verifyHubSignature({ rawBody, signatureHeader, appSecret }) {
  if (!rawBody || !signatureHeader || !appSecret) return false;
  const match = String(signatureHeader).match(/^sha256=([a-fA-F0-9]+)$/);
  if (!match) return false;
  const expectedHex = crypto
    .createHmac("sha256", String(appSecret))
    .update(rawBody)
    .digest("hex");
  try {
    const expected = Buffer.from(expectedHex, "hex");
    const provided = Buffer.from(match[1], "hex");
    if (expected.length === 0 || expected.length !== provided.length) {
      return false;
    }
    return crypto.timingSafeEqual(expected, provided);
  } catch (_) {
    return false;
  }
}

function processWhatsAppWebhookPayload(body, log) {
  const write = log || logger;
  try {
    const entries = Array.isArray(body && body.entry) ? body.entry : [];
    for (const entry of entries) {
      const changes = Array.isArray(entry && entry.changes) ? entry.changes : [];
      for (const change of changes) {
        const value = change && change.value;
        const statuses = value && value.statuses;
        if (!Array.isArray(statuses)) continue;
        for (const statusRow of statuses) {
          if (!statusRow || typeof statusRow !== "object") continue;
          const messageId = statusRow.id != null ? String(statusRow.id) : null;
          const status =
            statusRow.status != null ? String(statusRow.status) : null;
          const errors = Array.isArray(statusRow.errors) ? statusRow.errors : [];
          const firstError = errors[0] && typeof errors[0] === "object" ? errors[0] : null;
          const metaCode =
            firstError && firstError.code != null ? firstError.code : undefined;
          const orderNumber =
            statusRow.orderNumber != null
              ? String(statusRow.orderNumber)
              : undefined;
          write.info("whatsapp", "delivery status", {
            messageId,
            status,
            ...(metaCode != null ? { metaCode } : {}),
            ...(orderNumber ? { orderNumber } : {}),
          });
        }
      }
    }
  } catch (err) {
    write.warn("whatsapp", "delivery status parse failed", {
      error: err && err.message ? err.message : String(err),
    });
  }
}

module.exports = {
  verifySubscription,
  verifyHubSignature,
  processWhatsAppWebhookPayload,
  tokensEqual,
};
