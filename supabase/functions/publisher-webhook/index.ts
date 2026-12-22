// Verified organizers publish, update, close, cancel or postpone their own
// opportunities. Headers:
//   X-StudentSphere-Publisher: <publisher uuid>
//   X-StudentSphere-Signature: t=<unix seconds>,v1=<HMAC-SHA256 hex of "t.body">
// The body is JSON with delivery_id, action and the opportunity fields
// (see SOURCE_INTEGRATIONS.md). Deploy with --no-verify-jwt: organizers have
// no Supabase login; the signature is the authentication.
import { failure, json, rpc } from "../_shared/publishing/db.ts";
import { parseDelivery, PublishError, readLimited, UUID_RE, verifySignature } from "../_shared/publishing/signature.ts";

const LIMIT = 64 * 1024;

Deno.serve(async (req) => {
  const receivedAt = new Date().toISOString();
  try {
    if (req.method !== "POST") throw new PublishError(405, "Use POST.");
    const publisher = req.headers.get("x-studentsphere-publisher") ?? "";
    if (!UUID_RE.test(publisher)) throw new PublishError(401, "Unknown publisher.");
    const raw = await readLimited(req, LIMIT);
    const secret = await rpc("sp_publisher_secret", { p_publisher: publisher });
    if (typeof secret !== "string" || secret.length < 32) throw new PublishError(401, "Unknown publisher.");
    await verifySignature(secret, req.headers.get("x-studentsphere-signature"), raw, Date.now() / 1000);
    const { delivery, payload } = parseDelivery(raw);
    const result = await rpc("sp_publisher_publish", {
      p_publisher: publisher,
      p_delivery: delivery,
      p_payload: payload,
      p_received_at: receivedAt,
    });
    return json({ ok: true, received_at: receivedAt, ...(result as Record<string, unknown>) });
  } catch (e) {
    return failure(e);
  }
});
