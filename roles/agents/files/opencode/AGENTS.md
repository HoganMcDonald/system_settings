# Global agent notes

## Stacked pull requests

Branches are tracked as GitHub stacked pull requests with `gh stack`. Load the
`stacked-prs` skill before you create a branch, split work into several
branches, commit, rebase, or push on a branch that has descendants, or open a
pull request, and whenever a `[stack]` notice appears. Keep descendants rebased
and pushed as part of the task; do not wait to be asked.

## Review feedback memory

Lessons from past code review feedback on Hogan's (`hoganmcdonald`) pull
requests live in `~/.feedback`. Search it; never load it wholesale.

- Reviewing a PR or planning or implementing a non-trivial change: use the
  `feedback-recall` skill (`feedback_search`, then `feedback_show` for the few
  relevant hits).
- Loading review threads, review summaries, or PR comments on a PR authored
  by `hoganmcdonald`, by any means: use the `feedback-accumulator` skill and
  capture actionable feedback as part of the task.
- Whenever feedback is captured or its handling is updated in a session, end
  the final response with `💡 feedback captured` followed by one bullet per
  item (at most 10 words each).
