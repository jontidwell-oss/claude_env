# Convenience launcher for LiDAR QA Toolkit v1.7.1
$scriptRoot = Split-Path -Parent $PSCommandPath
$launcher = Join-Path $scriptRoot 'Applications\Run-LiDARQA.ps1'
& $launcher @args
