---
name: ticket-work
description: Pick up a specific ticket or the next best one from the backlog and work it through to done. Use when the user wants to work on a ticket, pick up the next ticket, continue a ticket, or asks what to work on next.
---

Before doing anything, read `~/.claude/scripts/tickets/CLI_REFERENCE.md` in full — it's the
complete reference for the `tickets.py` CLI this skill drives, and everything below assumes you
already know it.

If the user pointed you at a specific ticket, run `work <id>` directly. Otherwise run `next`
first, show the user what it picked, and only then run `work <id>` on it — don't skip straight to
working something the user hasn't seen. If `work` reports the ticket is blocked on an unsatisfied
dependency, explain the block to the user rather than reaching for `--force` yourself; only force
past it if they explicitly say to.

Read everything `work` prints before touching code: description, acceptance criteria, any
existing `plan`, dependency status, and the full log history — the log is there so a ticket can be
picked back up cold, by you or a different session, so actually read it. If there's no `plan` yet,
write one and save it with `update <id> --plan-file PATH` (or `--plan "..."` for something short)
**before** writing any code.

`work` suggests a branch name but never creates one — the CLI never touches git. Propose that
branch to the user and wait for their confirmation before running any git command; for small or
solo-trunk projects they may prefer to skip branching entirely and just work off trunk, which is
fine — follow whatever they decide each time, don't assume. Once a branch exists, record it with
`update <id> --branch NAME`.

As you work, log meaningful milestones with `log <id> "..."` — what you did and why, not just
"done". If you get properly stuck, `update <id> --status blocked` and log why. On completion,
`update <id> --status done` and log a closing summary; the ticket's epic (if any) rolls up its
status automatically from its children, so there's nothing to update on the epic itself.
