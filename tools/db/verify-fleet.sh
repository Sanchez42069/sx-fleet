#!/usr/bin/env bash
# Afprøver sx-fleets egen SQL (registret, serier og historik, F1) mod en rigtig database med de samme regler som
# den falske database i FiveM-simulatoren. Bruges i CI på MariaDB 10.11, MariaDB 11.4 og MySQL 8.4:
#
#   DB_HOST=127.0.0.1 DB_PORT=3306 DB_USER=root DB_PASSWORD=secret LUA=lua5.4 tools/db/verify-fleet.sh
#
# Bruger en egen testdatabase (sxfleet) med alle sx-fleets migrationer. Andre databaser røres ikke.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
: "${DB_HOST:=127.0.0.1}" "${DB_PORT:=3306}" "${DB_USER:=root}" "${DB_PASSWORD:=}" "${LUA:=lua}"
export DB_HOST DB_PORT DB_USER
export MYSQL_PWD="$DB_PASSWORD"
DB_CLIENT="$(command -v mariadb || command -v mysql)"
export DB_CLIENT
export SX_ADAPTER_DB=sxfleet

client() { "$DB_CLIENT" --protocol=TCP -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" --default-character-set=utf8mb4 "$@"; }
printf '%s\n' "DROP DATABASE IF EXISTS $SX_ADAPTER_DB;
    CREATE DATABASE $SX_ADAPTER_DB CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;" | client
for file in "$ROOT"/resources/sx-fleet/sql/migrations/[0-9]*.sql; do client "$SX_ADAPTER_DB" < "$file"; done

echo "Server: $(printf 'SELECT VERSION();' | client -N -B)"
cd "$ROOT"
"$LUA" packages/test-kit/run.lua "$ROOT" tools/db/fleet_db_test.lua
