#!/usr/bin/env bash
# Verificerer SQL-migrationerne mod en rigtig database (ADR-0037). Bruges i CI og kan køres lokalt.
#
#   DB_HOST=127.0.0.1 DB_PORT=3306 DB_USER=root DB_PASSWORD=secret tools/db/verify-migrations.sh
#
# For hvert produkt: opret en tom testdatabase, kør alle migrationer to gange (idempotens), og kør
# produktets kontroller i tools/db/checks-<produkt>.sh. Kræver mysql- eller mariadb-klienten.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
: "${DB_HOST:=127.0.0.1}" "${DB_PORT:=3306}" "${DB_USER:=root}" "${DB_PASSWORD:=}"
CLIENT="$(command -v mariadb || command -v mysql)"

sql() { # sql <database> [args...] < input
    local db="$1"; shift
    MYSQL_PWD="$DB_PASSWORD" "$CLIENT" --protocol=TCP -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" \
        --default-character-set=utf8mb4 -N -B "$@" "$db"
}

PASS=0
FAIL=0
ok() { # ok <beskrivelse> <sql>  – skal lykkes
    if out="$(printf '%s\n' "$2" | sql "$DB" 2>&1)"; then PASS=$((PASS + 1)); echo "  ok    $1"
    else FAIL=$((FAIL + 1)); echo "  FEJL  $1"; echo "        $out"; fi
}
fails() { # fails <beskrivelse> <sql>  – skal afvises af databasen
    if out="$(printf '%s\n' "$2" | sql "$DB" 2>&1)"; then FAIL=$((FAIL + 1)); echo "  FEJL  $1 (blev ikke afvist)"
    else PASS=$((PASS + 1)); echo "  ok    $1 (afvist: ${out##*: })"; fi
}
equals() { # equals <beskrivelse> <sql> <forventet>
    local got
    got="$(printf '%s\n' "$2" | sql "$DB" 2>&1 || true)"
    if [ "$got" = "$3" ]; then PASS=$((PASS + 1)); echo "  ok    $1"
    else FAIL=$((FAIL + 1)); echo "  FEJL  $1: forventede '$3', fik '$got'"; fi
}

race() { # race <beskrivelse> <sql A> <sql B> <kontrol-sql> <forventet>  – to samtidige transaktioner
    local tmp; tmp="$(mktemp -d)"
    (if printf '%s\n' "$2" | sql "$DB" >"$tmp/a" 2>&1; then echo 0 >"$tmp/a.rc"; else echo 1 >"$tmp/a.rc"; fi) &
    (if printf '%s\n' "$3" | sql "$DB" >"$tmp/b" 2>&1; then echo 0 >"$tmp/b.rc"; else echo 1 >"$tmp/b.rc"; fi) &
    wait
    local ra rb got; ra="$(cat "$tmp/a.rc")"; rb="$(cat "$tmp/b.rc")"
    got="$(printf '%s\n' "$4" | sql "$DB" 2>&1 || true)"
    if [ $((ra == 0)) -ne $((rb == 0)) ] && [ "$got" = "$5" ]; then
        PASS=$((PASS + 1)); echo "  ok    $1 (én lykkedes, én afvist)"
    else
        FAIL=$((FAIL + 1)); echo "  FEJL  $1: rc=$ra/$rb, kontrol='$got' (forventede '$5')"
        sed 's/^/        A: /' "$tmp/a"; sed 's/^/        B: /' "$tmp/b"
    fi
    rm -rf "$tmp"
}

# Kundens eksisterende tabeller (framework og MDT). Migrationerne må ikke ændre dem.
CUSTOMER_TABLES="users owned_vehicles mdt_warrants"
customer_fixture() {
    printf '%s\n' "CREATE TABLE users (identifier VARCHAR(60) PRIMARY KEY, firstname VARCHAR(50), job VARCHAR(20));
        INSERT INTO users VALUES ('char1:aaa', 'Test', 'police'), ('char1:bbb', 'Prøve', 'unemployed');
        CREATE TABLE owned_vehicles (owner VARCHAR(60), plate VARCHAR(12), vehicle LONGTEXT);
        INSERT INTO owned_vehicles VALUES ('char1:aaa', 'AB12345', '{}'), ('char1:bbb', 'AB12345', '{}');
        CREATE TABLE mdt_warrants (id INT AUTO_INCREMENT PRIMARY KEY, identifier VARCHAR(60), reason TEXT);
        INSERT INTO mdt_warrants (identifier, reason) VALUES ('char1:bbb', 'Fiktiv');" | sql "$DB"
}
customer_checksums() {
    local t out=""
    for t in $CUSTOMER_TABLES; do
        out="$out $(printf 'CHECKSUM TABLE %s; SHOW CREATE TABLE %s;\n' "$t" "$t" | sql "$DB" | md5sum | cut -c1-12)"
    done
    echo "$out"
}

echo "Server: $(printf 'SELECT VERSION();' | sql "" )"

for dir in "$ROOT"/resources/*/sql/migrations; do
    product="$(basename "$(dirname "$(dirname "$dir")")")"
    DB="sxtest_${product//-/_}"
    echo "== $product ($DB)"
    printf 'DROP DATABASE IF EXISTS %s; CREATE DATABASE %s CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;\n' \
        "$DB" "$DB" | sql ""

    customer_fixture
    before="$(customer_checksums)"

    for run in 1 2; do
        for file in "$dir"/*.sql; do
            # ALTER med "-- sx:only-if" er kun idempotent gennem runneren, som læser direktivet. Den rå
            # gentagelse springes over. Runneren kører dem igen i verify-runner.sh (fase 1.9b).
            if [ "$run" = 2 ] && grep -q -- "-- sx:only-if" "$file"; then
                echo "  --    kørsel 2: $(basename "$file") (sx:only-if, kun gennem runneren)"
                continue
            fi
            if sql "$DB" < "$file"; then PASS=$((PASS + 1)); echo "  ok    kørsel $run: $(basename "$file")"
            else FAIL=$((FAIL + 1)); echo "  FEJL  kørsel $run: $(basename "$file")"; fi
        done
    done

    after="$(customer_checksums)"
    if [ "$before" = "$after" ]; then PASS=$((PASS + 1)); echo "  ok    kundens tabeller er uændrede ($CUSTOMER_TABLES)"
    else FAIL=$((FAIL + 1)); echo "  FEJL  kundens tabeller er ændret"; fi

    checks="$ROOT/tools/db/checks-$product.sh"
    if [ -f "$checks" ]; then
        # shellcheck source=/dev/null
        source "$checks"
    fi
done

echo
echo "Resultat: $PASS bestået, $FAIL fejlet"
[ "$FAIL" -eq 0 ]
