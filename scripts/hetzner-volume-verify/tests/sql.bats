#!/usr/bin/env bats
# table-checksums.sql against a real, throwaway Postgres (no cluster, no mock).
# Skipped when initdb is not on PATH; the dev shell provides it.

# start_pg <data-dir> <log> <server options> -- a slow disk gets five minutes, and
# fsync is off since the data is thrown away. The server must not inherit fds 3 and 4:
# bats waits for them to close, so a server that outlives a failed start hung the
# whole check until the CI job's 30-minute timeout.
start_pg() {
  pg_ctl -D "$1" -l "$2" -o "$3 -c listen_addresses='' -c fsync=off" -w -t 300 start >/dev/null 3>&- 4>&-
}

setup_file() {
  command -v initdb >/dev/null || skip "initdb not on PATH"
  export PGDIR="${BATS_FILE_TMPDIR}/pg"
  initdb -D "$PGDIR/data" -A trust --no-sync >/dev/null
  start_pg "$PGDIR/data" "$PGDIR/log" "-k $PGDIR"
}

teardown_file() {
  [ -d "${PGDIR:-}" ] && pg_ctl -D "$PGDIR/data" -m immediate stop >/dev/null || true
}

q() { psql -h "$PGDIR" -d postgres -qAt "$@"; }
sums() { q -f "${BATS_TEST_DIRNAME}/../table-checksums.sql"; }

setup() {
  command -v initdb >/dev/null || skip "initdb not on PATH"
  q -c 'drop schema if exists s cascade; drop table if exists users, empty_t;
        create table users(id int, n text); insert into users values (1, $$a$$), (2, $$b$$);
        create table empty_t(x int);
        create schema s; create table s."Odd Name"(v int); insert into s."Odd Name" values (7);'
}

@test "every base table is listed, including an empty one and a quoted name" {
  run sums
  [ "$status" -eq 0 ]
  [[ "$output" == *"public.users|2|"* ]]
  [[ "$output" == *"public.empty_t|0|"* ]]
  [[ "$output" == *"s.Odd Name|1|"* ]]
}

@test "no line is blank or has a missing field" {
  run sums
  [ "$status" -eq 0 ]
  while IFS= read -r line; do
    [ "$(awk -F'|' '{print NF}' <<<"$line")" -eq 3 ]
    [ -n "$(cut -d'|' -f3 <<<"$line")" ]
  done <<<"$output"
}

@test "changing one row changes that table's checksum and no other" {
  before=$(sums)
  q -c "update users set n = \$\$z\$\$ where id = 2"
  after=$(sums)
  [ "$(grep '^public.users|' <<<"$before")" != "$(grep '^public.users|' <<<"$after")" ]
  [ "$(grep '^s.Odd' <<<"$before")" = "$(grep '^s.Odd' <<<"$after")" ]
}

@test "unlogged tables are skipped, logged ones still listed" {
  q -c 'drop table if exists locks; create unlogged table locks(k text); insert into locks values ($$x$$);'
  run sums
  q -c 'drop table locks'
  [ "$status" -eq 0 ]
  [[ "$output" == *"public.users|2|"* ]]
  [[ "$output" != *"public.locks|"* ]]
}

@test "the query succeeds on a hot standby that has an unlogged table" {
  command -v pg_basebackup >/dev/null || skip "pg_basebackup not on PATH"
  q -c 'drop table if exists locks; create unlogged table locks(k text);'
  sdir="${BATS_TEST_TMPDIR}/standby"
  mkdir -p "$sdir/sock"
  pg_basebackup -h "$PGDIR" -D "$sdir/data" -R -X stream --checkpoint=fast --no-sync >/dev/null
  start_pg "$sdir/data" "$sdir/log" "-k $sdir/sock -p 5433"
  run psql -h "$sdir/sock" -p 5433 -d postgres -qAt -v ON_ERROR_STOP=1 -f "${BATS_TEST_DIRNAME}/../table-checksums.sql"
  pg_ctl -D "$sdir/data" -m immediate stop >/dev/null
  q -c 'drop table locks'
  [ "$status" -eq 0 ]
  [[ "$output" == *"public.users|2|"* ]]
  [[ "$output" != *"public.locks|"* ]]
}

@test "the checksum does not depend on insertion order" {
  before=$(sums | grep '^public.users|')
  q -c 'delete from users; insert into users values (2, $$b$$), (1, $$a$$);'
  [ "$(sums | grep '^public.users|')" = "$before" ]
}
