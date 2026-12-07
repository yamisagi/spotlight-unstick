<#
.SYNOPSIS
    Removes the DesktopSpotlightAutoCheck Scheduled Task.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$TaskName = 'DesktopSpotlightAutoCheck'

$existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($existing) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host "Scheduled Task '$TaskName' removed." -ForegroundColor Green
} else {
    Write-Host "Scheduled Task '$TaskName' is not installed." -ForegroundColor Yellow
}
