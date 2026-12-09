// Tests for lib/stack-guard-core.ts
//
// Usage: bun test roles/agents/tests

import { describe, expect, test } from "bun:test"
import * as core from "../files/opencode/lib/stack-guard-core.ts"

const kinds = (cmd: string) => core.parseGitOps(cmd).map((o) => `${o.kind}:${o.sub}`)

describe("parseGitOps", () => {
  test("history commands", () => {
    for (const sub of ["commit -m x", "commit --amend --no-edit", "rebase -i HEAD~2", "rebase --continue", "cherry-pick abc", "merge main", "pull --rebase", "reset --hard HEAD~1", "revert abc", "am p.patch"]) {
      expect(kinds(`git ${sub}`)).toEqual([`history:${sub.split(" ")[0]}`])
    }
  })

  test("commands that leave no new history are ignored", () => {
    for (const cmd of ["git rebase --abort", "git merge --abort", "git cherry-pick --quit", "git commit --dry-run", "git reset -- file.ts", "git reset -p", "git status", "git log", "git diff HEAD", "gh stack rebase --upstack"]) {
      expect(kinds(cmd)).toEqual([])
    }
  })

  test("chained commands, env prefixes, and global options", () => {
    expect(kinds("git add -A && git commit -m 'a && b' ; git push")).toEqual(["history:commit", "push:push"])
    expect(kinds("GIT_EDITOR=true git -c core.x=1 --no-pager rebase --continue")).toEqual(["history:rebase"])
    expect(core.parseGitOps("git -C ../wt commit -m x")).toEqual([{ kind: "history", sub: "commit", dir: "../wt" }])
    expect(kinds("cd x\ngit commit -m y | tee log")).toEqual(["history:commit"])
    expect(kinds("echo 'git commit -m x'")).toEqual([])
  })

  test("push variants", () => {
    expect(kinds("git push --force-with-lease")).toEqual(["push:push"])
    expect(kinds("git push origin --delete old")).toEqual([])
    expect(kinds("git push --tags")).toEqual([])
  })

  test("branch creation", () => {
    expect(core.parseGitOps("git checkout -b feat/a")).toEqual([{ kind: "branch-create", sub: "checkout", branch: "feat/a" }])
    expect(core.parseGitOps("git switch -c feat/a main")).toEqual([{ kind: "branch-create", sub: "switch", branch: "feat/a", start: "main" }])
    expect(core.parseGitOps("git branch feat/b")).toEqual([{ kind: "branch-create", sub: "branch", branch: "feat/b" }])
    expect(core.parseGitOps("git branch feat/b feat/a")).toEqual([{ kind: "branch-create", sub: "branch", branch: "feat/b", start: "feat/a" }])
    expect(core.parseGitOps("git worktree add -b feat/c .worktrees/c")).toEqual([{ kind: "branch-create", sub: "worktree add", branch: "feat/c" }])
    expect(core.parseGitOps("git worktree add -b feat/c .worktrees/c feat/b")).toEqual([{ kind: "branch-create", sub: "worktree add", branch: "feat/c", start: "feat/b" }])
  })

  test("plain switches are tracked but never create a branch", () => {
    expect(core.parseGitOps("git switch b && git checkout -b c")).toEqual([
      { kind: "switch", sub: "switch", branch: "b" },
      { kind: "branch-create", sub: "checkout", branch: "c" },
    ])
    expect(kinds("git checkout -- file.ts")).toEqual([])
    expect(kinds("git checkout main file.ts")).toEqual([])
  })

  test("branch commands that do not create a branch are ignored", () => {
    for (const cmd of ["git branch", "git branch -D old", "git branch --show-current", "git branch -m a b", "git branch --list 'feat/*'", "git branch -vv", "git worktree add .worktrees/x feat/x", "git worktree list"]) {
      expect(kinds(cmd)).toEqual([])
    }
  })
})

const file = {
  stacks: [
    {
      trunk: { branch: "main" },
      branches: [
        { branch: "a", pullRequest: { number: 1, merged: true } },
        { branch: "b", pullRequest: { number: 2, merged: false } },
        { branch: "c" },
        { branch: "d" },
      ],
    },
    { trunk: { branch: "main" }, branches: [{ branch: "x" }, { branch: "y" }] },
  ],
}

describe("stack state", () => {
  test("stackFor and descendants", () => {
    expect(core.stackFor(file, "zzz")).toBeNull()
    expect(core.stackFor(null, "b")).toBeNull()
    const b = core.stackFor(file, "b")!
    expect(b.trunk).toBe("main")
    expect(core.activeDescendants(b)).toEqual(["c", "d"])
    expect(core.activeDescendants(core.stackFor(file, "d")!)).toEqual([])
    expect(core.hasOpenPr(b)).toBe(true)
    expect(core.hasOpenPr(core.stackFor(file, "x")!)).toBe(false)
    expect(core.isStacked(file, "y")).toBe(true)
  })

  test("history notice", () => {
    const b = core.historyNotice(core.stackFor(file, "b")!)!
    expect(b).toContain("[stack]")
    expect(b).toContain("c -> d")
    expect(b).toContain("gh stack rebase --upstack")
    expect(b).toContain("gh stack push")
    const x = core.historyNotice(core.stackFor(file, "x")!)!
    expect(x).toContain("keep it local")
    expect(core.historyNotice(core.stackFor(file, "d")!)).toBeNull()
  })

  test("branch notice picks the right registration", () => {
    expect(core.branchNotice("n", "main", null, "main")).toContain("gh stack init --base main n")
    expect(core.branchNotice("n", undefined, null, "main")).toContain("gh stack init --base main n")
    expect(core.branchNotice("n", "d", core.stackFor(file, "d"), "main")).toContain("gh stack add n")
    expect(core.branchNotice("n", "b", core.stackFor(file, "b"), "main")).toContain("ask the user")
    expect(core.branchNotice("n", "solo", null, "main")).toContain("gh stack init --base main solo n")
  })
})
