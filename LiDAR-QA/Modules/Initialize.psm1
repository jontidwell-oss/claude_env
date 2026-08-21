function ConvertTo-LiDARQASafeFolderName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    $safeName = $Name -replace '[<>:"/\\|?*\x00-\x1F]', '_'
    $safeName = $safeName.Trim()
    $safeName = $safeName.TrimEnd([char]'.')

    if ([string]::IsNullOrWhiteSpace($safeName)) {
        $safeName = 'LiDAR_Project'
    }

    if ($safeName -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$') {
        $safeName = "_$safeName"
    }

    return $safeName
}

function Get-LiDARQAProjectName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ResolvedInput
    )

    $projectName = ''

    try {
        $pathRoot = [System.IO.Path]::GetPathRoot($ResolvedInput)
        $relativePath = $ResolvedInput

        if (-not [string]::IsNullOrWhiteSpace($pathRoot) -and $ResolvedInput.Length -ge $pathRoot.Length) {
            $relativePath = $ResolvedInput.Substring($pathRoot.Length)
        }

        $relativePath = $relativePath -replace '^[\\/]+', ''
        $segments = @($relativePath -split '[\\/]' | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })

        # Prefer a project-code-style folder anywhere in the path. This handles both:
        # Q:\11196_01_Sabine\lidar and C:\data\11196_01_Sabine\lidar.
        $codedProject = @($segments | Where-Object { [string]$_ -match '^\d{4,}(?:[_-]\d+)?(?:[_-].*)?$' } | Select-Object -First 1)
        if ($codedProject.Count -gt 0) {
            $projectName = [string]$codedProject[0]
        }
        elseif ($segments.Count -gt 0) {
            # Otherwise use the first folder beneath the drive/share root.
            $projectName = [string]$segments[0]
        }
    }
    catch {
        $projectName = ''
    }

    if ([string]::IsNullOrWhiteSpace($projectName)) {
        $projectName = Split-Path -Path $ResolvedInput -Leaf
    }

    if ([string]::IsNullOrWhiteSpace($projectName)) {
        $projectName = 'LiDAR_Project'
    }

    return (ConvertTo-LiDARQASafeFolderName -Name $projectName)
}

function Initialize-LiDARQA {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [string]$InputFolder,
        [bool]$IncludeSubfolders = $false,
        [int]$MaxParallel = 0,
        [string]$LasInfoPath,
        [string]$ToolRoot,
        [string]$OutputRoot
    )

    if ([string]::IsNullOrWhiteSpace($InputFolder)) {
        $InputFolder = Read-Host 'Enter LAS/LAZ input folder'
    }

    if (-not (Test-Path -LiteralPath $InputFolder -PathType Container)) {
        throw "Input folder does not exist: $InputFolder"
    }

    $resolvedInput = (Resolve-Path -LiteralPath $InputFolder).Path

    if ($MaxParallel -le 0) {
        if ($Settings.ContainsKey('UseRecommendedParallelDefault') -and [bool]$Settings.UseRecommendedParallelDefault) {
            $logicalCores = [Environment]::ProcessorCount
            $reserveCores = 1
            if ($Settings.ContainsKey('ParallelCoreReserve') -and $null -ne $Settings.ParallelCoreReserve) {
                $reserveCores = [int]$Settings.ParallelCoreReserve
            }
            $MaxParallel = $logicalCores - $reserveCores
        }
        else {
            $MaxParallel = [int]$Settings.MaxParallel
        }
    }
    if ($MaxParallel -lt 1) { $MaxParallel = 1 }
    if ($Settings.ContainsKey('MaxParallelHardLimit') -and $null -ne $Settings.MaxParallelHardLimit) {
        $hardLimit = [int]$Settings.MaxParallelHardLimit
        if ($hardLimit -gt 0 -and $MaxParallel -gt $hardLimit) { $MaxParallel = $hardLimit }
    }

    if ([string]::IsNullOrWhiteSpace($LasInfoPath)) {
        $LasInfoPath = [string]$Settings.LasInfoExe
    }

    $lasToolsBinPath = ''
    if ($Settings.ContainsKey('LasToolsBinPath') -and $null -ne $Settings.LasToolsBinPath) {
        $lasToolsBinPath = [string]$Settings.LasToolsBinPath
    }

    $promptForLasInfoPath = $true
    if ($Settings.ContainsKey('PromptForLasInfoPath') -and $null -ne $Settings.PromptForLasInfoPath) {
        $promptForLasInfoPath = [bool]$Settings.PromptForLasInfoPath
    }

    if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
        if ($Settings.ContainsKey('LocalOutputRoot') -and -not [string]::IsNullOrWhiteSpace([string]$Settings.LocalOutputRoot)) {
            $OutputRoot = [string]$Settings.LocalOutputRoot
        }
        else {
            $OutputRoot = 'C:\LiDAR-QA-Output'
        }
    }

    $OutputRoot = [Environment]::ExpandEnvironmentVariables($OutputRoot.Trim())
    if (-not [System.IO.Path]::IsPathRooted($OutputRoot)) {
        throw "LiDAR QA output root must be an absolute path: $OutputRoot"
    }

    $projectName = Get-LiDARQAProjectName -ResolvedInput $resolvedInput
    $projectOutputDir = Join-Path $OutputRoot $projectName

    $outputFolderName = 'QA_Output'
    if ($Settings.ContainsKey('OutputFolderName') -and -not [string]::IsNullOrWhiteSpace([string]$Settings.OutputFolderName)) {
        $outputFolderName = ConvertTo-LiDARQASafeFolderName -Name ([string]$Settings.OutputFolderName)
    }

    $reportsFolderName = 'LASInfo_Reports'
    if ($Settings.ContainsKey('LasInfoReportsFolderName') -and -not [string]::IsNullOrWhiteSpace([string]$Settings.LasInfoReportsFolderName)) {
        $reportsFolderName = ConvertTo-LiDARQASafeFolderName -Name ([string]$Settings.LasInfoReportsFolderName)
    }

    $qualityDir = Join-Path $projectOutputDir $outputFolderName
    $reportDir = Join-Path $qualityDir $reportsFolderName
    $writeTestPath = $null

    try {
        # Creating the deepest directory also creates all missing parent directories.
        New-Item -Path $reportDir -ItemType Directory -Force -ErrorAction Stop | Out-Null

        # Confirm actual file-write permission, not only directory existence.
        $writeTestPath = Join-Path $qualityDir ('.lidarqa_write_test_{0}.tmp' -f ([guid]::NewGuid().ToString('N')))
        Set-Content -LiteralPath $writeTestPath -Value 'LiDAR QA write test' -Encoding ASCII -ErrorAction Stop
        Remove-Item -LiteralPath $writeTestPath -Force -ErrorAction Stop
        $writeTestPath = $null
    }
    catch {
        if (-not [string]::IsNullOrWhiteSpace($writeTestPath) -and (Test-Path -LiteralPath $writeTestPath -PathType Leaf)) {
            Remove-Item -LiteralPath $writeTestPath -Force -ErrorAction SilentlyContinue
        }

        throw @"
LiDAR QA could not create or write to its local output folder.

Requested output:
$qualityDir

Windows error:
$($_.Exception.Message)

Change LocalOutputRoot in Settings\DefaultQASettings.ps1 or run with -OutputRoot <path>.
"@
    }

    [pscustomobject]@{
        Version              = [string]$Settings.Version
        TargetDir            = $resolvedInput
        OutputRoot           = $OutputRoot
        ProjectName          = $projectName
        ProjectOutputDir     = $projectOutputDir
        QualityDir           = $qualityDir
        LasInfoReportsDir    = $reportDir
        IncludeSubfolders    = [bool]$IncludeSubfolders
        MaxParallel          = [int]$MaxParallel
        LogicalCores         = [int][Environment]::ProcessorCount
        LasInfoPath          = $LasInfoPath
        LasToolsBinPath      = $lasToolsBinPath
        PromptForLasInfoPath = [bool]$promptForLasInfoPath
        ToolRoot             = $ToolRoot
        Settings             = $Settings
        StartTime            = Get-Date
    }
}

Export-ModuleMember -Function `
    ConvertTo-LiDARQASafeFolderName, `
    Get-LiDARQAProjectName, `
    Initialize-LiDARQA
