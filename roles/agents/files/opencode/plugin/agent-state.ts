// agent-state - mirror OpenCode session state into the tmux status line.

import type { Plugin } from "@opencode/plugin"

type State = "idle" | "working" | "waiting" | "end"

const stateScript = `${process.env.HOME}/.config/zsh/bin/opencode-session-state`

export function stateFor(event: { type: string; data?: any }): State | undefined {
  switch (event.type) {
    case "session.status":
      return event.data?.status?.type === "idle" ? "idle" : "working"
    case "session.created":
    case "session.idle":
      return "idle"
    case "permission.asked":
    case "form.created":
      return "waiting"
    case "permission.replied":
    case "form.replied":
    case "form.cancelled":
      return "working"
    case "session.deleted":
      return "end"
  }
}

async function update(state: State) {
  if (!process.env.TMUX) return
  const child = Bun.spawn([stateScript, state], { stdout: "ignore", stderr: "ignore" })
  await child.exited
}

export default {
  id: "agent-state",
  setup(ctx) {
    const abort = new AbortController()
    void (async () => {
      const types = [
        "session.status",
        "session.created",
        "session.idle",
        "session.deleted",
        "permission.asked",
        "permission.replied",
        "form.created",
        "form.replied",
        "form.cancelled",
      ] as const
      for await (const event of ctx.event.subscribe({ types, signal: abort.signal })) {
        const state = stateFor(event as { type: string; data?: unknown })
        if (state) await update(state)
      }
    })().catch((error) => {
      if (!abort.signal.aborted) console.error("[agent-state]", error)
    })
    return () => abort.abort()
  },
} satisfies Plugin.Plugin
