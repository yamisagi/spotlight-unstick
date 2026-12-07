<#
.SYNOPSIS
    Installs a lightweight per-user Scheduled Task to keep Laptop Desktop Spotlight unstuck.

.DESCRIPTION
    Creates a Scheduled Task ("DesktopSpotlightAutoCheck") that runs Fix-DesktopSpotlight.ps1 -Quiet
    at user logon and workstation unlock. It only triggers an Iris refresh when Spotlight is stuck
    on offline fallback images or has not synced for 24+ hours.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$TaskName = 'DesktopSpotlightAutoCheck'
$ScriptPath = Join-Path $PSScriptRoot 'Fix-DesktopSpotlight.ps1'

if (-not (Test-Path $ScriptPath)) {
    throw "Could not find '$ScriptPath'."
}

$action = New-ScheduledTaskAction `
    -Execute 'powershell.exe' `
    -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptPath`" -Quiet"

$triggerLogon = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME

# Add session unlock trigger via CIM MSFT_TaskSessionStateChangeTrigger (StateChange = 8 -> SessionUnlock)
$cimTriggerClass = Get-CimClass -ClassName MSFT_TaskSessionStateChangeTrigger -Namespace Root/Microsoft/Windows/TaskScheduler
$triggerUnlock = New-CimInstance -CimClass $cimTriggerClass -ClientOnly
$triggerUnlock.StateChange = 8
$triggerUnlock.UserId = "$env:USERDOMAIN\$env:USERNAME"
$triggerUnlock.Enabled = $true

$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 2)

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $action `
    -Trigger @($triggerLogon, $triggerUnlock) `
    -Settings $settings `
    -Description 'Checks if Windows 11 Desktop Spotlight is stuck on offline fallback wallpapers and triggers a refresh if needed.' `
    -Force | Out-Null

Write-Host "Scheduled Task '$TaskName' installed for user '$env:USERNAME'." -ForegroundColor Green
Write-Host "It runs silently at logon and unlock, and only fetches if Spotlight is stuck or >24h stale." -ForegroundColor Gray
