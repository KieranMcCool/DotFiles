---
name: ticket-plan
description: Turn a feature idea into an epic and scoped tickets for the current repo. Use when the user wants to plan tickets, break a feature into tickets, spec out work, or turn an idea into a backlog.
---

Before doing anything, read `~/.claude/scripts/tickets/CLI_REFERENCE.md` in full — it's the
complete reference for the `tickets.py` CLI this skill drives, and everything below assumes you
already know it.

Call the Skill tool with `"grilling"` on the feature idea the user brought. Interrogate it until
the frontier is empty: what's actually in scope versus a stretch idea, per-ticket acceptance
criteria, priority, and which tickets depend on which. Tickets live in the repo you're currently
in — the CLI scopes them there automatically, nothing to configure.

Once the design is settled, create the epic first with `create-epic`, then create its tickets one
at a time **in dependency order** — a ticket has to exist before another can `--depends-on` it.
Tickets that are part of the core, agreed scope go in at `--status ready`; ideas that came up in
the same conversation but aren't part of what's being committed to right now go in at
`--status backlog` — captured so they aren't lost, but not competing with the real scope for
attention. Give every ticket a real `--acceptance-criteria` and the `--priority` the conversation
implied; wire up `--depends-on` wherever one ticket's work genuinely can't start before another's
is done.

The CLI won't let a ticket become `ready` while any of its dependencies aren't yet `done` — that's
by design, not a bug to work around. So a core-scoped ticket with no unmet dependency goes straight
in at `--status ready`; a core-scoped ticket that depends on a sibling you just created in the same
session (which obviously isn't `done` yet) has to go in at `--status backlog` instead, even though
it's core scope — it gets promoted to `ready` later, once that dependency is actually finished.
Don't reach for `--force` here just to make the initial creation "look" ready; that flag is for the
user to invoke deliberately, not for routine planning.

When everything is created, confirm back to the user with `list --epic <id>` (or `show <id>` on
the epic) so they can see exactly what got created, at what status, before moving on.

This skill only creates and scopes tickets — it never starts work, never writes a `plan` onto a
ticket, and never touches git. Picking up a ticket to actually work it is `ticket-work`'s job.
