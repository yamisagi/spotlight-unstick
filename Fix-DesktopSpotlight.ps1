<#
.SYNOPSIS
    Unsticks Windows 11 Desktop Spotlight when it is frozen on the 4 offline fallback wallpapers.

.DESCRIPTION
    Windows 11 Desktop Spotlight can get stuck on built-in fallback images (image_0.jpg - image_3.jpg)
    because DesktopSpotlight.dll enforces a 60-minute RefreshAllowed() cooldown on WallpaperRefresh,
    while UpdateTimer (23-25h) can stall across laptop sleep/hibernate cycles and Maintenance only runs
    when idle on AC power.

    This script backdates HKCU\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\WallpaperRefresh
    and directly triggers the built-in com.microsoft.desktopspotlight AppService (no admin rights required).

.PARAMETER Force
    Backdates WallpaperRefresh and triggers a refresh even if Spotlight already fetched recently.

.PARAMETER Quiet
    Suppresses interactive status output (intended for scheduled task runs).
#>
[CmdletBinding()]
param(
    [switch]$Force,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'

$script:SpotlightRegPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight'
$script:SettingsRegPath  = "$script:SpotlightRegPath\Settings"
$script:CreativesRegPath = "$script:SpotlightRegPath\Creatives"
$script:DesktopRegPath   = 'HKCU:\Control Panel\Desktop'
$script:PackageFamily    = 'MicrosoftWindows.Client.CBS_cw5n1h2txyewy'
$script:AppServiceName   = 'com.microsoft.desktopspotlight'

function Write-Info {
    param([string]$Message, [ConsoleColor]$Color = [ConsoleColor]::Gray)
    if (-not $script:QuietMode) {
        Write-Host $Message -ForegroundColor $Color
    }
}

function Get-SpotlightRegistryValue {
    param([string]$Path, [string]$Name)
    if (-not (Test-Path $Path)) {
        return $null
    }
    $props = Get-ItemProperty -Path $Path -ErrorAction SilentlyContinue
    if (-not $props) {
        return $null
    }
    return $props.$Name
}

function Set-SpotlightWallpaperRefresh {
    param([string]$UtcTimestamp)
    Set-ItemProperty -Path $script:SpotlightRegPath -Name 'WallpaperRefresh' -Value $UtcTimestamp -Type String
}

function Get-SpotlightState {
    $raw = Get-SpotlightRegistryValue -Path $script:SpotlightRegPath -Name 'State'
    if (-not $raw) {
        return $null
    }
    try {
        return ($raw | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Invoke-DesktopSpotlightAppService {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime

    $asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and
        $_.GetParameters().Count -eq 1 -and
        $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
    })[0]

    $await = {
        param($WinRtTask, $ResultType)
        $asTask = $asTaskGeneric.MakeGenericMethod($ResultType)
        $netTask = $asTask.Invoke($null, @($WinRtTask))
        $netTask.Wait(-1) | Out-Null
        return $netTask.Result
    }

    [Windows.ApplicationModel.AppService.AppServiceConnection, Windows.ApplicationModel.AppService, ContentType=WindowsRuntime] | Out-Null
    [Windows.ApplicationModel.AppService.AppServiceConnectionStatus, Windows.ApplicationModel.AppService, ContentType=WindowsRuntime] | Out-Null
    [Windows.ApplicationModel.AppService.AppServiceResponse, Windows.ApplicationModel.AppService, ContentType=WindowsRuntime] | Out-Null
    [Windows.Foundation.Collections.ValueSet, Windows.Foundation.Collections, ContentType=WindowsRuntime] | Out-Null

    $conn = [Windows.ApplicationModel.AppService.AppServiceConnection]::new()
    try {
        $conn.AppServiceName = $script:AppServiceName
        $conn.PackageFamilyName = $script:PackageFamily

        $openStatus = & $await ($conn.OpenAsync()) ([Windows.ApplicationModel.AppService.AppServiceConnectionStatus])
        if ($openStatus -ne [Windows.ApplicationModel.AppService.AppServiceConnectionStatus]::Success) {
            throw "Failed to open AppService '$script:AppServiceName': $openStatus"
        }

        $msg = [Windows.Foundation.Collections.ValueSet]::new()
        $resp = & $await ($conn.SendMessageAsync($msg)) ([Windows.ApplicationModel.AppService.AppServiceResponse])

        $resultCode = $null
        if ($resp.Message -and $resp.Message.ContainsKey('result')) {
            $resultCode = $resp.Message['result']
        }

        return [PSCustomObject]@{
            Status = $resp.Status.ToString()
            Result = $resultCode
        }
    } finally {
        $conn.Dispose()
    }
}

function Invoke-DesktopSpotlightFix {
    param(
        [switch]$ForceRefresh,
        [switch]$QuietOutput,
        [int]$PostTriggerDelayMs = 500
    )

    $script:QuietMode = [bool]$QuietOutput
    Write-Info "=== Windows 11 Desktop Spotlight Fix ===" Cyan

    # 1. Verify Desktop Spotlight is enabled
    $enabledState = Get-SpotlightRegistryValue -Path $script:SettingsRegPath -Name 'EnabledState'
    if ($enabledState -ne 1) {
        Write-Info "Windows Desktop Spotlight is not currently enabled in Settings > Personalization > Background." Yellow
        Write-Info "Enable 'Windows Spotlight' first, then run this script again." Yellow
        return 1
    }

    # 2. Check current state
    $stateBefore = Get-SpotlightState
    $wallpaperBefore = Get-SpotlightRegistryValue -Path $script:DesktopRegPath -Name 'WallPaper'
    $isFallback = [string]$wallpaperBefore -match 'DesktopSpotlight\\Assets\\Images\\image_\d+\.jpg$'
    $needsRefresh = $ForceRefresh -or (-not $stateBefore) -or (-not $stateBefore.RetrieveIrisContentSuccess) -or $isFallback

    if (-not $needsRefresh -and $stateBefore.RetrieveIrisContentSuccessDate) {
        try {
            $lastSuccess = [DateTime]::Parse($stateBefore.RetrieveIrisContentSuccessDate).ToUniversalTime()
            if (((Get-Date).ToUniversalTime() - $lastSuccess).TotalHours -ge 24) {
                $needsRefresh = $true
            }
        } catch {
            $needsRefresh = $true
        }
    }

    if (-not $needsRefresh) {
        Write-Info "Spotlight is already active and recently synced ($($stateBefore.RetrieveIrisContentSuccessDate))." Green
        Write-Info "Current wallpaper: $wallpaperBefore" Gray
        Write-Info "Use -Force if you want to trigger a new fetch anyway." DarkGray
        return 0
    }

    Write-Info "Current wallpaper : $wallpaperBefore" Gray
    if ($stateBefore) {
        Write-Info "Last Iris fetch   : Success=$($stateBefore.RetrieveIrisContentSuccess), Code=$($stateBefore.RetrieveIrisContentStatusCode), Date=$($stateBefore.RetrieveIrisContentSuccessDate)" Gray
    }

    # 3. Backdate WallpaperRefresh by 2 days to bypass the 60-minute RefreshAllowed() cooldown
    $backdatedUtc = (Get-Date).ToUniversalTime().AddDays(-2).ToString('yyyy-MM-ddTHH:mm:ssZ')
    Set-SpotlightWallpaperRefresh -UtcTimestamp $backdatedUtc
    Write-Info "Backdated WallpaperRefresh to $backdatedUtc." Yellow

    # 4. Trigger DesktopSpotlight AppService
    Write-Info "Triggering $script:AppServiceName AppService..." Cyan
    $appResp = Invoke-DesktopSpotlightAppService
    Write-Info "AppService response: Status=$($appResp.Status), Result=$($appResp.Result)" Gray

    # 5. Verify updated state
    if ($PostTriggerDelayMs -gt 0) {
        Start-Sleep -Milliseconds $PostTriggerDelayMs
    }
    $stateAfter = Get-SpotlightState
    $wallpaperAfter = Get-SpotlightRegistryValue -Path $script:DesktopRegPath -Name 'WallPaper'

    if ($stateAfter -and $stateAfter.RetrieveIrisContentSuccess -and $stateAfter.RetrieveIrisContentStatusCode -eq 200) {
        Write-Info "`nSuccess! Iris API returned HTTP $($stateAfter.RetrieveIrisContentStatusCode)." Green
        Write-Info "Active wallpaper: $wallpaperAfter" Green

        $creativesRaw = Get-SpotlightRegistryValue -Path $script:CreativesRegPath -Name 'Creatives'
        if ($creativesRaw) {
            try {
                $creatives = $creativesRaw | ConvertFrom-Json
                Write-Info "Downloaded creatives ($($creatives.Count)):" Cyan
                for ($i = 0; $i -lt $creatives.Count; $i++) {
                    $hover = ($creatives[$i].ad.iconHoverText -replace '\r?\n', ' | ')
                    Write-Info "  [$i] $hover" Gray
                }
            } catch {
                # Ignore JSON parse errors on optional summary output
            }
        }
        return 0
    } else {
        $code = if ($stateAfter) { $stateAfter.RetrieveIrisContentStatusCode } else { 'unknown' }
        Write-Info "`nRefresh triggered, but Iris content did not report success (StatusCode=$code)." Red
        Write-Info "Check your internet connection or try again in a few moments." Yellow
        return 2
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    $exitCode = Invoke-DesktopSpotlightFix -ForceRefresh:$Force -QuietOutput:$Quiet
    exit $exitCode
}
