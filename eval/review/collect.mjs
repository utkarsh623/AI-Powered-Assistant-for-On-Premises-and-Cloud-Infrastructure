import { createRequire } from "node:module";
const { createClient } = createRequire(
  new URL("../../server/package.json", import.meta.url),
)("@supabase/supabase-js");
if (!process.argv.includes("--live"))
  throw Error(
    "Use --live to run the 30 synthetic cases against the hosted service.",
  );
import { readFileSync, mkdirSync, writeFileSync, existsSync } from "node:fs";
import { randomUUID } from "node:crypto";
import { setTimeout as pause } from "node:timers/promises";
import assert from "node:assert/strict";
const questions = JSON.parse(
  readFileSync("../eval/questions/benchmark_30.json"),
).questions;
const dir = process.env.REVIEW_DIR || "../app/build/independent-review";
mkdirSync(dir, { recursive: true });
const {
  SUPABASE_URL: url,
  SUPABASE_SECRET_KEY: secret,
  SUPABASE_PUBLISHABLE_KEY: key,
} = process.env;
assert.equal(
  url,
  "https://gpxvvpdzplauknvnugbt.supabase.co",
  "Check the Auth project for this deployment",
);
const admin = createClient(url, secret, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const endpoint = "https://infraassist-api.onrender.com/api/v1/chat";
async function worker(index) {
  const client = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const email = "release-" + randomUUID() + "@example.com",
    password = randomUUID() + "Aa4!";
  const {
    data: { user },
    error,
  } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { name: "Release evaluation" },
  });
  if (error || !user) throw Error("Could not create isolated user");
  try {
    const sign = await client.auth.signInWithPassword({ email, password });
    const token = sign.data.session.access_token;
    for (const [i, q] of questions.entries()) {
      if (i % 2 !== index) continue;
      if (
        process.env.REVIEW_IDS &&
        !process.env.REVIEW_IDS.split(",").includes(q.id)
      )
        continue;
      const file = dir + "/" + q.id + ".json";
      if (existsSync(file)) continue;
      const start = Date.now();
      let row = {
        id: q.id,
        status: "error",
        time: new Date().toISOString(),
        sources: [],
      };
      try {
        const r = await fetch(endpoint, {
          method: "POST",
          headers: {
            Authorization: "Bearer " + token,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            question: q.questionText,
            productFilter: q.product || undefined,
            versionFilter: q.version || undefined,
          }),
          signal: AbortSignal.timeout(75000),
        });
        row.http = r.status;
        let part = "",
          events = [],
          first = null;
        for await (const chunk of r.body.pipeThrough(new TextDecoderStream())) {
          part += chunk;
          const lines = part.split("\n");
          part = lines.pop();
          for (const line of lines)
            if (line.startsWith("data:")) {
              const obj = JSON.parse(line.slice(5));
              if (obj.text && first === null) first = Date.now() - start;
              events.push(obj);
            }
        }
        const last = events.at(-1) ?? {};
        const citations = events.findLast((x) => x.citations)?.citations ?? [];
        row = {
          ...row,
          ms: Date.now() - start,
          first,
          model: last.model,
          attempts: last.attempts,
          verified: last.citationsVerified,
          status: last.status ?? "error",
          code: last.code,
          restarted: events.some((event) => event.restarting === true),
          errorMessage: last.message,
          answer: last.content ?? "",
          reused: last.reused,
        };
        for (const c of citations)
          row.sources.push({
            label: c.citationLabel,
            title: c.documentTitle,
            url: c.sourceUrl,
            id: c.chunkId,
          });
        if (row.sources.length) {
          const { data, error } = await client
            .from("chunks")
            .select("id,content")
            .in(
              "id",
              row.sources.map((s) => s.id),
            );
          if (error) throw Error("passage lookup");
          for (const s of row.sources)
            s.content = data.find((d) => d.id === s.id)?.content;
        }
      } catch (err) {
        row.captureError = err.name;
        row.ms ??= Date.now() - start;
      }
      writeFileSync(file, JSON.stringify(row, null, 2));
      console.log(
        q.id,
        row.status,
        row.model,
        row.attempts,
        row.ms,
        row.sources.length,
        row.captureError ?? "",
      );
      await pause(1200);
    }
  } finally {
    const removed = await admin.auth.admin.deleteUser(user.id);
    assert(!removed.error);
    assert.equal(
      (await admin.auth.admin.getUserById(user.id)).error?.status,
      404,
    );
    console.log("removed test account", index);
  }
}
const all = await Promise.allSettled([worker(0), worker(1)]);
if (all.some((x) => x.status === "rejected"))
  throw Error("Evaluation worker failed. Check counts and temporary accounts.");
