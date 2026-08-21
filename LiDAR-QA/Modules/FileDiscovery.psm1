function Get-LasFiles {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Folder,
        [bool]$Recurse = $false
    )

    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) {
        throw "Folder does not exist: $Folder"
    }

    $gciParams = @{
        LiteralPath = $Folder
        File        = $true
    }

    if ($Recurse) {
        $gciParams.Recurse = $true
    }

    # Do not use -Include here. In Windows PowerShell, -Include can miss files
    # unless the path contains a wildcard or -Recurse is used.
    $files = @(Get-ChildItem @gciParams |
        Where-Object { $_.Extension -match '^\.(las|laz)$' } |
        Sort-Object FullName)

    return $files
}

Export-ModuleMember -Function Get-LasFiles
