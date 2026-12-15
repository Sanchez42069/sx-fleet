# SX Police – installér de nyeste godkendte udviklingspakker fra develop på en TESTserver med Windows (fase 0.8).
# Samme regler som sx-deploy.sh. Konfiguration: sx-deploy.env ved siden af scriptet (samme format).
#
#   powershell -ExecutionPolicy Bypass -File sx-deploy.ps1 [-From <mappe>] [-Product sx-fleet] [-Rollback sx-fleet] [-DryRun] [-ResetConfig]
# Alle installerede filer i config/ bevares (ADR-0053). Pakkens udgave lægges som <navn>.default.lua.
param(
    [string]$From = "",
    [string[]]$Product = @(),
    [string]$Rollback = "",
    [switch]$DryRun,
    [switch]$ResetConfig
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Die([string]$msg) { Write-Host "FEJL: $msg" -ForegroundColor Red; exit 1 }

$envFile = if ($env:SX_DEPLOY_ENV) { $env:SX_DEPLOY_ENV } else { Join-Path $PSScriptRoot "sx-deploy.env" }
if (-not (Test-Path -LiteralPath $envFile)) { Die "Konfigurationen mangler: $envFile (kopiér sx-deploy.env.example)" }
$cfg = @{}
foreach ($line in Get-Content -LiteralPath $envFile) {
    if ($line -match '^\s*([A-Z_]+)\s*=\s*"?([^"]*)"?\s*$') { $cfg[$Matches[1]] = $Matches[2] }
}
if (-not $cfg.SX_TARGET_DIR) { Die "SX_TARGET_DIR mangler i $envFile" }
if (-not $cfg.SX_BACKUP_DIR) { Die "SX_BACKUP_DIR mangler i $envFile" }
$repo = if ($cfg.SX_REPO) { $cfg.SX_REPO } else { "Sanchez42069/sx-fleet" }
$allowed = if ($cfg.SX_PRODUCTS) { $cfg.SX_PRODUCTS -split '\s+' } else { @("sx-fleet") }
$keep = if ($cfg.SX_KEEP_BACKUPS) { [int]$cfg.SX_KEEP_BACKUPS } else { 0 }  # 0 = slet aldrig (standard)

if (-not (Test-Path -LiteralPath $cfg.SX_TARGET_DIR -PathType Container)) { Die "Målmappen findes ikke: $($cfg.SX_TARGET_DIR)" }
$target = (Resolve-Path -LiteralPath $cfg.SX_TARGET_DIR).Path
if (-not (Test-Path -LiteralPath (Join-Path $target ".sx-test-server"))) {
    Die "Markøren $target\.sx-test-server mangler. Scriptet kører kun på testservere."
}
New-Item -ItemType Directory -Force -Path $cfg.SX_BACKUP_DIR | Out-Null
$backup = (Resolve-Path -LiteralPath $cfg.SX_BACKUP_DIR).Path
if (($backup + "\").StartsWith($target + "\", [StringComparison]::OrdinalIgnoreCase)) {
    Die "Backupmappen må ikke ligge i målmappen (FXServer ville indlæse den)"
}
function Test-Product([string]$p) {
    if ($p -cnotmatch '^sx-[a-z0-9]+(-[a-z0-9]+)*$') { Die "Ugyldigt produktnavn: $p" }
    if ($allowed -notcontains $p) { Die "$p står ikke i SX_PRODUCTS" }
}
$stamp = (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")

if ($Rollback) {
    Test-Product $Rollback
    $last = Get-ChildItem -LiteralPath $backup -Directory -Filter "$Rollback-*" | Sort-Object Name | Select-Object -Last 1
    if (-not $last) { Die "Ingen backup af $Rollback i $backup" }
    Write-Host "Gendanner $Rollback fra $($last.Name)"
    if (-not $DryRun) {
        $cur = Join-Path $target $Rollback
        if (Test-Path -LiteralPath $cur) { Move-Item -LiteralPath $cur -Destination (Join-Path $backup "$Rollback-$stamp-erstattet") }
        Move-Item -LiteralPath $last.FullName -Destination $cur
    }
    Write-Host "Kør i txAdmin-konsollen: refresh, derefter restart $Rollback"
    exit 0
}

$selected = if ($Product.Count) { $Product } else { $allowed }
foreach ($p in $selected) { Test-Product $p }

$work = Join-Path ([IO.Path]::GetTempPath()) ("sx-deploy-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $source = "intern mappe"
    if (-not $From) {
        if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { Die "gh (GitHub CLI) mangler. Installér den, eller brug -From" }
        $run = gh run list -R $repo --workflow Verify --branch develop --event push --status success --limit 1 `
            --json databaseId,headSha | ConvertFrom-Json | Select-Object -First 1
        if (-not $run) { Die "Fandt ingen grøn develop-kørsel i $repo" }
        Write-Host "Henter udviklingspakker fra kørsel $($run.databaseId) (commit $($run.headSha.Substring(0,7)))"
        gh run download $run.databaseId -R $repo -n "udviklingspakker-$($run.headSha)" -D (Join-Path $work "dl")
        if ($LASTEXITCODE -ne 0) { Die "Download fejlede" }
        $From = Join-Path $work "dl"
        $source = "develop $($run.headSha) (kørsel $($run.databaseId))"
    }
    if (-not (Test-Path -LiteralPath $From -PathType Container)) { Die "Mappen findes ikke: $From" }

    $installed = @()
    foreach ($p in $selected) {
        $zip = Get-ChildItem -LiteralPath $From -Filter "$p-*.zip" | Sort-Object Name | Select-Object -Last 1
        if (-not $zip) { Die "Ingen pakke til $p i $From" }
        $expected = ((Get-Content -LiteralPath "$($zip.FullName).sha256" -ErrorAction SilentlyContinue) -split '\s+')[0]
        $actual = (Get-FileHash -LiteralPath $zip.FullName -Algorithm SHA256).Hash.ToLower()
        if (-not $expected -or $expected -ne $actual) { Die "$($zip.Name): SHA-256 passer ikke" }

        $archive = [IO.Compression.ZipFile]::OpenRead($zip.FullName)
        try {
            foreach ($e in $archive.Entries) {
                if (-not $e.FullName.StartsWith("$p/")) { Die "$($zip.Name): $($e.FullName) ligger uden for $p/" }
                if (("/" + $e.FullName + "/") -match '/\.\.?/' -or $e.FullName.Contains("\")) { Die "$($zip.Name): ugyldig sti $($e.FullName)" }
            }
        } finally { $archive.Dispose() }

        $x = Join-Path $work "x-$p"
        [IO.Compression.ZipFile]::ExtractToDirectory($zip.FullName, $x)
        $manifest = Join-Path $x "$p\fxmanifest.lua"
        if (-not (Test-Path -LiteralPath $manifest)) { Die "${p}: fxmanifest.lua mangler i pakken" }
        $version = if ((Get-Content -LiteralPath $manifest -Raw) -match "(?m)^version '([^']+)'") { $Matches[1] } else { "?" }
        Write-Host "OK   $($zip.Name) (sha256 $($actual.Substring(0,16))…, version $version)"
        if ($DryRun) { Write-Host "     ville installere $p i $target"; continue }

        $cur = Join-Path $target $p
        $previous = $null
        if (Test-Path -LiteralPath $cur) {
            $previous = Join-Path $backup "$p-$stamp"
            Move-Item -LiteralPath $cur -Destination $previous
            Write-Host "     tidligere version gemt i $backup\$p-$stamp"
        }
        Move-Item -LiteralPath (Join-Path $x $p) -Destination $cur
        $oldDir = if ($previous) { Join-Path $previous "config" } else { $null }
        if ($oldDir -and (Test-Path -LiteralPath $oldDir) -and -not $ResetConfig) {
            $newDir = Join-Path $cur "config"
            if (-not (Test-Path -LiteralPath $newDir)) { New-Item -ItemType Directory -Path $newDir | Out-Null }
            Get-ChildItem -LiteralPath $oldDir -File | Where-Object { $_.Name -notlike "*.default.lua" } | ForEach-Object {
                $new = Join-Path $newDir $_.Name
                if (Test-Path -LiteralPath $new) {
                    Copy-Item -LiteralPath $new -Destination (Join-Path $newDir ($_.BaseName + ".default.lua"))
                }
                Copy-Item -LiteralPath $_.FullName -Destination $new -Force
                Write-Host "     config/$($_.Name) bevaret fra den installerede version"
            }
            # Undermapper (fx config/sounds/ med kundens egen nøglelyd) bevares også.
            Get-ChildItem -LiteralPath $oldDir -Directory | ForEach-Object {
                $sub = Join-Path $newDir $_.Name
                if (-not (Test-Path -LiteralPath $sub)) { New-Item -ItemType Directory -Path $sub | Out-Null }
                Copy-Item -Path (Join-Path $_.FullName "*") -Destination $sub -Recurse -Force
                Write-Host "     config/$($_.Name)/ bevaret fra den installerede version"
            }
        }
        Add-Content -LiteralPath (Join-Path $target ".sx-deployed") -Value "$stamp`t$p`t$version`t$actual"
        $installed += $p
        if ($keep -gt 0) {
            Get-ChildItem -LiteralPath $backup -Directory -Filter "$p-*" | Sort-Object Name |
                Select-Object -SkipLast $keep | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force }
        }
    }
    Write-Host ""
    Write-Host "Kilde: $source"
    if ($installed.Count) {
        Write-Host "Installeret: $($installed -join ' ')"
        Write-Host "Kør i txAdmin-konsollen: refresh, derefter ensure <produkt> (første gang) eller restart <produkt>"
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
