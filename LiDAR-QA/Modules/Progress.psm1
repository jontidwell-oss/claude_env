function Write-QASection {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][int]$Step,
        [Parameter(Mandatory=$true)][int]$Total,
        [Parameter(Mandatory=$true)][string]$Title
    )

    Write-Host ''
    Write-Host ('[{0}/{1}] {2}' -f $Step, $Total, $Title)
}

Export-ModuleMember -Function Write-QASection
