// WebSub (W3C) subscriber callback: https://<project>/functions/v1/websub?source=<id>
//   GET  - the hub verifies a subscribe/unsubscribe request we made.
//   POST - the hub pushes new feed content, signed with our per-subscription
//          secret (X-Hub-Signature: sha256=...). The body is queued in
//          sp_inbound; the collector worker parses and stores it.
// Deploy with --no-verify-jwt (hubs have no Supabase login).
import { failure, json, rpc } from "../_shared/publishing/db.ts";
import { PublishError, readLimited, verifyHubSignature } from "../_shared/publishing/signature.ts";

const LIMIT = 1024 * 1024;

Deno.serve(async (req) => {
  try {
    const url = new URL(req.url);
    const source = url.searchParams.get("source") ?? "";
    if (!/^[a-z0-9_.-]{2,64}$/.test(source)) throw new PublishError(404, "Unknown subscription.");
    if (req.method === "GET") {
      const mode = url.searchParams.get("hub.mode");
      const topic = url.searchParams.get("hub.topic") ?? "";
      const challenge = url.searchParams.get("hub.challenge") ?? "";
      if ((mode !== "subscribe" && mode !== "unsubscribe") || !challenge || challenge.length > 512) {
        throw new PublishError(400, "Bad verification request.");
      }
      const ok = await rpc("sp_websub_verify", {
        p_source: source,
        p_topic: topic,
        p_mode: mode,
        p_lease_seconds: Number(url.searchParams.get("hub.lease_seconds") ?? "0") || null,
      });
      if (ok !== true) throw new PublishError(404, "Unknown subscription.");
      return new Response(challenge, { status: 200, headers: { "Content-Type": "text/plain" } });
    }
    if (req.method !== "POST") throw new PublishError(405, "Use GET or POST.");
    const raw = await readLimited(req, LIMIT);
    const secret = await rpc("sp_websub_secret", { p_source: source });
    if (typeof secret !== "string" || secret.length < 32) throw new PublishError(404, "Unknown subscription.");
    await verifyHubSignature(secret, req.headers.get("x-hub-signature"), raw);
    await rpc("sp_inbound_add", { p_source: source, p_body: raw, p_received_at: new Date().toISOString() });
    return json({ ok: true }, 202);
  } catch (e) {
    return failure(e);
  }
});
