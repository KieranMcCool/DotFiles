# tickets.py — CLI reference

Invoke as: `python3 ~/.claude/scripts/tickets/tickets.py [--repo PATH] <command> [args...]`

`--repo` is a top-level flag and must come **before** the subcommand (argparse limitation). When
omitted, the repo is found by walking up from the current directory looking for a `.git` entry —
this works from any subdirectory of a repo, not just its root.

Every command accepts `--json` for machine-readable output; human-readable text is the default.
Exit codes: `0` ok, `1` generic error, `2` not found, `3` blocked by an unsatisfied dependency,
`4` circular dependency detected, `5` invalid arguments.

## Storage and scoping

One SQLite database per repo, at `~/.claude/tickets/<repo-key-slug>.db`, created automatically on
first use — nothing to set up. The repo key is the git `origin` remote URL normalized to
`host/org/repo` (handles `git@host:org/repo.git`, `https://host/org/repo.git`, and
`https://host/org/repo`); repos with no `origin` remote key off their absolute path instead. This
means tickets for a given repo are the same regardless of which clone or subdirectory you're in,
as long as the `origin` remote is unchanged.

## Ticket model

- **Epics** group tickets. An epic's `status` is never set directly — it's always computed from
  its children: no children → `backlog`; all cancelled → `cancelled`; all (non-cancelled) done →
  `done`; any in-progress, or a done/not-done mix → `in_progress`; any blocked → `blocked`; any
  ready → `ready`; otherwise → `backlog`.
- **Tickets** have `status` (`backlog`, `ready`, `in_progress`, `blocked`, `done`, `cancelled`),
  `priority` (`low`, `medium`, `high`), an optional `epic_id`, `description`,
  `acceptance_criteria`, a `plan` (fill this in before writing code), a `branch`, and `tags`
  (comma-separated, cosmetic — filter with `list --tag`).
- **Dependencies** are a ticket declaring which other tickets must be `done` first. Moving a
  ticket to `ready` or `in_progress` is refused if any dependency isn't `done` — the error lists
  which ones are outstanding. Pass `--force` to override deliberately. Adding a dependency that
  would create a cycle is refused (exit `4`).
- **Work log**: `log <id> "message"` appends a timestamped entry. It's append-only — there's no
  command to edit or delete a log entry. This is the resumable history of what happened and why;
  use it liberally so a different session (or you, later) can pick the ticket back up cold.

## Commands

```
create-epic --title T [--description D]
```
Create a new epic.

```
create --title T [--description D] [--epic ID] [--priority low|medium|high]
       [--status backlog|ready] [--depends-on ID[,ID...]] [--acceptance-criteria TEXT]
       [--tags TAG[,TAG...]] [--force]
```
Create a new ticket. `--status ready` with unmet dependencies is refused unless `--force`.
Example: `create --title "Stripe webhook handler" --epic 1 --priority high --status ready`

```
list [--status S] [--epic ID] [--priority P] [--tag TAG] [--json]
```
List tickets matching the given filters (all optional, ANDed together).

```
epics [--json]
```
List all epics with their computed status and ticket count.

```
show <id> [--json]
```
Show full detail for a ticket or an epic — tries the tickets table first, then epics.

```
update <id> [--title T] [--description D] [--acceptance-criteria TEXT]
            [--plan TEXT | --plan-file PATH] [--priority P] [--status S] [--branch NAME]
            [--tags TAG[,TAG...]] [--add-dep ID ...] [--remove-dep ID ...] [--force]
```
Update any subset of a ticket's fields. Only the flags you pass are changed. `--status done`
sets `completed_at`; moving off `done` clears it. `--status ready|in_progress` is subject to the
dependency check above. `--add-dep`/`--remove-dep` may be repeated to touch multiple edges in one
call, applied atomically with the rest of the update.
Example: `update 7 --status in_progress --add-dep 3`

```
log <id> "message"
```
Append a work-log entry.

```
next [--json] [--list N]
```
Read-only. Ranks `ready` tickets with no unsatisfied dependency by: priority (high→low), then
epic affinity (prefer continuing an epic that already has an `in_progress`/`done` sibling over
starting a fresh one), then oldest-created first. With no `--list`, prints the single best
candidate's full detail. With `--list N`, prints a ranked table of the top N instead and changes
nothing.

```
work <id> [--force] [--json]
```
Pick up a specific ticket. Blocked (exit `3`) if a dependency isn't `done`, unless `--force`. If
the ticket is still `backlog`, prints a warning to stderr but proceeds anyway — pointing at a
ticket by id is a deliberate override of the queue. On success: transitions the ticket to
`in_progress`, appends a log entry, and prints full context (description, acceptance criteria,
existing plan, dependencies, full log) plus a `suggested_branch`
(`ticket/<id>-<slugified-title>`). **Never touches git itself** — branch creation and checkout is
the caller's job; record the actual branch afterward with `update <id> --branch NAME`.

```
deps <id> [--json]
```
Show what a ticket depends on and what depends on it, each with current status.

```
export --out DIR [--epic ID]
```
Dump epics and tickets to Markdown files with YAML frontmatter under `DIR/epics/` and
`DIR/tickets/` — useful if you want to check a snapshot of tickets into the actual repo.
Optionally scope to one epic and its tickets.
