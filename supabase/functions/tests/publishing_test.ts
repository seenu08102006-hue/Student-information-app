// Signed organizer deliveries and WebSub signatures: no network, no keys.
import test from "node:test";
import assert from "node:assert/strict";
import {
  hmacHex, parseDelivery, parseSignature, PublishError, readLimited, signDelivery,
  timingSafeEqual, verifyHubSignature, verifySignature,
} from "../_shared/publishing/signature.ts";

const secret = "a".repeat(64);
const body = JSON.stringify({ delivery_id: "delivery-0001", action: "publish" });

const rejects = async (fn: () => Promise<unknown>, code: number) => {
  await assert.rejects(fn, (e: unknown) => e instanceof PublishError && e.code === code);
};

test("a correctly signed delivery inside the window is accepted", async () => {
  const header = await signDelivery(secret, body, 1766400000);
  await verifySignature(secret, header, body, 1766400100);
});

test("wrong secret, changed body, old or future timestamps are refused", async () => {
  const header = await signDelivery(secret, body, 1766400000);
  await rejects(() => verifySignature("b".repeat(64), header, body, 1766400000), 401);
  await rejects(() => verifySignature(secret, header, body + " ", 1766400000), 401);
  await rejects(() => verifySignature(secret, header, body, 1766400000 + 301), 401);
  await rejects(() => verifySignature(secret, header, body, 1766400000 - 301), 401);
  await rejects(() => verifySignature(secret, null, body, 1766400000), 401);
  await rejects(() => verifySignature(secret, "t=abc,v1=xyz", body, 1766400000), 401);
});

test("signature header parsing is strict", () => {
  assert.deepEqual(parseSignature(`t=5,v1=${"0".repeat(64)}`), { t: 5, v1: "0".repeat(64) });
  assert.throws(() => parseSignature(`t=5,v1=${"0".repeat(63)}`), PublishError);
  assert.throws(() => parseSignature(""), PublishError);
});

test("constant-time compare handles unequal lengths", () => {
  assert.equal(timingSafeEqual("abc", "abc"), true);
  assert.equal(timingSafeEqual("abc", "abd"), false);
  assert.equal(timingSafeEqual("abc", "ab"), false);
});

test("delivery bodies need a JSON object and a valid delivery id", () => {
  assert.equal(parseDelivery(body).delivery, "delivery-0001");
  assert.throws(() => parseDelivery("not json"), PublishError);
  assert.throws(() => parseDelivery("[1,2]"), PublishError);
  assert.throws(() => parseDelivery(JSON.stringify({ delivery_id: "short" })), PublishError);
  assert.throws(() => parseDelivery(JSON.stringify({ delivery_id: "has space in id" })), PublishError);
});

test("WebSub content must carry a sha256 signature from our secret", async () => {
  const feed = "<feed>new entry</feed>";
  const good = `sha256=${await hmacHex(secret, feed)}`;
  await verifyHubSignature(secret, good, feed);
  await rejects(() => verifyHubSignature(secret, good, feed + "x"), 403);
  await rejects(() => verifyHubSignature(secret, `sha1=${"0".repeat(40)}`, feed), 403);
  await rejects(() => verifyHubSignature(secret, null, feed), 403);
});

test("oversized bodies are refused, not truncated", async () => {
  const big = new Request("https://x.invalid", { method: "POST", body: "x".repeat(2000) });
  await rejects(() => readLimited(big, 1000), 413);
  const declared = new Request("https://x.invalid", { method: "POST", body: "ok", headers: { "content-length": "99999" } });
  await rejects(() => readLimited(declared, 1000), 413);
  const fine = new Request("https://x.invalid", { method: "POST", body: "hello" });
  assert.equal(await readLimited(fine, 1000), "hello");
});
