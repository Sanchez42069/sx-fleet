# SX Police – inventar af en eksisterende FiveM-server på Windows (fase 0.8). LÆSER KUN. Ændrer intet.
#
#   powershell -ExecutionPolicy Bypass -File sx-inventory.ps1 -ServerData "C:\FXServer\server-data" `
#       [-FxServer "C:\FXServer\artifacts"] > sx-inventory.md
#
# Hemmeligheder maskeres som i sx-inventory.sh. Gennemse rapporten, før du deler den.
param(
    [Parameter(Mandatory = $true)][string]$ServerData,
    [string]$FxServer = ""
)
$ErrorActionPreference = "SilentlyContinue"
if (-not (Test-Path -LiteralPath $ServerData -PathType Container)) { Write-Error "Mappen findes ikke: $ServerData"; exit 2 }
$ServerData = (Resolve-Path -LiteralPath $ServerData).Path

function Mask([string]$line) {
    $l = $line
    $l = $l -replace '(?i)(sv_licenseKey\s+"?)[^"\s]+', '$1***MASKERET***'
    $l = $l -replace '(?i)(password=)[^;"]*', '$1***'
    $l = $l -replace '(?i)(mysql://[^:/"]+:)[^@"]+@', '$1***@'
    $l = $l -replace '(?i)(https://(ptb\.|canary\.)?discord(app)?\.com/api/webhooks/)[^"\s]+', '$1***'
    $l = $l -replace 'cfxk_[A-Za-z0-9_]+', 'cfxk_***'
    $l = $l -replace '(?i)^(\s*set[rs]?\s+[A-Za-z0-9_:.-]*(key|pass|token|secret|webhook)[A-Za-z0-9_:.-]*\s+)("?)[^"]*("?)', '$1$3***MASKERET***$4'
    $l = $l -replace '(?i)^(\s*rcon_password\s+).*', '$1***MASKERET***'
    return $l
}

"# SX Police – serverinventar"
""
"- Dato: $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))"
"- System: $((Get-CimInstance Win32_OperatingSystem).Caption) $((Get-CimInstance Win32_OperatingSystem).Version)"
"- CPU-kerner: $((Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum) · RAM: $([math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)) GB"
"- server-data: ``$ServerData``"
""
"## Værktøjer på serveren"
""
foreach ($tool in "git", "gh", "curl.exe", "tar", "mysql", "mariadb", "docker", "node") {
    $cmd = Get-Command $tool
    if ($cmd) { "- ${tool}: $(& $tool --version 2>$null | Select-Object -First 1)" } else { "- ${tool}: findes ikke" }
}
""
"## FXServer"
""
if ($FxServer -and (Test-Path -LiteralPath $FxServer)) {
    "Mappe: ``$FxServer``"
    ""
    '```'
    Get-ChildItem -LiteralPath $FxServer | Select-Object -First 30 | ForEach-Object { "$($_.Mode) $($_.Name)" }
    $exe = Join-Path $FxServer "FXServer.exe"
    if (Test-Path $exe) { "FXServer.exe: $((Get-Item $exe).VersionInfo.FileVersion)" }
    '```'
} else {
    "Ikke angivet. Artifact-nummeret står i txAdmin under Settings → FXServer, eller øverst i serverkonsollen."
}
""
"## Konfiguration (maskeret)"
""
Get-ChildItem -LiteralPath $ServerData -Filter *.cfg -Recurse -Depth 1 -File | Sort-Object FullName | ForEach-Object {
    "### $($_.FullName.Substring($ServerData.Length + 1))"
    ""
    '```'
    Get-Content -LiteralPath $_.FullName | Where-Object { $_.Trim() -ne "" } | ForEach-Object { Mask $_ }
    '```'
    ""
}
"## Resources"
""
"| Kategori | Resource | Version | Forfatter | Manifest |"
"|---|---|---|---|---|"
$res = Join-Path $ServerData "resources"
Get-ChildItem -LiteralPath $res -Recurse -Depth 3 -File -Include fxmanifest.lua, __resource.lua | Sort-Object FullName | ForEach-Object {
    $dir = $_.Directory
    $rel = $dir.FullName.Substring($res.Length + 1)
    $cat = Split-Path $rel -Parent; if (-not $cat) { $cat = "–" }
    $text = Get-Content -LiteralPath $_.FullName -Raw
    $ver = if ($text -match "(?im)^\s*version\s*\(?\s*['""]([^'""]+)") { $Matches[1] } else { "–" }
    $aut = if ($text -match "(?im)^\s*author\s*\(?\s*['""]([^'""]+)") { $Matches[1] } else { "–" }
    "| $cat | $($dir.Name) | $ver | $aut | $($_.Name) |"
}
""
"## Kendte integrationer"
""
$known = "es_extended esx_menu_default esx_policejob esx_license esx_vehicleshop esx_garage oxmysql mysql-async ghmattimysql " +
    "pma-voice mumble-voip saltychat tokovoip yaca ox_lib ox_target qb-target ox_inventory ox_fuel LegacyFuel cdn-fuel " +
    "ps-mdt lb-tablet tk_mdt kartik-mdt redutzu-mdt ps-dispatch cd_dispatch rcore_dispatch core_dispatch qs-dispatch " +
    "lvc luxart_vehicle_control wk_wars2x qbx_core qb-core"
foreach ($r in $known.Split(" ", [StringSplitOptions]::RemoveEmptyEntries)) {
    $hit = Get-ChildItem -LiteralPath $res -Recurse -Depth 3 -Directory -Filter $r | Select-Object -First 1
    if ($hit) { "- **$r** → ``$($hit.FullName.Substring($ServerData.Length + 1))``" }
}
""
"## Mapper i resources/"
""
'```'
Get-ChildItem -LiteralPath $res -Recurse -Depth 1 -Directory | ForEach-Object { $_.FullName.Substring($ServerData.Length + 1) } | Sort-Object | Select-Object -First 200
'```'
