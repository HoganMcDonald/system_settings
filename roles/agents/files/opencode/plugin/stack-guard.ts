// stack-guard - keep GitHub stacked pull requests (gh stack) in sync.
//
// After a bash call that runs git, append a `[stack]` notice to the tool
// output when the stack needs attention:
// - history changed on a branch with descendants: restack (and push when the
//   stack has pull requests)
// - `git push` of a stacked branch: use `gh stack push` instead
// - a new branch that is not in a stack: register it
//
// It only nudges; the agent runs the commands (see the stacked-prs skill). It
// stays quiet for subagents, outside GitHub repositories, and when the gh-stack
// extension is not installed. Detection logic lives in lib/stack-guard-core.ts.

import type { Plugin } from "@opencode-ai/plugin"
import { existsSync, readFileSync } from "node:fs"
import { isAbsolute, join, resolve } from "node:path"
import * as core from "../lib/stack-guard-core.ts"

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

export default (async ({ directory }) => {
  const parents = new Map<string, string | null>()
  // Branch checked out before each bash call, keyed by callID then directory.
  const before = new Map<string, Map<string, string>>()

  const opDir = (workdir: string, op: core.GitOp) => (op.dir ? resolve(workdir, op.dir) : workdir)

  return {
    event: async ({ event }) => {
      const e = event as any
      if (e.type === "session.created" || e.type === "session.updated") {
        const info = e.properties?.info
        if (info?.id) parents.set(info.id, info.parentID ?? null)
      }
    },

    "tool.execute.before": async (input, output) => {
      if (input.tool !== "bash" || !existsSync(EXTENSION_DIR)) return
      const command: string = output.args?.command ?? ""
      if (!command.includes("git")) return
      const ops = core.parseGitOps(command)
      if (!ops.some((op) => op.kind === "branch-create")) return
      const workdir = output.args?.workdir || directory
      const branches = new Map<string, string>()
      for (const op of ops) {
        const dir = opDir(workdir, op)
        const cur = git(dir, "branch", "--show-current")
        if (cur) branches.set(dir, cur)
      }
      before.set(input.callID, branches)
    },

    "tool.execute.after": async (input, output) => {
      if (input.tool !== "bash") return
      const prior = before.get(input.callID)
      before.delete(input.callID)
      if (!existsSync(EXTENSION_DIR)) return
      if ((parents.get(input.sessionID) ?? null) !== null) return

      const args = (input as any).args ?? {}
      const command: string = args.command ?? ""
      if (!command.includes("git")) return
      const ops = core.parseGitOps(command)
      if (!ops.length) return

      const workdir = args.workdir || directory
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

      if (notices.size) output.output = `${output.output ?? ""}\n\n${[...notices].join("\n")}`
    },
  }
}) satisfies Plugin
