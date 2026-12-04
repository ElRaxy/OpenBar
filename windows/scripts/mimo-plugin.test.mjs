// MiMo Code's plugin (#322): its envelope, its questions held for the island
// and answered through MiMo's own routes, and the race with MiMo's dialog.
import { EventEmitter } from "node:events";
import { readFileSync } from "node:fs";
import { beforeEach, expect, it, vi } from "vitest";

const { sent, sockets } = vi.hoisted(() => ({ sent: [], sockets: [] }));
vi.mock("node:net", () => ({
  connect() {
    const socket = new EventEmitter();
    socket.destroyed = false;
    socket.write = (data) => {
      const payload = JSON.parse(data);
      sent.push(payload);
      sockets.push({ socket, event: payload.event });
      // Listen, permissions and questions wait for the test's answer; the rest close at once.
      if (!["listen", "permission", "ask"].includes(payload.event.kind)) queueMicrotask(() => socket.emit("close"));
    };
    socket.end = socket.write;
    socket.setTimeout = () => socket;
    socket.destroy = () => {
      socket.destroyed = true;
      socket.emit("close");
    };
    queueMicrotask(() => socket.emit("connect"));
    return socket;
  },
}));

import { OpenbarIsland } from "../src-tauri/src/sessions/mimo-plugin.js";

beforeEach(() => {
  sent.length = 0;
  sockets.length = 0;
});

const answer = (kind, reply) => {
  const { socket } = sockets.findLast((s) => s.event.kind === kind);
  socket.emit("data", JSON.stringify(reply));
  socket.emit("close");
};

const question = {
  type: "question.asked",
  properties: {
    id: "que_1",
    sessionID: "ses_1",
    questions: [
      {
        question: "Which color?",
        header: "Color",
        multiple: false,
        options: [
          { label: "Red", description: "warm" },
          { label: "Blue", description: "cool" },
        ],
      },
      { question: "Which sizes?", header: "Size", multiple: true, options: [{ label: "S" }, { label: "L" }] },
    ],
  },
};

it("names itself MiMo Code in every envelope", async () => {
  const plugin = await OpenbarIsland({ client: {}, directory: "/fixture" });
  await plugin.event({ event: { type: "session.created", properties: { info: { id: "ses_1" } } } });
  await vi.waitFor(() => expect(sent.some((p) => p.event.kind === "created")).toBe(true));
  expect(sent.every((p) => p.openbar === "mimo")).toBe(true);
});

it("holds a question for the island and answers it through MiMo's question route", async () => {
  const post = vi.fn(async () => ({}));
  const plugin = await OpenbarIsland({ client: { _client: { post } }, directory: "/fixture" });
  await plugin.event({ event: question });
  await vi.waitFor(() => expect(sockets.some((s) => s.event.kind === "ask")).toBe(true));
  const ask = sent.find((p) => p.event.kind === "ask").event;
  expect(ask).toMatchObject({ session: "ses_1", id: "que_1" });
  expect(ask.questions[0]).toEqual({
    question: "Which color?",
    header: "Color",
    multiSelect: false,
    options: [
      { label: "Red", description: "warm" },
      { label: "Blue", description: "cool" },
    ],
  });
  expect(ask.questions[1].multiSelect).toBe(true);
  answer("ask", { answers: { "Which color?": ["Blue"], "Which sizes?": ["S", "L"] } });
  await vi.waitFor(() => expect(post).toHaveBeenCalledTimes(1));
  expect(post.mock.calls[0][0]).toMatchObject({
    url: "/question/{requestID}/reply",
    path: { requestID: "que_1" },
    body: { answers: [["Blue"], ["S", "L"]] },
  });
});

it("dismisses a question the island skipped", async () => {
  const post = vi.fn(async () => ({}));
  const plugin = await OpenbarIsland({ client: { _client: { post } }, directory: "/fixture" });
  await plugin.event({ event: question });
  await vi.waitFor(() => expect(sockets.some((s) => s.event.kind === "ask")).toBe(true));
  answer("ask", { reply: "reject" });
  await vi.waitFor(() => expect(post).toHaveBeenCalledTimes(1));
  expect(post.mock.calls[0][0]).toMatchObject({ url: "/question/{requestID}/reject", path: { requestID: "que_1" } });
});

it("lets go of the island's card when MiMo's own dialog answers first", async () => {
  const post = vi.fn(async () => ({}));
  const plugin = await OpenbarIsland({ client: { _client: { post } }, directory: "/fixture" });
  await plugin.event({ event: question });
  await vi.waitFor(() => expect(sockets.some((s) => s.event.kind === "ask")).toBe(true));
  const held = sockets.find((s) => s.event.kind === "ask").socket;
  await plugin.event({
    event: { type: "question.replied", properties: { sessionID: "ses_1", requestID: "que_1", answers: [["Red"]] } },
  });
  expect(held.destroyed).toBe(true);
  await vi.waitFor(() => expect(sent.some((p) => p.event.kind === "permissionReplied")).toBe(true));
  expect(sent.find((p) => p.event.kind === "permissionReplied").event).toMatchObject({ session: "ses_1", id: "que_1" });
  await new Promise((resolve) => setTimeout(resolve, 10));
  expect(post).not.toHaveBeenCalled();
});

it("answers a permission as OpenCode's plugin does", async () => {
  const respond = vi.fn(async () => ({}));
  const plugin = await OpenbarIsland({
    client: { postSessionIdPermissionsPermissionId: respond },
    directory: "/fixture",
  });
  await plugin.event({
    event: {
      type: "permission.asked",
      properties: { sessionID: "ses_1", id: "per_1", permission: "bash", metadata: { command: "rm -rf build" } },
    },
  });
  await vi.waitFor(() => expect(sockets.some((s) => s.event.kind === "permission")).toBe(true));
  answer("permission", { reply: "always" });
  await vi.waitFor(() => expect(respond).toHaveBeenCalledTimes(1));
  expect(respond.mock.calls[0][0]).toEqual({
    path: { id: "ses_1", permissionID: "per_1" },
    body: { response: "always" },
  });
});

it("macOS embeds exactly the same tested MiMo plugin", () => {
  const windows = readFileSync(new URL("../src-tauri/src/sessions/mimo-plugin.js", import.meta.url), "utf8").replaceAll(
    "\r\n",
    "\n",
  );
  const mac = readFileSync(
    new URL("../../Sources/Openbar/Services/ClaudeSessions/AgentMiMo.swift", import.meta.url),
    "utf8",
  ).replaceAll("\r\n", "\n");
  expect(mac).toContain(windows.trimEnd());
});

it("tells a title MiMo made, not its stand-in", async () => {
  const plugin = await OpenbarIsland({ client: {}, directory: "/fixture" });
  const update = (title, titleSource) =>
    plugin.event({ event: { type: "session.updated", properties: { info: { id: "ses_1", title, titleSource } } } });
  await update("Untitled", "fallback");
  await update("run the tests", "fallback");
  await update("Run the test suite", "generated");
  await vi.waitFor(() => expect(sent.some((p) => p.event.kind === "title")).toBe(true));
  expect(sent.filter((p) => p.event.kind === "title").map((p) => p.event.title)).toEqual(["Run the test suite"]);
});

it("asks again what still waits once the island is back", async () => {
  vi.useFakeTimers();
  try {
    const respond = vi.fn(async () => ({}));
    const plugin = await OpenbarIsland({ client: { postSessionIdPermissionsPermissionId: respond }, directory: "/f" });
    await plugin.event({
      event: {
        type: "permission.asked",
        properties: { sessionID: "ses_1", id: "per_9", permission: "bash", patterns: ["make"] },
      },
    });
    await vi.waitFor(() => expect(sockets.filter((s) => s.event.kind === "permission")).toHaveLength(1));
    // The island quits: both its connections close with nothing said.
    for (const { socket, event } of [...sockets])
      if (event.kind === "permission" || event.kind === "listen") socket.emit("close");
    await vi.advanceTimersByTimeAsync(5000);
    await vi.waitFor(() => expect(sockets.filter((s) => s.event.kind === "permission")).toHaveLength(2));
    answer("permission", { reply: "once" });
    await vi.waitFor(() => expect(respond).toHaveBeenCalledTimes(1));
    expect(respond.mock.calls[0][0].body).toEqual({ response: "once" });
  } finally {
    vi.useRealTimers();
  }
});

const toolPart = (status) => ({
  type: "message.part.updated",
  properties: {
    sessionID: "ses_1",
    part: {
      type: "tool",
      callID: "call_7",
      tool: "bash",
      state: { status, input: { command: "cd app && rm -rf build" } },
    },
  },
});
const bashAsk = {
  type: "permission.asked",
  properties: {
    sessionID: "ses_1",
    id: "per_7",
    permission: "bash",
    patterns: ["cd app", "rm -rf build"],
    metadata: {},
    tool: { messageID: "msg_1", callID: "call_7" },
  },
};

it("gives a shell request its whole command, which MiMo keeps in the call", async () => {
  const plugin = await OpenbarIsland({ client: {}, directory: "/f" });
  await plugin.event({ event: toolPart("running") });
  await plugin.event({ event: bashAsk });
  await vi.waitFor(() => expect(sent.some((p) => p.event.kind === "permission")).toBe(true));
  const asked = sent.find((p) => p.event.kind === "permission").event;
  expect(asked.metadata.command).toBe("cd app && rm -rf build");
  expect(asked.metadata.commandComplete).toBe(true);
});

it("asks again with the whole command when the call is heard after the request", async () => {
  const plugin = await OpenbarIsland({ client: {}, directory: "/f" });
  await plugin.event({ event: bashAsk });
  await vi.waitFor(() => expect(sent.filter((p) => p.event.kind === "permission")).toHaveLength(1));
  expect(sent.find((p) => p.event.kind === "permission").event.metadata.commandComplete).toBe(false);
  await plugin.event({ event: toolPart("running") });
  await vi.waitFor(() => expect(sent.filter((p) => p.event.kind === "permission")).toHaveLength(2));
  const again = sent.filter((p) => p.event.kind === "permission")[1].event;
  expect(again.metadata.command).toBe("cd app && rm -rf build");
  expect(again.metadata.commandComplete).toBe(true);
});
