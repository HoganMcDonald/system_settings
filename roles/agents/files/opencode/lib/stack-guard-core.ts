// Pure logic for the stack-guard plugin: find git commands in a bash command
// line that leave a GitHub stack (gh stack) stale, and word the notice the
// agent sees appended to the tool output.
//
// Detection is textual on purpose. It runs after every bash call, so it must
// be cheap, and it only decides whether to look at the stack. Stack state comes
// from the gh-stack tracking file (`$(git rev-parse --git-common-dir)/gh-stack`)
// rather than `gh stack view --json`, which only describes the current
// checkout's stack and spawns a network-capable CLI.

// "switch" never produces a notice; it tracks which branch a later
// branch-create in the same command line was cut from.
export type GitOpKind = "history" | "push" | "branch-create" | "switch"

export type GitOp = {
  kind: GitOpKind
  sub: string
  // Directory from `git -C <dir>`, relative to the command's workdir.
  dir?: string
  // New branch name and explicit start point for branch-create.
  branch?: string
  start?: string
}

export type StackView = {
  trunk: string
  currentBranch: string
  branches: { name: string; isMerged?: boolean; pr?: { number?: number; state?: string } | null }[]
}

type StackFile = {
  stacks?: {
    trunk?: { branch?: string }
    branches?: { branch: string; pullRequest?: { number?: number; merged?: boolean } | null }[]
  }[]
}

// Returns the stack containing `branch`, shaped like `gh stack view --json`.
export function stackFor(file: StackFile | null | undefined, branch: string | undefined): StackView | null {
  if (!file?.stacks || !branch) return null
  for (const stack of file.stacks) {
    const branches = stack.branches ?? []
    if (!branches.some((b) => b.branch === branch)) continue
    return {
      trunk: stack.trunk?.branch ?? "main",
      currentBranch: branch,
      branches: branches.map((b) => ({
        name: b.branch,
        isMerged: !!b.pullRequest?.merged,
        pr: b.pullRequest?.number != null ? { number: b.pullRequest.number, state: b.pullRequest.merged ? "MERGED" : "OPEN" } : null,
      })),
    }
  }
  return null
}

export function isStacked(file: StackFile | null | undefined, branch: string): boolean {
  return stackFor(file, branch) !== null
}

const HISTORY = new Set(["commit", "rebase", "cherry-pick", "merge", "pull", "reset", "revert", "am"])

// Global git options that consume the following token.
const GLOBAL_WITH_VALUE = new Set(["-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path", "--config-env"])

// Flags of history commands that leave no new history behind.
const NO_OP_FLAGS: Record<string, string[]> = {
  rebase: ["--abort", "--quit", "--edit-todo", "--show-current-patch"],
  "cherry-pick": ["--abort", "--quit"],
  merge: ["--abort", "--quit"],
  revert: ["--abort", "--quit"],
  am: ["--abort", "--quit", "--show-current-patch"],
  commit: ["--dry-run"],
  pull: ["--dry-run"],
}

export function tokenize(segment: string): string[] {
  const tokens: string[] = []
  let cur = ""
  let quote: string | null = null
  let has = false
  for (let i = 0; i < segment.length; i++) {
    const ch = segment[i]
    if (quote) {
      if (ch === quote) quote = null
      else if (ch === "\\" && quote === '"' && i + 1 < segment.length) cur += segment[++i]
      else cur += ch
      continue
    }
    if (ch === "'" || ch === '"') {
      quote = ch
      has = true
    } else if (ch === "\\" && i + 1 < segment.length) {
      cur += segment[++i]
      has = true
    } else if (/\s/.test(ch)) {
      if (has) tokens.push(cur)
      cur = ""
      has = false
    } else {
      cur += ch
      has = true
    }
  }
  if (has) tokens.push(cur)
  return tokens
}

// Splits on shell control operators outside quotes.
export function splitSegments(command: string): string[] {
  const out: string[] = []
  let cur = ""
  let quote: string | null = null
  for (let i = 0; i < command.length; i++) {
    const ch = command[i]
    if (quote) {
      if (ch === quote) quote = null
      else if (ch === "\\" && quote === '"') cur += command[i++] ?? ""
      cur += ch
      continue
    }
    if (ch === "'" || ch === '"') {
      quote = ch
      cur += ch
    } else if (ch === "\\") {
      cur += ch + (command[++i] ?? "")
    } else if (ch === ";" || ch === "\n" || ch === "|" || ch === "&" || ch === "(" || ch === ")") {
      out.push(cur)
      cur = ""
    } else {
      cur += ch
    }
  }
  out.push(cur)
  return out.map((s) => s.trim()).filter(Boolean)
}

function classify(sub: string, args: string[]): Omit<GitOp, "dir"> | null {
  if (HISTORY.has(sub)) {
    if ((NO_OP_FLAGS[sub] ?? []).some((f) => args.includes(f))) return null
    if (sub === "reset" && args.some((a) => a === "--" || a === "-p" || a === "--patch")) return null
    return { kind: "history", sub }
  }
  if (sub === "push") {
    if (args.some((a) => a === "--delete" || a === "-d" || a === "--tags" || a === "--dry-run" || a === "-n")) return null
    return { kind: "push", sub }
  }
  if (sub === "checkout" || sub === "switch") {
    const flags = sub === "checkout" ? ["-b", "-B"] : ["-c", "-C", "--create", "--force-create"]
    const i = args.findIndex((a) => flags.includes(a))
    if (i < 0) {
      // May also be a path (`git checkout file.ts`); callers check the ref exists.
      const positional = args.filter((a) => !a.startsWith("-"))
      if (args.includes("--") || positional.length !== 1) return null
      return { kind: "switch", sub, branch: positional[0] }
    }
    if (!args[i + 1]) return null
    const start = args.slice(i + 2).find((a) => !a.startsWith("-") && a !== "--")
    return { kind: "branch-create", sub, branch: args[i + 1], ...(start ? { start } : {}) }
  }
  if (sub === "branch") {
    const positional = args.filter((a) => !a.startsWith("-"))
    const listing = args.some((a) => /^(-d|-D|--delete|-m|-M|--move|-c|-C|--copy|-l|--list|-a|--all|-r|--remotes|--show-current|-u|--set-upstream-to|--unset-upstream|--edit-description|--contains|--merged|--no-merged|--points-at|-v|-vv|--verbose)$/.test(a) || a.startsWith("--set-upstream-to=") || a.startsWith("--format"))
    if (listing || positional.length === 0) return null
    return { kind: "branch-create", sub, branch: positional[0], ...(positional[1] ? { start: positional[1] } : {}) }
  }
  if (sub === "worktree") {
    if (args[0] !== "add") return null
    const i = args.findIndex((a) => a === "-b" || a === "-B")
    if (i < 0 || !args[i + 1]) return null
    // Positionals after the branch name: <path> [<commit-ish>].
    const rest = args.slice(i + 2).filter((a) => !a.startsWith("-"))
    const before = args.slice(1, i).filter((a) => !a.startsWith("-"))
    const positional = [...before, ...rest]
    return { kind: "branch-create", sub: "worktree add", branch: args[i + 1], ...(positional[1] ? { start: positional[1] } : {}) }
  }
  return null
}

export function parseGitOps(command: string): GitOp[] {
  const ops: GitOp[] = []
  for (const segment of splitSegments(command)) {
    const t = tokenize(segment)
    let i = 0
    while (i < t.length && /^[A-Za-z_][A-Za-z0-9_]*=/.test(t[i])) i++
    while (i < t.length && (t[i] === "command" || t[i] === "exec" || t[i] === "env" || t[i] === "time")) i++
    if (t[i] !== "git") continue
    i++
    let dir: string | undefined
    while (i < t.length && t[i].startsWith("-")) {
      const tok = t[i]
      if (GLOBAL_WITH_VALUE.has(tok)) {
        if (tok === "-C") dir = dir ? `${dir}/${t[i + 1]}` : t[i + 1]
        i += 2
      } else i++
    }
    const sub = t[i]
    if (!sub) continue
    const op = classify(sub, t.slice(i + 1))
    if (op) ops.push(dir ? { ...op, dir } : op)
  }
  return ops
}

export function activeDescendants(view: StackView, branch = view.currentBranch): string[] {
  const i = view.branches.findIndex((b) => b.name === branch)
  if (i < 0) return []
  return view.branches.slice(i + 1).filter((b) => !b.isMerged).map((b) => b.name)
}

export function hasOpenPr(view: StackView): boolean {
  return view.branches.some((b) => !b.isMerged && b.pr?.number != null && (b.pr.state ?? "OPEN").toUpperCase() === "OPEN")
}

const PREFIX = "[stack]"

export function historyNotice(view: StackView): string | null {
  const desc = activeDescendants(view)
  if (!desc.length) return null
  const push = hasOpenPr(view)
    ? " Then run `gh stack push`, since the stack has open pull requests."
    : " The stack has no pull requests yet, so keep it local."
  return `${PREFIX} '${view.currentBranch}' changed and has descendants (${desc.join(" -> ")}). Before finishing, run \`gh stack rebase --upstack\` from its worktree (on conflict: resolve and \`--continue\`, or \`--abort\` and report).${push} See the stacked-prs skill.`
}

export function pushNotice(view: StackView): string {
  return `${PREFIX} '${view.currentBranch}' is in a stack. Push stacked branches with \`gh stack push\` (all branches, --force-with-lease) or open pull requests with \`gh stack submit --auto\`, not \`git push\`. See the stacked-prs skill.`
}

// `from` is the branch the new one was cut from; `fromView` is its stack.
export function branchNotice(branch: string, from: string | undefined, fromView: StackView | null, trunk: string): string {
  const tail = " gh stack checks out the adopted branch unless another worktree already holds it. See the stacked-prs skill."
  if (!from || from === trunk) {
    return `${PREFIX} New branch '${branch}' is not in a stack. Register it with \`gh stack init --base ${trunk} ${branch}\` if it will become a pull request.${tail}`
  }
  if (fromView && fromView.branches.at(-1)?.name === from) {
    return `${PREFIX} New branch '${branch}' was cut from '${from}', the top of its stack, but is not stacked. Register it with \`gh stack add ${branch}\`, run from a checkout of '${from}'.${tail}`
  }
  if (fromView) {
    return `${PREFIX} New branch '${branch}' was cut from '${from}', which is in the middle of its stack. Stacks are linear, so ask the user where '${branch}' belongs before registering it.`
  }
  return `${PREFIX} New branch '${branch}' was cut from '${from}', which is not stacked. Register both with \`gh stack init --base ${trunk} ${from} ${branch}\` if '${branch}' builds on '${from}'.${tail}`
}
