Set-StrictMode -Version Latest

function Find-VoronoiPython {
    [CmdletBinding()]
    param([string]$PythonPath = 'python')

    $candidates = @()
    if (-not [string]::IsNullOrWhiteSpace($PythonPath)) { $candidates += $PythonPath }
    $candidates += @('python','py')

    foreach ($candidate in @($candidates | Select-Object -Unique)) {
        try {
            if ($candidate -eq 'py') {
                & $candidate -3 -c "import sys; print(sys.executable)" 2>$null | Select-Object -First 1
                if ($LASTEXITCODE -eq 0) { return 'py -3' }
            }
            else {
                $resolved = Get-Command $candidate -ErrorAction SilentlyContinue
                if ($null -ne $resolved) { return $resolved.Source }
            }
        }
        catch { }
    }
    return $null
}

function Test-VoronoiPythonEnvironment {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$PythonExecutable)

    try {
        if ($PythonExecutable -eq 'py -3') {
            $output = & py -3 -c "import numpy, scipy, shapely; print('OK')" 2>&1
        }
        else {
            $output = & $PythonExecutable -c "import numpy, scipy, shapely; print('OK')" 2>&1
        }
        return ([int]$LASTEXITCODE -eq 0 -and (($output -join ' ') -match 'OK'))
    }
    catch { return $false }
}

function Get-VoronoiArgumentList {
    param([Parameter(Mandatory=$true)][string]$PythonExecutable)
    if ($PythonExecutable -eq 'py -3') { return @('py','-3') }
    return @($PythonExecutable)
}

function Invoke-VoronoiDensityQa {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object[]]$Records,
        [Parameter(Mandatory=$true)][System.IO.FileInfo[]]$Files,
        [Parameter(Mandatory=$true)][string]$OutputDirectory,
        [Parameter(Mandatory=$true)][hashtable]$Settings,
        [string]$LasToolsBinPath,
        [string]$ToolRoot
    )

    $enabled = $false
    if ($Settings.ContainsKey('EnableVoronoiDensity')) { $enabled = [bool]$Settings.EnableVoronoiDensity }
    if (-not $enabled) {
        return [pscustomobject]@{ Records=@($Records); Rows=@(); Summary=[pscustomobject]@{ VoronoiEnabled=$false; VoronoiStatus='DISABLED' } }
    }

    $pythonSetting = 'python'
    if ($Settings.ContainsKey('PythonExe') -and -not [string]::IsNullOrWhiteSpace([string]$Settings.PythonExe)) { $pythonSetting = [string]$Settings.PythonExe }
    $python = Find-VoronoiPython -PythonPath $pythonSetting
    if ($null -eq $python) {
        throw 'Voronoi density is enabled, but Python was not found. Set PythonExe in Settings\DefaultQASettings.ps1.'
    }
    if (-not (Test-VoronoiPythonEnvironment -PythonExecutable $python)) {
        throw 'Voronoi density is enabled, but Python is missing numpy, scipy, or shapely. Install those packages in the configured Python environment.'
    }

    $las2txt = $null
    $binCandidates = @()
    if (-not [string]::IsNullOrWhiteSpace($LasToolsBinPath)) { $binCandidates += (Join-Path $LasToolsBinPath 'las2txt64.exe') }
    if (-not [string]::IsNullOrWhiteSpace($ToolRoot)) { $binCandidates += (Join-Path $ToolRoot 'LAStools\bin\las2txt64.exe') }
    $binCandidates += @('las2txt64.exe','las2txt.exe')
    foreach ($candidate in @($binCandidates | Select-Object -Unique)) {
        try {
            if ([System.IO.Path]::IsPathRooted($candidate)) {
                if (Test-Path -LiteralPath $candidate -PathType Leaf) { $las2txt = $candidate; break }
            }
            else {
                $cmd = Get-Command $candidate -ErrorAction SilentlyContinue
                if ($null -ne $cmd) { $las2txt = $cmd.Source; break }
            }
        }
        catch { }
    }
    if ($null -eq $las2txt) { throw 'Voronoi density is enabled, but las2txt64.exe was not found. Add the LAStools bin folder to LasToolsBinPath or PATH.' }

    $scriptPath = Join-Path $ToolRoot 'Scripts\voronoi_density.py'
    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw "Voronoi helper script not found: $scriptPath" }

    $sampleMax = 50000
    if ($Settings.ContainsKey('VoronoiMaxPointsPerTile')) { $sampleMax = [math]::Max(1000,[int]$Settings.VoronoiMaxPointsPerTile) }
    $seedBase = 173
    if ($Settings.ContainsKey('VoronoiRandomSeed')) { $seedBase = [int]$Settings.VoronoiRandomSeed }

    $vorDir = Join-Path $OutputDirectory 'Voronoi'
    New-Item -Path $vorDir -ItemType Directory -Force -ErrorAction Stop | Out-Null

    $recordBySource = @{}
    foreach ($r in @($Records)) {
        if ($r.PSObject.Properties['SourceFile'] -and -not [string]::IsNullOrWhiteSpace([string]$r.SourceFile)) {
            $recordBySource[[string]$r.SourceFile] = $r
        }
    }

    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($file in @($Files)) {
        $record = $null
        if ($recordBySource.ContainsKey($file.FullName)) { $record = $recordBySource[$file.FullName] }
        if ($null -eq $record) { continue }

        $base = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
        $safeBase = $base -replace '[^A-Za-z0-9_.-]','_'
        $sha1 = New-Object System.Security.Cryptography.SHA1Managed
        try { $pathHash = [BitConverter]::ToString($sha1.ComputeHash([Text.Encoding]::UTF8.GetBytes($file.FullName))).Replace('-','').Substring(0,10) } finally { $sha1.Dispose() }
        $safeBase = '{0}_{1}' -f $safeBase,$pathHash
        $samplePath = Join-Path $vorDir ($safeBase + '.first_returns.csv')
        $jsonPath = Join-Path $vorDir ($safeBase + '.voronoi.json')

        $firstCount = 0L
        if ($record.PSObject.Properties['FirstReturnCount'] -and $null -ne $record.FirstReturnCount) { $firstCount = [int64]$record.FirstReturnCount }
        $minx = $record.MinX; $miny = $record.MinY; $maxx = $record.MaxX; $maxy = $record.MaxY
        if ($firstCount -le 0 -or $null -eq $minx -or $null -eq $miny -or $null -eq $maxx -or $null -eq $maxy) {
            continue
        }

        $fraction = 1.0
        if ($firstCount -gt $sampleMax) { $fraction = [double]$sampleMax / [double]$firstCount }
        $seed = $seedBase + ([math]::Abs($file.FullName.GetHashCode()) % 100000)

        try {
            $args = @('-i',$file.FullName,'-first_only')
            if ($fraction -lt 0.999999) { $args += @('-keep_random_fraction',[string]::Format([Globalization.CultureInfo]::InvariantCulture,'{0:R}',$fraction),[string]$seed) }
            $args += @('-parse','xy','-sep','comma','-o',$samplePath)
            $null = & $las2txt @args 2>&1
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $samplePath -PathType Leaf)) { throw "las2txt failed with exit code $LASTEXITCODE." }

            $pyArgs = @(
                (Join-Path $ToolRoot 'Scripts\voronoi_density.py'),
                '--input',$samplePath,
                '--minx',[string]$minx,'--miny',[string]$miny,
                '--maxx',[string]$maxx,'--maxy',[string]$maxy,
                '--first-return-count',[string]$firstCount,
                '--sample-fraction',[string]::Format([Globalization.CultureInfo]::InvariantCulture,'{0:R}',$fraction),
                '--output-json',$jsonPath
            )
            if ($python -eq 'py -3') { & py -3 @pyArgs 2>&1 | Out-Null }
            else { & $python @pyArgs 2>&1 | Out-Null }
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $jsonPath -PathType Leaf)) { throw 'Python Voronoi calculation failed.' }

            $result = Get-Content -LiteralPath $jsonPath -Raw | ConvertFrom-Json
            $status = if ([bool]$result.Success) { 'PASS' } else { 'FAIL' }
            $row = [pscustomobject]@{
                FileName=$record.FileName; SourceFile=$record.SourceFile
                VoronoiStatus=$status; VoronoiMessage=$result.Message
                VoronoiCellCount=$result.CellCount; VoronoiInteriorCellCount=$result.InteriorCellCount
                VoronoiUniqueXYCount=$result.UniqueXYCount; VoronoiDuplicateXYCount=$result.DuplicateXYCount
                VoronoiSampleFraction=$result.SampleFraction
                VoronoiLocalDensityMean=$result.LocalDensityMean; VoronoiLocalDensityMedian=$result.LocalDensityMedian
                VoronoiLocalDensityP05=$result.LocalDensityP05; VoronoiLocalDensityP95=$result.LocalDensityP95
                VoronoiSpacingMean=$result.SpacingMean; VoronoiSpacingMedian=$result.SpacingMedian
                VoronoiSpacingP05=$result.SpacingP05; VoronoiSpacingP95=$result.SpacingP95
                VoronoiInteriorCellAreaMean=$result.InteriorCellAreaMean; VoronoiInteriorCellAreaMedian=$result.InteriorCellAreaMedian
                VoronoiAreaCoverage=$result.AreaCoverage; VoronoiMethod=$result.Method
                HorizontalUnit=$(if ($record.PSObject.Properties['HorizontalUnit']) {$record.HorizontalUnit} else {$null})
            }
            $rows.Add($row) | Out-Null

            foreach ($p in @($row.PSObject.Properties)) {
                if ($p.Name -like 'Voronoi*' -and $p.Name -ne 'VoronoiStatus' -and $p.Name -ne 'VoronoiMessage' -and $p.Name -ne 'VoronoiMethod') {
                    if ($record.PSObject.Properties[$p.Name]) { $record.$($p.Name) = $p.Value }
                    else { $record | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value }
                }
            }
            if (-not $record.PSObject.Properties['VoronoiStatus']) { $record | Add-Member -NotePropertyName VoronoiStatus -NotePropertyValue $status } else { $record.VoronoiStatus=$status }
            if (-not $record.PSObject.Properties['VoronoiMessage']) { $record | Add-Member -NotePropertyName VoronoiMessage -NotePropertyValue ([string]$result.Message) } else { $record.VoronoiMessage=[string]$result.Message }
        }
        catch {
            $row = [pscustomobject]@{ FileName=$record.FileName; SourceFile=$record.SourceFile; VoronoiStatus='FAIL'; VoronoiMessage=$_.Exception.Message; VoronoiCellCount=0; VoronoiInteriorCellCount=0; VoronoiUniqueXYCount=0; VoronoiDuplicateXYCount=0; VoronoiSampleFraction=$fraction }
            $rows.Add($row) | Out-Null
            if ($record.PSObject.Properties['VoronoiStatus']) { $record.VoronoiStatus='FAIL'; $record.VoronoiMessage=$_.Exception.Message }
            else { $record | Add-Member -NotePropertyName VoronoiStatus -NotePropertyValue 'FAIL'; $record | Add-Member -NotePropertyName VoronoiMessage -NotePropertyValue $_.Exception.Message }
        }
        finally {
            if (Test-Path -LiteralPath $samplePath -PathType Leaf) { Remove-Item -LiteralPath $samplePath -Force -ErrorAction SilentlyContinue }
        }
    }

    $successful = @($rows | Where-Object { $_.VoronoiStatus -eq 'PASS' })
    $summary = [ordered]@{
        VoronoiEnabled=$true
        VoronoiStatus=$(if ($successful.Count -eq $rows.Count -and $rows.Count -gt 0) {'PASS'} elseif ($successful.Count -gt 0) {'PARTIAL'} else {'FAIL'})
        VoronoiTileCount=$rows.Count
        VoronoiSuccessfulTileCount=$successful.Count
        VoronoiFailedTileCount=@($rows | Where-Object {$_.VoronoiStatus -eq 'FAIL'}).Count
        VoronoiLocalDensityMedian=$(if ($successful.Count -gt 0) {[math]::Round((@($successful | ForEach-Object {[double]$_.VoronoiLocalDensityMedian} | Measure-Object -Average).Average),6)} else {$null})
        VoronoiSpacingMedian=$(if ($successful.Count -gt 0) {[math]::Round((@($successful | ForEach-Object {[double]$_.VoronoiSpacingMedian} | Measure-Object -Average).Average),6)} else {$null})
    }

    return [pscustomobject]@{ Records=@($Records); Rows=$rows.ToArray(); Summary=[pscustomobject]$summary }
}

Export-ModuleMember -Function Invoke-VoronoiDensityQa
