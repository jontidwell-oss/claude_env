Set-StrictMode -Version Latest
$root = Split-Path -Parent $PSScriptRoot
$expected = '1.7.1'
$files = Get-ChildItem $root -Recurse -File | Where-Object {
    $_.Extension -in @('.ps1','.psm1','.md','.txt','.json','.csv','.xml','.html','.bat','.cmd')
}
$stale = @()
foreach ($file in $files) {
    try { $text = Get-Content -LiteralPath $file.FullName -Raw -ErrorAction Stop }
    catch { continue }
    if ($text -match '(?i)\b1\.6\.2\b') {
        $stale += $file.FullName
    }
}
if ($stale.Count -gt 0) {
    $stale | ForEach-Object { Write-Error "Stale version reference found: $_" }
    exit 1
}
Write-Host "Version consistency PASS: v$expected" -ForegroundColor Green
