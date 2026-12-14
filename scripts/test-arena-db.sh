#!/usr/bin/env bash
# Exercise Arena migrations in disposable Postgres, never the hosted database.
set -euo pipefail
arena_repo="$(cd "$(dirname "$0")/.." && pwd)"
arena_pg_bin=/opt/homebrew/opt/postgresql@14/bin
arena_tmp="$(mktemp -d "${TMPDIR:-/tmp}/arena-db-check.XXXXXX")"
cleanup() {
  "$arena_pg_bin/pg_ctl" -D "$arena_tmp/data" -m immediate stop >/dev/null 2>&1 || true
  rm -rf -- "$arena_tmp"
}
trap cleanup EXIT
"$arena_pg_bin/initdb" -D "$arena_tmp/data" -A trust --no-locale -U postgres >/dev/null
"$arena_pg_bin/pg_ctl" -D "$arena_tmp/data" -l "$arena_tmp/postgres.log" \
  -o "-F -k $arena_tmp -c listen_addresses=''" -w start >/dev/null || {
    cat "$arena_tmp/postgres.log"
    exit 1
  }
"$arena_pg_bin/createdb" -h "$arena_tmp" -U postgres arena_isolated_test
arena_psql=("$arena_pg_bin/psql" -X -q -h "$arena_tmp" -U postgres -d arena_isolated_test -v ON_ERROR_STOP=1)
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-db-bootstrap.sql"
for arena_migration in \
  20261107221924_arena_daily_tournament.sql \
  20261107223436_arena_reject_missing_content.sql \
  20261117165537_arena_superadmin_management.sql \
  20261117174024_arena_top_picks.sql; do
  "${arena_psql[@]}" -f "$arena_repo/supabase/migrations/$arena_migration"
done
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261124094201_arena_favorites_history.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261124104402_arena_history_atomic_recap.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261201173546_arena_admin_metrics.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261209073114_arena_prompt_diagnostics.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261209073122_arena_deployed_management.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261209184845_arena_closed_content_na.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261209185331_arena_closed_content_na_player_views.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261209185502_arena_top_picks_content_na_atomic.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261209205036_arena_closed_cards_visibility.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261209222653_arena_admin_calendar.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261213222820_arena_experiments.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261213222833_arena_experiment_candidates.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261213222842_arena_experiment_generation_recovery.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261213233036_arena_prompt_generation.sql"
"${arena_psql[@]}" -f "$arena_repo/supabase/migrations/20261214022924_arena_admin_calendar_scheduled_experiments.sql"
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-db.test.sql"
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-top-picks-db.test.sql"
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-history-db.test.sql"
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-history-atomic-db.test.sql"
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-admin-metrics-db.test.sql"

"${arena_psql[@]}" -f "$arena_repo/scripts/arena-prompt-metrics-db.test.sql"

"${arena_psql[@]}" -f "$arena_repo/scripts/arena-management-db.test.sql"

"${arena_psql[@]}" -f "$arena_repo/scripts/arena-content-na-db.test.sql"

"${arena_psql[@]}" -f "$arena_repo/scripts/arena-content-na-player-db.test.sql"

"${arena_psql[@]}" -f "$arena_repo/scripts/arena-closed-cards-db.test.sql"
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-admin-calendar-db.test.sql"
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-experiments-db.test.sql"
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-experiment-candidates-db.test.sql"
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-experiment-generation-recovery-db.test.sql"
"${arena_psql[@]}" -f "$arena_repo/scripts/arena-prompt-generation-db.test.sql"
