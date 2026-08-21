Set-StrictMode -Version Latest
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Modules\LasValidate.psm1') -Force
$missing=Resolve-LasValidateExecutable -LasToolsBinPath (Join-Path $root 'DoesNotExist')
if ($null -ne $missing) { throw 'Missing executable should resolve to null.' }
$temp=Join-Path $env:TEMP ("LiDARQA-LasValidateTest-"+[guid]::NewGuid())
New-Item $temp -ItemType Directory -Force | Out-Null
try {
    $fake=Join-Path $temp 'fake.las'; Set-Content $fake 'test'
    $r=Invoke-LasValidateBatch -Files @($fake) -OutputDirectory (Join-Path $temp 'reports') -SkipExecution
    if (@($r.Results).Count -ne 1) { throw 'Expected one validation result.' }
    if ($r.Results[0].Status -ne 'NOT_RUN') { throw 'Expected NOT_RUN.' }
    if (-not (Test-Path $r.CsvPath)) { throw 'LASValidate_QA.csv was not created.' }
} finally { Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host 'LASValidate tests passed.' -ForegroundColor Green
