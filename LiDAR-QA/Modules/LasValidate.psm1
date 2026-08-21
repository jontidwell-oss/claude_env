Set-StrictMode -Version Latest

function Resolve-LasValidateExecutable {
    [CmdletBinding()]
    param(
        [string]$LasToolsBinPath,
        [string]$LasValidatePath
    )
    $candidates = @()
    if ($LasValidatePath) { $candidates += $LasValidatePath }
    if ($LasToolsBinPath) {
        $candidates += (Join-Path $LasToolsBinPath 'lasvalidate64.exe')
        $candidates += (Join-Path $LasToolsBinPath 'lasvalidate.exe')
    }
    foreach ($name in @('lasvalidate64.exe','lasvalidate.exe')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { $candidates += $cmd.Source }
    }
    foreach ($candidate in @($candidates)) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    return $null
}

function Invoke-LasValidateBatch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Files,
        [Parameter(Mandatory)][string]$OutputDirectory,
        [string]$LasToolsBinPath,
        [string]$LasValidatePath,
        [int]$MaxParallel = 4,
        [switch]$SkipExecution
    )

    New-Item -Path $OutputDirectory -ItemType Directory -Force -ErrorAction Stop | Out-Null
    $exe = Resolve-LasValidateExecutable -LasToolsBinPath $LasToolsBinPath -LasValidatePath $LasValidatePath
    if (-not $SkipExecution -and -not $exe) {
        throw "lasvalidate64.exe/lasvalidate.exe was not found. Configure LasValidatePath or LasToolsBinPath."
    }

    $rows = [System.Collections.Generic.List[object]]::new()

    foreach ($file in @($Files)) {
        $path = if ($file -is [string]) { $file } elseif ($file.FullName) { $file.FullName } else { [string]$file }
        $base = [IO.Path]::GetFileNameWithoutExtension($path)
        $report = Join-Path $OutputDirectory ($base + "_validate.txt")

        if ($SkipExecution) {
            $exitCode=0; $errors=0; $warnings=0; $status='NOT_RUN'; $raw=''
        } else {
            $psi = [Diagnostics.ProcessStartInfo]::new()
            $psi.FileName=$exe
            $psi.Arguments='"'+$path.Replace('"','\"')+'"'
            $psi.UseShellExecute=$false
            $psi.RedirectStandardOutput=$true
            $psi.RedirectStandardError=$true
            $psi.CreateNoWindow=$true
            $p=[Diagnostics.Process]::new(); $p.StartInfo=$psi
            [void]$p.Start()
            $stdout=$p.StandardOutput.ReadToEnd()
            $stderr=$p.StandardError.ReadToEnd()
            $p.WaitForExit()
            $exitCode=$p.ExitCode
            $raw=(($stdout+[Environment]::NewLine+$stderr).Trim())
            Set-Content -LiteralPath $report -Value $raw -Encoding UTF8
            $errors=([regex]::Matches($raw,'(?im)^\s*(error|errors?)\b')).Count
            $warnings=([regex]::Matches($raw,'(?im)^\s*(warning|warnings?)\b')).Count
            if ($exitCode -ne 0 -or $errors -gt 0) {$status='FAIL'}
            elseif ($warnings -gt 0) {$status='WARNING'}
            else {$status='PASS'}
        }

        $rows.Add([pscustomobject]@{
            FileName=[IO.Path]::GetFileName($path); FullPath=$path; Status=$status
            ExitCode=$exitCode; Errors=$errors; Warnings=$warnings; Report=$report
        })
    }

    $csv=Join-Path $OutputDirectory 'LASValidate_QA.csv'
    @($rows) | Export-Csv -LiteralPath $csv -NoTypeInformation -Encoding UTF8

    [pscustomobject]@{
        Results=@($rows); CsvPath=$csv; ReportDirectory=$OutputDirectory; Executable=$exe
        PassCount=@($rows|Where-Object Status -eq 'PASS').Count
        WarningCount=@($rows|Where-Object Status -eq 'WARNING').Count
        FailCount=@($rows|Where-Object Status -eq 'FAIL').Count
        NotRunCount=@($rows|Where-Object Status -eq 'NOT_RUN').Count
    }
}

Export-ModuleMember -Function Resolve-LasValidateExecutable,Invoke-LasValidateBatch
