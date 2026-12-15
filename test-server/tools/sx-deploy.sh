#!/usr/bin/env bash
# SX Fleet – installér de nyeste godkendte udviklingspakker fra develop på TESTserveren (fra sx-police fase 0.8).
#
#   bash sx-deploy.sh                      henter seneste grønne develop-build fra GitHub (kræver gh)
#   bash sx-deploy.sh --from <mappe>       bruger en allerede downloadet artefakt-mappe (zip + .sha256)
#   bash sx-deploy.sh --product sx-fleet   kun ét produkt (kan gentages)
#   bash sx-deploy.sh --rollback sx-fleet  gendanner den forrige version af et produkt
#   bash sx-deploy.sh --dry-run            viser, hvad der ville ske
#   bash sx-deploy.sh --reset-config       erstatter også config/*.lua med pakkens (ellers bevares de)
#
# Konfiguration: sx-deploy.env ved siden af scriptet (eller SX_DEPLOY_ENV=<fil>). Se sx-deploy.env.example.
# Sikkerhed:
#   - Kører kun, hvis målmappen indeholder markørfilen .sx-test-server (oprettes manuelt på testserveren).
#     Uden markør nægter scriptet. Det kan derfor ikke ramme en produktionsserver ved en fejl.
#   - Ændrer kun mapperne sx-<produkt> i målmappen. Andre resources røres aldrig.
#   - Kontrollerer SHA-256, at alle filer i pakken ligger under <produkt>/, og at der ikke er "..".
#   - Den tidligere version flyttes til backupmappen, så den kan gendannes.
#   - Alle installerede filer i config/ bevares (ADR-0053, sx-fleet ADR-0006): config.lua, access_custom.lua,
#     garage.lua, adapters_custom.lua og kundens egne filer. Pakkens udgave af en fil lægges ved siden af som
#     <navn>.default.lua, så forskellen kan ses. Nye felter får standardværdier ved start. Data i databasen
#     (stationer, indstillinger) røres aldrig af en opdatering.
#   - Ingen hemmeligheder i konfigurationen. gh logges ind separat (gh auth login).
set -euo pipefail

say() { printf '%s\n' "$*"; }
die() { printf 'FEJL: %s\n' "$*" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${SX_DEPLOY_ENV:-$SCRIPT_DIR/sx-deploy.env}"
[ -f "$ENV_FILE" ] || die "Konfigurationen mangler: $ENV_FILE (kopiér sx-deploy.env.example)"
# shellcheck source=/dev/null
. "$ENV_FILE"

: "${SX_TARGET_DIR:?SX_TARGET_DIR mangler i $ENV_FILE}"
: "${SX_BACKUP_DIR:?SX_BACKUP_DIR mangler i $ENV_FILE}"
SX_REPO="${SX_REPO:-Sanchez42069/sx-fleet}"
SX_PRODUCTS="${SX_PRODUCTS:-sx-fleet}"
SX_KEEP_BACKUPS="${SX_KEEP_BACKUPS:-0}"   # 0 = slet aldrig backups (standard)

FROM=""
DRY=0
RESET_CONFIG=0
ROLLBACK=""
SELECTED=""
while [ $# -gt 0 ]; do
    case "$1" in
        --from) FROM="${2:?}"; shift 2 ;;
        --product) SELECTED="$SELECTED ${2:?}"; shift 2 ;;
        --rollback) ROLLBACK="${2:?}"; shift 2 ;;
        --dry-run) DRY=1; shift ;;
        --reset-config) RESET_CONFIG=1; shift ;;
        *) die "Ukendt argument: $1" ;;
    esac
done
[ -n "$SELECTED" ] || SELECTED="$SX_PRODUCTS"

[ -d "$SX_TARGET_DIR" ] || die "Målmappen findes ikke: $SX_TARGET_DIR"
TARGET="$(cd "$SX_TARGET_DIR" && pwd -P)"
[ -f "$TARGET/.sx-test-server" ] || die "Markøren $TARGET/.sx-test-server mangler. Scriptet kører kun på testservere."
mkdir -p "$SX_BACKUP_DIR"
BACKUP="$(cd "$SX_BACKUP_DIR" && pwd -P)"
case "$BACKUP/" in "$TARGET"/*) die "Backupmappen må ikke ligge i målmappen (FXServer ville indlæse den)" ;; esac

valid_product() {
    [[ "$1" =~ ^sx-[a-z0-9]+(-[a-z0-9]+)*$ ]] || die "Ugyldigt produktnavn: $1"
    case " $SX_PRODUCTS " in *" $1 "*) ;; *) die "$1 står ikke i SX_PRODUCTS" ;; esac
}

stamp="$(date -u +%Y%m%dT%H%M%SZ)"

# Kontrollér produktnavnene, før noget hentes eller ændres.
if [ -z "$ROLLBACK" ]; then
    for product in $SELECTED; do valid_product "$product"; done
fi

# --- Gendannelse ---------------------------------------------------------------------------------
if [ -n "$ROLLBACK" ]; then
    valid_product "$ROLLBACK"
    last="$(ls -1d "$BACKUP/$ROLLBACK-"* 2>/dev/null | sort -V | tail -n1 || true)"
    [ -n "$last" ] || die "Ingen backup af $ROLLBACK i $BACKUP"
    say "Gendanner $ROLLBACK fra $(basename "$last")"
    if [ "$DRY" -eq 0 ]; then
        [ -d "$TARGET/$ROLLBACK" ] && mv "$TARGET/$ROLLBACK" "$BACKUP/$ROLLBACK-$stamp-erstattet"
        mv "$last" "$TARGET/$ROLLBACK"
    fi
    say "Kør i txAdmin-konsollen: refresh, derefter restart $ROLLBACK"
    exit 0
fi

# --- Hent pakker -----------------------------------------------------------------------------------
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SOURCE="intern mappe"
if [ -z "$FROM" ]; then
    command -v gh >/dev/null || die "gh (GitHub CLI) mangler. Installér den, eller brug --from"
    read -r RUN SHA < <(gh run list -R "$SX_REPO" --workflow Verify --branch develop --event push --status success \
        --limit 1 --json databaseId,headSha --jq '.[0] | "\(.databaseId) \(.headSha)"') || true
    [ -n "${RUN:-}" ] || die "Fandt ingen grøn develop-kørsel i $SX_REPO"
    say "Henter udviklingspakker fra kørsel $RUN (commit ${SHA:0:7})"
    gh run download "$RUN" -R "$SX_REPO" -n "udviklingspakker-$SHA" -D "$WORK/dl"
    FROM="$WORK/dl"
    SOURCE="develop $SHA (kørsel $RUN)"
fi
[ -d "$FROM" ] || die "Mappen findes ikke: $FROM"

# --- Udpakning: unzip, ellers Pythons indbyggede zipfile (ingen ekstra pakker) -----------------------
if command -v unzip >/dev/null; then
    zip_list() { unzip -Z1 "$1"; }
    zip_extract() { unzip -q "$1" -d "$2"; }
elif command -v python3 >/dev/null; then
    zip_list() { python3 -I -c 'import sys, zipfile; print("\n".join(zipfile.ZipFile(sys.argv[1]).namelist()))' "$1"; }
    zip_extract() { python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$1" "$2"; }
else
    die "Hverken unzip eller python3 findes. Installér et af dem (med ejerens godkendelse)"
fi

# --- Kontrollér og installér -----------------------------------------------------------------------
installed=""
for product in $SELECTED; do
    valid_product "$product"
    zip="$(ls -1 "$FROM/$product"-*.zip 2>/dev/null | sort -V | tail -n1 || true)"
    [ -n "$zip" ] || die "Ingen pakke til $product i $FROM"
    expected="$(awk '{print $1}' "$zip.sha256" 2>/dev/null || true)"
    actual="$(sha256sum "$zip" | awk '{print $1}')"
    [ -n "$expected" ] && [ "$expected" = "$actual" ] || die "$(basename "$zip"): SHA-256 passer ikke"

    while IFS= read -r entry; do
        case "$entry" in
            "$product"/*) ;;
            *) die "$(basename "$zip"): $entry ligger uden for $product/" ;;
        esac
        case "/$entry/" in *"/../"*|*"/./"*) die "$(basename "$zip"): ugyldig sti $entry" ;; esac
    done < <(zip_list "$zip")

    zip_extract "$zip" "$WORK/x-$product"
    [ -f "$WORK/x-$product/$product/fxmanifest.lua" ] || die "$product: fxmanifest.lua mangler i pakken"
    version="$(sed -nE "s/^version ['\"]([^'\"]+)['\"].*/\1/p" "$WORK/x-$product/$product/fxmanifest.lua")"
    say "OK   $(basename "$zip") (sha256 ${actual:0:16}…, version $version)"

    if [ "$DRY" -eq 1 ]; then
        say "     ville installere $product i $TARGET"
        continue
    fi
    if [ -e "$TARGET/$product" ]; then
        dest="$BACKUP/$product-$stamp"
        n=2
        while [ -e "$dest" ]; do dest="$BACKUP/$product-$stamp-$n"; n=$((n + 1)); done
        mv "$TARGET/$product" "$dest"
        say "     tidligere version gemt i $dest"
    fi
    mv "$WORK/x-$product/$product" "$TARGET/$product"
    # Kundens (her testserverens) konfiguration overskrives ikke ved en opdatering (ADR-0053). Alle filer i
    # config/ bevares, også filer, kunden selv har tilføjet. *.default.lua er pakkens udgave og bevares ikke.
    if [ -n "${dest:-}" ] && [ -d "$dest/config" ] && [ "$RESET_CONFIG" -eq 0 ]; then
        mkdir -p "$TARGET/$product/config"
        for old in "$dest/config/"*; do
            [ -f "$old" ] || continue
            name="$(basename "$old")"
            case "$name" in *.default.lua) continue ;; esac
            new="$TARGET/$product/config/$name"
            if [ -f "$new" ]; then cp "$new" "$TARGET/$product/config/${name%.lua}.default.lua"; fi
            cp "$old" "$new"
            say "     config/$name bevaret fra den installerede version"
        done
        # Undermapper (fx config/sounds/ med kundens egen nøglelyd) bevares også.
        for olddir in "$dest/config/"*/; do
            [ -d "$olddir" ] || continue
            name="$(basename "$olddir")"
            mkdir -p "$TARGET/$product/config/$name"
            cp -a "$olddir." "$TARGET/$product/config/$name/"
            say "     config/$name/ bevaret fra den installerede version"
        done
    fi
    dest=""
    installed="$installed $product"
    printf '%s\t%s\t%s\t%s\n' "$stamp" "$product" "$version" "$actual" >> "$TARGET/.sx-deployed"

    # Backups slettes aldrig som standard. Kun med SX_KEEP_BACKUPS > 0 (ejerens valg) fjernes ældre backups.
    if [ "$SX_KEEP_BACKUPS" -gt 0 ] 2>/dev/null; then
        { ls -1d "$BACKUP/$product-"* 2>/dev/null || true; } | sort -V | head -n "-$SX_KEEP_BACKUPS" | while read -r old; do
            rm -rf -- "$old"
            say "     ældre backup fjernet (SX_KEEP_BACKUPS=$SX_KEEP_BACKUPS): $(basename "$old")"
        done
    fi
done

say ""
say "Kilde: $SOURCE"
if [ -n "$installed" ]; then
    say "Installeret:$installed"
    say "Kør i txAdmin-konsollen: refresh, derefter for hvert produkt: ensure <produkt> (første gang) eller restart <produkt>"
fi
