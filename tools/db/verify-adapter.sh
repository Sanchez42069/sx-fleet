#!/usr/bin/env bash
# Afprøver database-adapteren (fase 1.3) mod en rigtig database. Bruges i CI på MariaDB 10.11, MariaDB 11.4 og
# MySQL 8.4 og kan køres lokalt:
#
#   DB_HOST=127.0.0.1 DB_PORT=3306 DB_USER=root DB_PASSWORD=secret LUA=lua5.4 tools/db/verify-adapter.sh
#
# Bruger en egen testdatabase (sxadapter) med testtabellen sx_test_adapter og en kopi af kundens tabel users.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
: "${DB_HOST:=127.0.0.1}" "${DB_PORT:=3306}" "${DB_USER:=root}" "${DB_PASSWORD:=}" "${LUA:=lua}"
export DB_HOST DB_PORT DB_USER
export MYSQL_PWD="$DB_PASSWORD"
DB_CLIENT="$(command -v mariadb || command -v mysql)"
export DB_CLIENT
export SX_ADAPTER_DB=sxadapter

printf '%s\n' "DROP DATABASE IF EXISTS $SX_ADAPTER_DB;
    CREATE DATABASE $SX_ADAPTER_DB CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    USE $SX_ADAPTER_DB;
    CREATE TABLE users (identifier VARCHAR(60) PRIMARY KEY, firstname VARCHAR(50), job VARCHAR(20));
    INSERT INTO users VALUES ('char1:aaa', 'Test', 'police'), ('char1:bbb', 'Prøve', 'unemployed');" |
    "$DB_CLIENT" --protocol=TCP -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" --default-character-set=utf8mb4

echo "Server: $(printf 'SELECT VERSION();' | "$DB_CLIENT" --protocol=TCP -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" -N -B)"
cd "$ROOT"
"$LUA" packages/test-kit/run.lua "$ROOT" tools/db/adapter_db_test.lua
