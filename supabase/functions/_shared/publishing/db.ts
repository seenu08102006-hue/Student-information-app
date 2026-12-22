// Service-role RPC for the publishing functions. Database messages for
// validation errors (22023), unknown items (P0002) and refused publishers
// (42501) are our own wording and safe to return; anything else is generic.
import { PublishError } from "./signature.ts";

const env = (name: string): string => {
  const value = Deno.env.get(name);
  if (!value) throw new PublishError(503, "Publishing is not configured.");
  return value;
};

export async function rpc(name: string, args: Record<string, unknown>): Promise<unknown> {
  const key = env("SUPABASE_SERVICE_ROLE_KEY");
  const res = await fetch(`${env("SUPABASE_URL")}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify(args),
  });
  const text = await res.text();
  const data = text ? JSON.parse(text) : null;
  if (res.ok) return data;
  const code = data?.code;
  if (code === "22023" || code === "22P02" || code === "22007" || code === "22008") {
    throw new PublishError(400, String(data?.message ?? "Invalid payload."));
  }
  if (code === "P0002") throw new PublishError(404, String(data?.message ?? "Not found."));
  if (code === "42501") throw new PublishError(403, "Publisher not allowed.");
  throw new PublishError(502, "Could not store the delivery. Try again.");
}

export const json = (data: unknown, status = 200) =>
  Response.json(data, { status, headers: { "Cache-Control": "no-store" } });

export function failure(e: unknown): Response {
  if (e instanceof PublishError) return json({ error: e.message }, e.code);
  return json({ error: "Unexpected error." }, 500);
}
