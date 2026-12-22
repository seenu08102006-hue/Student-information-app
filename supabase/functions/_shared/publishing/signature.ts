// Signed deliveries from verified organizers, and WebSub content signatures.
// Pure functions: no Deno APIs, so they are tested with Node's runner.

export class PublishError extends Error {
  code: number;
  constructor(code: number, message: string) {
    super(message);
    this.code = code;
  }
}

export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
export const TOLERANCE_SECONDS = 300;

const encoder = new TextEncoder();

export async function hmacHex(secret: string, data: string, hash = "SHA-256"): Promise<string> {
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash }, false, ["sign"]);
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", key, encoder.encode(data)));
  return Array.from(sig, (b) => b.toString(16).padStart(2, "0")).join("");
}

/** Constant-time comparison of two hex strings. */
export function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/** "t=1766400000,v1=<64 hex>" */
export function parseSignature(header: string | null): { t: number; v1: string } {
  const parts = Object.fromEntries(
    (header ?? "").split(",").map((p) => p.trim().split("=", 2)).filter((p) => p.length === 2),
  );
  const t = Number(parts.t);
  const v1 = String(parts.v1 ?? "");
  if (!Number.isInteger(t) || !/^[0-9a-f]{64}$/.test(v1)) {
    throw new PublishError(401, "Missing or malformed signature.");
  }
  return { t, v1 };
}

/** What a publisher sends: header value for a raw JSON body at time t. */
export async function signDelivery(secret: string, raw: string, t: number): Promise<string> {
  return `t=${t},v1=${await hmacHex(secret, `${t}.${raw}`)}`;
}

/** Rejects a wrong signature and anything outside the replay window. */
export async function verifySignature(
  secret: string,
  header: string | null,
  raw: string,
  nowSeconds: number,
  tolerance = TOLERANCE_SECONDS,
): Promise<void> {
  const { t, v1 } = parseSignature(header);
  if (Math.abs(nowSeconds - t) > tolerance) {
    throw new PublishError(401, "Signature timestamp outside the allowed window.");
  }
  const expected = await hmacHex(secret, `${t}.${raw}`);
  if (!timingSafeEqual(expected, v1)) throw new PublishError(401, "Invalid signature.");
}

/** WebSub: "X-Hub-Signature: sha256=<hex>" (sha1 is too weak; refused). */
export async function verifyHubSignature(secret: string, header: string | null, raw: string): Promise<void> {
  const match = /^sha256=([0-9a-f]{64})$/.exec((header ?? "").trim());
  if (!match) throw new PublishError(403, "Missing or unsupported hub signature.");
  const expected = await hmacHex(secret, raw);
  if (!timingSafeEqual(expected, match[1])) throw new PublishError(403, "Invalid hub signature.");
}

/** Reads at most `limit` bytes; larger bodies are refused, not truncated. */
export async function readLimited(req: Request, limit: number): Promise<string> {
  const declared = Number(req.headers.get("content-length") ?? "0");
  if (declared > limit) throw new PublishError(413, "Body too large.");
  const reader = req.body?.getReader();
  if (!reader) return "";
  const chunks: Uint8Array[] = [];
  let size = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > limit) {
      await reader.cancel();
      throw new PublishError(413, "Body too large.");
    }
    chunks.push(value);
  }
  const all = new Uint8Array(size);
  let offset = 0;
  for (const c of chunks) {
    all.set(c, offset);
    offset += c.byteLength;
  }
  return new TextDecoder().decode(all);
}

/** A delivery body: a JSON object with a delivery id. */
export function parseDelivery(raw: string): { delivery: string; payload: Record<string, unknown> } {
  let payload: unknown;
  try {
    payload = JSON.parse(raw);
  } catch {
    throw new PublishError(400, "Body is not JSON.");
  }
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    throw new PublishError(400, "Body must be a JSON object.");
  }
  const delivery = (payload as Record<string, unknown>).delivery_id;
  if (typeof delivery !== "string" || !/^[A-Za-z0-9._:-]{8,128}$/.test(delivery)) {
    throw new PublishError(400, "delivery_id must be 8-128 letters, digits or . _ : -");
  }
  return { delivery, payload: payload as Record<string, unknown> };
}
