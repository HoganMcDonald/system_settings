// Tests for the OpenCode V2 plugin entry points and their small lib helpers,
// driven through a fake plugin context that records registered hooks and tools.
//
// Usage: bun test roles/agents/tests

import { afterAll, beforeAll, describe, expect, test } from "bun:test"
import { mkdirSync, mkdtempSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { objectSchema, s } from "../files/opencode/lib/json-schema.ts"
import { appendText } from "../files/opencode/lib/tool-content.ts"

type Hook = (event: any) => Promise<void> | void

function fakeContext(directory: string, parents: Record<string, string> = {}) {
  const hooks: Record<string, Hook> = {}
  const tools: any[] = []
  const registration = { dispose: async () => {} }
  const ctx = {
    location: { directory },
    session: {
      get: async ({ sessionID }: { sessionID: string }) => ({ parentID: parents[sessionID], location: { directory } }),
      hook: async (name: string, cb: Hook) => ((hooks[`session.${name}`] = cb), registration),
    },
    tool: {
      hook: async (name: string, cb: Hook) => ((hooks[name] = cb), registration),
      transform: async (cb: (editor: any) => void) => (cb({ add: (t: any) => tools.push(t) }), registration),
    },
    event: {
      subscribe: ({ signal }: { signal: AbortSignal }) => ({
        async *[Symbol.asyncIterator]() {
          await new Promise((resolve) => signal.addEventListener("abort", resolve))
        },
      }),
    },
  }
  return { ctx: ctx as any, hooks, tools }
}

function sh(cwd: string, ...cmd: string[]) {
  const p = Bun.spawnSync(cmd, { cwd, stdout: "pipe", stderr: "pipe" })
  if (p.exitCode !== 0) throw new Error(`${cmd.join(" ")}: ${p.stderr.toString()}`)
}

describe("json-schema", () => {
  test("builds required and optional object properties", () => {
    const schema = objectSchema({
      op: s.enum(["a", "b"]),
      limit: s.number().int().min(1).optional().describe("page size"),
      ids: s.array(s.string()).min(1).max(10),
    })
    expect(schema).toEqual({
      type: "object",
      properties: {
        op: { type: "string", enum: ["a", "b"] },
        limit: { type: "integer", minimum: 1, description: "page size" },
        ids: { type: "array", items: { type: "string" }, minItems: 1, maxItems: 10 },
      },
      required: ["op", "ids"],
      additionalProperties: false,
    })
  })

  test("nested objects carry their own required list", () => {
    const schema: any = objectSchema({ source: s.object({ key: s.string(), note: s.string().optional() }) })
    expect(schema.properties.source.required).toEqual(["key"])
    expect(objectSchema({ only: s.boolean().optional() }).required).toBeUndefined()
  })
})

describe("appendText", () => {
  test("handles string, list, and empty content", () => {
    expect(appendText("out", "[stack] x")).toEqual([
      { type: "text", text: "out" },
      { type: "text", text: "\n\n[stack] x" },
    ])
    expect(appendText([{ type: "text", text: "a" }], "b")).toEqual([
      { type: "text", text: "a" },
      { type: "text", text: "\n\nb" },
    ])
    expect(appendText(undefined, "b")).toEqual([{ type: "text", text: "b" }])
  })
})

describe("agent-state", () => {
  test("maps V2 events to tmux states", async () => {
    const { stateFor } = await import("../files/opencode/plugin/agent-state.ts")
    expect(stateFor({ type: "session.status", data: { status: { type: "busy" } } })).toBe("working")
    expect(stateFor({ type: "session.status", data: { status: { type: "idle" } } })).toBe("idle")
    expect(stateFor({ type: "permission.asked" })).toBe("waiting")
    expect(stateFor({ type: "form.created" })).toBe("waiting")
    expect(stateFor({ type: "form.cancelled" })).toBe("working")
    expect(stateFor({ type: "session.deleted" })).toBe("end")
    expect(stateFor({ type: "session.message.content.updated" })).toBeUndefined()
  })
})

describe("review-loop", () => {
  test("registers every tool with a JSON Schema object input", async () => {
    const mod = await import("../files/opencode/plugin/review-loop.ts")
    const { ctx, hooks, tools } = fakeContext(tmpdir())
    const cleanup = await mod.default.setup(ctx)
    const names = tools.map((t) => t.name).sort()
    expect(names).toEqual([
      "feedback_backfill",
      "feedback_capture",
      "feedback_mark_reviewed",
      "feedback_retire",
      "feedback_revise",
      "feedback_search",
      "feedback_show",
      "pr_context",
      "review_cleanup",
      "review_result",
      "review_start",
      "review_status",
      "review_submit",
    ])
    for (const t of tools) {
      expect(t.input.type).toBe("object")
      expect(typeof t.description).toBe("string")
    }
    expect(Object.keys(hooks).sort()).toEqual(["execute.after", "session.compaction", "session.context"])
    await cleanup?.()
  })
})

describe("stack-guard", () => {
  let home: string
  let repo: string
  let realHome: string | undefined

  beforeAll(() => {
    realHome = process.env.HOME
    home = mkdtempSync(join(tmpdir(), "stack-guard-home-"))
    mkdirSync(join(home, ".local/share/gh/extensions/gh-stack"), { recursive: true })
    repo = mkdtempSync(join(tmpdir(), "stack-guard-repo-"))
    sh(repo, "git", "init", "-q", "-b", "main")
    sh(repo, "git", "remote", "add", "origin", "git@github.com:me/repo.git")
    sh(repo, "git", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "init")
    // The extension directory is resolved from HOME when the module loads.
    process.env.HOME = home
  })

  afterAll(() => {
    process.env.HOME = realHome
    rmSync(home, { recursive: true, force: true })
    rmSync(repo, { recursive: true, force: true })
  })

  async function runShell(sessionID: string, command: string) {
    const mod = await import("../files/opencode/plugin/stack-guard.ts")
    const { ctx, hooks } = fakeContext(repo, { child: "root" })
    await mod.default.setup(ctx)
    const base = { tool: "shell", sessionID, id: `call-${Math.random()}`, input: { command } }
    await hooks["execute.before"]({ ...base })
    sh(repo, "sh", "-c", command)
    const after: any = { ...base, status: "completed", result: { content: "Switched to a new branch" } }
    await hooks["execute.after"](after)
    return after.result.content
  }

  test("appends a notice for a new unstacked branch", async () => {
    const content = await runShell("root", "git checkout -q -b feature-a")
    expect(Array.isArray(content)).toBe(true)
    expect(content.at(-1).text).toContain("[stack] New branch 'feature-a' is not in a stack")
  })

  test("stays quiet for subagents", async () => {
    expect(await runShell("child", "git checkout -q -b feature-b")).toBe("Switched to a new branch")
  })
})
