---
name: stacked-prs
description: >
  Use whenever you create a branch, split a feature into multiple branches or
  pull requests, commit, amend, rebase, or push on a branch, open or update a
  pull request, or see a [stack] notice after a git command. Keeps GitHub
  stacked pull requests (the `gh stack` extension) created and in sync without
  being asked.
---

# Stacked pull requests

Hogan's new branches almost always build on other open pull requests. Track
every such branch in a GitHub stack (`gh stack`, extension `github/gh-stack`)
and keep the stack in sync as part of normal work. Do this without being
asked; asking him to "sync the stack" means this skill was not followed.

Prefix every `gh stack` command with `GH_STACK_NO_UPDATE_NOTIFIER=1`. If
`gh stack` is not installed (`gh extension list` has no `github/gh-stack`),
say so once and fall back to plain git.

## Reading the stack

- `gh stack view --json` describes the stack of the current checkout:
  `{trunk, currentBranch, branches: [{name, isMerged, needsRebase, pr: {number, url, state}}]}`.
  `branches` runs bottom to top. A branch's parent is the entry below it (the
  trunk for the first entry); its descendants are every entry above it.
- Exit code 2 means the current branch is in no stack.
- It only sees the current checkout's stack. Run it in the worktree that holds
  the branch you care about (`git worktree list`).
- Stacks are linear: one child per branch at most.

## Creating branches

Decide from the branch you are on before creating anything:

| You are on | Do |
| --- | --- |
| the trunk | `gh stack init --base <trunk> <new>` |
| the top of a stack | `gh stack add <new>` |
| a branch in no stack (often one with an open PR) | `gh stack init --base <trunk> <current> <new>` |
| the middle of a stack | Stop and ask. Inserting needs `gh stack modify`, which is interactive. |

- `init` and `add` check out the new branch unless another worktree already
  has it. To keep the current checkout, create the branch and its worktree
  first (`git branch <new>` then `git worktree add <path> <new>`), then run
  `init` or `add` from the current checkout; it adopts the branch without
  switching.
- If the new branch's parent is not the branch you are on, switch to (or work
  in the worktree of) the intended parent first.
- When a plan splits a feature into parts, make one branch per part, bottom to
  top, each added on top of the previous one. Commit each part on its own
  branch before adding the next.

## After changing a branch that has descendants

Any commit, amend, rebase, cherry-pick, reset, merge, or pull on a branch that
has branches above it leaves those descendants stale. Before you finish the
task or move on:

1. Make sure every worktree holding a stack branch is clean. Never stash,
   commit, or reset in a worktree you were not asked to touch; report the
   blocker instead.
2. From the changed branch's worktree, run `gh stack rebase --upstack`. It
   rebases each descendant onto its parent, updating each branch in the
   worktree that owns it.
3. On a conflict (exit code 3), resolve it if the right answer is clear, then
   `gh stack rebase --continue`. Otherwise run `gh stack rebase --abort` and
   report the conflict.
4. If any branch in the stack has an open pull request, run `gh stack push`
   to push every branch with `--force-with-lease`. If no branch has a pull
   request yet, keep the stack local.

## Pushing and pull requests

- Never push a single stacked branch with `git push --force`. Use
  `gh stack push` so the whole stack moves together.
- Open pull requests with `gh stack submit --auto`. It creates missing ones as
  drafts, retargets bases, and links the stack on GitHub. Never pass `--open`;
  it marks existing drafts ready for review. Set titles and bodies afterwards
  with `gh pr edit`. The `/publish` command does all of this.
- Run `gh stack sync` when the trunk moved or a pull request in the stack
  merged. Non-interactive `sync` exits 0 even when it aborts on a local and
  remote divergence, so read its output; report a divergence instead of
  guessing which side wins.
- After a merge, `gh stack sync --prune` also deletes merged local branches
  (`git cleanup` runs it for every stack).

## Never without asking

- `gh stack unstack` (it removes the stack on GitHub; `--local` is safe).
- `gh stack merge`, or marking pull requests ready for review.
- Rebuilding or reordering a stack someone else is working on.

## When a [stack] notice appears

The `stack-guard` plugin appends `[stack]` notices to git command output when
a stacked branch needs attention. Treat each one as a to-do for the current
task: follow the matching section above, or say why it does not apply.
