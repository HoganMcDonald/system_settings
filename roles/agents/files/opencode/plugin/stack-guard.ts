// stack-guard - keep GitHub stacked pull requests (gh stack) in sync.
//
// After a shell call that runs git, append a `[stack]` notice to the tool
// output when the stack needs attention:
// - history changed on a branch with descendants: restack (and push when the
//   stack has pull requests)
// - `git push` of a stacked branch: use `gh stack push` instead
// - a new branch that is not in a stack: register it
//
// It only nudges; the agent runs the commands (see the stacked-prs skill). It
// stays quiet for subagents, outside GitHub repositories, and when the gh-stack
// extension is not installed. Detection logic lives in lib/stack-guard-core.ts.

import type { Plugin } from "@opencode/plugin"
import { existsSync, readFileSync } from "node:fs"
import { isAbsolute, join, resolve } from "node:path"
import * as core from "../lib/stack-guard-core.ts"
import { appendText } from "../lib/tool-content.ts"

const EXTENSION_DIR = `${process.env.HOME}/.local/share/gh/extensions/gh-stack`

function git(dir: string, ...args: string[]): string | null {
  try {
    const p = Bun.spawnSync(["git", "-C", dir, ...args], { stdout: "pipe", stderr: "ignore" })
    return p.exitCode === 0 ? p.stdout.toString().trim() : null
  } catch {
    return null
  }
}

function readStackFile(dir: string): any | null {
  const common = git(dir, "rev-parse", "--git-common-dir")
  if (!common) return null
  const file = join(isAbsolute(common) ? common : resolve(dir, common), "gh-stack")
  if (!existsSync(file)) return null
  try {
    return JSON.parse(readFileSync(file, "utf8"))
  } catch {
    return null
  }
}

function trunkOf(dir: string): string {
  const head = git(dir, "symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD")
  return head?.replace(/^origin\//, "") || "main"
}

type ShellInput = { command?: string; workdir?: string }

export default {
  id: "stack-guard",
  async setup(ctx) {
    // Per session: whether it is a subagent, and the directory it runs in.
    const sessions = new Map<string, { subagent: boolean; directory: string }>()
    // Branch checked out before each shell call, keyed by call ID then directory.
    const before = new Map<string, Map<string, string>>()

    const sessionInfo = async (sessionID: string) => {
      const cached = sessions.get(sessionID)
      if (cached) return cached
      try {
        const info = await ctx.session.get({ sessionID: sessionID as any })
        const entry = { subagent: info.parentID !== undefined, directory: info.location.directory }
        sessions.set(sessionID, entry)
        return entry
      } catch {
        return { subagent: false, directory: ctx.location.directory }
      }
    }

    const opDir = (workdir: string, op: core.GitOp) => (op.dir ? resolve(workdir, op.dir) : workdir)

    const beforeHook = await ctx.tool.hook("execute.before", async (e) => {
      if (e.tool !== "shell" || !existsSync(EXTENSION_DIR)) return
      const input = (e.input ?? {}) as ShellInput
      const command = input.command ?? ""
      if (!command.includes("git")) return
      const ops = core.parseGitOps(command)
      if (!ops.some((op) => op.kind === "branch-create")) return
      const workdir = input.workdir || (await sessionInfo(e.sessionID)).directory
      const branches = new Map<string, string>()
      for (const op of ops) {
        const dir = opDir(workdir, op)
        const cur = git(dir, "branch", "--show-current")
        if (cur) branches.set(dir, cur)
      }
      before.set(e.id, branches)
    })

    const afterHook = await ctx.tool.hook("execute.after", async (e) => {
      if (e.tool !== "shell") return
      const prior = before.get(e.id)
      before.delete(e.id)
      if (e.status !== "completed" || !existsSync(EXTENSION_DIR)) return

      const input = (e.input ?? {}) as ShellInput
      const command = input.command ?? ""
      if (!command.includes("git")) return
      const ops = core.parseGitOps(command)
      if (!ops.length) return
      const session = await sessionInfo(e.sessionID)
      if (session.subagent) return

      const workdir = input.workdir || session.directory
      const notices = new Set<string>()
      // Branch each directory is on at this point in the command line.
      const current = new Map(prior ?? [])
      const isBranch = (dir: string, name: string) =>
        git(dir, "show-ref", "--verify", "--quiet", `refs/heads/${name}`) !== null

      for (const op of ops) {
        const dir = opDir(workdir, op)
        if (op.kind === "switch") {
          if (isBranch(dir, op.branch!)) current.set(dir, op.branch!)
          continue
        }
        if (!/github\.com/.test(git(dir, "remote", "get-url", "origin") ?? "")) continue
        const file = readStackFile(dir)

        if (op.kind === "history" || op.kind === "push") {
          const view = core.stackFor(file, git(dir, "branch", "--show-current") ?? undefined)
          if (!view) continue
          const notice = op.kind === "history" ? core.historyNotice(view) : core.pushNotice(view)
          if (notice) notices.add(notice)
          continue
        }

        const branch = op.branch!
        const from = op.start ? (isBranch(dir, op.start) ? op.start : undefined) : current.get(dir)
        if (op.sub === "checkout" || op.sub === "switch") current.set(dir, branch)
        if (!isBranch(dir, branch) || core.isStacked(file, branch)) continue
        const fromView = core.stackFor(file, from)
        notices.add(core.branchNotice(branch, from, fromView, fromView?.trunk ?? trunkOf(dir)))
      }

      if (notices.size) e.result = { ...e.result, content: appendText(e.result.content as any, [...notices].join("\n")) as any }
    })

    return async () => {
      await Promise.all([beforeHook.dispose(), afterHook.dispose()])
    }
  },
} satisfies Plugin.Plugin
