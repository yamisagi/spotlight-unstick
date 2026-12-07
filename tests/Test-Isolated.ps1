<#
.SYNOPSIS
    Fully isolated in-memory test suite for spotlight-unstick.
    Touches ZERO real registry keys, ZERO Windows AppServices, and ZERO Scheduled Tasks.
#>
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$passed = 0
$failed = 0

function Assert-Equal {
    param($Actual, $Expected, [string]$Label)
    if ($Actual -eq $Expected) {
        Write-Host "  [PASS] $Label (got: $Actual)" -ForegroundColor Green
        $script:passed++
    } else {
        Write-Host "  [FAIL] $Label (expected: $Expected, got: $Actual)" -ForegroundColor Red
        $script:failed++
    }
}

Write-Host "=== 1. PowerShell Syntax Validation ===" -ForegroundColor Cyan
foreach ($file in Get-ChildItem -Path $repoRoot -Filter '*.ps1' -Recurse) {
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$errors) | Out-Null
    Assert-Equal $errors.Count 0 "Parse $($file.Name)"
}

# Dot-source core script without executing main entrypoint
. (Join-Path $repoRoot 'Fix-DesktopSpotlight.ps1')

# In-memory mock state (zero real registry / AppService side effects)
$script:MockReg = @{}
$script:BackdatedTo = $null
$script:AppServiceCalls = 0
$script:OnAppServiceInvoke = $null

function Get-SpotlightRegistryValue {
    param([string]$Path, [string]$Name)
    $key = "$Path|$Name"
    if ($script:MockReg.ContainsKey($key)) {
        return $script:MockReg[$key]
    }
    return $null
}

function Set-SpotlightWallpaperRefresh {
    param([string]$UtcTimestamp)
    $script:BackdatedTo = $UtcTimestamp
    $script:MockReg["$script:SpotlightRegPath|WallpaperRefresh"] = $UtcTimestamp
}

function Invoke-DesktopSpotlightAppService {
    $script:AppServiceCalls++
    if ($script:OnAppServiceInvoke) {
        & $script:OnAppServiceInvoke
    }
    return [PSCustomObject]@{ Status = 'Success'; Result = 1 }
}

function Reset-Mocks {
    $script:MockReg = @{}
    $script:BackdatedTo = $null
    $script:AppServiceCalls = 0
    $script:OnAppServiceInvoke = $null
}

Write-Host "`n=== 2. Isolated Unit Tests (In-Memory Mocks) ===" -ForegroundColor Cyan

# Test 1: Spotlight disabled -> exit 1, no writes, no AppService call
Reset-Mocks
$script:MockReg["$script:SettingsRegPath|EnabledState"] = 0
$code = Invoke-DesktopSpotlightFix -QuietOutput -PostTriggerDelayMs 0
Assert-Equal $code 1 "Disabled Spotlight returns exit code 1"
Assert-Equal $script:AppServiceCalls 0 "Disabled Spotlight does not call AppService"
Assert-Equal $script:BackdatedTo $null "Disabled Spotlight does not backdate WallpaperRefresh"

# Test 2: Healthy & recently synced (1h ago), no -Force -> exit 0, skips refresh
Reset-Mocks
$recentUtc = (Get-Date).ToUniversalTime().AddHours(-1).ToString('yyyy-MM-ddTHH:mm:ssZ')
$script:MockReg["$script:SettingsRegPath|EnabledState"] = 1
$script:MockReg["$script:DesktopRegPath|WallPaper"] = 'C:\Users\Test\AppData\Local\Packages\MicrosoftWindows.Client.CBS_cw5n1h2txyewy\LocalCache\Microsoft\IrisService\123\photo.jpg'
$script:MockReg["$script:SpotlightRegPath|State"] = (@{
    RetrieveIrisContentSuccess     = $true
    RetrieveIrisContentStatusCode  = 200
    RetrieveIrisContentSuccessDate = $recentUtc
} | ConvertTo-Json -Compress)
$code = Invoke-DesktopSpotlightFix -QuietOutput -PostTriggerDelayMs 0
Assert-Equal $code 0 "Healthy recent Spotlight returns exit code 0"
Assert-Equal $script:AppServiceCalls 0 "Healthy recent Spotlight skips AppService without -Force"

# Test 3: Stuck on offline fallback image_2.jpg -> backdates & triggers AppService -> HTTP 200
Reset-Mocks
$script:MockReg["$script:SettingsRegPath|EnabledState"] = 1
$script:MockReg["$script:DesktopRegPath|WallPaper"] = 'C:\WINDOWS\SystemApps\MicrosoftWindows.Client.CBS_cw5n1h2txyewy\DesktopSpotlight\Assets\Images\image_2.jpg'
$script:MockReg["$script:SpotlightRegPath|State"] = (@{
    RetrieveIrisContentSuccess         = $false
    RetrieveIrisContentStatusCode      = 0
    RetrieveIrisContentLastAttemptDate = ''
} | ConvertTo-Json -Compress)
$script:OnAppServiceInvoke = {
    $nowUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $script:MockReg["$script:SpotlightRegPath|State"] = (@{
        RetrieveIrisContentSuccess     = $true
        RetrieveIrisContentStatusCode  = 200
        RetrieveIrisContentSuccessDate = $nowUtc
    } | ConvertTo-Json -Compress)
    $script:MockReg["$script:DesktopRegPath|WallPaper"] = 'C:\Users\Test\AppData\Local\Packages\MicrosoftWindows.Client.CBS_cw5n1h2txyewy\LocalCache\Microsoft\IrisService\999\new.jpg'
    $script:MockReg["$script:CreativesRegPath|Creatives"] = '[{"ad":{"iconHoverText":"Alps, Switzerland"}}]'
}
$code = Invoke-DesktopSpotlightFix -QuietOutput -PostTriggerDelayMs 0
Assert-Equal $code 0 "Fallback image triggers fix and returns exit code 0"
Assert-Equal $script:AppServiceCalls 1 "Fallback image calls AppService once"
Assert-Equal ($null -ne $script:BackdatedTo) $true "Fallback image backdates WallpaperRefresh"

# Test 4: Healthy recent Spotlight WITH -Force -> forces backdate & AppService
Reset-Mocks
$script:MockReg["$script:SettingsRegPath|EnabledState"] = 1
$script:MockReg["$script:DesktopRegPath|WallPaper"] = 'C:\Users\Test\LocalCache\IrisService\123\photo.jpg'
$script:MockReg["$script:SpotlightRegPath|State"] = (@{
    RetrieveIrisContentSuccess     = $true
    RetrieveIrisContentStatusCode  = 200
    RetrieveIrisContentSuccessDate = $recentUtc
} | ConvertTo-Json -Compress)
$code = Invoke-DesktopSpotlightFix -ForceRefresh -QuietOutput -PostTriggerDelayMs 0
Assert-Equal $code 0 "-Force refresh returns exit code 0"
Assert-Equal $script:AppServiceCalls 1 "-Force refresh calls AppService even when recently synced"

# Test 5: Stale (>24h) without -Force -> triggers refresh
Reset-Mocks
$staleUtc = (Get-Date).ToUniversalTime().AddHours(-26).ToString('yyyy-MM-ddTHH:mm:ssZ')
$script:MockReg["$script:SettingsRegPath|EnabledState"] = 1
$script:MockReg["$script:DesktopRegPath|WallPaper"] = 'C:\Users\Test\LocalCache\IrisService\123\photo.jpg'
$script:MockReg["$script:SpotlightRegPath|State"] = (@{
    RetrieveIrisContentSuccess     = $true
    RetrieveIrisContentStatusCode  = 200
    RetrieveIrisContentSuccessDate = $staleUtc
} | ConvertTo-Json -Compress)
$code = Invoke-DesktopSpotlightFix -QuietOutput -PostTriggerDelayMs 0
Assert-Equal $code 0 "Stale (>24h) Spotlight triggers refresh and returns exit code 0"
Assert-Equal $script:AppServiceCalls 1 "Stale (>24h) Spotlight calls AppService"

# Test 6: Iris failure after trigger (HTTP 500) -> returns exit code 2
Reset-Mocks
$script:MockReg["$script:SettingsRegPath|EnabledState"] = 1
$script:MockReg["$script:DesktopRegPath|WallPaper"] = 'C:\WINDOWS\SystemApps\MicrosoftWindows.Client.CBS_cw5n1h2txyewy\DesktopSpotlight\Assets\Images\image_0.jpg'
$script:MockReg["$script:SpotlightRegPath|State"] = (@{
    RetrieveIrisContentSuccess    = $false
    RetrieveIrisContentStatusCode = 0
} | ConvertTo-Json -Compress)
$script:OnAppServiceInvoke = {
    $script:MockReg["$script:SpotlightRegPath|State"] = (@{
        RetrieveIrisContentSuccess    = $false
        RetrieveIrisContentStatusCode = 500
    } | ConvertTo-Json -Compress)
}
$code = Invoke-DesktopSpotlightFix -QuietOutput -PostTriggerDelayMs 0
Assert-Equal $code 2 "Iris HTTP 500 failure returns exit code 2"
Assert-Equal $script:AppServiceCalls 1 "Iris failure still invokes AppService once"

Write-Host "`n=== Summary: $passed passed, $failed failed ===" -ForegroundColor Cyan
if ($failed -gt 0) {
    exit 1
}
exit 0
