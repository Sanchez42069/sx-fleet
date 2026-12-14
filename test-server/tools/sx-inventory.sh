#!/usr/bin/env bash
# SX Police – inventar af en eksisterende FiveM-server (fase 0.8). LÆSER KUN. Ændrer intet.
#
#   bash sx-inventory.sh <server-data-mappe> [fxserver-mappe] > sx-inventory.md
#
# <server-data-mappe> er mappen med server.cfg og resources/. Rapporten skrives til stdout.
# Hemmeligheder maskeres: licensnøgler, adgangskoder i databaseforbindelser, tokens, webhooks og
# værdier i convars, hvis navn indeholder key, pass, token, secret eller webhook.
set -u

DATA="${1:-}"
FX="${2:-}"
if [ -z "$DATA" ] || [ ! -d "$DATA" ]; then
    echo "Brug: bash sx-inventory.sh <server-data-mappe> [fxserver-mappe]" >&2
    exit 2
fi
DATA="$(cd "$DATA" && pwd)"

mask() {
    sed -E \
        -e 's/(sv_licenseKey[[:space:]]+)("?)[^" ]+/\1\2***MASKERET***/I' \
        -e 's/(password=)[^;"]*/\1***/I' \
        -e 's#(mysql://[^:/"]+:)[^@"]+@#\1***@#I' \
        -e 's#(https://(ptb\.|canary\.)?discord(app)?\.com/api/webhooks/)[^" ]+#\1***#I' \
        -e 's/\b(cfxk_)[A-Za-z0-9_]+/\1***/g' \
        -e 's/^([[:space:]]*set[rs]?[[:space:]]+[A-Za-z0-9_:.-]*(key|pass|token|secret|webhook)[A-Za-z0-9_:.-]*[[:space:]]+)("?)[^"]*("?)/\1\3***MASKERET***\4/I' \
        -e 's/^([[:space:]]*rcon_password[[:space:]]+).*/\1***MASKERET***/I'
}

echo "# SX Police – serverinventar"
echo
echo "- Dato: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "- System: $(uname -srm 2>/dev/null)"
[ -r /etc/os-release ] && echo "- Distribution: $(. /etc/os-release; echo "$PRETTY_NAME")"
echo "- CPU-kerner: $(nproc 2>/dev/null || echo ukendt) · RAM: $(free -h 2>/dev/null | awk '/Mem:/{print $2}')"
echo "- Ledig disk ved server-data: $(df -h "$DATA" 2>/dev/null | awk 'NR==2{print $4}')"
echo "- server-data: \`$DATA\`"
echo

echo "## Værktøjer på serveren"
echo
for tool in git gh curl wget unzip tar mysql mariadb docker node; do
    if command -v "$tool" >/dev/null 2>&1; then
        echo "- $tool: $("$tool" --version 2>/dev/null | head -n1)"
    else
        echo "- $tool: findes ikke"
    fi
done
echo

echo "## FXServer"
echo
if [ -n "$FX" ] && [ -d "$FX" ]; then
    echo "Mappe: \`$FX\`"
    echo
    echo '```'
    ls -la "$FX" 2>/dev/null | head -n 30
    find "$FX" -maxdepth 6 -iname 'version*' -type f 2>/dev/null | head -n 5 | while read -r f; do
        echo "$f: $(head -c 200 "$f" | tr -d '\r')"
    done
    echo '```'
else
    echo "Ikke angivet. Artifact-nummeret står i txAdmin under Settings → FXServer, eller øverst i serverkonsollen."
fi
echo

echo "## Konfiguration (maskeret)"
echo
cfgs="$(find "$DATA" -maxdepth 2 -name '*.cfg' -type f 2>/dev/null | sort)"
for cfg in $cfgs; do
    echo "### ${cfg#"$DATA"/}"
    echo
    echo '```'
    grep -v '^[[:space:]]*$' "$cfg" | tr -d '\r' | mask
    echo '```'
    echo
done

echo "## Resources"
echo
echo "| Kategori | Resource | Version | Forfatter | Manifest |"
echo "|---|---|---|---|---|"
find "$DATA/resources" -maxdepth 4 \( -name fxmanifest.lua -o -name __resource.lua \) -type f 2>/dev/null | sort |
    while read -r manifest; do
        dir="$(dirname "$manifest")"
        rel="${dir#"$DATA"/resources/}"
        name="$(basename "$dir")"
        category="$(dirname "$rel")"
        [ "$category" = "." ] && category="–"
        version="$(grep -Eio "^[[:space:]]*version[[:space:]]*\(?[[:space:]]*['\"][^'\"]+" "$manifest" | head -n1 | sed -E "s/.*['\"]//")"
        author="$(grep -Eio "^[[:space:]]*author[[:space:]]*\(?[[:space:]]*['\"][^'\"]+" "$manifest" | head -n1 | sed -E "s/.*['\"]//")"
        echo "| $category | $name | ${version:-–} | ${author:-–} | $(basename "$manifest") |"
    done
echo

echo "## Kendte integrationer"
echo
known="es_extended esx_menu_default esx_policejob esx_license esx_vehicleshop esx_garage oxmysql mysql-async ghmattimysql \
pma-voice mumble-voip saltychat tokovoip yaca ox_lib ox_target qb-target ox_inventory ox_fuel LegacyFuel cdn-fuel \
ps-mdt lb-tablet tk_mdt kartik-mdt redutzu-mdt ps-dispatch cd_dispatch rcore_dispatch core_dispatch qs-dispatch \
lvc luxart_vehicle_control wk_wars2x esx_policejob qbx_core qb-core"
for r in $known; do
    hit="$(find "$DATA/resources" -maxdepth 4 -type d -name "$r" 2>/dev/null | head -n1)"
    [ -n "$hit" ] && echo "- **$r** → \`${hit#"$DATA"/}\`"
done
echo

echo "## Mapper i resources/"
echo
echo '```'
find "$DATA/resources" -maxdepth 2 -type d 2>/dev/null | sed "s#^$DATA/##" | sort | head -n 200
echo '```'
