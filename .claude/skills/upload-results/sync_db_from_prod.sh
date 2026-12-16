#!/bin/bash
# Sync the local development database with the Railway production one.
#
#   sync_db_from_prod.sh dump                 # 1) pull a plain-SQL dump of prod into db_backups/
#   sync_db_from_prod.sh restore <dump.sql.gz> # 2) back up the local DB, restore the dump into a fresh DB, swap
#
# Prod access goes through `railway ssh -s Postgres` (needs `railway login`, done by the user).
# The restore never drops the current local DB: it is renamed to
# orienteering_vue_development_old_<ts> so the previous state can be restored by renaming back.
set -euo pipefail
cd "$(dirname "$0")/../../.."

LOCAL_DB=orienteering_vue_development
LOCAL_OWNER=$(ruby -ryaml -e 'puts YAML.load_file("config/database.yml")["development"]["username"]')
LOCAL_PASS=$(ruby -ryaml -e 'puts YAML.load_file("config/database.yml")["development"]["password"]')
PGADMIN="psql -h localhost -d postgres -v ON_ERROR_STOP=1 -qtA"   # runs as the macOS superuser role
TS=$(date +%Y-%m-%d_%H%M)
DBTS=$(date +%Y%m%d_%H%M)   # identifiers cannot contain '-'
mkdir -p db_backups

counts() { # $1 = database
  psql -h localhost -d "$1" -tAc "select 'competitions='||(select count(*) from competitions)||' results='||(select count(*) from results)||' runners='||(select count(*) from runners)||' users='||(select count(*) from users)||' max_competition_id='||(select coalesce(max(id),0) from competitions)"
}

case "${1:-}" in
  dump)
    railway whoami >/dev/null 2>&1 || { echo "railway CLI is not logged in — run: railway login" >&2; exit 2; }
    OUT="db_backups/prod_railway_${TS}.sql.gz"
    echo "== dumping production (railway ssh -s Postgres) -> $OUT"
    # base64 keeps the binary gzip stream intact through the ssh relay; drop anything that is not base64.
    railway ssh -s Postgres -- "pg_dump -h localhost -U postgres --no-owner --no-acl --no-privileges railway | gzip -9 | base64 -w0" \
      | tr -d '\r\n' | base64 -d > "$OUT"
    gunzip -t "$OUT" && echo "GZIP_OK $(du -h "$OUT" | cut -f1)"
    echo "prod rows: $(gunzip -c "$OUT" | grep -cE '^COPY public\.' ) COPY blocks"
    echo "$OUT"
    ;;

  restore)
    DUMP="${2:-}"
    [ -f "$DUMP" ] || { echo "usage: $0 restore <dump.sql.gz>" >&2; exit 2; }
    NEW_DB="${LOCAL_DB}_new"
    OLD_DB="${LOCAL_DB}_old_${DBTS}"

    echo "== 1/4 backup local $LOCAL_DB -> db_backups/local_pre_sync_${TS}.sql.gz"
    pg_dump -h localhost --no-owner --no-acl "$LOCAL_DB" | gzip > "db_backups/local_pre_sync_${TS}.sql.gz"
    echo "local before: $(counts "$LOCAL_DB")"

    echo "== 2/4 restore dump into $NEW_DB"
    $PGADMIN -c "DROP DATABASE IF EXISTS $NEW_DB;"
    $PGADMIN -c "CREATE DATABASE $NEW_DB OWNER $LOCAL_OWNER;"
    # Newer pg_dump emits SET lines a PG14 server rejects and \restrict / \unrestrict
    # meta-commands psql 14 does not know; none of them carry data.
    gunzip -c "$DUMP" | grep -vE '^SET (transaction_timeout|idle_in_transaction_session_timeout|default_table_access_method)|^\\(restrict|unrestrict)( |$)' \
      | PGPASSWORD="$LOCAL_PASS" psql -h localhost -U "$LOCAL_OWNER" -d "$NEW_DB" -q -v ON_ERROR_STOP=1 >/dev/null   # restored as the Rails user so it owns every table
    echo "restored:     $(counts "$NEW_DB")"

    echo "== 3/4 swap $LOCAL_DB -> $OLD_DB, $NEW_DB -> $LOCAL_DB (dev server reconnects by itself)"
    $PGADMIN -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname IN ('$LOCAL_DB','$NEW_DB') AND pid <> pg_backend_pid();" >/dev/null
    $PGADMIN -c "ALTER DATABASE $LOCAL_DB RENAME TO $OLD_DB;"
    $PGADMIN -c "ALTER DATABASE $NEW_DB RENAME TO $LOCAL_DB;"
    echo "local now:    $(counts "$LOCAL_DB")"

    echo "== 4/4 done. Previous local DB kept as $OLD_DB. Rollback:"
    echo "   psql -h localhost -d postgres -c \"ALTER DATABASE $LOCAL_DB RENAME TO ${LOCAL_DB}_bad; ALTER DATABASE $OLD_DB RENAME TO $LOCAL_DB;\""
    ;;

  *)
    echo "usage: $0 dump | restore <dump.sql.gz>" >&2; exit 2 ;;
esac
