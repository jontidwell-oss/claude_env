function ConvertFrom-QAJsonArray {
    [CmdletBinding()]
    param([string]$Json)

    if ([string]::IsNullOrWhiteSpace($Json)) { return @() }

    try {
        $items = ConvertFrom-Json -InputObject $Json
        return @($items)
    }
    catch {
        return @()
    }
}

function Get-QAFlagCount {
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

function New-ClassificationQaRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Records)

    $rows = New-Object System.Collections.Generic.List[object]

    foreach ($record in @($Records)) {
        $classItems = @(ConvertFrom-QAJsonArray -Json ([string]$record.ClassificationCountsJson))
        $flagItems = @(ConvertFrom-QAJsonArray -Json ([string]$record.FlagCountsJson))

        foreach ($classItem in @($classItems | Sort-Object ClassCode)) {
            $classCode = [int]$classItem.ClassCode
            $pointCount = if ($null -ne $record.PointCount) { [double]$record.PointCount } else { 0.0 }
            $classCount = [int64]$classItem.Count
            $percentOfTile = 0.0
            if ($pointCount -gt 0) {
                $percentOfTile = [math]::Round((100.0 * [double]$classCount / $pointCount), 6)
            }

            $rows.Add([pscustomobject]@{
                FileName = $record.FileName
                SourceFile = $record.SourceFile
                ClassCode = $classCode
                ClassName = $classItem.ClassName
                ClassPointCount = $classCount
                PercentOfTile = $percentOfTile
                WithheldCount = Get-QAFlagCount -FlagItems $flagItems -FlagType 'withheld' -ClassCode $classCode
                SyntheticCount = Get-QAFlagCount -FlagItems $flagItems -FlagType 'synthetic' -ClassCode $classCode
                KeypointCount = Get-QAFlagCount -FlagItems $flagItems -FlagType 'keypoint' -ClassCode $classCode
                OverlapCount = Get-QAFlagCount -FlagItems $flagItems -FlagType 'overlap' -ClassCode $classCode
                TilePointCount = $record.PointCount
                ReportPath = $record.ReportPath
            }) | Out-Null
        }
    }

    return $rows.ToArray()
}

function New-FlagQaRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Records)

    $rows = New-Object System.Collections.Generic.List[object]

    foreach ($record in @($Records)) {
        $flagItems = @(ConvertFrom-QAJsonArray -Json ([string]$record.FlagCountsJson))
        foreach ($flagItem in @($flagItems | Sort-Object FlagType, Scope, ClassCode)) {
            $rows.Add([pscustomobject]@{
                FileName = $record.FileName
                SourceFile = $record.SourceFile
                FlagType = $flagItem.FlagType
                Scope = $flagItem.Scope
                ClassCode = $flagItem.ClassCode
                ClassName = $flagItem.ClassName
                FlaggedCount = [int64]$flagItem.Count
                TilePointCount = $record.PointCount
                ReportPath = $record.ReportPath
            }) | Out-Null
        }
    }

    return $rows.ToArray()
}


function New-KeywordHitRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Records)

    $rows = New-Object System.Collections.Generic.List[object]

    foreach ($record in @($Records)) {
        $keywordItems = @(ConvertFrom-QAJsonArray -Json ([string]$record.KeywordHitsJson))
        foreach ($hit in @($keywordItems | Sort-Object LineNumber, KeywordPattern)) {
            $rows.Add([pscustomobject]@{
                FileName = $record.FileName
                SourceFile = $record.SourceFile
                KeywordPattern = $hit.KeywordPattern
                Severity = $hit.Severity
                Category = $hit.Category
                LineNumber = $hit.LineNumber
                MatchedLine = $hit.MatchedLine
                ReportPath = $record.ReportPath
            }) | Out-Null
        }
    }

    return $rows.ToArray()
}

function New-LengthAfterHeaderRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Records)

    $rows = New-Object System.Collections.Generic.List[object]

    foreach ($record in @($Records)) {
        $rows.Add([pscustomobject]@{
            FileName = $record.FileName
            SourceFile = $record.SourceFile
            LengthAfterHeaderValues = $record.LengthAfterHeaderValues
            LengthAfterHeaderUniqueCount = $record.LengthAfterHeaderUniqueCount
            LengthAfterHeaderLines = $record.LengthAfterHeaderLines
            ReportPath = $record.ReportPath
        }) | Out-Null
    }

    return $rows.ToArray()
}


function New-ClassSummaryQaRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Records)

    $classes = @{}
    foreach ($record in @($Records)) {
        $classItems = @(ConvertFrom-QAJsonArray -Json ([string]$record.ClassificationCountsJson))
        foreach ($classItem in @($classItems)) {
            if ($null -eq $classItem.ClassCode) { continue }
            $key = [string]$classItem.ClassCode
            if (-not $classes.ContainsKey($key)) {
                $classes[$key] = [ordered]@{
                    ClassCode = [int]$classItem.ClassCode
                    ClassName = [string]$classItem.ClassName
                    PointCount = 0L
                    TileCount = 0
                }
            }
            $classes[$key]['PointCount'] = [int64]$classes[$key]['PointCount'] + [int64]$classItem.Count
            $classes[$key]['TileCount'] = [int]$classes[$key]['TileCount'] + 1
            if ([string]::IsNullOrWhiteSpace([string]$classes[$key]['ClassName']) -and -not [string]::IsNullOrWhiteSpace([string]$classItem.ClassName)) {
                $classes[$key]['ClassName'] = [string]$classItem.ClassName
            }
        }
    }

    $totalPoints = 0.0
    foreach ($record in @($Records)) {
        if ($null -ne $record.PointCount) { $totalPoints += [double]$record.PointCount }
    }

    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($key in $classes.Keys) {
        $props = $classes[$key]
        $percent = 0.0
        if ($totalPoints -gt 0) { $percent = [math]::Round((100.0 * [double]$props['PointCount'] / $totalPoints), 6) }
        $rows.Add([pscustomobject]@{
            ClassCode = [int]$props['ClassCode']
            ClassName = [string]$props['ClassName']
            PointCount = [int64]$props['PointCount']
            PercentOfProject = $percent
            TileCount = [int]$props['TileCount']
        }) | Out-Null
    }

    return @($rows.ToArray() | Sort-Object ClassCode)
}

function New-FlagSummaryQaRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Records)

    $flags = @{}
    foreach ($record in @($Records)) {
        $flagItems = @(ConvertFrom-QAJsonArray -Json ([string]$record.FlagCountsJson))
        foreach ($flagItem in @($flagItems | Where-Object { $_.Scope -eq 'Total' })) {
            $key = [string]$flagItem.FlagType
            if ([string]::IsNullOrWhiteSpace($key)) { continue }
            if (-not $flags.ContainsKey($key)) {
                $flags[$key] = [ordered]@{
                    FlagType = $key
                    FlaggedCount = 0L
                    TileCount = 0
                }
            }
            $flags[$key]['FlaggedCount'] = [int64]$flags[$key]['FlaggedCount'] + [int64]$flagItem.Count
            $flags[$key]['TileCount'] = [int]$flags[$key]['TileCount'] + 1
        }
    }

    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($key in $flags.Keys) {
        $props = $flags[$key]
        $rows.Add([pscustomobject]@{
            FlagType = [string]$props['FlagType']
            FlaggedCount = [int64]$props['FlaggedCount']
            TileCount = [int]$props['TileCount']
        }) | Out-Null
    }

    return @($rows.ToArray() | Sort-Object FlagType)
}


function New-SrsQaRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Records)

    $rows = New-Object System.Collections.Generic.List[object]

    foreach ($record in @($Records)) {
        if (-not $record.PSObject.Properties['SRSSeverity']) { continue }
        $rows.Add([pscustomobject]@{
            FileName = $record.FileName
            SourceFile = $record.SourceFile
            ReportPath = $record.ReportPath
            SRSSeverity = $record.SRSSeverity
            SRSIssues = $record.SRSIssues
            WKTExtractStatus = $record.WKTExtractStatus
            AllEPSGCodes = $record.AllEPSGCodes
            CompoundCRSName = $record.CompoundCRSName
            HorizontalEPSG = $record.HorizontalEPSG
            HorizontalCRSName = $record.HorizontalCRSName
            HorizontalUnit = $record.HorizontalUnit
            ProjectionMethod = $record.ProjectionMethod
            GeographicEPSG = $record.GeographicEPSG
            GeographicCRSName = $record.GeographicCRSName
            VerticalEPSG = $record.VerticalEPSG
            VerticalCRSName = $record.VerticalCRSName
            VerticalUnit = $record.VerticalUnit
            EpsgIoCheckEnabled = $record.EpsgIoCheckEnabled
            EpsgIoHorizontalLookupStatus = $record.EpsgIoHorizontalLookupStatus
            EpsgIoHorizontalName = $record.EpsgIoHorizontalName
            EpsgIoHorizontalDeprecated = $record.EpsgIoHorizontalDeprecated
            EpsgIoHorizontalError = $record.EpsgIoHorizontalError
            EpsgIoVerticalLookupStatus = $record.EpsgIoVerticalLookupStatus
            EpsgIoVerticalName = $record.EpsgIoVerticalName
            EpsgIoVerticalDeprecated = $record.EpsgIoVerticalDeprecated
            EpsgIoVerticalError = $record.EpsgIoVerticalError
        }) | Out-Null
    }

    return $rows.ToArray()
}

function Export-QAEmptyCsv {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][string[]]$Headers
    )

    Set-Content -LiteralPath $Path -Value ($Headers -join ',') -Encoding UTF8
}


function New-DensityQaRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Records)
    return @($Records | ForEach-Object {
        [pscustomobject]@{
            FileName=$_.FileName; SourceFile=$_.SourceFile
            FirstReturnCount=$_.FirstReturnCount; TileWidth=$_.TileWidth; TileHeight=$_.TileHeight; TileArea=$_.TileArea
            FirstReturnDensity=$_.FirstReturnDensity; FirstReturnSpacing=$_.FirstReturnSpacing
            DensityComplianceStatus=$(if ($_.PSObject.Properties['DensityComplianceStatus']) { $_.DensityComplianceStatus } else { $null })
            DensityOutlierStatus=$(if ($_.PSObject.Properties['DensityOutlierStatus']) { $_.DensityOutlierStatus } else { $null })
            DensityDeviationFromMedianPct=$(if ($_.PSObject.Properties['DensityDeviationFromMedianPct']) { $_.DensityDeviationFromMedianPct } else { $null })
            HorizontalUnit=$(if ($_.PSObject.Properties['HorizontalUnit']) { $_.HorizontalUnit } else { $null })
            QASeverity=$_.QASeverity; QAIssues=$_.QAIssues; ReportPath=$_.ReportPath
        }
    })
}

function New-ReturnDistributionRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)]$Summary)
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($n in 1..4) {
        $rows.Add([pscustomobject]@{
            ReturnGroup="Return $n"
            PointCount=$Summary.PSObject.Properties[("Return{0}Count" -f $n)].Value
            PercentOfReturnBuckets=$Summary.PSObject.Properties[("Return{0}Percent" -f $n)].Value
        }) | Out-Null
    }
    $rows.Add([pscustomobject]@{ ReturnGroup='Return 5+'; PointCount=$Summary.Return5PlusCount; PercentOfReturnBuckets=$Summary.Return5PlusPercent }) | Out-Null
    return $rows.ToArray()
}

function New-ConsistencyQaRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)]$Summary)
    $items = @(
        @('LAS version','LASVersionConsistency',$Summary.LASVersionsFound),
        @('Point format','PointFormatConsistency',$Summary.PointFormatsFound),
        @('Scale factors','ScaleFactorConsistency',$Summary.ScaleFactorsFound),
        @('Generating software','GeneratingSoftwareConsistency',$Summary.GeneratingSoftwareFound),
        @('System identifier','SystemIdentifierConsistency',$Summary.SystemIdentifiersFound),
        @('VLR count','VLRCountConsistency',$Summary.VLRCountsFound),
        @('Global encoding','GlobalEncodingConsistency',$Summary.GlobalEncodingsFound),
        @('Horizontal units','HorizontalUnitConsistency',$Summary.HorizontalUnitsFound),
        @('Horizontal EPSG','HorizontalEPSGConsistency',$Summary.HorizontalEPSGFound),
        @('Vertical EPSG','VerticalEPSGConsistency',$Summary.VerticalEPSGFound),
        @('WKT presence','WKTConsistency',("{0}/{1} tiles" -f $Summary.WKTPresentCount,$Summary.TotalTiles))
    )
    return @($items | ForEach-Object { [pscustomobject]@{ Check=$_[0]; Status=$Summary.PSObject.Properties[$_[1]].Value; ValuesFound=$_[2] } })
}

function Export-VoronoiQaRows {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Records)
    return @($Records | Where-Object { $_.PSObject.Properties['VoronoiStatus'] } | ForEach-Object {
        [pscustomobject]@{
            FileName=$_.FileName; SourceFile=$_.SourceFile; VoronoiStatus=$_.VoronoiStatus; VoronoiMessage=$_.VoronoiMessage
            VoronoiCellCount=$_.VoronoiCellCount; VoronoiInteriorCellCount=$_.VoronoiInteriorCellCount
            VoronoiUniqueXYCount=$_.VoronoiUniqueXYCount; VoronoiDuplicateXYCount=$_.VoronoiDuplicateXYCount
            VoronoiSampleFraction=$_.VoronoiSampleFraction
            VoronoiLocalDensityMean=$_.VoronoiLocalDensityMean; VoronoiLocalDensityMedian=$_.VoronoiLocalDensityMedian
            VoronoiLocalDensityP05=$_.VoronoiLocalDensityP05; VoronoiLocalDensityP95=$_.VoronoiLocalDensityP95
            VoronoiSpacingMean=$_.VoronoiSpacingMean; VoronoiSpacingMedian=$_.VoronoiSpacingMedian
            VoronoiSpacingP05=$_.VoronoiSpacingP05; VoronoiSpacingP95=$_.VoronoiSpacingP95
            VoronoiInteriorCellAreaMean=$_.VoronoiInteriorCellAreaMean; VoronoiInteriorCellAreaMedian=$_.VoronoiInteriorCellAreaMedian
            VoronoiAreaCoverage=$_.VoronoiAreaCoverage; VoronoiMethod=$_.VoronoiMethod
            HorizontalUnit=$(if ($_.PSObject.Properties['HorizontalUnit']) {$_.HorizontalUnit} else {$null})
        }
    })
}

function Export-TileFootprints {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Records,[Parameter(Mandatory=$true)][string]$OutputDirectory)
    $csvPath = Join-Path $OutputDirectory 'Tile_Footprints.csv'
    $geoPath = Join-Path $OutputDirectory 'Tile_Footprints.geojson'
    $rows = New-Object System.Collections.Generic.List[object]
    $features = New-Object System.Collections.Generic.List[object]
    foreach ($r in @($Records)) {
        if ($null -eq $r.MinX -or $null -eq $r.MinY -or $null -eq $r.MaxX -or $null -eq $r.MaxY) { continue }
        $minx=[double]$r.MinX; $miny=[double]$r.MinY; $maxx=[double]$r.MaxX; $maxy=[double]$r.MaxY
        $wkt=('POLYGON (({0} {1}, {2} {1}, {2} {3}, {0} {3}, {0} {1}))' -f $minx,$miny,$maxx,$maxy)
        $row=[pscustomobject]@{
            FileName=$r.FileName; SourceFile=$r.SourceFile; MinX=$minx; MinY=$miny; MaxX=$maxx; MaxY=$maxy; WKT=$wkt
            FirstReturnDensity=$r.FirstReturnDensity; FirstReturnSpacing=$r.FirstReturnSpacing
            DensityComplianceStatus=$(if ($r.PSObject.Properties['DensityComplianceStatus']) {$r.DensityComplianceStatus}else{$null})
            DensityOutlierStatus=$(if ($r.PSObject.Properties['DensityOutlierStatus']) {$r.DensityOutlierStatus}else{$null})
            QASeverity=$r.QASeverity; HorizontalEPSG=$(if ($r.PSObject.Properties['HorizontalEPSG']) {$r.HorizontalEPSG}else{$null}); VerticalEPSG=$(if ($r.PSObject.Properties['VerticalEPSG']) {$r.VerticalEPSG}else{$null})
        }
        $rows.Add($row) | Out-Null
        $ring = @(); $ring += ,@($minx,$miny); $ring += ,@($maxx,$miny); $ring += ,@($maxx,$maxy); $ring += ,@($minx,$maxy); $ring += ,@($minx,$miny)
        $coords = ,$ring
        $features.Add([ordered]@{
            type='Feature'
            properties=[ordered]@{ FileName=$r.FileName; SourceFile=$r.SourceFile; FirstReturnDensity=$r.FirstReturnDensity; FirstReturnSpacing=$r.FirstReturnSpacing; DensityComplianceStatus=$row.DensityComplianceStatus; DensityOutlierStatus=$row.DensityOutlierStatus; QASeverity=$r.QASeverity; HorizontalEPSG=$row.HorizontalEPSG; VerticalEPSG=$row.VerticalEPSG }
            geometry=[ordered]@{ type='Polygon'; coordinates=$coords }
        }) | Out-Null
    }
    if ($rows.Count -gt 0) { $rows.ToArray() | Export-Csv -Path $csvPath -NoTypeInformation }
    else { Export-QAEmptyCsv -Path $csvPath -Headers @('FileName','SourceFile','MinX','MinY','MaxX','MaxY','WKT','FirstReturnDensity','FirstReturnSpacing','DensityComplianceStatus','DensityOutlierStatus','QASeverity','HorizontalEPSG','VerticalEPSG') }
    [ordered]@{ type='FeatureCollection'; name='LiDAR QA tile footprints'; note='Coordinates are in the source LAS horizontal CRS; geometries are not reprojected to WGS84.'; features=$features.ToArray() } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $geoPath -Encoding UTF8
    return [pscustomobject]@{ Csv=$csvPath; GeoJson=$geoPath }
}

function Export-QaCsv {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object[]]$Records,
        [Parameter(Mandatory=$true)]$Summary,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$Failures,
        [Parameter(Mandatory=$true)][string]$OutputDirectory
    )

    New-Item -Path $OutputDirectory -ItemType Directory -Force | Out-Null

    $tileCsv = Join-Path $OutputDirectory 'Tile_QA.csv'
    $summaryCsv = Join-Path $OutputDirectory 'Project_QA_Summary.csv'
    $failuresCsv = Join-Path $OutputDirectory 'QA_Failures.csv'
    $classCsv = Join-Path $OutputDirectory 'Classification_QA.csv'
    $flagCsv = Join-Path $OutputDirectory 'Flag_QA.csv'
    $keywordCsv = Join-Path $OutputDirectory 'Keyword_Hits.csv'
    $lahCsv = Join-Path $OutputDirectory 'LengthAfterHeader_QA.csv'
    $classSummaryCsv = Join-Path $OutputDirectory 'Class_Summary_QA.csv'
    $flagSummaryCsv = Join-Path $OutputDirectory 'Flag_Summary_QA.csv'
    $srsCsv = Join-Path $OutputDirectory 'SRS_QA.csv'
    $densityCsv = Join-Path $OutputDirectory 'Density_QA.csv'
    $returnCsv = Join-Path $OutputDirectory 'Return_Distribution_QA.csv'
    $consistencyCsv = Join-Path $OutputDirectory 'Project_Consistency_QA.csv'
    $voronoiCsv = Join-Path $OutputDirectory 'Voronoi_QA.csv'

    $classificationRows = @(New-ClassificationQaRows -Records $Records)
    $flagRows = @(New-FlagQaRows -Records $Records)
    $keywordRows = @(New-KeywordHitRows -Records $Records)
    $lahRows = @(New-LengthAfterHeaderRows -Records $Records)
    $classSummaryRows = @(New-ClassSummaryQaRows -Records $Records)
    $flagSummaryRows = @(New-FlagSummaryQaRows -Records $Records)
    $srsRows = @(New-SrsQaRows -Records $Records)
    $densityRows = @(New-DensityQaRows -Records $Records)
    $returnRows = @(New-ReturnDistributionRows -Summary $Summary)
    $consistencyRows = @(New-ConsistencyQaRows -Summary $Summary)
    $voronoiRows = @(Export-VoronoiQaRows -Records $Records)

    @($Records) | Export-Csv -Path $tileCsv -NoTypeInformation
    @($Summary) | Export-Csv -Path $summaryCsv -NoTypeInformation

    $failureRows = @($Failures)
    if ($failureRows.Count -gt 0) {
        $failureRows | Export-Csv -Path $failuresCsv -NoTypeInformation
    }
    else {
        # Keep the file useful even when the project passes with zero failures.
        Export-QAEmptyCsv -Path $failuresCsv -Headers @('FileName','SourceFile','Severity','Issues','PointCount','LASVersion','PointDataFormat','ScaleXYZ','WKTPresent','HasClassHistogram','ClassHistogramDelta','WithheldFlagTotal','SyntheticFlagTotal','KeypointFlagTotal','OverlapFlagTotal','KeywordHitCount','KeywordWarningHitCount','KeywordCriticalHitCount','FirstReturnCount','TileArea','FirstReturnDensity','FirstReturnSpacing','HorizontalUnit','PointSpacing','GpsTimeMin','GpsTimeMax','LengthAfterHeaderValues','SRSSeverity','SRSIssues','HorizontalEPSG','VerticalEPSG','EpsgIoHorizontalLookupStatus','EpsgIoVerticalLookupStatus','ReportPath')
    }

    if ($classificationRows.Count -gt 0) { @($classificationRows) | Export-Csv -Path $classCsv -NoTypeInformation }
    else { Export-QAEmptyCsv -Path $classCsv -Headers @('FileName','SourceFile','ClassCode','ClassName','ClassPointCount','PercentOfTile','WithheldCount','SyntheticCount','KeypointCount','OverlapCount','TilePointCount','ReportPath') }

    if ($flagRows.Count -gt 0) { @($flagRows) | Export-Csv -Path $flagCsv -NoTypeInformation }
    else { Export-QAEmptyCsv -Path $flagCsv -Headers @('FileName','SourceFile','FlagType','Scope','ClassCode','ClassName','FlaggedCount','TilePointCount','ReportPath') }

    if ($classSummaryRows.Count -gt 0) { @($classSummaryRows) | Export-Csv -Path $classSummaryCsv -NoTypeInformation }
    else { Export-QAEmptyCsv -Path $classSummaryCsv -Headers @('ClassCode','ClassName','PointCount','PercentOfProject','TileCount') }

    if ($flagSummaryRows.Count -gt 0) { @($flagSummaryRows) | Export-Csv -Path $flagSummaryCsv -NoTypeInformation }
    else { Export-QAEmptyCsv -Path $flagSummaryCsv -Headers @('FlagType','FlaggedCount','TileCount') }

    if ($keywordRows.Count -gt 0) {
        @($keywordRows) | Export-Csv -Path $keywordCsv -NoTypeInformation
    }
    else {
        [pscustomobject]@{ FileName=$null; SourceFile=$null; KeywordPattern=$null; Severity=$null; Category=$null; LineNumber=$null; MatchedLine=$null; ReportPath=$null } | Export-Csv -Path $keywordCsv -NoTypeInformation
        $keywordLines = Get-Content -LiteralPath $keywordCsv
        if ($keywordLines.Count -gt 0) { Set-Content -LiteralPath $keywordCsv -Value $keywordLines[0] -Encoding UTF8 }
    }

    @($lahRows) | Export-Csv -Path $lahCsv -NoTypeInformation

    if ($srsRows.Count -gt 0) { @($srsRows) | Export-Csv -Path $srsCsv -NoTypeInformation }
    else { Export-QAEmptyCsv -Path $srsCsv -Headers @('FileName','SourceFile','ReportPath','SRSSeverity','SRSIssues','WKTExtractStatus','AllEPSGCodes','CompoundCRSName','HorizontalEPSG','HorizontalCRSName','HorizontalUnit','ProjectionMethod','GeographicEPSG','GeographicCRSName','VerticalEPSG','VerticalCRSName','VerticalUnit','EpsgIoCheckEnabled','EpsgIoHorizontalLookupStatus','EpsgIoHorizontalName','EpsgIoHorizontalDeprecated','EpsgIoHorizontalError','EpsgIoVerticalLookupStatus','EpsgIoVerticalName','EpsgIoVerticalDeprecated','EpsgIoVerticalError') }

    @($densityRows) | Export-Csv -Path $densityCsv -NoTypeInformation
    @($returnRows) | Export-Csv -Path $returnCsv -NoTypeInformation
    @($consistencyRows) | Export-Csv -Path $consistencyCsv -NoTypeInformation
    if ($voronoiRows.Count -gt 0) { @($voronoiRows) | Export-Csv -Path $voronoiCsv -NoTypeInformation }
    else { Export-QAEmptyCsv -Path $voronoiCsv -Headers @('FileName','SourceFile','VoronoiStatus','VoronoiMessage','VoronoiCellCount','VoronoiInteriorCellCount','VoronoiUniqueXYCount','VoronoiDuplicateXYCount','VoronoiSampleFraction','VoronoiLocalDensityMean','VoronoiLocalDensityMedian','VoronoiLocalDensityP05','VoronoiLocalDensityP95','VoronoiSpacingMean','VoronoiSpacingMedian','VoronoiSpacingP05','VoronoiSpacingP95','VoronoiInteriorCellAreaMean','VoronoiInteriorCellAreaMedian','VoronoiAreaCoverage','VoronoiMethod','HorizontalUnit') }
    $footprints = Export-TileFootprints -Records $Records -OutputDirectory $OutputDirectory

    [pscustomobject]@{
        TileCsv = $tileCsv
        SummaryCsv = $summaryCsv
        FailuresCsv = $failuresCsv
        ClassificationCsv = $classCsv
        FlagCsv = $flagCsv
        KeywordHitsCsv = $keywordCsv
        LengthAfterHeaderCsv = $lahCsv
        ClassSummaryCsv = $classSummaryCsv
        FlagSummaryCsv = $flagSummaryCsv
        SrsCsv = $srsCsv
        DensityCsv = $densityCsv
        ReturnDistributionCsv = $returnCsv
        ConsistencyCsv = $consistencyCsv
        FootprintCsv = $footprints.Csv
        FootprintGeoJson = $footprints.GeoJson
        VoronoiCsv = $voronoiCsv
    }
}

Export-ModuleMember -Function Export-QaCsv, New-ClassificationQaRows, New-FlagQaRows, New-KeywordHitRows, New-LengthAfterHeaderRows, New-ClassSummaryQaRows, New-FlagSummaryQaRows, New-SrsQaRows, New-DensityQaRows, New-ReturnDistributionRows, New-ConsistencyQaRows, Export-TileFootprints, Export-VoronoiQaRows
