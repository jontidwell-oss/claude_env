# LiDAR QA Toolkit v1.7.1 default settings
# This file returns a hashtable. Keep the final 'return' statement.

$DefaultQASettings = @{
    Version                    = '1.6.1'
    # All generated QA files are written locally, grouped by project name.
    # Example: C:\LiDAR-QA-Output\11196_01_Sabine\QA_Output
    LocalOutputRoot             = 'C:\LiDAR-QA-Output'
    OutputFolderName           = 'QA_Output'
    LasInfoReportsFolderName   = 'LASInfo_Reports'

    # LAStools / lasinfo discovery.
    # Advanced users can leave LasInfoExe as lasinfo64.exe and rely on PATH.
    # Mixed-office use: set LasToolsBinPath to the folder that contains lasinfo64.exe.
    # Portable use: place LAStools at <toolkit>\LAStools\bin\lasinfo64.exe.
    LasInfoExe                 = 'lasinfo64.exe'
    LasToolsBinPath            = ''      # Example: 'C:\LAStools\bin'
    PromptForLasInfoPath       = $true
    IncludeSubfolders          = $false
    # Parallel lasinfo processing.
    # MaxParallel is the default number of simultaneous lasinfo jobs.
    # You can override it per run with -MaxParallel, -Cores, -Jobs, or -Threads.
    MaxParallel                = 4
    PromptForMaxParallel       = $true
    UseRecommendedParallelDefault = $false
    ParallelCoreReserve        = 2
    MaxParallelHardLimit       = 16



    # Spatial reference / EPSG validation.
    # SRS parsing runs locally against lasinfo WKT and does not require internet.
    # EPSG.io validation is optional because some client/offline environments block web access.
    EnableSrsParsing           = $true
    EnableEpsgIoValidation     = $false
    EpsgIoTimeoutSec           = 5
    TreatEpsgIoErrorsAsWarnings = $false
    IncludeEpsgIoErrorsInSrsIssues = $false
    StrictSrsNameComparison    = $false
    ExpectedHorizontalEPSG     = ''      # Example: '6344'
    ExpectedVerticalEPSG       = ''      # Example: '5703'

    # Core header / projection expectations.
    RequireWKT                 = $true
    RequiredScaleXYZ           = $null   # Example: '0.01/0.01/0.01'
    ExpectedPointFormat        = $null   # Example: 6
    ExpectedLasVersion         = $null   # Example: '1.4'
    ExpectedGeneratingSoftware = $null   # Optional text match, example: 'GeoCue'

    # Classification / flag QA.
    # In many delivery workflows, noise / reserved-noise style classes should be withheld.
    # Set CheckNoiseClassesWithheld to $false if your specification does not require this.
    CheckNoiseClassesWithheld  = $true
    NoiseClassCodes            = @(7,18)

    # Keyword / legacy QA.
    # Uses Settings\keywords.txt by default. Patterns are treated as regex, matching the old findstr /g behavior.
    EnableKeywordSearch       = $true
    KeywordFile               = 'Settings\keywords.txt'
    KeywordDefaultSeverity    = 'WARNING'
    KeywordCriticalPatterns   = @(' point_source_ID     0')
    KeywordWarningPatterns    = @('WARNING','Legacy')
    KeywordClassCodeSeverity  = 'WARNING'

    # Old keyword-search batch extras.
    ParseReturnCounts         = $true
    ParsePointSpacing         = $true
    ParseGpsTime              = $true
    ParseLengthAfterHeader    = $true
    ComputeDensity            = $true

    # First-return density QA (uses the dataset's native horizontal units).
    # Leave MinimumFirstReturnDensity = $null to report density without enforcing a project specification.
    MinimumFirstReturnDensity = $null   # Example: 8.0
    DensityBelowMinimumSeverity = 'CRITICAL' # CRITICAL or WARNING
    MissingDensitySeverity    = 'WARNING'    # Used only when a minimum density is configured
    EnableDensityOutlierDetection = $true
    DensityOutlierMinimumTiles = 5
    DensityOutlierLowFactor   = 0.75    # Flag below 75% of project median
    DensityOutlierHighFactor  = 1.50    # Flag above 150% of project median

    # Optional 2-D Voronoi first-return analysis. This is more computationally intensive
    # than N/A density and is intended to characterize local spacing variability.
    # Requires Python with numpy, scipy, and shapely plus LAStools las2txt64.exe.
    EnableVoronoiDensity       = $false
    PythonExe                  = 'python'
    VoronoiMaxPointsPerTile    = 50000
    VoronoiRandomSeed          = 173

    # Reporting.
    EnableHtmlReport          = $true
    HtmlReportMaxRows         = 100

    # Optional LAStools LAS specification validation.
    EnableLasValidate           = $false
    LasValidatePath              = ''
    LasValidateOutputFolderName = 'LASValidate_Reports'
    LasValidateMaxParallel       = 4

}

return $DefaultQASettings
