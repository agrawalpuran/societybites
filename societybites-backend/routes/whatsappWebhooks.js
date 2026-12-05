const express = require("express");
const {
  verifySubscription,
  verifyHubSignature,
  processWhatsAppWebhookPayload,
} = require("../lib/whatsappWebhook");
const logger = require("../lib/logger");

const router = express.Router();

router.get("/whatsapp", (req, res) => {
  const result = verifySubscription({
    mode: req.query["hub.mode"],
    token: req.query["hub.verify_token"],
    challenge: req.query["hub.challenge"],
    expectedToken: process.env.WHATSAPP_VERIFY_TOKEN,
  });
  if (!result.ok) {
    return res.sendStatus(403);
  }
  res.status(200).send(result.challenge);
});

router.post("/whatsapp", (req, res) => {
  const rawBody =
    typeof req.rawBody === "string" && req.rawBody.length
      ? req.rawBody
      : JSON.stringify(req.body || {});
  const verified = verifyHubSignature({
    rawBody,
    signatureHeader: req.get("x-hub-signature-256"),
    appSecret: process.env.WHATSAPP_APP_SECRET,
  });
  if (!verified) {
    return res.status(401).json({ error: "Invalid signature" });
  }
  res.status(200).json({ ok: true });
  setImmediate(() => {
    try {
      processWhatsAppWebhookPayload(req.body, logger);
    } catch (_) {}
  });
});

module.exports = router;
