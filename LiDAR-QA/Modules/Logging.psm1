function Write-QALog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Message,
        [ValidateSet('INFO','WARN','ERROR','SUCCESS')][string]$Level = 'INFO'
    )

    $prefix = switch ($Level) {
        'INFO'    { '[INFO]   ' }
        'WARN'    { '[WARN]   ' }
        'ERROR'   { '[ERROR]  ' }
        'SUCCESS' { '[OK]     ' }
    }

    Write-Host ($prefix + $Message)
}

Export-ModuleMember -Function Write-QALog
