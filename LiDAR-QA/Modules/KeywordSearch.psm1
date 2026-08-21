function ConvertTo-QAKeywordInt {
    [CmdletBinding()]
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    $clean = ($Value -replace '[, ]','').Trim()
    $number = 0L
    if ([Int64]::TryParse($clean, [ref]$number)) { return $number }
    return $null
}

function New-QAKeywordObject {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][System.Collections.IDictionary]$Properties)

    $obj = New-Object -TypeName PSObject
    foreach ($key in $Properties.Keys) {
        $obj | Add-Member -MemberType NoteProperty -Name ([string]$key) -Value $Properties[$key] -Force
    }
    return $obj
}

function ConvertTo-QAKeywordJson {
    [CmdletBinding()]
    param([object[]]$Items)

    if (@($Items).Count -eq 0) { return $null }
    try { return (@($Items) | ConvertTo-Json -Compress -Depth 6) }
    catch { return $null }
}

function Get-QAKeywordPatterns {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$KeywordFile)

    if (-not (Test-Path -LiteralPath $KeywordFile -PathType Leaf)) {
        return @()
    }

    $patterns = New-Object System.Collections.Generic.List[string]
    foreach ($line in @(Get-Content -LiteralPath $KeywordFile -ErrorAction Stop)) {
        if (-not [string]::IsNullOrWhiteSpace($line)) {
            $patterns.Add([string]$line) | Out-Null
        }
    }
    return $patterns.ToArray()
}

function Get-QAKeywordCategory {
    [CmdletBinding()]
    param([string]$Pattern)

    if ($Pattern -match 'WARNING') { return 'LASInfo warning' }
    if ($Pattern -match 'Legacy') { return 'Legacy points' }
    if ($Pattern -match 'point_source_ID\s+0') { return 'Point source ID zero' }
    if ($Pattern -match '\\\((\d+)\\\)') { return 'Classification code' }
    if ($Pattern -match '\((\d+)\)') { return 'Classification code' }
    return 'Keyword'
}

function Get-QAKeywordSeverity {
    [CmdletBinding()]
    param(
        [string]$Pattern,
        [hashtable]$Settings
    )

    foreach ($criticalPattern in @($Settings.KeywordCriticalPatterns)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$criticalPattern) -and [string]$Pattern -eq [string]$criticalPattern) {
            return 'CRITICAL'
        }
    }

    if ($Pattern -match '\\\((\d+)\\\)' -or $Pattern -match '\((\d+)\)') {
        if (-not [string]::IsNullOrWhiteSpace([string]$Settings.KeywordClassCodeSeverity)) {
            return [string]$Settings.KeywordClassCodeSeverity
        }
    }

    foreach ($warningPattern in @($Settings.KeywordWarningPatterns)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$warningPattern) -and [string]$Pattern -eq [string]$warningPattern) {
            return 'WARNING'
        }
    }

    if (-not [string]::IsNullOrWhiteSpace([string]$Settings.KeywordDefaultSeverity)) {
        return [string]$Settings.KeywordDefaultSeverity
    }

    return 'WARNING'
}

function Add-QAKeywordProperty {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]$Object,
        [Parameter(Mandatory=$true)][string]$Name,
        $Value
    )

    $Object | Add-Member -MemberType NoteProperty -Name $Name -Value $Value -Force
}

function Invoke-LasInfoKeywordQa {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object[]]$Records,
        [Parameter(Mandatory=$true)][string]$KeywordFile,
        [hashtable]$Settings = @{}
    )

    $patterns = @(Get-QAKeywordPatterns -KeywordFile $KeywordFile)
    $allHits = New-Object System.Collections.Generic.List[object]
    $recordsOut = New-Object System.Collections.Generic.List[object]

    foreach ($record in @($Records)) {
        $hitCount = 0
        $warningCount = 0
        $criticalCount = 0
        $hitsForRecord = New-Object System.Collections.Generic.List[object]

        if ($null -ne $record.ReportPath -and (Test-Path -LiteralPath ([string]$record.ReportPath) -PathType Leaf)) {
            $lines = @(Get-Content -LiteralPath ([string]$record.ReportPath) -ErrorAction SilentlyContinue)
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $line = [string]$lines[$i]
                foreach ($pattern in $patterns) {
                    $isMatch = $false
                    try {
                        $isMatch = [regex]::IsMatch($line, [string]$pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
                    }
                    catch {
                        $isMatch = ($line.IndexOf([string]$pattern, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
                    }

                    if ($isMatch) {
                        $severity = Get-QAKeywordSeverity -Pattern ([string]$pattern) -Settings $Settings
                        $category = Get-QAKeywordCategory -Pattern ([string]$pattern)
                        $hitProps = [ordered]@{}
                        $hitProps['FileName'] = $record.FileName
                        $hitProps['SourceFile'] = $record.SourceFile
                        $hitProps['KeywordPattern'] = [string]$pattern
                        $hitProps['Severity'] = [string]$severity
                        $hitProps['Category'] = [string]$category
                        $hitProps['LineNumber'] = [int]($i + 1)
                        $hitProps['MatchedLine'] = $line.Trim()
                        $hitProps['ReportPath'] = $record.ReportPath
                        $hit = New-QAKeywordObject -Properties $hitProps
                        $hitsForRecord.Add($hit) | Out-Null
                        $allHits.Add($hit) | Out-Null
                        $hitCount++
                        if ([string]$severity -eq 'CRITICAL') { $criticalCount++ }
                        else { $warningCount++ }
                    }
                }
            }
        }

        Add-QAKeywordProperty -Object $record -Name 'KeywordHitCount' -Value ([int]$hitCount)
        Add-QAKeywordProperty -Object $record -Name 'KeywordWarningHitCount' -Value ([int]$warningCount)
        Add-QAKeywordProperty -Object $record -Name 'KeywordCriticalHitCount' -Value ([int]$criticalCount)
        Add-QAKeywordProperty -Object $record -Name 'KeywordHitsJson' -Value (ConvertTo-QAKeywordJson -Items @($hitsForRecord.ToArray()))
        Add-QAKeywordProperty -Object $record -Name 'KeywordFile' -Value $KeywordFile
        $recordsOut.Add($record) | Out-Null
    }

    $resultProps = [ordered]@{}
    $resultProps['Records'] = $recordsOut.ToArray()
    $resultProps['Hits'] = $allHits.ToArray()
    $resultProps['TotalHits'] = [int]$allHits.Count
    $resultProps['TilesWithHits'] = [int](@($recordsOut.ToArray() | Where-Object { $_.KeywordHitCount -gt 0 }).Count)
    $resultProps['KeywordFile'] = $KeywordFile
    return (New-QAKeywordObject -Properties $resultProps)
}

Export-ModuleMember -Function Invoke-LasInfoKeywordQa
