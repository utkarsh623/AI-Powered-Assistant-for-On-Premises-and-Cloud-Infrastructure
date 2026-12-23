// Exercise the compiled responder locally. No provider, network or database calls.
import { GroundedChatResponder } from "../../server/dist/services/groundedChat.js";
import { GeminiAnswerProvider } from "../../server/dist/rag/llm.js";
import { setTimeout as delay } from "node:timers/promises";
import assert from "node:assert/strict";
const seen = new Map();
const client = {
  models: {
    async *generateContentStream({ contents }) {
      const id = contents.match(/case-(\d+)/)[1];
      const count = (seen.get(id) ?? 0) + 1;
      seen.set(id, count);
      await delay((Number(id) % 6) + 1);
      if (count === 1 && Number(id) % 4 === 0) {
        if (Number(id) % 8 === 0) yield { text: "discard this draft" };
        throw Object.assign(Error("high demand"), { status: 503 });
      }
      yield {
        text: "Check DNS for case-" + id + " [S1].",
        candidates: [{ finishReason: "STOP" }],
      };
    },
  },
};
const env = {
  GEMINI_CHAT_MODEL: "primary",
  RETRIEVAL_TOP_K: 8,
  MIN_EVIDENCE_SCORE: 0.35,
};
const responder = new GroundedChatResponder({
  env,
  answerProvider: new GeminiAnswerProvider(env, {
    client,
    fallbackModel: "backup",
  }),
  retriever: {
    async retrieve({ query }) {
      const id = query.match(/case-(\d+)/)[1];
      return {
        evidenceScore: 0.8,
        versionWarnings: [],
        chunks: [
          {
            chunkId: "chunk-" + id,
            documentId: "doc-" + id,
            documentTitle: "DNS checks",
            sourceUrl: null,
            product: "Windows Server",
            version: "2022",
            docType: "html",
            retrievedAt: "2026-12-01T00:00:00Z",
            headingPath: "DNS",
            content: "Check DNS for case-" + id + ".",
            rrfScore: 0.04,
          },
        ],
      };
    },
  },
});
async function run(id) {
  const userId = "operator-" + id;
  const conversationId = "chat-" + id;
  const saved = [],
    events = [];
  await responder.streamAnswer({
    userId,
    conversationId,
    userMessageId: "message-" + id,
    userClient: {
      async rpc(name, p) {
        assert.equal(name, "save_chat_answer");
        saved.push(p);
        return { data: "reply-" + id, error: null };
      },
    },
    question:
      "How do I troubleshoot DNS resolution timeouts on Windows Server 2022 for case-" +
      id +
      "?",
    mode: "rag",
    newConversation: true,
    history: [],
    signal: new AbortController().signal,
    emitEvent: (event, payload) => events.push({ event, ...payload }),
  });
  const result = events.at(-1);
  assert.equal(result.event, "done");
  assert.equal(result.model, id % 8 === 4 ? "backup" : "primary");
  assert.equal(result.attempts, id % 4 === 0 ? 2 : 1);
  assert.equal(result.content, "Check DNS for case-" + id + " [S1].");
  assert.equal(result.citations[0].chunkId, "chunk-" + id);
  assert.equal(events.filter((x) => x.restarting).length, id % 8 === 0 ? 1 : 0);
  assert.equal(saved.length, 1);
  assert.equal(saved[0].p_content, result.content);
  assert.equal(saved[0].p_conversation_id, conversationId);
  assert.equal(saved[0].p_model, result.model);
  responder.forgetRecentAnswer(userId);
}
await Promise.all(Array.from({ length: 40 }, (_, i) => run(i)));
console.log(
  "Passed 40 concurrent local streams including 5 pre-token overloads and 5 interrupted drafts.",
);
