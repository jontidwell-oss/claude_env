function ConvertTo-QANumber {
    [CmdletBinding()]
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }

    $clean = $Value.Trim().Trim(',')
    $number = 0.0
    if ([double]::TryParse($clean, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
        return $number
    }
    return $null
}

function ConvertTo-QAInt64 {
    [CmdletBinding()]
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }

    $clean = ($Value -replace '[, ]','').Trim()
    $number = 0L
    if ([Int64]::TryParse($clean, [ref]$number)) {
        return $number
    }
    return $null
}

function Get-RegexValue {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Text,
        [Parameter(Mandatory=$true)][string]$Pattern,
        [int]$Group = 1
    )

    $options = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::Multiline
    $match = [regex]::Match($Text, $Pattern, $options)
    if ($match.Success -and $match.Groups.Count -gt $Group) {
        return $match.Groups[$Group].Value.Trim()
    }
    return $null
}

function Get-RegexTriplet {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Text,
        [Parameter(Mandatory=$true)][string]$Pattern
    )

    $options = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::Multiline
    $match = [regex]::Match($Text, $Pattern, $options)
    if (-not $match.Success -or $match.Groups.Count -lt 4) {
        return @($null, $null, $null)
    }

    return @(
        (ConvertTo-QANumber $match.Groups[1].Value),
        (ConvertTo-QANumber $match.Groups[2].Value),
        (ConvertTo-QANumber $match.Groups[3].Value)
    )
}

function Convert-CountsLineToCsvText {
    [CmdletBinding()]
    param([string]$Line)

    if ([string]::IsNullOrWhiteSpace($Line)) { return $null }

    $numbers = @()
    foreach ($part in ($Line.Trim() -split '\s+')) {
        $value = ConvertTo-QAInt64 $part
        if ($null -ne $value) { $numbers += $value }
    }

    if ($numbers.Count -eq 0) { return $null }
    return ($numbers -join ';')
}


function Convert-LinesToCsvText {
    [CmdletBinding()]
    param([string[]]$Lines)

    $clean = @($Lines | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim() })
    if ($clean.Count -eq 0) { return $null }
    return ($clean -join '; ')
}

function Convert-UniqueNumbersToCsvText {
    [CmdletBinding()]
    param([object[]]$Values)

    $clean = @($Values | Where-Object { $null -ne $_ } | Sort-Object -Unique)
    if ($clean.Count -eq 0) { return $null }
    return ($clean -join ';')
}

function ConvertTo-QAJson {
    [CmdletBinding()]
    param([object[]]$Items)

    if (@($Items).Count -eq 0) { return $null }

    try {
        return (@($Items) | ConvertTo-Json -Compress -Depth 6)
    }
    catch {
        return $null
    }
}

function Get-QAClassPropertyName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][int]$ClassCode,
        [string]$ClassName
    )

    $name = if ([string]::IsNullOrWhiteSpace($ClassName)) { 'Class' } else { $ClassName }
    $name = $name -replace '[^A-Za-z0-9]+','_'
    $name = $name.Trim('_')
    if ([string]::IsNullOrWhiteSpace($name)) { $name = 'Class' }

    return ('Class{0:D2}_{1}' -f $ClassCode, $name)
}

function Get-QAFlagPropertyName {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$FlagName)

    $name = $FlagName -replace '[^A-Za-z0-9]+','_'
    $name = $name.Trim('_')
    if ([string]::IsNullOrWhiteSpace($name)) { $name = 'Flag' }

    return ((Get-Culture).TextInfo.ToTitleCase($name.ToLower()).Replace('_',''))
}

function Get-ClassificationHistogramItems {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string[]]$Lines)

    $items = New-Object System.Collections.Generic.List[object]

    foreach ($line in $Lines) {
        # Common LAStools style: "       123456  ground (2)"
        $m1 = [regex]::Match($line, '^\s*(?<count>\d[\d, ]*)\s+(?<name>.+?)\s+\((?<class>\d+)\)\s*$')
        if ($m1.Success) {
            $items.Add([pscustomobject]@{
                ClassCode = [int]$m1.Groups['class'].Value
                ClassName = $m1.Groups['name'].Value.Trim()
                Count     = [int64](ConvertTo-QAInt64 $m1.Groups['count'].Value)
            }) | Out-Null
            continue
        }

        # Alternate style: "classification 2: 123456"
        $m2 = [regex]::Match($line, 'classification\s+(?<class>\d+)\s*[:=]\s*(?<count>\d[\d, ]*)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($m2.Success) {
            $items.Add([pscustomobject]@{
                ClassCode = [int]$m2.Groups['class'].Value
                ClassName = ''
                Count     = [int64](ConvertTo-QAInt64 $m2.Groups['count'].Value)
            }) | Out-Null
        }
    }

    return @($items.ToArray() | Sort-Object ClassCode, ClassName)
}

function Get-FlagCountItems {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string[]]$Lines)

    $items = New-Object System.Collections.Generic.List[object]
    $currentFlag = $null

    foreach ($line in $Lines) {
        # Common LAStools style: "+-> flagged as withheld: 1524"
        $flagTotal = [regex]::Match($line, '^\s*\+->\s*flagged\s+as\s+(?<flag>[^:]+):\s*(?<count>\d[\d, ]*)\s*$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($flagTotal.Success) {
            $currentFlag = $flagTotal.Groups['flag'].Value.Trim().ToLower()
            $items.Add([pscustomobject]@{
                FlagType  = $currentFlag
                Scope     = 'Total'
                ClassCode = $null
                ClassName = ''
                Count     = [int64](ConvertTo-QAInt64 $flagTotal.Groups['count'].Value)
            }) | Out-Null
            continue
        }

        # Common LAStools style: "+---> 740 of those are noise (7)"
        $flagClass = [regex]::Match($line, '^\s*\+--->\s*(?<count>\d[\d, ]*)\s+of\s+those\s+are\s+(?<name>.+?)\s+\((?<class>\d+)\)\s*$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($flagClass.Success -and -not [string]::IsNullOrWhiteSpace($currentFlag)) {
            $items.Add([pscustomobject]@{
                FlagType  = $currentFlag
                Scope     = 'Class'
                ClassCode = [int]$flagClass.Groups['class'].Value
                ClassName = $flagClass.Groups['name'].Value.Trim()
                Count     = [int64](ConvertTo-QAInt64 $flagClass.Groups['count'].Value)
            }) | Out-Null
            continue
        }
    }

    return $items.ToArray()
}

function Get-ClassCountByCode {
    [CmdletBinding()]
    param(
        [object[]]$ClassificationItems,
        [int]$ClassCode
    )

    $sum = 0L
    foreach ($item in @($ClassificationItems | Where-Object { [int]$_.ClassCode -eq $ClassCode })) {
        $sum += [int64]$item.Count
    }
    return $sum
}

function Get-FlagClassCountByCode {
    [CmdletBinding()]
    param(
        [object[]]$FlagItems,
        [string]$FlagType,
        [int]$ClassCode
    )

    $sum = 0L
    foreach ($item in @($FlagItems | Where-Object { $_.Scope -eq 'Class' -and [string]$_.FlagType -eq $FlagType -and $null -ne $_.ClassCode -and [int]$_.ClassCode -eq $ClassCode })) {
        $sum += [int64]$item.Count
    }
    return $sum
}

function Get-FlagTotal {
    [CmdletBinding()]
    param(
        [object[]]$FlagItems,
        [string]$FlagType
    )

    $total = $null
    foreach ($item in @($FlagItems | Where-Object { $_.Scope -eq 'Total' -and [string]$_.FlagType -eq $FlagType })) {
        if ($null -eq $total) { $total = 0L }
        $total += [int64]$item.Count
    }
    return $total
}

function Add-ClassificationSummaryColumns {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Record,
        [object[]]$ClassificationItems,
        [object[]]$FlagItems,
        [int64]$PointCount
    )

    $classTotal = 0L
    foreach ($item in @($ClassificationItems)) {
        $classTotal += [int64]$item.Count
    }

    $Record['HasClassHistogram'] = (@($ClassificationItems).Count -gt 0)
    $Record['ClassHistogramTotal'] = $classTotal
    $Record['ClassHistogramDelta'] = ([int64]$PointCount - [int64]$classTotal)

    # Common ASPRS / project classes as explicit tile-level columns.
    $Record['Class01_Unclassified'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 1
    $Record['Class02_Ground'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 2
    $Record['Class03_LowVegetation'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 3
    $Record['Class04_MediumVegetation'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 4
    $Record['Class05_HighVegetation'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 5
    $Record['Class06_Building'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 6
    $Record['Class07_Noise'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 7
    $Record['Class08_ModelKeypoints'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 8
    $Record['Class09_Water'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 9
    $Record['Class10_BridgeOrRail'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 10
    $Record['Class11_RoadOrInactive'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 11
    $Record['Class12_Overlap'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 12
    $Record['Class17_BridgeDeck'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 17
    $Record['Class18_Class18'] = Get-ClassCountByCode -ClassificationItems $ClassificationItems -ClassCode 18

    $commonCodes = @(1,2,3,4,5,6,7,8,9,10,11,12,17,18)
    $otherTotal = 0L
    foreach ($item in @($ClassificationItems | Where-Object { $commonCodes -notcontains [int]$_.ClassCode })) {
        $otherTotal += [int64]$item.Count
    }
    $Record['ClassOtherTotal'] = $otherTotal

    $withheld = Get-FlagTotal -FlagItems $FlagItems -FlagType 'withheld'
    $synthetic = Get-FlagTotal -FlagItems $FlagItems -FlagType 'synthetic'
    $keypoint = Get-FlagTotal -FlagItems $FlagItems -FlagType 'keypoint'
    $overlap = Get-FlagTotal -FlagItems $FlagItems -FlagType 'overlap'

    $Record['WithheldFlagTotal'] = if ($null -eq $withheld) { 0L } else { [int64]$withheld }
    $Record['SyntheticFlagTotal'] = if ($null -eq $synthetic) { 0L } else { [int64]$synthetic }
    $Record['KeypointFlagTotal'] = if ($null -eq $keypoint) { 0L } else { [int64]$keypoint }
    $Record['OverlapFlagTotal'] = if ($null -eq $overlap) { 0L } else { [int64]$overlap }

    $Record['WithheldClass07_Noise'] = Get-FlagClassCountByCode -FlagItems $FlagItems -FlagType 'withheld' -ClassCode 7
    $Record['WithheldClass18'] = Get-FlagClassCountByCode -FlagItems $FlagItems -FlagType 'withheld' -ClassCode 18
    $Record['OverlapClass12'] = Get-FlagClassCountByCode -FlagItems $FlagItems -FlagType 'overlap' -ClassCode 12

    $flaggedTotal = 0L
    foreach ($item in @($FlagItems | Where-Object { $_.Scope -eq 'Total' })) {
        $flaggedTotal += [int64]$item.Count
    }
    $Record['FlaggedPointTotal'] = $flaggedTotal
    $Record['AnyFlagsPresent'] = ($flaggedTotal -gt 0)

    return $Record
}

function New-BlankParsedRecord {
    [CmdletBinding()]
    param(
        [string]$FileName,
        [string]$SourceFile,
        [string]$ReportPath,
        [string]$ParseStatus,
        [string]$ParseError,
        $LasInfoExitCode,
        $LasInfoSuccess,
        [string]$LasInfoMessage
    )

    return [pscustomobject]@{
        FileName = $FileName
        SourceFile = $SourceFile
        ReportPath = $ReportPath
        ParseStatus = $ParseStatus
        ParseError = $ParseError
        LasInfoExitCode = $LasInfoExitCode
        LasInfoSuccess = $LasInfoSuccess
        LasInfoMessage = $LasInfoMessage
        LASVersion = $null
        PointDataFormat = $null
        LegacyPointRecords = $null
        ExtendedPointRecords = $null
        PointCount = 0
        PointCountSource = 'None'
        PointsByReturn = $null
        ScaleX = $null; ScaleY = $null; ScaleZ = $null
        ScaleXYZ = $null
        OffsetX = $null; OffsetY = $null; OffsetZ = $null
        MinX = $null; MinY = $null; MinZ = $null
        MaxX = $null; MaxY = $null; MaxZ = $null
        TileWidth = $null
        TileHeight = $null
        TileArea = $null
        SystemIdentifier = $null
        GeneratingSoftware = $null
        VLRCount = $null
        GlobalEncoding = $null
        WKTPresent = $false
        ProjectionInfoPresent = $false
        ClassificationLookupPresent = $false
        HasClassHistogram = $false
        ClassHistogramTotal = 0
        ClassHistogramDelta = 0
        Class01_Unclassified = 0
        Class02_Ground = 0
        Class03_LowVegetation = 0
        Class04_MediumVegetation = 0
        Class05_HighVegetation = 0
        Class06_Building = 0
        Class07_Noise = 0
        Class08_ModelKeypoints = 0
        Class09_Water = 0
        Class10_BridgeOrRail = 0
        Class11_RoadOrInactive = 0
        Class12_Overlap = 0
        Class17_BridgeDeck = 0
        Class18_Class18 = 0
        ClassOtherTotal = 0
        WithheldFlagTotal = 0
        SyntheticFlagTotal = 0
        KeypointFlagTotal = 0
        OverlapFlagTotal = 0
        WithheldClass07_Noise = 0
        WithheldClass18 = 0
        OverlapClass12 = 0
        FlaggedPointTotal = 0
        AnyFlagsPresent = $false
        ClassificationCountsJson = $null
        FlagCountsJson = $null
        FirstReturnCount = $null
        FirstReturnDensity = $null
        FirstReturnSpacing = $null
        IntermediateReturnCount = $null
        LastReturnCount = $null
        SingleReturnCount = $null
        GpsTimeMin = $null
        GpsTimeMax = $null
        PointSpacing = $null
        PointSpacingLines = $null
        LengthAfterHeaderValues = $null
        LengthAfterHeaderUniqueCount = 0
        LengthAfterHeaderLines = $null
        KeywordHitCount = 0
        KeywordWarningHitCount = 0
        KeywordCriticalHitCount = 0
        KeywordHitsJson = $null
        KeywordFile = $null
        QASeverity = $null
        QAIssues = $null
    }
}

function ConvertFrom-LasInfo {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true, ValueFromPipeline=$true)]$Reports
    )

    begin {
        $records = New-Object System.Collections.Generic.List[object]
    }

    process {
        foreach ($report in @($Reports)) {
            $reportPath = $null
            $sourceFile = $null
            $lasInfoExitCode = $null
            $lasInfoSuccess = $null
            $lasInfoMessage = $null

            if ($report -is [string]) {
                $reportPath = $report
            }
            else {
                $reportProps = $report.PSObject.Properties
                if ($null -ne $reportProps['ReportPath']) {
                    $reportPath = [string]$reportProps['ReportPath'].Value
                    if ($null -ne $reportProps['SourceFile']) { $sourceFile = [string]$reportProps['SourceFile'].Value }
                    if ($null -ne $reportProps['ExitCode']) { $lasInfoExitCode = $reportProps['ExitCode'].Value }
                    if ($null -ne $reportProps['Success']) { $lasInfoSuccess = $reportProps['Success'].Value }
                    if ($null -ne $reportProps['Message']) { $lasInfoMessage = [string]$reportProps['Message'].Value }
                }
                elseif ($null -ne $reportProps['FullName']) {
                    $reportPath = [string]$reportProps['FullName'].Value
                }
            }

            if ([string]::IsNullOrWhiteSpace($reportPath)) {
                continue
            }

            $baseName = [System.IO.Path]::GetFileNameWithoutExtension($reportPath)

            if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) {
                $records.Add((New-BlankParsedRecord -FileName $baseName -SourceFile $sourceFile -ReportPath $reportPath -ParseStatus 'REPORT_MISSING' -ParseError "Report not found: $reportPath" -LasInfoExitCode $lasInfoExitCode -LasInfoSuccess $false -LasInfoMessage $lasInfoMessage)) | Out-Null
                continue
            }

            try {
                # Single read for performance and lower I/O on large report sets.
                $lines = @(Get-Content -LiteralPath $reportPath -ErrorAction Stop)
                $raw   = $lines -join "`n"

                $sourceFromReport = Get-RegexValue -Text $raw -Pattern "^\s*lasinfo\s+.*?report\s+for\s+'(.+?)'\s*$"
                if ([string]::IsNullOrWhiteSpace($sourceFile) -and -not [string]::IsNullOrWhiteSpace($sourceFromReport)) {
                    $sourceFile = $sourceFromReport
                }

                $versionMajor = Get-RegexValue -Text $raw -Pattern '^\s*version major\.minor:\s*(\d+)\.(\d+)\s*$' -Group 1
                $versionMinor = Get-RegexValue -Text $raw -Pattern '^\s*version major\.minor:\s*(\d+)\.(\d+)\s*$' -Group 2
                $lasVersion = $null
                if ($null -ne $versionMajor -and $null -ne $versionMinor) {
                    $lasVersion = "$versionMajor.$versionMinor"
                }

                $pointFormatRaw = Get-RegexValue -Text $raw -Pattern '^\s*point data format:\s*(\d+)\s*$'
                $pointFormat = $null
                if ($null -ne $pointFormatRaw) { $pointFormat = [int]$pointFormatRaw }

                $legacyRaw  = Get-RegexValue -Text $raw -Pattern '^\s*number of point records:\s*([0-9, ]+)\s*$'
                $extendedRaw = Get-RegexValue -Text $raw -Pattern '^\s*extended number of point records:\s*([0-9, ]+)\s*$'
                $legacyCount = ConvertTo-QAInt64 $legacyRaw
                $extendedCount = ConvertTo-QAInt64 $extendedRaw

                $pointCount = 0L
                $pointCountSource = 'None'
                if ($null -ne $extendedCount -and $extendedCount -gt 0) {
                    $pointCount = [int64]$extendedCount
                    $pointCountSource = 'Extended'
                }
                elseif ($null -ne $legacyCount -and $legacyCount -gt 0) {
                    $pointCount = [int64]$legacyCount
                    $pointCountSource = 'Legacy'
                }
                elseif ($null -ne $extendedCount) {
                    $pointCount = [int64]$extendedCount
                    $pointCountSource = 'Extended'
                }
                elseif ($null -ne $legacyCount) {
                    $pointCount = [int64]$legacyCount
                    $pointCountSource = 'Legacy'
                }

                $legacyReturns = Get-RegexValue -Text $raw -Pattern '^\s*number of points by return:\s*(.+?)\s*$'
                $extendedReturns = Get-RegexValue -Text $raw -Pattern '^\s*extended number of points by return:\s*(.+?)\s*$'
                $pointsByReturn = $null
                if ($pointCountSource -eq 'Extended' -and -not [string]::IsNullOrWhiteSpace($extendedReturns)) {
                    $pointsByReturn = Convert-CountsLineToCsvText $extendedReturns
                }
                elseif (-not [string]::IsNullOrWhiteSpace($legacyReturns)) {
                    $pointsByReturn = Convert-CountsLineToCsvText $legacyReturns
                }
                elseif (-not [string]::IsNullOrWhiteSpace($extendedReturns)) {
                    $pointsByReturn = Convert-CountsLineToCsvText $extendedReturns
                }

                $scale  = Get-RegexTriplet -Text $raw -Pattern '^\s*scale factor x y z:\s*([-+0-9.Ee]+)\s+([-+0-9.Ee]+)\s+([-+0-9.Ee]+)\s*$'
                $offset = Get-RegexTriplet -Text $raw -Pattern '^\s*offset x y z:\s*([-+0-9.Ee]+)\s+([-+0-9.Ee]+)\s+([-+0-9.Ee]+)\s*$'
                $min    = Get-RegexTriplet -Text $raw -Pattern '^\s*min x y z:\s*([-+0-9.Ee]+)\s+([-+0-9.Ee]+)\s+([-+0-9.Ee]+)\s*$'
                $max    = Get-RegexTriplet -Text $raw -Pattern '^\s*max x y z:\s*([-+0-9.Ee]+)\s+([-+0-9.Ee]+)\s+([-+0-9.Ee]+)\s*$'

                $scaleXYZ = $null
                if ($null -ne $scale[0] -and $null -ne $scale[1] -and $null -ne $scale[2]) {
                    $scaleXYZ = ('{0}/{1}/{2}' -f $scale[0], $scale[1], $scale[2])
                }

                $systemIdentifier = Get-RegexValue -Text $raw -Pattern '^\s*system identifier:\s*(.+?)\s*$'
                $generatingSoftware = Get-RegexValue -Text $raw -Pattern '^\s*generating software:\s*(.+?)\s*$'
                $vlrCount = ConvertTo-QAInt64 (Get-RegexValue -Text $raw -Pattern '^\s*number var\. length records:\s*([0-9, ]+)\s*$')
                $globalEncoding = ConvertTo-QAInt64 (Get-RegexValue -Text $raw -Pattern '^\s*global[_ ]encoding:\s*([0-9, ]+)\s*$')

                $wktPresent = [bool]($raw -match '(?im)\bWKT\b|LASF_Projection.*2112')
                $projectionPresent = [bool]($raw -match '(?im)LASF_Projection|GeoTIFF|ProjectedCSTypeGeoKey|VerticalCSTypeGeoKey|\bWKT\b')
                $classLookupPresent = [bool]($raw -match '(?im)Classification Lookup|LASF_Spec.*Classification|class lookup')

                $classificationItems = @(Get-ClassificationHistogramItems -Lines $lines)
                $flagItems = @(Get-FlagCountItems -Lines $lines)

                $firstReturnCount = ConvertTo-QAInt64 (Get-RegexValue -Text $raw -Pattern '^\s*number of first returns:\s*([0-9, ]+)\s*$')
                $intermediateReturnCount = ConvertTo-QAInt64 (Get-RegexValue -Text $raw -Pattern '^\s*number of intermediate returns:\s*([0-9, ]+)\s*$')
                $lastReturnCount = ConvertTo-QAInt64 (Get-RegexValue -Text $raw -Pattern '^\s*number of last returns:\s*([0-9, ]+)\s*$')
                $singleReturnCount = ConvertTo-QAInt64 (Get-RegexValue -Text $raw -Pattern '^\s*number of single returns:\s*([0-9, ]+)\s*$')

                # Existing reports may not contain the -compute_density return summary.
                # Return bucket 1 is the first-return count, so use it as a reliable fallback.
                if ($null -eq $firstReturnCount -and -not [string]::IsNullOrWhiteSpace([string]$pointsByReturn)) {
                    $returnBuckets = @(([string]$pointsByReturn) -split ';')
                    if ($returnBuckets.Count -gt 0) {
                        $firstReturnCount = ConvertTo-QAInt64 ([string]$returnBuckets[0])
                    }
                }

                # First-return density is calculated from the actual XY point extent.
                # Spacing is the nominal square-grid spacing: sqrt(1 / density).
                $tileWidth = $null
                $tileHeight = $null
                $tileArea = $null
                $firstReturnDensity = $null
                $firstReturnSpacing = $null

                if ($null -ne $min[0] -and $null -ne $max[0] -and $null -ne $min[1] -and $null -ne $max[1]) {
                    $widthRaw = [double]$max[0] - [double]$min[0]
                    $heightRaw = [double]$max[1] - [double]$min[1]

                    if ($widthRaw -gt 0 -and $heightRaw -gt 0) {
                        $areaRaw = $widthRaw * $heightRaw
                        $tileWidth = [math]::Round($widthRaw, 6)
                        $tileHeight = [math]::Round($heightRaw, 6)
                        $tileArea = [math]::Round($areaRaw, 6)

                        if ($null -ne $firstReturnCount -and [int64]$firstReturnCount -gt 0) {
                            $densityRaw = [double]$firstReturnCount / $areaRaw
                            if ($densityRaw -gt 0) {
                                $firstReturnDensity = [math]::Round($densityRaw, 6)
                                $firstReturnSpacing = [math]::Round([math]::Sqrt(1.0 / $densityRaw), 6)
                            }
                        }
                    }
                }

                $gpsTimeMatch = [regex]::Match($raw, '^\s*gps_time\s+([-+0-9.Ee]+)\s+([-+0-9.Ee]+)\s*$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::Multiline)
                $gpsTimeMin = $null
                $gpsTimeMax = $null
                if ($gpsTimeMatch.Success) {
                    $gpsTimeMin = ConvertTo-QANumber $gpsTimeMatch.Groups[1].Value
                    $gpsTimeMax = ConvertTo-QANumber $gpsTimeMatch.Groups[2].Value
                }

                $spacingLines = @($lines | Where-Object { [string]$_ -match '^\s*spacing\b|\bpoint\s+spacing\b' })
                $pointSpacing = $null
                if ($spacingLines.Count -gt 0) { $pointSpacing = ([string]$spacingLines[0]).Trim() }

                $lahMatches = [regex]::Matches($raw, '^\s*length after header\s+([0-9, ]+)\s*$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::Multiline)
                $lahValues = @()
                foreach ($lahMatch in $lahMatches) {
                    $lahValue = ConvertTo-QAInt64 $lahMatch.Groups[1].Value
                    if ($null -ne $lahValue) { $lahValues += [int64]$lahValue }
                }
                $lahUnique = @($lahValues | Sort-Object -Unique)
                $lahLines = @($lines | Where-Object { [string]$_ -match '^\s*length after header\s+' })

                $record = [ordered]@{
                    FileName = $baseName
                    SourceFile = $sourceFile
                    ReportPath = $reportPath
                    ParseStatus = 'OK'
                    ParseError = $null
                    LasInfoExitCode = $lasInfoExitCode
                    LasInfoSuccess = $lasInfoSuccess
                    LasInfoMessage = $lasInfoMessage
                    LASVersion = $lasVersion
                    PointDataFormat = $pointFormat
                    LegacyPointRecords = $legacyCount
                    ExtendedPointRecords = $extendedCount
                    PointCount = [int64]$pointCount
                    PointCountSource = $pointCountSource
                    PointsByReturn = $pointsByReturn
                    ScaleX = $scale[0]; ScaleY = $scale[1]; ScaleZ = $scale[2]
                    ScaleXYZ = $scaleXYZ
                    OffsetX = $offset[0]; OffsetY = $offset[1]; OffsetZ = $offset[2]
                    MinX = $min[0]; MinY = $min[1]; MinZ = $min[2]
                    MaxX = $max[0]; MaxY = $max[1]; MaxZ = $max[2]
                    TileWidth = $tileWidth
                    TileHeight = $tileHeight
                    TileArea = $tileArea
                    SystemIdentifier = $systemIdentifier
                    GeneratingSoftware = $generatingSoftware
                    VLRCount = $vlrCount
                    GlobalEncoding = $globalEncoding
                    WKTPresent = $wktPresent
                    ProjectionInfoPresent = $projectionPresent
                    ClassificationLookupPresent = $classLookupPresent
                    FirstReturnCount = $firstReturnCount
                    FirstReturnDensity = $firstReturnDensity
                    FirstReturnSpacing = $firstReturnSpacing
                    IntermediateReturnCount = $intermediateReturnCount
                    LastReturnCount = $lastReturnCount
                    SingleReturnCount = $singleReturnCount
                    GpsTimeMin = $gpsTimeMin
                    GpsTimeMax = $gpsTimeMax
                    PointSpacing = $pointSpacing
                    PointSpacingLines = Convert-LinesToCsvText -Lines $spacingLines
                    LengthAfterHeaderValues = Convert-UniqueNumbersToCsvText -Values $lahUnique
                    LengthAfterHeaderUniqueCount = [int]$lahUnique.Count
                    LengthAfterHeaderLines = Convert-LinesToCsvText -Lines $lahLines
                    KeywordHitCount = 0
                    KeywordWarningHitCount = 0
                    KeywordCriticalHitCount = 0
                    KeywordHitsJson = $null
                    KeywordFile = $null
                }

                $record = Add-ClassificationSummaryColumns -Record $record -ClassificationItems $classificationItems -FlagItems $flagItems -PointCount $pointCount
                $record['ClassificationCountsJson'] = ConvertTo-QAJson -Items @($classificationItems)
                $record['FlagCountsJson'] = ConvertTo-QAJson -Items @($flagItems)
                $record['QASeverity'] = $null
                $record['QAIssues'] = $null

                $records.Add([pscustomobject]$record) | Out-Null
            }
            catch {
                $records.Add((New-BlankParsedRecord -FileName $baseName -SourceFile $sourceFile -ReportPath $reportPath -ParseStatus 'PARSE_ERROR' -ParseError $_.Exception.Message -LasInfoExitCode $lasInfoExitCode -LasInfoSuccess $lasInfoSuccess -LasInfoMessage $lasInfoMessage)) | Out-Null
            }
        }
    }

    end {
        return $records.ToArray()
    }
}

Export-ModuleMember -Function ConvertFrom-LasInfo
