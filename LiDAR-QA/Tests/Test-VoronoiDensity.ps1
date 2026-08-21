$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$scriptPath = Join-Path $root 'Scripts\voronoi_density.py'

if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
    throw "Voronoi helper script not found: $scriptPath"
}

$python = Get-Command python -ErrorAction SilentlyContinue
if ($null -eq $python) {
    Write-Warning 'Voronoi test skipped: python was not found.'
    return
}

$envCheck = & $python.Source -c "import numpy, scipy, shapely; print('OK')" 2>&1
if ($LASTEXITCODE -ne 0 -or (($envCheck -join ' ') -notmatch 'OK')) {
    Write-Warning 'Voronoi test skipped: numpy, scipy, or shapely is not installed.'
    return
}

$temp = Join-Path $env:TEMP ('LiDARQA_VoronoiTest_' + [guid]::NewGuid().ToString('N'))
New-Item -Path $temp -ItemType Directory -Force | Out-Null
try {
    $csv = Join-Path $temp 'points.csv'
    $json = Join-Path $temp 'result.json'

    $rng = [System.Random]::new(42)
    $lines = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt 200; $i++) {
        $x = $rng.NextDouble()
        $y = $rng.NextDouble()
        $lines.Add(('{0:R},{1:R}' -f $x,$y)) | Out-Null
    }
    Set-Content -LiteralPath $csv -Value $lines -Encoding ASCII

    & $python.Source $scriptPath `
        --input $csv `
        --minx 0 --miny 0 --maxx 1 --maxy 1 `
        --first-return-count 200 `
        --sample-fraction 1 `
        --output-json $json | Out-Null

    if ($LASTEXITCODE -ne 0) { throw 'Voronoi helper returned a non-zero exit code.' }
    if (-not (Test-Path -LiteralPath $json -PathType Leaf)) { throw 'Voronoi result JSON was not created.' }

    $result = Get-Content -LiteralPath $json -Raw | ConvertFrom-Json
    if (-not [bool]$result.Success) { throw "Voronoi helper reported failure: $($result.Message)" }
    if ([int]$result.UniqueXYCount -ne 200) { throw "Expected 200 unique points, got $($result.UniqueXYCount)." }
    if ([int]$result.InteriorCellCount -lt 4) { throw 'Expected at least four interior Voronoi cells.' }
    if ($null -eq $result.LocalDensityMedian) { throw 'Voronoi local density median was not calculated.' }
    if ($null -eq $result.SpacingMedian) { throw 'Voronoi spacing median was not calculated.' }

    Write-Host 'Voronoi density test: PASS' -ForegroundColor Green
}
finally {
    if (Test-Path -LiteralPath $temp) {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
