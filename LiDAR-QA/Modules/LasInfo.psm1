function Get-WritableOutputDirectory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PreferredPath,

        # Retained for compatibility with v1.5.4 callers. Automatic fallback is intentionally disabled.
        [string]$FallbackRoot = ''
    )

    $writeTestPath = $null

    try {
        New-Item -Path $PreferredPath -ItemType Directory -Force -ErrorAction Stop | Out-Null
        $writeTestPath = Join-Path $PreferredPath ('.lidarqa_write_test_{0}.tmp' -f ([guid]::NewGuid().ToString('N')))
        Set-Content -LiteralPath $writeTestPath -Value 'LiDAR QA write test' -Encoding ASCII -ErrorAction Stop
        Remove-Item -LiteralPath $writeTestPath -Force -ErrorAction Stop
        $writeTestPath = $null
        return (Resolve-Path -LiteralPath $PreferredPath -ErrorAction Stop).Path
    }
    catch {
        if (-not [string]::IsNullOrWhiteSpace($writeTestPath) -and (Test-Path -LiteralPath $writeTestPath -PathType Leaf)) {
            Remove-Item -LiteralPath $writeTestPath -Force -ErrorAction SilentlyContinue
        }

        throw @"
LiDAR QA cannot write lasinfo reports to:
$PreferredPath

Windows error:
$($_.Exception.Message)

The output directory should come from Initialize-LiDARQA, normally under C:\LiDAR-QA-Output\<project>\QA_Output.
"@
    }
}

function Test-LasInfoCandidatePath {
    <#
    .SYNOPSIS
        Returns $true if the given path points to an existing file that can be treated as lasinfo.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $false
    }

    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
            return $false
        }

        # Basic sanity: must be an executable (or at least a file with .exe extension on Windows)
        $ext = [System.IO.Path]::GetExtension($Path)
        if ($ext -and $ext -notin @('.exe', '.bat', '.cmd')) {
            # Allow non-.exe only if Get-Command later resolves it; for direct paths we prefer .exe
            return $false
        }

        return $true
    }
    catch {
        return $false
    }
}

function New-LasInfoReportName {
    <#
    .SYNOPSIS
        Builds a collision-resistant report file name from a LAS/LAZ file relative to the input root.
        Hierarchy is preserved by replacing path separators with double underscores.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [System.IO.FileInfo]$File,

        [Parameter(Mandatory = $true)]
        [string]$RootFolder
    )

    $relative = $File.Name   # fallback

    try {
        $rootResolved = $null
        try {
            $rootResolved = (Resolve-Path -LiteralPath $RootFolder -ErrorAction Stop).Path
        }
        catch {
            $rootResolved = $RootFolder
        }

        $full = $File.FullName
        if ($full.StartsWith($rootResolved, [System.StringComparison]::OrdinalIgnoreCase)) {
            $relative = $full.Substring($rootResolved.Length).TrimStart('\', '/')
        }
        else {
            $relative = $File.Name
        }
    }
    catch {
        $relative = $File.Name
    }

    # Sanitize for Windows file name while keeping hierarchy information
    $safe = $relative `
        -replace '[\\/]+', '__' `
        -replace '[:*?"<>|]', '_' `
        -replace '\s+', '_'

    # Ensure we end up with a .txt report name
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($safe)
    if ([string]::IsNullOrWhiteSpace($baseName)) {
        $baseName = $File.BaseName
    }

    # Guard against extremely long names (Windows MAX_PATH practical limit for the leaf)
    if ($baseName.Length -gt 180) {
        $hash = [System.BitConverter]::ToString(
            [System.Security.Cryptography.SHA1]::Create().ComputeHash(
                [System.Text.Encoding]::UTF8.GetBytes($baseName)
            )
        ).Replace('-', '').Substring(0, 10)
        $baseName = $baseName.Substring(0, 160) + '_' + $hash
    }

    return "$baseName.txt"
}

function Find-LasInfoExecutable {
    <#
    .SYNOPSIS
        Locates lasinfo64.exe (or lasinfo.exe) using the same search order described in the README.
    .DESCRIPTION
        Search order:
          1. Explicit full path supplied in -LasInfoPath
          2. -LasToolsBinPath + executable name
          3. <ToolRoot>\LAStools\bin\
          4. PATH (via Get-Command)
          5. Interactive prompt (if -PromptIfMissing is $true)
    #>
    [CmdletBinding()]
    param(
        [string]$LasInfoPath = 'lasinfo64.exe',
        [string]$LasToolsBinPath = '',
        [string]$ToolRoot = '',
        [bool]$PromptIfMissing = $true
    )

    $candidates = New-Object System.Collections.Generic.List[string]

    $leafName = 'lasinfo64.exe'
    if (-not [string]::IsNullOrWhiteSpace($LasInfoPath)) {
        $leafName = [System.IO.Path]::GetFileName($LasInfoPath)
        if ([string]::IsNullOrWhiteSpace($leafName)) {
            $leafName = 'lasinfo64.exe'
        }
    }

    # 1. Explicit rooted path
    if (-not [string]::IsNullOrWhiteSpace($LasInfoPath) -and [System.IO.Path]::IsPathRooted($LasInfoPath)) {
        $candidates.Add($LasInfoPath.Trim()) | Out-Null
    }

    # 2. LasToolsBinPath variants
    if (-not [string]::IsNullOrWhiteSpace($LasToolsBinPath)) {
        $bin = $LasToolsBinPath.TrimEnd('\', '/')
        $candidates.Add((Join-Path $bin $leafName)) | Out-Null
        $candidates.Add((Join-Path $bin 'lasinfo64.exe')) | Out-Null
        $candidates.Add((Join-Path $bin 'lasinfo.exe')) | Out-Null
    }

    # 3. Portable location next to the toolkit
    if (-not [string]::IsNullOrWhiteSpace($ToolRoot)) {
        $portableBin = Join-Path $ToolRoot 'LAStools\bin'
        $candidates.Add((Join-Path $portableBin 'lasinfo64.exe')) | Out-Null
        $candidates.Add((Join-Path $portableBin 'lasinfo.exe')) | Out-Null
        if ($leafName -ne 'lasinfo64.exe' -and $leafName -ne 'lasinfo.exe') {
            $candidates.Add((Join-Path $portableBin $leafName)) | Out-Null
        }
    }

    # 4. Bare names for PATH lookup
    $candidates.Add($leafName) | Out-Null
    $candidates.Add('lasinfo64.exe') | Out-Null
    $candidates.Add('lasinfo.exe') | Out-Null

    # Deduplicate while preserving order
    $seen = @{}
    $unique = @()
    foreach ($c in $candidates) {
        if ([string]::IsNullOrWhiteSpace($c)) { continue }
        $key = $c.ToLowerInvariant()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $unique += $c
        }
    }

    foreach ($candidate in $unique) {
        if ([System.IO.Path]::IsPathRooted($candidate)) {
            if (Test-LasInfoCandidatePath -Path $candidate) {
                try {
                    return (Resolve-Path -LiteralPath $candidate).Path
                }
                catch {
                    return $candidate
                }
            }
        }
        else {
            # Search PATH
            $cmd = Get-Command -Name $candidate -CommandType Application -ErrorAction SilentlyContinue |
                   Select-Object -First 1
            if ($null -ne $cmd -and -not [string]::IsNullOrWhiteSpace($cmd.Source)) {
                if (Test-LasInfoCandidatePath -Path $cmd.Source) {
                    return $cmd.Source
                }
            }
        }
    }

    # 5. Interactive fallback (only when a console is available and prompting is allowed)
    $canPrompt = $false
    try {
        $canPrompt = [bool]$PromptIfMissing -and [Environment]::UserInteractive -and $Host.Name -ne 'ServerRemoteHost'
    }
    catch {
        $canPrompt = [bool]$PromptIfMissing
    }

    if ($canPrompt) {
        Write-Host ''
        Write-Host 'lasinfo executable was not found automatically.'
        Write-Host 'Searched locations:'
        Write-Host '  - Explicit -LasInfoPath / -LasToolsBinPath'
        Write-Host '  - <toolkit>\LAStools\bin\'
        Write-Host '  - system PATH'
        Write-Host ''
        $userPath = Read-Host 'Enter full path to lasinfo64.exe (or press Enter to abort)'
        if (-not [string]::IsNullOrWhiteSpace($userPath)) {
            $trimmed = $userPath.Trim().Trim('"')
            if (Test-LasInfoCandidatePath -Path $trimmed) {
                try {
                    return (Resolve-Path -LiteralPath $trimmed).Path
                }
                catch {
                    return $trimmed
                }
            }
            else {
                Write-Warning "The path you entered does not exist or is not a usable executable: $trimmed"
            }
        }
    }

    throw @"
Could not locate lasinfo executable.

Options:
  1. Pass -LasToolsBinPath 'C:\path\to\LAStools\bin'
  2. Place LAStools under the toolkit folder:
       <toolkit>\LAStools\bin\lasinfo64.exe
  3. Add the LAStools bin folder to your system PATH
"@
}

function Invoke-SingleLasInfo {
    <#
    .SYNOPSIS
        Runs lasinfo against one file and returns a result object.
        Shared by both the PowerShell 5.1 (Start-Job) and PowerShell 7+ (ForEach-Object -Parallel) paths.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$LasInfoExe,
        [Parameter(Mandatory = $true)][string]$InputFile,
        [Parameter(Mandatory = $true)][string]$OutputFile,
        [bool]$UseComputeDensity = $true
    )

    $messages = @()
    $exitCode = -1

    try {
        $argsList = @('-i', $InputFile)
        if ([bool]$UseComputeDensity) {
            $argsList += '-compute_density'
        }
        $argsList += @('-o', $OutputFile, '-otxt')

        $messages = & $LasInfoExe @argsList 2>&1
        $exitCode = $LASTEXITCODE
        if ($null -eq $exitCode) { $exitCode = 0 }

        $success = $false
        if ((Test-Path -LiteralPath $OutputFile -PathType Leaf) -and ([int]$exitCode -eq 0)) {
            $len = (Get-Item -LiteralPath $OutputFile).Length
            $success = ($len -gt 50)
        }

        # Remove partial / empty / failed report files so the reports folder stays clean
        if (-not $success -and (Test-Path -LiteralPath $OutputFile -PathType Leaf)) {
            try { Remove-Item -LiteralPath $OutputFile -Force -ErrorAction SilentlyContinue } catch { }
        }

        return [pscustomobject]@{
            SourceFile = $InputFile
            ReportPath = $OutputFile
            ExitCode   = [int]$exitCode
            Success    = $success
            Message    = (($messages | ForEach-Object { "$_" }) -join ' ')
        }
    }
    catch {
        if (Test-Path -LiteralPath $OutputFile -PathType Leaf) {
            try { Remove-Item -LiteralPath $OutputFile -Force -ErrorAction SilentlyContinue } catch { }
        }

        return [pscustomobject]@{
            SourceFile = $InputFile
            ReportPath = $OutputFile
            ExitCode   = -1
            Success    = $false
            Message    = $_.Exception.Message
        }
    }
}

function Invoke-LasInfoBatch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [System.IO.FileInfo[]]$Files,

        [Parameter(Mandatory = $true)]
        [string]$OutputDirectory,

        [Parameter(Mandatory = $true)]
        [string]$RootFolder,

        [string]$LasInfoPath = 'lasinfo64.exe',
        [string]$LasToolsBinPath,
        [string]$ToolRoot,
        [bool]$PromptForLasInfoPath = $true,
        [int]$MaxParallel = 1,
        [bool]$ComputeDensity = $true
    )

    if ($Files.Count -eq 0) {
        return @()
    }

    $OutputDirectory = Get-WritableOutputDirectory -PreferredPath $OutputDirectory
    $exe = Find-LasInfoExecutable `
        -LasInfoPath $LasInfoPath `
        -LasToolsBinPath $LasToolsBinPath `
        -ToolRoot $ToolRoot `
        -PromptIfMissing $PromptForLasInfoPath

    if ($MaxParallel -lt 1) { $MaxParallel = 1 }

    $usePs7Parallel = $false
    try {
        if ($PSVersionTable.PSVersion.Major -ge 7) {
            $usePs7Parallel = $true
        }
    }
    catch { }

    $engineLabel = if ($usePs7Parallel) { 'PowerShell 7+ ForEach-Object -Parallel' } else { 'PowerShell 5.1 Start-Job' }

    Write-Host "Using lasinfo executable: $exe"
    Write-Host "Parallel engine        : $engineLabel"
    Write-Host "Parallel jobs          : $MaxParallel"
    Write-Host "Reports directory      : $OutputDirectory"
    Write-Host ''

    $total = $Files.Count
    $workItems = @()
    foreach ($file in $Files) {
        $reportName = New-LasInfoReportName -File $file -RootFolder $RootFolder
        $outFile    = Join-Path $OutputDirectory $reportName
        $workItems += [pscustomobject]@{
            SourceFile = $file.FullName
            ReportPath = $outFile
        }
    }

    $results = New-Object System.Collections.Generic.List[object]

    if ($usePs7Parallel) {
        # ---------- PowerShell 7+ path (significantly lower overhead) ----------
        $parallelResults = $workItems | ForEach-Object -ThrottleLimit $MaxParallel -Parallel {
            $item = $_
            $LasInfoExe = $using:exe
            $UseComputeDensity = $using:ComputeDensity
            $totalCount = $using:total

            $messages = @()
            $exitCode = -1
            $success = $false

            try {
                $argsList = @('-i', $item.SourceFile)
                if ([bool]$UseComputeDensity) { $argsList += '-compute_density' }
                $argsList += @('-o', $item.ReportPath, '-otxt')

                $messages = & $LasInfoExe @argsList 2>&1
                $exitCode = $LASTEXITCODE
                if ($null -eq $exitCode) { $exitCode = 0 }

                if ((Test-Path -LiteralPath $item.ReportPath -PathType Leaf) -and ([int]$exitCode -eq 0)) {
                    $len = (Get-Item -LiteralPath $item.ReportPath).Length
                    $success = ($len -gt 50)
                }

                if (-not $success -and (Test-Path -LiteralPath $item.ReportPath -PathType Leaf)) {
                    try { Remove-Item -LiteralPath $item.ReportPath -Force -ErrorAction SilentlyContinue } catch { }
                }
            }
            catch {
                if (Test-Path -LiteralPath $item.ReportPath -PathType Leaf) {
                    try { Remove-Item -LiteralPath $item.ReportPath -Force -ErrorAction SilentlyContinue } catch { }
                }
                $exitCode = -1
                $messages = @($_.Exception.Message)
            }

            $status = if ($success) { 'OK' } else { 'FAIL' }
            $name = [System.IO.Path]::GetFileName($item.SourceFile)
            # Progress is approximate under parallel execution
            Write-Host ("  [..] {0}  ({1})" -f $name, $status)

            [pscustomobject]@{
                SourceFile = $item.SourceFile
                ReportPath = $item.ReportPath
                ExitCode   = [int]$exitCode
                Success    = $success
                Message    = (($messages | ForEach-Object { "$_" }) -join ' ')
            }
        }

        foreach ($r in @($parallelResults)) {
            $results.Add($r) | Out-Null
        }
    }
    else {
        # ---------- PowerShell 5.1 path (Start-Job throttle) ----------
        $jobs = New-Object System.Collections.Generic.List[object]
        $completed = 0

        foreach ($item in $workItems) {
            $job = Start-Job -ScriptBlock {
                param($LasInfoExe, $InputFile, $OutputFile, $UseComputeDensity)

                $messages = @()
                $exitCode = -1

                try {
                    $argsList = @('-i', $InputFile)
                    if ([bool]$UseComputeDensity) { $argsList += '-compute_density' }
                    $argsList += @('-o', $OutputFile, '-otxt')

                    $messages = & $LasInfoExe @argsList 2>&1
                    $exitCode = $LASTEXITCODE
                    if ($null -eq $exitCode) { $exitCode = 0 }

                    $success = $false
                    if ((Test-Path -LiteralPath $OutputFile -PathType Leaf) -and ([int]$exitCode -eq 0)) {
                        $len = (Get-Item -LiteralPath $OutputFile).Length
                        $success = ($len -gt 50)
                    }

                    if (-not $success -and (Test-Path -LiteralPath $OutputFile -PathType Leaf)) {
                        try { Remove-Item -LiteralPath $OutputFile -Force -ErrorAction SilentlyContinue } catch { }
                    }

                    [pscustomobject]@{
                        SourceFile = $InputFile
                        ReportPath = $OutputFile
                        ExitCode   = [int]$exitCode
                        Success    = $success
                        Message    = (($messages | ForEach-Object { "$_" }) -join ' ')
                    }
                }
                catch {
                    if (Test-Path -LiteralPath $OutputFile -PathType Leaf) {
                        try { Remove-Item -LiteralPath $OutputFile -Force -ErrorAction SilentlyContinue } catch { }
                    }

                    [pscustomobject]@{
                        SourceFile = $InputFile
                        ReportPath = $OutputFile
                        ExitCode   = -1
                        Success    = $false
                        Message    = $_.Exception.Message
                    }
                }
            } -ArgumentList $exe, $item.SourceFile, $item.ReportPath, $ComputeDensity

            $jobs.Add($job) | Out-Null

            while ((@($jobs | Where-Object { $_.State -eq 'Running' }).Count) -ge $MaxParallel) {
                Start-Sleep -Milliseconds 200
                $finished = @($jobs | Where-Object { $_.State -ne 'Running' })
                foreach ($done in $finished) {
                    $received = Receive-Job -Job $done -ErrorAction SilentlyContinue
                    foreach ($r in @($received)) {
                        $results.Add($r) | Out-Null
                        $completed++
                        $status = if ($r.Success) { 'OK' } else { 'FAIL' }
                        Write-Host ("  [{0}/{1}] {2}  ({3})" -f $completed, $total, [System.IO.Path]::GetFileName($r.SourceFile), $status)
                    }
                    Remove-Job -Job $done -Force -ErrorAction SilentlyContinue
                    [void]$jobs.Remove($done)
                }
            }
        }

        while ($jobs.Count -gt 0) {
            Start-Sleep -Milliseconds 200
            $finished = @($jobs | Where-Object { $_.State -ne 'Running' })
            foreach ($done in $finished) {
                $received = Receive-Job -Job $done -ErrorAction SilentlyContinue
                foreach ($r in @($received)) {
                    $results.Add($r) | Out-Null
                    $completed++
                    $status = if ($r.Success) { 'OK' } else { 'FAIL' }
                    Write-Host ("  [{0}/{1}] {2}  ({3})" -f $completed, $total, [System.IO.Path]::GetFileName($r.SourceFile), $status)
                }
                Remove-Job -Job $done -Force -ErrorAction SilentlyContinue
                [void]$jobs.Remove($done)
            }
        }
    }

    $manifestPath = Join-Path $OutputDirectory 'Report_Manifest.csv'
    $results | Sort-Object SourceFile | Export-Csv -Path $manifestPath -NoTypeInformation -Encoding UTF8

    $okCount = @($results | Where-Object { $_.Success }).Count
    $failCount = $total - $okCount
    Write-Host ''
    Write-Host ("lasinfo complete: {0} succeeded, {1} failed (of {2})" -f $okCount, $failCount, $total)

    if ($failCount -gt 0) {
        Write-Host ''
        Write-Host 'Failed files:'
        foreach ($f in @($results | Where-Object { -not $_.Success } | Sort-Object SourceFile)) {
            $shortMsg = if ([string]::IsNullOrWhiteSpace($f.Message)) { '(no message)' } else { $f.Message.Substring(0, [Math]::Min(120, $f.Message.Length)) }
            Write-Host ("  - {0}  (exit {1}): {2}" -f [System.IO.Path]::GetFileName($f.SourceFile), $f.ExitCode, $shortMsg)
        }
        Write-Host ''
        Write-Host 'See Report_Manifest.csv for full details.'
    }

    return @($results | Sort-Object SourceFile)
}

Export-ModuleMember -Function `
    Get-WritableOutputDirectory, `
    Test-LasInfoCandidatePath, `
    Find-LasInfoExecutable, `
    New-LasInfoReportName, `
    Invoke-SingleLasInfo, `
    Invoke-LasInfoBatch
