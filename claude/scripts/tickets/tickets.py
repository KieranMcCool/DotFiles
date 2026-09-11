#!/usr/bin/env python3
"""CLI for the per-repo ticket-tracking system used by the ticket-plan and ticket-work skills."""

import argparse
import contextlib
import json
import os
import re
import sqlite3
import subprocess
import sys
import urllib.parse
from datetime import datetime, timezone

STATUSES = ('backlog', 'ready', 'in_progress', 'blocked', 'done', 'cancelled')
PRIORITIES = ('low', 'medium', 'high')

EXIT_OK = 0
EXIT_ERROR = 1
EXIT_NOT_FOUND = 2
EXIT_BLOCKED = 3
EXIT_CYCLE = 4
EXIT_INVALID_ARGS = 5

SCHEMA_SQL = '''
PRAGMA user_version = 1;

CREATE TABLE IF NOT EXISTS epics (
    id INTEGER PRIMARY KEY,
    title TEXT NOT NULL,
    description TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS tickets (
    id INTEGER PRIMARY KEY,
    epic_id INTEGER REFERENCES epics(id) ON DELETE SET NULL,
    title TEXT NOT NULL,
    description TEXT,
    acceptance_criteria TEXT,
    plan TEXT,
    status TEXT NOT NULL DEFAULT 'backlog'
        CHECK (status IN ('backlog','ready','in_progress','blocked','done','cancelled')),
    priority TEXT NOT NULL DEFAULT 'medium' CHECK (priority IN ('low','medium','high')),
    branch TEXT,
    tags TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    completed_at TEXT
);

CREATE TABLE IF NOT EXISTS ticket_dependencies (
    ticket_id INTEGER NOT NULL REFERENCES tickets(id) ON DELETE CASCADE,
    depends_on_id INTEGER NOT NULL REFERENCES tickets(id) ON DELETE CASCADE,
    PRIMARY KEY (ticket_id, depends_on_id),
    CHECK (ticket_id != depends_on_id)
);

CREATE TABLE IF NOT EXISTS ticket_log (
    id INTEGER PRIMARY KEY,
    ticket_id INTEGER NOT NULL REFERENCES tickets(id) ON DELETE CASCADE,
    timestamp TEXT NOT NULL,
    message TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_tickets_status ON tickets(status);
CREATE INDEX IF NOT EXISTS idx_tickets_epic ON tickets(epic_id);
CREATE INDEX IF NOT EXISTS idx_deps_ticket ON ticket_dependencies(ticket_id);
CREATE INDEX IF NOT EXISTS idx_deps_depends_on ON ticket_dependencies(depends_on_id);
CREATE INDEX IF NOT EXISTS idx_log_ticket ON ticket_log(ticket_id);
'''


def _now_iso():
    """Return the current UTC time as an ISO-8601 string."""
    return datetime.now(timezone.utc).isoformat()


def _slugify(text):
    """Turn arbitrary text into a lowercase, hyphenated slug."""
    slug = re.sub(r'[^a-z0-9]+', '-', text.lower()).strip('-')
    return slug or 'untitled'


def _parse_id_list(value):
    """Parse a comma-separated string of ids into a list of ints."""
    if not value:
        return []
    return [int(x) for x in value.split(',') if x.strip()]


def _parse_tags(value):
    """Parse a comma-separated tag string into the stored ',tag,tag,' form."""
    if not value:
        return None
    tags = [t.strip() for t in value.split(',') if t.strip()]
    return ',' + ','.join(tags) + ',' if tags else None


class TicketError(Exception):
    """Raised for any user-facing CLI failure; carries the exit code to use."""

    def __init__(self, message, exit_code=EXIT_ERROR):
        super().__init__(message)
        self.exit_code = exit_code


class RepoResolver:
    """Finds the repo root and derives the filesystem-safe DB path for it."""

    def __init__(self, explicit_repo):
        self._explicit_repo = explicit_repo

    def db_path(self):
        """Resolve the repo root and return the path to its ticket database."""
        repo_root = self._find_repo_root(self._explicit_repo or os.getcwd())
        key = self._repo_key(repo_root)
        slug = self._slugify_key(key)
        return os.path.join(os.path.expanduser('~/.claude/tickets'), f'{slug}.db')

    def _find_repo_root(self, start):
        """Walk up from `start` looking for a `.git` entry."""
        path = os.path.realpath(start)
        while True:
            if os.path.exists(os.path.join(path, '.git')):
                return path
            parent = os.path.dirname(path)
            if parent == path:
                raise TicketError(
                    f'{start} is not inside a git repository; pass --repo <path>', EXIT_INVALID_ARGS)
            path = parent

    def _repo_key(self, repo_root):
        """Prefer a normalized origin remote URL; fall back to the absolute repo path."""
        url = self._remote_url(repo_root)
        normalized = self._normalize_remote(url) if url else None
        return normalized or os.path.realpath(repo_root)

    def _remote_url(self, repo_root):
        """Read the `origin` remote URL via `git config`, or None if there isn't one."""
        try:
            result = subprocess.run(
                ['git', 'config', '--get', 'remote.origin.url'],
                cwd=repo_root, capture_output=True, text=True, check=False)
        except OSError:
            return None
        url = result.stdout.strip()
        return url or None

    def _normalize_remote(self, url):
        """Turn any git remote URL shape into 'host/org/repo', or None if unparseable."""
        url = url.strip()
        if '://' in url:
            parsed = urllib.parse.urlparse(url)
            host, path = parsed.hostname, parsed.path
        else:
            m = re.match(r'^(?:[^@]+@)?([^:/]+):(.+)$', url)
            if not m:
                return None
            host, path = m.group(1), '/' + m.group(2).lstrip('/')
        if not host or not path:
            return None
        path = path.strip('/')
        if path.endswith('.git'):
            path = path[:-len('.git')]
        return f'{host}/{path}' if path else None

    def _slugify_key(self, key):
        """Turn a repo key into a safe filename component."""
        slug = key.strip('/').replace('/', '__')
        return re.sub(r'[^A-Za-z0-9._-]', '_', slug)


class Database:
    """Owns the sqlite3 connection and schema for one repo's DB."""

    def __init__(self, db_path):
        self._db_path = db_path

    def connect(self):
        """Open (creating if needed) the database and ensure its schema exists."""
        os.makedirs(os.path.dirname(self._db_path), exist_ok=True)
        conn = sqlite3.connect(self._db_path, isolation_level=None)
        conn.row_factory = sqlite3.Row
        conn.execute('PRAGMA foreign_keys = ON')
        self._ensure_schema(conn)
        return conn

    def _ensure_schema(self, conn):
        """Create tables/indexes if this is a fresh database."""
        conn.executescript(SCHEMA_SQL)


class EpicStatusCalculator:
    """Pure function: computes an epic's rollup status from its children's statuses."""

    @staticmethod
    def compute(child_statuses):
        """Return the computed status for an epic given its tickets' statuses."""
        if not child_statuses:
            return 'backlog'
        active = [s for s in child_statuses if s != 'cancelled']
        if not active:
            return 'cancelled'
        if all(s == 'done' for s in active):
            return 'done'
        if 'in_progress' in active or ('done' in active and any(s != 'done' for s in active)):
            return 'in_progress'
        if 'blocked' in active:
            return 'blocked'
        if 'ready' in active:
            return 'ready'
        return 'backlog'


class TicketStore:
    """Data access layer: all reads/writes against the DB, plus business rules."""

    def __init__(self, conn):
        self._conn = conn

    @contextlib.contextmanager
    def _transaction(self):
        """Wrap a block of writes in a single atomic transaction."""
        self._conn.execute('BEGIN IMMEDIATE')
        try:
            yield
        except Exception:
            self._conn.execute('ROLLBACK')
            raise
        else:
            self._conn.execute('COMMIT')

    def _next_id(self):
        """Return the next id in the shared epics+tickets id space."""
        row = self._conn.execute(
            'SELECT COALESCE(MAX(id), 0) AS m FROM ('
            'SELECT id FROM epics UNION ALL SELECT id FROM tickets)').fetchone()
        return row['m'] + 1

    def create_epic(self, title, description):
        """Create a new epic and return it."""
        with self._transaction():
            epic_id = self._next_id()
            now = _now_iso()
            self._conn.execute(
                'INSERT INTO epics (id, title, description, created_at, updated_at) '
                'VALUES (?, ?, ?, ?, ?)', (epic_id, title, description, now, now))
        return self.get_epic(epic_id)

    def create_ticket(self, title, description, epic_id, priority, status,
                       depends_on, acceptance_criteria, tags, force):
        """Create a new ticket, validating its epic and dependencies first."""
        depends_on = depends_on or []
        if epic_id is not None and not self.get_epic(epic_id):
            raise TicketError(f'no epic with id {epic_id}', EXIT_NOT_FOUND)
        dep_rows = []
        for dep_id in depends_on:
            dep = self.get_ticket(dep_id)
            if not dep:
                raise TicketError(f'no ticket with id {dep_id}', EXIT_NOT_FOUND)
            dep_rows.append(dep)
        if status in ('ready', 'in_progress'):
            unresolved = [d for d in dep_rows if d['status'] != 'done']
            if unresolved and not force:
                raise TicketError(
                    f'cannot create ticket as {status}: unsatisfied dependencies: '
                    f'{self._format_deps(unresolved)}', EXIT_BLOCKED)
        with self._transaction():
            ticket_id = self._next_id()
            now = _now_iso()
            self._conn.execute(
                'INSERT INTO tickets (id, epic_id, title, description, acceptance_criteria, '
                'plan, status, priority, branch, tags, created_at, updated_at, completed_at) '
                'VALUES (?, ?, ?, ?, ?, NULL, ?, ?, NULL, ?, ?, ?, NULL)',
                (ticket_id, epic_id, title, description, acceptance_criteria,
                 status, priority, tags, now, now))
            for dep_id in depends_on:
                self._add_dependency(ticket_id, dep_id)
        return self.get_ticket(ticket_id)

    def get_ticket(self, ticket_id):
        """Fetch a single ticket by id, or None."""
        return self._conn.execute('SELECT * FROM tickets WHERE id = ?', (ticket_id,)).fetchone()

    def get_epic(self, epic_id):
        """Fetch a single epic by id, or None."""
        return self._conn.execute('SELECT * FROM epics WHERE id = ?', (epic_id,)).fetchone()

    def list_tickets(self, status=None, epic_id=None, priority=None, tag=None):
        """List tickets matching the given filters."""
        clauses, params = [], []
        if status:
            clauses.append('status = ?')
            params.append(status)
        if epic_id is not None:
            clauses.append('epic_id = ?')
            params.append(epic_id)
        if priority:
            clauses.append('priority = ?')
            params.append(priority)
        if tag:
            clauses.append('tags LIKE ?')
            params.append(f'%,{tag},%')
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ''
        return self._conn.execute(f'SELECT * FROM tickets {where} ORDER BY id', params).fetchall()

    def list_epics(self):
        """List all epics with their computed status and ticket count."""
        epics = self._conn.execute('SELECT * FROM epics ORDER BY id').fetchall()
        result = []
        for e in epics:
            children = self.list_tickets(epic_id=e['id'])
            row = dict(e)
            row['status'] = EpicStatusCalculator.compute([c['status'] for c in children])
            row['ticket_count'] = len(children)
            result.append(row)
        return result

    def update_ticket(self, ticket_id, title=None, description=None, acceptance_criteria=None,
                       plan=None, priority=None, status=None, branch=None, tags=None,
                       add_dep=None, remove_dep=None, force=False):
        """Update a ticket's fields and/or dependency edges."""
        add_dep = add_dep or []
        remove_dep = remove_dep or []
        existing = self.get_ticket(ticket_id)
        if not existing:
            raise TicketError(f'no ticket with id {ticket_id}', EXIT_NOT_FOUND)
        with self._transaction():
            for dep_id in add_dep:
                self._add_dependency(ticket_id, dep_id)
            for dep_id in remove_dep:
                self._conn.execute(
                    'DELETE FROM ticket_dependencies WHERE ticket_id = ? AND depends_on_id = ?',
                    (ticket_id, dep_id))
            if status in ('ready', 'in_progress'):
                unresolved = self.unsatisfied_dependencies(ticket_id)
                if unresolved and not force:
                    raise TicketError(
                        f'ticket #{ticket_id} has unsatisfied dependencies: '
                        f'{self._format_deps(unresolved)}', EXIT_BLOCKED)
            now = _now_iso()
            sets, values = [], []
            for col, val in (('title', title), ('description', description),
                              ('acceptance_criteria', acceptance_criteria), ('plan', plan),
                              ('priority', priority), ('branch', branch), ('tags', tags)):
                if val is not None:
                    sets.append(f'{col} = ?')
                    values.append(val)
            if status is not None:
                sets.append('status = ?')
                values.append(status)
                if status == 'done':
                    sets.append('completed_at = ?')
                    values.append(now)
                elif existing['status'] == 'done':
                    sets.append('completed_at = NULL')
            sets.append('updated_at = ?')
            values.append(now)
            values.append(ticket_id)
            self._conn.execute(f'UPDATE tickets SET {", ".join(sets)} WHERE id = ?', values)
        return self.get_ticket(ticket_id)

    def _add_dependency(self, ticket_id, depends_on_id):
        """Validate and insert a dependency edge. Caller must hold a transaction."""
        if ticket_id == depends_on_id:
            raise TicketError('a ticket cannot depend on itself', EXIT_INVALID_ARGS)
        if not self.get_ticket(ticket_id):
            raise TicketError(f'no ticket with id {ticket_id}', EXIT_NOT_FOUND)
        if not self.get_ticket(depends_on_id):
            raise TicketError(f'no ticket with id {depends_on_id}', EXIT_NOT_FOUND)
        if self._would_create_cycle(ticket_id, depends_on_id):
            raise TicketError(
                f'adding #{ticket_id} depends-on #{depends_on_id} would create a '
                'circular dependency', EXIT_CYCLE)
        self._conn.execute(
            'INSERT OR IGNORE INTO ticket_dependencies (ticket_id, depends_on_id) VALUES (?, ?)',
            (ticket_id, depends_on_id))

    def add_dependency(self, ticket_id, depends_on_id):
        """Add a dependency edge in its own transaction."""
        with self._transaction():
            self._add_dependency(ticket_id, depends_on_id)

    def remove_dependency(self, ticket_id, depends_on_id):
        """Remove a dependency edge, if present."""
        with self._transaction():
            self._conn.execute(
                'DELETE FROM ticket_dependencies WHERE ticket_id = ? AND depends_on_id = ?',
                (ticket_id, depends_on_id))

    def _would_create_cycle(self, ticket_id, depends_on_id):
        """BFS forward from depends_on_id; cycle if ticket_id is reachable."""
        seen, frontier = {depends_on_id}, [depends_on_id]
        while frontier:
            current = frontier.pop()
            for row in self._conn.execute(
                    'SELECT depends_on_id FROM ticket_dependencies WHERE ticket_id = ?', (current,)):
                nxt = row['depends_on_id']
                if nxt == ticket_id:
                    return True
                if nxt not in seen:
                    seen.add(nxt)
                    frontier.append(nxt)
        return False

    def get_dependencies(self, ticket_id):
        """What this ticket depends on, with their current status."""
        return self._conn.execute('''
            SELECT dep.id, dep.title, dep.status
            FROM ticket_dependencies td JOIN tickets dep ON dep.id = td.depends_on_id
            WHERE td.ticket_id = ? ORDER BY dep.id
        ''', (ticket_id,)).fetchall()

    def get_dependents(self, ticket_id):
        """What depends on this ticket, with their current status."""
        return self._conn.execute('''
            SELECT t.id, t.title, t.status
            FROM ticket_dependencies td JOIN tickets t ON t.id = td.ticket_id
            WHERE td.depends_on_id = ? ORDER BY t.id
        ''', (ticket_id,)).fetchall()

    def unsatisfied_dependencies(self, ticket_id):
        """The subset of this ticket's dependencies that aren't done yet."""
        return [d for d in self.get_dependencies(ticket_id) if d['status'] != 'done']

    def _format_deps(self, deps):
        """Render a list of dependency rows as '#id title (status), ...'."""
        return ', '.join(f"#{d['id']} {d['title']} ({d['status']})" for d in deps)

    def append_log(self, ticket_id, message):
        """Append a timestamped entry to a ticket's work log."""
        if not self.get_ticket(ticket_id):
            raise TicketError(f'no ticket with id {ticket_id}', EXIT_NOT_FOUND)
        with self._transaction():
            now = _now_iso()
            self._conn.execute(
                'INSERT INTO ticket_log (ticket_id, timestamp, message) VALUES (?, ?, ?)',
                (ticket_id, now, message))
            self._conn.execute('UPDATE tickets SET updated_at = ? WHERE id = ?', (now, ticket_id))

    def get_log(self, ticket_id):
        """Fetch a ticket's full work log, oldest first."""
        return self._conn.execute(
            'SELECT * FROM ticket_log WHERE ticket_id = ? ORDER BY id', (ticket_id,)).fetchall()

    def next_ready_ticket(self, limit=1):
        """Rank ready, unblocked tickets by priority, epic affinity, then age."""
        return self._conn.execute('''
            SELECT t.*,
                   CASE t.priority WHEN 'high' THEN 0 WHEN 'medium' THEN 1 ELSE 2 END AS priority_rank,
                   CASE WHEN t.epic_id IS NOT NULL AND EXISTS (
                            SELECT 1 FROM tickets t2
                            WHERE t2.epic_id = t.epic_id AND t2.status IN ('in_progress', 'done')
                        ) THEN 0 ELSE 1 END AS affinity_rank
            FROM tickets t
            WHERE t.status = 'ready'
              AND NOT EXISTS (
                    SELECT 1 FROM ticket_dependencies td
                    JOIN tickets dep ON dep.id = td.depends_on_id
                    WHERE td.ticket_id = t.id AND dep.status != 'done'
                  )
            ORDER BY priority_rank ASC, affinity_rank ASC, t.created_at ASC
            LIMIT ?
        ''', (limit,)).fetchall()


class MarkdownExporter:
    """Dumps the DB to human-readable markdown with frontmatter."""

    def __init__(self, store):
        self._store = store

    def export(self, out_dir, epic_id=None):
        """Write every epic and ticket (optionally scoped to one epic) to markdown files."""
        os.makedirs(os.path.join(out_dir, 'epics'), exist_ok=True)
        os.makedirs(os.path.join(out_dir, 'tickets'), exist_ok=True)
        written = []
        epics = self._store.list_epics()
        if epic_id is not None:
            epics = [e for e in epics if e['id'] == epic_id]
        for e in epics:
            children = self._store.list_tickets(epic_id=e['id'])
            path = os.path.join(out_dir, 'epics', f"{e['id']}-{_slugify(e['title'])}.md")
            with open(path, 'w', encoding='utf-8') as fh:
                fh.write(self._render_epic(e, children))
            written.append(path)
        tickets = self._store.list_tickets(epic_id=epic_id) if epic_id is not None \
            else self._store.list_tickets()
        for t in tickets:
            deps = self._store.get_dependencies(t['id'])
            dependents = self._store.get_dependents(t['id'])
            log = self._store.get_log(t['id'])
            path = os.path.join(out_dir, 'tickets', f"{t['id']}-{_slugify(t['title'])}.md")
            with open(path, 'w', encoding='utf-8') as fh:
                fh.write(self._render_ticket(t, deps, dependents, log))
            written.append(path)
        return written

    def _render_epic(self, epic, children):
        """Render one epic as a markdown file with frontmatter."""
        status = EpicStatusCalculator.compute([c['status'] for c in children])
        lines = ['---', f"id: {epic['id']}", f"title: {epic['title']}", f'status: {status}', '---', '']
        if epic['description']:
            lines += ['## Description', '', epic['description'], '']
        lines.append('## Tickets')
        lines += [f"- #{c['id']} [{c['status']}] {c['title']}" for c in children] or ['(none yet)']
        return '\n'.join(lines) + '\n'

    def _render_ticket(self, ticket, deps, dependents, log):
        """Render one ticket as a markdown file with frontmatter."""
        lines = ['---']
        for key in ('id', 'title', 'status', 'priority', 'epic_id', 'branch'):
            value = ticket[key]
            lines.append(f'{key}: {value if value is not None else ""}')
        if ticket['tags']:
            lines.append(f"tags: {ticket['tags'].strip(',')}")
        lines += ['---', '']
        if ticket['description']:
            lines += ['## Description', '', ticket['description'], '']
        if ticket['acceptance_criteria']:
            lines += ['## Acceptance criteria', '', ticket['acceptance_criteria'], '']
        if ticket['plan']:
            lines += ['## Plan', '', ticket['plan'], '']
        if deps:
            lines += ['## Depends on', ''] + [f"- #{d['id']} {d['title']} ({d['status']})" for d in deps] + ['']
        if dependents:
            lines += ['## Blocks', ''] + [f"- #{d['id']} {d['title']} ({d['status']})" for d in dependents] + ['']
        if log:
            lines += ['## Log', ''] + [f"- [{e['timestamp']}] {e['message']}" for e in log] + ['']
        return '\n'.join(lines) + '\n'


class Presenter:
    """Human-readable vs --json rendering, shared by all commands."""

    def __init__(self, json_mode):
        self.json_mode = json_mode

    def emit(self, obj):
        """Print an object as JSON or as plain text, depending on mode."""
        print(json.dumps(obj, indent=2, default=str) if self.json_mode else obj)

    def ticket_table(self, tickets):
        """Render a list of tickets as a table, or a list of dicts for --json."""
        rows = [dict(t) for t in tickets]
        if self.json_mode:
            return rows
        if not rows:
            return '(no tickets)'
        headers = ['id', 'title', 'status', 'priority', 'epic_id']
        widths = {h: max(len(h), max((len(str(r.get(h) or '')) for r in rows), default=0)) for h in headers}
        lines = ['  '.join(h.ljust(widths[h]) for h in headers)]
        lines.append('  '.join('-' * widths[h] for h in headers))
        for r in rows:
            lines.append('  '.join(str(r.get(h) or '').ljust(widths[h]) for h in headers))
        return '\n'.join(lines)

    def ticket_detail(self, ticket, deps=None, dependents=None, log=None, extra=None):
        """Render full detail for a single ticket."""
        deps, dependents, log = deps or [], dependents or [], log or []
        if self.json_mode:
            d = dict(ticket)
            d['depends_on'] = [dict(x) for x in deps]
            d['dependents'] = [dict(x) for x in dependents]
            d['log'] = [dict(x) for x in log]
            if extra:
                d.update(extra)
            return d
        lines = [f"#{ticket['id']} {ticket['title']}",
                 f"  status: {ticket['status']}   priority: {ticket['priority']}   "
                 f"epic: {ticket['epic_id'] or '-'}"]
        if ticket['description']:
            lines.append(f"  description: {ticket['description']}")
        if ticket['acceptance_criteria']:
            lines.append(f"  acceptance criteria: {ticket['acceptance_criteria']}")
        if ticket['plan']:
            lines.append(f"  plan: {ticket['plan']}")
        if ticket['branch']:
            lines.append(f"  branch: {ticket['branch']}")
        if ticket['tags']:
            lines.append(f"  tags: {ticket['tags'].strip(',')}")
        if deps:
            lines.append('  depends on:')
            lines += [f"    #{d['id']} {d['title']} ({d['status']})" for d in deps]
        if dependents:
            lines.append('  blocks:')
            lines += [f"    #{d['id']} {d['title']} ({d['status']})" for d in dependents]
        if log:
            lines.append('  log:')
            lines += [f"    [{e['timestamp']}] {e['message']}" for e in log]
        if extra:
            lines += [f'  {k}: {v}' for k, v in extra.items()]
        return '\n'.join(lines)

    def epic_detail(self, epic, children):
        """Render full detail for a single epic, including computed status."""
        status = EpicStatusCalculator.compute([c['status'] for c in children])
        if self.json_mode:
            d = dict(epic)
            d['status'] = status
            d['children'] = [dict(c) for c in children]
            return d
        lines = [f"EPIC #{epic['id']} {epic['title']} (status: {status})"]
        if epic['description']:
            lines.append(f"  description: {epic['description']}")
        lines.append('  tickets:' if children else '  (no tickets yet)')
        lines += [f"    #{c['id']} [{c['status']}] {c['title']}" for c in children]
        return '\n'.join(lines)


class TicketCLI:
    """Parses argv, dispatches to _cmd_* handlers, returns an exit code."""

    def __init__(self, argv):
        self._argv = argv

    def run(self):
        """Parse arguments, resolve the repo's database, dispatch, and return an exit code."""
        args = self._build_parser().parse_args(self._argv)
        presenter = Presenter(args.json)
        try:
            db_path = RepoResolver(args.repo).db_path()
            conn = Database(db_path).connect()
            store = TicketStore(conn)
            handler = getattr(self, f'_cmd_{args.command.replace("-", "_")}')
            handler(args, store, presenter)
            return EXIT_OK
        except TicketError as exc:
            print(f'error: {exc}', file=sys.stderr)
            return exc.exit_code
        except OSError as exc:
            print(f'error: {exc}', file=sys.stderr)
            return EXIT_ERROR

    def _build_parser(self):
        """Build the top-level argparse parser and all subcommands."""
        parser = argparse.ArgumentParser(prog='tickets.py', description='Per-repo ticket tracker.')
        parser.add_argument('--repo', help='Repo root (default: walk up from cwd to find .git)')
        sub = parser.add_subparsers(dest='command', required=True)

        p = sub.add_parser('create-epic', help='Create a new epic')
        p.add_argument('--title', required=True)
        p.add_argument('--description')
        p.add_argument('--json', action='store_true')

        p = sub.add_parser('create', help='Create a new ticket')
        p.add_argument('--title', required=True)
        p.add_argument('--description')
        p.add_argument('--epic', type=int)
        p.add_argument('--priority', choices=PRIORITIES, default='medium')
        p.add_argument('--status', choices=('backlog', 'ready'), default='backlog')
        p.add_argument('--depends-on')
        p.add_argument('--acceptance-criteria')
        p.add_argument('--tags')
        p.add_argument('--force', action='store_true')
        p.add_argument('--json', action='store_true')

        p = sub.add_parser('list', help='List tickets')
        p.add_argument('--status', choices=STATUSES)
        p.add_argument('--epic', type=int)
        p.add_argument('--priority', choices=PRIORITIES)
        p.add_argument('--tag')
        p.add_argument('--json', action='store_true')

        p = sub.add_parser('epics', help='List epics with computed status')
        p.add_argument('--json', action='store_true')

        p = sub.add_parser('show', help='Show a ticket or epic by id')
        p.add_argument('id', type=int)
        p.add_argument('--json', action='store_true')

        p = sub.add_parser('update', help='Update a ticket')
        p.add_argument('id', type=int)
        p.add_argument('--title')
        p.add_argument('--description')
        p.add_argument('--acceptance-criteria')
        p.add_argument('--plan')
        p.add_argument('--plan-file')
        p.add_argument('--priority', choices=PRIORITIES)
        p.add_argument('--status', choices=STATUSES)
        p.add_argument('--branch')
        p.add_argument('--tags')
        p.add_argument('--add-dep', type=int, action='append', default=[])
        p.add_argument('--remove-dep', type=int, action='append', default=[])
        p.add_argument('--force', action='store_true')
        p.add_argument('--json', action='store_true')

        p = sub.add_parser('log', help='Append a work-log entry to a ticket')
        p.add_argument('id', type=int)
        p.add_argument('message')
        p.add_argument('--json', action='store_true')

        p = sub.add_parser('next', help='Pick the best ready, unblocked ticket')
        p.add_argument('--list', dest='list_n', type=int, default=1)
        p.add_argument('--json', action='store_true')

        p = sub.add_parser('work', help='Pick up a specific ticket by id')
        p.add_argument('id', type=int)
        p.add_argument('--force', action='store_true')
        p.add_argument('--json', action='store_true')

        p = sub.add_parser('deps', help='Show a ticket\'s dependencies and dependents')
        p.add_argument('id', type=int)
        p.add_argument('--json', action='store_true')

        p = sub.add_parser('export', help='Export epics/tickets to markdown')
        p.add_argument('--out', required=True)
        p.add_argument('--epic', type=int)
        p.add_argument('--json', action='store_true')

        return parser

    def _print_ticket(self, ticket, store, presenter, extra=None):
        """Fetch a ticket's deps/dependents/log and emit its full detail."""
        deps = store.get_dependencies(ticket['id'])
        dependents = store.get_dependents(ticket['id'])
        log = store.get_log(ticket['id'])
        presenter.emit(presenter.ticket_detail(ticket, deps, dependents, log, extra))

    def _cmd_create_epic(self, args, store, presenter):
        """Handle `create-epic`."""
        epic = store.create_epic(args.title, args.description)
        presenter.emit(presenter.epic_detail(epic, []))

    def _cmd_create(self, args, store, presenter):
        """Handle `create`."""
        ticket = store.create_ticket(
            title=args.title, description=args.description, epic_id=args.epic,
            priority=args.priority, status=args.status, depends_on=_parse_id_list(args.depends_on),
            acceptance_criteria=args.acceptance_criteria, tags=_parse_tags(args.tags), force=args.force)
        self._print_ticket(ticket, store, presenter)

    def _cmd_list(self, args, store, presenter):
        """Handle `list`."""
        tickets = store.list_tickets(status=args.status, epic_id=args.epic,
                                      priority=args.priority, tag=args.tag)
        presenter.emit(presenter.ticket_table(tickets))

    def _cmd_epics(self, args, store, presenter):
        """Handle `epics`."""
        epics = store.list_epics()
        if presenter.json_mode:
            presenter.emit(epics)
            return
        if not epics:
            presenter.emit('(no epics)')
            return
        presenter.emit('\n'.join(
            f"#{e['id']} [{e['status']}] {e['title']} ({e['ticket_count']} tickets)" for e in epics))

    def _cmd_show(self, args, store, presenter):
        """Handle `show`: try tickets first, then epics."""
        ticket = store.get_ticket(args.id)
        if ticket:
            self._print_ticket(ticket, store, presenter)
            return
        epic = store.get_epic(args.id)
        if epic:
            presenter.emit(presenter.epic_detail(epic, store.list_tickets(epic_id=args.id)))
            return
        raise TicketError(f'no ticket or epic with id {args.id}', EXIT_NOT_FOUND)

    def _cmd_update(self, args, store, presenter):
        """Handle `update`."""
        plan = args.plan
        if args.plan_file:
            with open(args.plan_file, 'r', encoding='utf-8') as fh:
                plan = fh.read()
        ticket = store.update_ticket(
            args.id, title=args.title, description=args.description,
            acceptance_criteria=args.acceptance_criteria, plan=plan, priority=args.priority,
            status=args.status, branch=args.branch, tags=_parse_tags(args.tags),
            add_dep=args.add_dep, remove_dep=args.remove_dep, force=args.force)
        self._print_ticket(ticket, store, presenter)

    def _cmd_log(self, args, store, presenter):
        """Handle `log`."""
        store.append_log(args.id, args.message)
        presenter.emit({'ticket_id': args.id, 'logged': True} if presenter.json_mode
                        else f'logged on #{args.id}')

    def _cmd_next(self, args, store, presenter):
        """Handle `next`."""
        candidates = store.next_ready_ticket(limit=args.list_n)
        if not candidates:
            presenter.emit([] if presenter.json_mode else '(no ready, unblocked tickets)')
            return
        if args.list_n == 1:
            self._print_ticket(candidates[0], store, presenter)
        else:
            presenter.emit(presenter.ticket_table(candidates))

    def _cmd_work(self, args, store, presenter):
        """Handle `work`."""
        ticket = store.get_ticket(args.id)
        if not ticket:
            if store.get_epic(args.id):
                raise TicketError(
                    f'#{args.id} is an epic, not a ticket — pick a specific ticket inside it',
                    EXIT_INVALID_ARGS)
            raise TicketError(f'no ticket with id {args.id}', EXIT_NOT_FOUND)
        unresolved = store.unsatisfied_dependencies(args.id)
        if unresolved and not args.force:
            raise TicketError(
                f'ticket #{args.id} is blocked on: {store._format_deps(unresolved)}', EXIT_BLOCKED)
        if ticket['status'] == 'backlog':
            print(f'warning: #{args.id} is still backlog (not groomed to ready) — proceeding anyway',
                  file=sys.stderr)
        old_status = ticket['status']
        note = 'picked up (was %s)' % old_status
        if unresolved:
            note += ' [forced past dependency block]'
        store.update_ticket(args.id, status='in_progress', force=True)
        store.append_log(args.id, note)
        ticket = store.get_ticket(args.id)
        branch = f'ticket/{args.id}-{_slugify(ticket["title"])}'
        self._print_ticket(ticket, store, presenter, extra={'suggested_branch': branch})

    def _cmd_deps(self, args, store, presenter):
        """Handle `deps`."""
        if not store.get_ticket(args.id):
            raise TicketError(f'no ticket with id {args.id}', EXIT_NOT_FOUND)
        deps = store.get_dependencies(args.id)
        dependents = store.get_dependents(args.id)
        if presenter.json_mode:
            presenter.emit({'id': args.id, 'depends_on': [dict(d) for d in deps],
                             'dependents': [dict(d) for d in dependents]})
            return
        lines = [f'#{args.id} depends on:']
        lines += [f"  #{d['id']} {d['title']} ({d['status']})" for d in deps] if deps else ['  (none)']
        lines.append('blocks:')
        lines += [f"  #{d['id']} {d['title']} ({d['status']})" for d in dependents] if dependents \
            else ['  (none)']
        presenter.emit('\n'.join(lines))

    def _cmd_export(self, args, store, presenter):
        """Handle `export`."""
        written = MarkdownExporter(store).export(args.out, epic_id=args.epic)
        presenter.emit(written if presenter.json_mode else '\n'.join(f'wrote {w}' for w in written))


def main():
    """Entry point: instantiate TicketCLI on sys.argv[1:] and return its exit code."""
    return TicketCLI(sys.argv[1:]).run()


if __name__ == '__main__':
    sys.exit(main())
