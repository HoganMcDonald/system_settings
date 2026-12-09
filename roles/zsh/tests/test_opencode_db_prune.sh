#!/usr/bin/env bash
#
# Tests for roles/zsh/files/bin/opencode-db-prune against a synthetic database
# built from the real OpenCode V1 schema. Never touches the real database.
#
# Usage: roles/zsh/tests/test_opencode_db_prune.sh

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
PRUNE_BIN="$SCRIPT_DIR/../files/bin/opencode-db-prune"
SCHEMA="$SCRIPT_DIR/fixtures/opencode-v1-schema.sql"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0

assert_eq() {
  local label="$1" expected="$2" actual="$3"

  if [ "$expected" = "$actual" ]; then
    PASS=$((PASS + 1))
    printf '  ok    %s\n' "$label"
  else
    FAIL=$((FAIL + 1))
    printf '  FAIL  %s\n' "$label"
    printf '        expected: %q\n' "$expected"
    printf '        actual:   %q\n' "$actual"
  fi
}

section() {
  printf '\n%s\n' "$1"
}

q() {
  sqlite3 -batch -noheader "$1" "$2"
}

# Seeds every case the prune distinguishes: dropped and kept event types,
# events of workspace- and owner-protected aggregates, messages with and
# without summary.diffs, and a message whose data is not JSON.
make_db() {
  local db="$1"
  {
    echo "PRAGMA journal_mode = WAL;"
    cat "$SCHEMA"
    cat << 'SQL'
CREATE TABLE seq_init (id INTEGER PRIMARY KEY AUTOINCREMENT);
DROP TABLE seq_init;
INSERT INTO sqlite_sequence VALUES ('legacy', 42);
PRAGMA user_version = 7;
INSERT INTO __drizzle_migrations (hash, created_at, name) VALUES ('h1', 1, 'm1'), ('h2', 2, 'm2');
INSERT INTO migration VALUES ('v1-a', 1);
INSERT INTO data_migration VALUES ('d1', 1);
INSERT INTO project VALUES ('p1', '/repo', 'git', 'repo', NULL, NULL, 1, 1, NULL, '[]', NULL, NULL);
INSERT INTO workspace (id, type, project_id) VALUES ('ws1', 'worktree', 'p1');
INSERT INTO session (id, project_id, slug, directory, title, version, time_created, time_updated)
  VALUES ('s1', 'p1', 'one', '/repo', 'One', '1.19.5', 1, 1),
         ('s2', 'p1', 'two', '/repo', 'Two', '1.19.5', 1, 1);
INSERT INTO message VALUES
  ('m1', 's1', 1, 1, '{"role":"user","summary":{"title":"t","diffs":[{"file":"a.ts","before":"x","after":"y"}]}}'),
  ('m2', 's1', 2, 2, '{"role":"assistant","summary":{"title":"u"}}'),
  ('m3', 's2', 3, 3, 'not json');
INSERT INTO part VALUES ('pt1', 'm1', 's1', 1, 1, '{"type":"text","text":"hi"}');
INSERT INTO todo VALUES ('s1', 'do it', 'pending', 'high', 0, 1, 1);
INSERT INTO event_sequence VALUES ('s1', 4, NULL), ('s2', 1, ''), ('ws1', 1, NULL), ('own1', 1, 'client-a');
INSERT INTO event VALUES
  ('e1', 's1', 1, 'session.created.1', '{}'),
  ('e2', 's1', 2, 'message.updated.1', '{"big":1}'),
  ('e3', 's1', 3, 'message.part.updated.1', '{"big":2}'),
  ('e4', 's1', 4, 'message.updated.1', '{"big":3}'),
  ('e5', 's2', 1, 'session.updated.1', '{}'),
  ('e6', 'ws1', 1, 'message.updated.1', '{"synced":1}'),
  ('e7', 'own1', 1, 'message.part.updated.1', '{"owned":1}');
SQL
  } | sqlite3 -batch "$db" > /dev/null
}

prune() {
  OPENCODE_DB_PRUNE_SKIP_PROCESS_CHECK=1 "$PRUNE_BIN" "$@"
}

schema_of() {
  q "$1" "SELECT type, name, sql FROM sqlite_master WHERE name != 'sqlite_sequence' ORDER BY type, name"
}

# --- build ---------------------------------------------------------------------

section "build"
DB="$WORK/opencode.db"
make_db "$DB"
echo garbage > "$DB.slim"

OUT=$(prune "$DB" 2>&1)
STATUS=$?
assert_eq "exits 0" 0 "$STATUS"
[ "$STATUS" = 0 ] || printf '%s\n' "$OUT"
SLIM="$DB.slim"
assert_eq "replaces a stale slim file" ok "$(q "$SLIM" 'PRAGMA integrity_check')"
assert_eq "leaves the original's events alone" 7 "$(q "$DB" 'SELECT count(*) FROM event')"
assert_eq "reports verified row counts" 1 "$(grep -c 'ok    event .* 4 (kept events)' <<< "$OUT")"

section "schema"
assert_eq "same tables, indexes, and SQL" "$(schema_of "$DB")" "$(schema_of "$SLIM")"
assert_eq "keeps user_version" 7 "$(q "$SLIM" 'PRAGMA user_version')"
assert_eq "keeps journal mode" wal "$(q "$SLIM" 'PRAGMA journal_mode')"
assert_eq "copies sqlite_sequence" "legacy|42" "$(q "$SLIM" 'SELECT * FROM sqlite_sequence')"
assert_eq "copies drizzle migrations" "h1 h2" "$(q "$SLIM" 'SELECT hash FROM __drizzle_migrations ORDER BY id' | xargs)"
assert_eq "copies migrations" "v1-a" "$(q "$SLIM" 'SELECT id FROM migration')"
assert_eq "no foreign key violations" "" "$(q "$SLIM" 'PRAGMA foreign_key_check')"

section "events"
assert_eq "drops message and part update events, keeps the rest" "e1 e5 e6 e7" \
  "$(q "$SLIM" 'SELECT id FROM event ORDER BY id' | xargs)"
assert_eq "keeps every event_sequence row" 4 "$(q "$SLIM" 'SELECT count(*) FROM event_sequence')"

section "messages"
assert_eq "strips summary.diffs" '{"role":"user","summary":{"title":"t"}}' \
  "$(q "$SLIM" "SELECT data FROM message WHERE id = 'm1'")"
assert_eq "leaves messages without diffs unchanged" \
  "$(q "$DB" "SELECT data FROM message WHERE id = 'm2'")" "$(q "$SLIM" "SELECT data FROM message WHERE id = 'm2'")"
assert_eq "leaves non-JSON data unchanged" "not json" "$(q "$SLIM" "SELECT data FROM message WHERE id = 'm3'")"
assert_eq "copies other tables" "1 1 2" \
  "$(q "$SLIM" 'SELECT (SELECT count(*) FROM part), (SELECT count(*) FROM todo), (SELECT count(*) FROM session)' | tr '|' ' ')"

# --- dry run -------------------------------------------------------------------

section "dry run"
rm -f "$SLIM"
OUT=$(prune --dry-run "$DB" 2>&1)
assert_eq "exits 0" 0 "$?"
assert_eq "writes no slim file" no "$([ -e "$SLIM" ] && echo yes || echo no)"
assert_eq "reports droppable events" 1 "$(grep -c 'event rows to drop: *5' <<< "$OUT")"

# --- swap ----------------------------------------------------------------------

section "swap"
prune --swap "$DB" > /dev/null 2>&1
assert_eq "exits 0" 0 "$?"
assert_eq "backs up the original" 7 "$(q "$DB.bak" 'SELECT count(*) FROM event')"
assert_eq "puts the slim copy in place" 4 "$(q "$DB" 'SELECT count(*) FROM event')"
assert_eq "removes the slim file" no "$([ -e "$SLIM" ] && echo yes || echo no)"

prune --swap "$DB" > /dev/null 2>&1
assert_eq "refuses to overwrite an existing backup" 1 "$?"
assert_eq "existing backup is intact" 7 "$(q "$DB.bak" 'SELECT count(*) FROM event')"

# --- guards --------------------------------------------------------------------

section "guards"
FAKE_BIN="$WORK/bin"
mkdir -p "$FAKE_BIN"
printf '#!/bin/sh\nexit 0\n' > "$FAKE_BIN/pgrep"
chmod +x "$FAKE_BIN/pgrep"
OUT=$(PATH="$FAKE_BIN:$PATH" "$PRUNE_BIN" "$DB" 2>&1)
assert_eq "refuses while opencode is running" 1 "$?"
assert_eq "explains why" 1 "$(grep -c 'opencode process is running' <<< "$OUT")"

prune "$WORK/missing.db" > /dev/null 2>&1
assert_eq "fails on a missing database" 1 "$?"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
