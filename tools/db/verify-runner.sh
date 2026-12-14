#!/usr/bin/env bash
# Afprøver migrationsrunneren (fase 1.2) mod en rigtig database. Bruges i CI på MariaDB 10.11, MariaDB 11.4 og
# MySQL 8.4 og kan køres lokalt:
#
#   DB_HOST=127.0.0.1 DB_PORT=3306 DB_USER=root DB_PASSWORD=secret LUA=lua5.4 tools/db/verify-runner.sh
#
# Hvert scenarie bruger sin egen tomme database med kundens tabeller (users, owned_vehicles) og kontrollerer, at
# de aldrig ændres. Kræver mysql- eller mariadb-klienten og Lua 5.4.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
: "${DB_HOST:=127.0.0.1}" "${DB_PORT:=3306}" "${DB_USER:=root}" "${DB_PASSWORD:=}" "${LUA:=lua}"
export DB_HOST DB_PORT DB_USER
export MYSQL_PWD="$DB_PASSWORD"
DB_CLIENT="$(command -v mariadb || command -v mysql)"
export DB_CLIENT
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

sql() { # sql <database> < input
    "$DB_CLIENT" --protocol=TCP -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" --default-character-set=utf8mb4 -N -B "$1"
}
q() { printf '%s\n' "$2" | sql "$1"; }
runner() { # runner <database> <produkt> [lockTimeoutMs] [manifest]
    "$LUA" "$ROOT/tools/db/runner_once.lua" "$ROOT" "$@"
}

PASS=0
FAIL=0
check() { # check <beskrivelse> <faktisk> <forventet mønster (grep -E)>
    if printf '%s\n' "$2" | grep -Eq -- "$3"; then PASS=$((PASS + 1)); echo "  ok    $1"
    else FAIL=$((FAIL + 1)); echo "  FEJL  $1 (forventede /$3/)"; printf '%s\n' "$2" | sed 's/^/        /'; fi
}
equals() { # equals <beskrivelse> <faktisk> <forventet>
    if [ "$2" = "$3" ]; then PASS=$((PASS + 1)); echo "  ok    $1"
    else FAIL=$((FAIL + 1)); echo "  FEJL  $1: forventede '$3', fik '$2'"; fi
}

fresh() { # fresh <database>  – tom database med kundens tabeller
    q "" "DROP DATABASE IF EXISTS $1; CREATE DATABASE $1 CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
    q "$1" "CREATE TABLE users (identifier VARCHAR(60) PRIMARY KEY, firstname VARCHAR(50), job VARCHAR(20));
        INSERT INTO users VALUES ('char1:aaa', 'Test', 'police');
        CREATE TABLE owned_vehicles (owner VARCHAR(60), plate VARCHAR(12) PRIMARY KEY, vehicle LONGTEXT);
        INSERT INTO owned_vehicles VALUES ('char1:aaa', 'AB12345', '{}');"
}
customer() { # kontrolsum af kundens tabeller
    q "$1" "CHECKSUM TABLE users; CHECKSUM TABLE owned_vehicles; SHOW CREATE TABLE users; SHOW CREATE TABLE owned_vehicles;" | md5sum
}
manual() { # manual <database> <produkt>  – opret tabellerne som i fase 0.8 (filen køres direkte)
    sql "$1" < "$ROOT/resources/$2/sql/migrations/0001_init.sql"
}
rows() { q "$1" "SELECT GROUP_CONCAT(CONCAT(version, ':', name, ':', checksum) ORDER BY version) FROM $2;"; }
tables() { q "$1" "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = '$1' AND TABLE_NAME LIKE '$2%';"; }

echo "Server: $(q "" "SELECT VERSION();")"
P=sx-fleet
T=sx_fleet_
SUMS=""
for f in "$ROOT"/resources/$P/sql/migrations/[0-9]*.sql; do
    SUMS="$SUMS $(sha256sum "$f" | cut -c1-64)"
done
COUNT="$(ls -1 "$ROOT"/resources/$P/sql/migrations/[0-9]*.sql | wc -l | tr -d ' ')"

echo "== Første installation"
DB=sxrun_fresh; fresh $DB; before="$(customer $DB)"
out="$(runner $DB $P)"; check "$P migrerer alle versioner" "$out" "^ok 0 $COUNT $COUNT 0$"
equals "versionerne er registreret med SHA-256" \
    "$(q $DB "SELECT GROUP_CONCAT(checksum ORDER BY version SEPARATOR ' ') FROM ${T}schema_migrations;")" "${SUMS# }"
out="$(runner $DB $P)"; check "anden kørsel ændrer intet" "$out" "^ok $COUNT $COUNT 0 0$"
equals "låsen er frigivet" "$(q $DB "SELECT COUNT(*) FROM ${T}schema_lock;")" "0"
equals "kundens tabeller er uændrede" "$(customer $DB)" "$before"
equals "kun tabeller med præfikset $T er oprettet" \
    "$(q $DB "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = '$DB' AND TABLE_NAME NOT LIKE '${T//_/\\_}%' AND TABLE_NAME NOT IN ('users', 'owned_vehicles');")" "0"

echo "== Ændret checksum stopper"
q $DB "UPDATE ${T}schema_migrations SET checksum = REPEAT('0', 64) WHERE version = 1;"
out="$(runner $DB $P)"; check "ændret checksum stopper" "$out" "^fail migrate.checksum .*version=1"

echo "== To servere samtidig"
DB=sxrun_race; fresh $DB
runner $DB $P > "$WORK/a.out" & runner $DB $P > "$WORK/b.out" & wait
check "begge kørsler lykkes" "$(cat "$WORK/a.out" "$WORK/b.out")" "^ok "
equals "hver version registreret én gang" "$(q $DB "SELECT COUNT(*) FROM ${T}schema_migrations;")" "$COUNT"

echo
echo "Resultat: $PASS bestået, $FAIL fejlet"
[ "$FAIL" -eq 0 ]
