# spotlight-unstick

Unsticks Windows 11 **Desktop Spotlight** when it gets frozen on the 4 built-in offline fallback wallpapers (`image_0.jpg` – `image_3.jpg`), even after clean installs or registry/package resets.

**No administrator privileges required.**

## Why Does This Happen?

Analysis of `DesktopSpotlight.dll` (inside `MicrosoftWindows.Client.CBS`) revealed 3 issues working together—especially on **laptops**:

1. **`UpdateTimer` (23–25h) stalls across sleep/hibernate cycles:** When a laptop sleeps or hibernates instead of shutting down, the UWP background timer can miss its window and never fire.
2. **`RegistrationStatusCheck` never fetches:** It only verifies background task registrations and exits early without calling Microsoft's Iris API (`placement=88000820`).
3. **`Maintenance` is blocked by AC power + a 60-minute cooldown:** The only remaining fallback task (`Maintenance`) only runs when the device is **idle and on AC power**. Even when it runs, `RefreshAllowed()` skips the Iris download if `WallpaperRefresh` was updated within the last **60 minutes**—and toggling Spotlight, resetting `Client.CBS`, wiping registry keys, or clicking *"Switch to next picture"* on the fallback images resets `WallpaperRefresh` to **NOW**.

## Quick Start

1. Make sure **Windows Spotlight** is selected under **Settings > Personalization > Background**.
2. Download this repository (or ZIP release) and extract it.
3. Double-click **`Run-Fix.cmd`** (or run in PowerShell):
   ```powershell
   .\Fix-DesktopSpotlight.ps1 -Force
   ```

The script will:
- Backdate `HKCU\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\WallpaperRefresh` by 2 days.
- Open a WinRT `AppServiceConnection` to `com.microsoft.desktopspotlight` on `MicrosoftWindows.Client.CBS_cw5n1h2txyewy` and send a refresh message.
- Verify `RetrieveIrisContentSuccess = true` (`HTTP 200`) and list the newly downloaded Spotlight wallpapers.

## Optional: Laptop Auto-Check (Scheduled Task)

If you rarely shut down your laptop and want Spotlight to automatically recover if it gets stuck again:

- **Install:**
  ```powershell
  .\Install-AutoCheck.ps1
  ```
  Creates a per-user Scheduled Task (`DesktopSpotlightAutoCheck`) that runs silently on logon and session unlock. It does **nothing** if Spotlight is healthy and synced within the last 24 hours.

- **Uninstall:**
  ```powershell
  .\Uninstall-AutoCheck.ps1
  ```

## Safety & Privacy

- Only modifies a single per-user registry timestamp: `HKCU\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\WallpaperRefresh`.
- Invokes the built-in Windows `com.microsoft.desktopspotlight` AppService using standard WinRT APIs.
- Does not modify system files, policies, telemetry settings, or require elevation.
- **Disclaimer:** This tool is provided *"as is"* without warranty of any kind, under the MIT License. Use at your own discretion.

## License

MIT — see [LICENSE](LICENSE).
