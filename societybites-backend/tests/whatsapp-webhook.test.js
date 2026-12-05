const assert = require("assert");
const crypto = require("crypto");
const express = require("express");
const http = require("http");
const {
  verifySubscription,
  verifyHubSignature,
  processWhatsAppWebhookPayload,
} = require("../lib/whatsappWebhook");

function signBody(secret, rawBody) {
  const hex = crypto.createHmac("sha256", secret).update(rawBody).digest("hex");
  return `sha256=${hex}`;
}

function request(server, { method, path, headers, body }) {
  return new Promise((resolve, reject) => {
    const address = server.address();
    const req = http.request(
      {
        hostname: "127.0.0.1",
        port: address.port,
        method,
        path,
        headers: headers || {},
      },
      (res) => {
        const chunks = [];
        res.on("data", (chunk) => chunks.push(chunk));
        res.on("end", () => {
          resolve({
            status: res.statusCode,
            body: Buffer.concat(chunks).toString("utf8"),
          });
        });
      }
    );
    req.on("error", reject);
    if (body) req.write(body);
    req.end();
  });
}

async function main() {
  const good = verifySubscription({
    mode: "subscribe",
    token: "verify-me",
    challenge: "challenge-token",
    expectedToken: "verify-me",
  });
  assert(good.ok === true && good.challenge === "challenge-token", "good verify token");

  const bad = verifySubscription({
    mode: "subscribe",
    token: "wrong",
    challenge: "challenge-token",
    expectedToken: "verify-me",
  });
  assert(bad.ok === false, "bad verify token rejected");

  const secret = "app-secret";
  const raw = JSON.stringify({
    entry: [
      {
        changes: [
          {
            value: {
              statuses: [
                { id: "wamid.1", status: "delivered" },
                {
                  id: "wamid.2",
                  status: "failed",
                  errors: [{ code: 131026, title: "undeliverable" }],
                },
              ],
            },
          },
        ],
      },
    ],
  });
  const signature = signBody(secret, raw);
  assert(
    verifyHubSignature({
      rawBody: raw,
      signatureHeader: signature,
      appSecret: secret,
    }) === true,
    "valid signature accepted"
  );
  assert(
    verifyHubSignature({
      rawBody: raw,
      signatureHeader: "sha256=deadbeef",
      appSecret: secret,
    }) === false,
    "invalid signature rejected"
  );
  assert(
    verifyHubSignature({
      rawBody: raw,
      signatureHeader: signature,
      appSecret: "",
    }) === false,
    "missing app secret rejected"
  );

  const logs = [];
  processWhatsAppWebhookPayload(JSON.parse(raw), {
    info: (_c, message, data) => logs.push({ message, data }),
    warn: (_c, message, data) => logs.push({ warn: true, message, data }),
  });
  assert(logs.length === 2, "two statuses logged");
  assert(logs[0].data.messageId === "wamid.1" && logs[0].data.status === "delivered");
  assert(logs[1].data.metaCode === 131026, "failed status logs Meta code");
  const logText = JSON.stringify(logs);
  assert(!logText.includes("91"), "status logs have no phone number");

  processWhatsAppWebhookPayload(null, {
    info: () => {
      throw new Error("should not log");
    },
    warn: () => {},
  });
  processWhatsAppWebhookPayload({ entry: "nope" }, {
    info: () => {
      throw new Error("should not log malformed");
    },
    warn: () => {},
  });
  processWhatsAppWebhookPayload(
    { entry: [{ changes: [{ value: { statuses: [null, "x", {}] } }] }] },
    {
      info: (_c, _m, data) => logs.push({ data }),
      warn: () => {},
    }
  );

  const previousVerify = process.env.WHATSAPP_VERIFY_TOKEN;
  const previousSecret = process.env.WHATSAPP_APP_SECRET;
  process.env.WHATSAPP_VERIFY_TOKEN = "verify-me";
  process.env.WHATSAPP_APP_SECRET = secret;

  const app = express();
  app.use(
    express.json({
      verify: (req, _res, buf) => {
        if (String(req.originalUrl || "").startsWith("/webhooks/whatsapp")) {
          req.rawBody = buf.toString("utf8");
        }
      },
    })
  );
  app.use("/webhooks", require("../routes/whatsappWebhooks"));
  const server = await new Promise((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });

  try {
    const handshake = await request(server, {
      method: "GET",
      path: "/webhooks/whatsapp?hub.mode=subscribe&hub.verify_token=verify-me&hub.challenge=abc123",
    });
    assert(handshake.status === 200 && handshake.body === "abc123", "GET handshake");

    const handshakeBad = await request(server, {
      method: "GET",
      path: "/webhooks/whatsapp?hub.mode=subscribe&hub.verify_token=nope&hub.challenge=abc123",
    });
    assert(handshakeBad.status === 403, "GET bad token");

    const postOk = await request(server, {
      method: "POST",
      path: "/webhooks/whatsapp",
      headers: {
        "content-type": "application/json",
        "x-hub-signature-256": signature,
        "content-length": Buffer.byteLength(raw),
      },
      body: raw,
    });
    assert(postOk.status === 200, `POST accepted ${postOk.status}`);

    const postBad = await request(server, {
      method: "POST",
      path: "/webhooks/whatsapp",
      headers: {
        "content-type": "application/json",
        "x-hub-signature-256": "sha256=00",
        "content-length": Buffer.byteLength(raw),
      },
      body: raw,
    });
    assert(postBad.status === 401, "POST invalid signature rejected");
  } finally {
    await new Promise((resolve) => server.close(resolve));
    if (previousVerify === undefined) delete process.env.WHATSAPP_VERIFY_TOKEN;
    else process.env.WHATSAPP_VERIFY_TOKEN = previousVerify;
    if (previousSecret === undefined) delete process.env.WHATSAPP_APP_SECRET;
    else process.env.WHATSAPP_APP_SECRET = previousSecret;
  }

  console.log("whatsapp-webhook.test.js passed");
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
