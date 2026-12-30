# Flixora — Phase 5.6 Windows In-App Software Updater Verification

- **Repository:** `Maduranga14/flixora` (`D:\Flixora`)
- **Branch:** `main`
- **Installer Fix Commit:** `f39279f` (`fix(installer): remove WebView2 data during uninstall`)
- **Release Baseline Commit:** `7baed30` (`chore(release): prepare v0.5.2`)
- **Published Test Release:** https://github.com/Maduranga14/flixora/releases/tag/v0.5.2

---

## 1. Automated Unit & Widget Tests (Mocked / Offline)

Executed at commit `7baed30` (`flutter analyze --no-pub` and `flutter test --no-pub`):
- **Static Analysis:** `flutter analyze --no-pub` — `No issues found!`
- **Automated Test Suite:** `flutter test --no-pub` — `244/244` tests passed (mocked HTTP adapters, mocked `MethodChannel`, and mocked Windows process launcher; no live GitHub calls or live installer launches):
  - `semantic_version_test.dart`: strict SemVer 2.0.0 parsing, prerelease ordering, and build-metadata ignoring.
  - `github_release_client_test.dart`: stable-only filtering (`!isDraft && !isPrerelease && !version.isPreRelease`), rate-limit/404/malformed-JSON handling, and platform asset selection (`flixora-<tag>-windows-x64-setup.exe`, `flixora-<tag>-android-arm64.apk`, `SHA256SUMS.txt`).
  - `update_download_service_test.dart`: HTTPS-only approved GitHub/CDN host allowlist, hop-by-hop redirect validation, streaming SHA-256 verification, `.part` cleanup on error/cancellation/mismatch, and concurrent download isolation.
  - `app_update_installer_test.dart`: `VerifiedArtifactGuard` canonical cache containment and pre-launch SHA-256 re-verification, `WindowsUpdateInstaller` detached `.exe` launch and `.zip` rejection, `AndroidUpdateInstaller` ABI/permission/signing error handling, and `UnsupportedUpdateInstaller` rejection.
  - `update_controller_test.dart` & `software_updates_card_test.dart`: user-triggered `UpdateController` state machine (no startup auto-check), concurrency guards, disposal cancellation, `SoftwareUpdatesCard` UI states, and mobile `AccountPage` → `AboutPage` navigation.

---

## 2. Physical Windows Installer, Upgrade & Uninstall Testing (`FlixoraInstallerTest`)

All live Windows tests were executed in an isolated standard local Windows account (`FlixoraInstallerTest`, `SID: S-1-5-21-1618424012-108133738-1762184497-1003`) without modifying the primary `krish` profile or database.

### 2.1 Installer Compilation & Per-User Installation
- **Compiler:** Inno Setup `6.7.3` (`ISCC.exe`) compiling `windows/installer/flixora.iss`.
- **Install Scope:** Per-user default (`%LOCALAPPDATA%\Programs\Flixora`, no UAC elevation required).
- **Runtime Dependencies Bundled:** `flixora.exe`, `flutter_windows.dll`, `libmpv-2.dll`, `media_kit_*`, `flutter_inappwebview_windows_plugin.dll`, `WebView2Loader.dll`, `sqlite3.dll`, `data/`, and `native_assets.json`.

### 2.2 Uninstall Cleanup Verification (Phase 5.6.4)
Verified with `[UninstallDelete]` in `windows/installer/flixora.iss`:
```ini
[UninstallDelete]
Type: filesandordirs; Name: "{app}\flixora.exe.WebView2"
Type: dirifempty; Name: "{app}"
```
- Installation directory (`%LOCALAPPDATA%\Programs\Flixora`) removed: **PASS**
- `flixora.exe` removed: **PASS**
- WebView2 runtime directory (`flixora.exe.WebView2`) removed: **PASS**
- Start Menu shortcuts removed: **PASS**
- SQLite database (`%APPDATA%\dev.flixora\flixora\db\flixora.sqlite`) preserved: **PASS**
- Database backup preserved (`2` files): **PASS**

---

## 3. Real GitHub `v0.5.1` → `v0.5.2` Live In-App Update Test (Physical Windows)

Executed end-to-end on physical Windows under `FlixoraInstallerTest` against the published GitHub Release [`v0.5.2`](https://github.com/Maduranga14/flixora/releases/tag/v0.5.2):

| Step | Observed Result | Status |
| --- | --- | --- |
| Baseline installation | `0.5.1` installed with active session, watchlist, favourites, and playback progress | **PASS** |
| Check for Updates | Detected published stable release `v0.5.2` via GitHub Releases API | **PASS** |
| Asset download | Downloaded `flixora-v0.5.2-windows-x64-setup.exe` (`27,017,939` bytes) | **PASS** |
| SHA-256 verification | Verified against `SHA256SUMS.txt` (`dae69d4f5c7328d415663d2f56325b4b7acbdaf8452656c0a7142a837ea1ea00`) | **PASS** |
| Install launch & upgrade | **Install Update** launched Inno Setup, closed Flixora safely, and completed in-place upgrade | **PASS** |
| Post-upgrade launch & version | Updated Flixora launched normally; **About Flixora** displayed `v0.5.2` | **PASS** |
| User-data preservation | Login/session, watchlist, favourites, and playback progress remained intact | **PASS** |
| Post-upgrade update check | **Check for Updates** reported the application is up to date | **PASS** |

---

## 4. Remaining Limitations & Untested Scenarios

1. **Android Physical-Device In-App Updater:** Live end-to-end download, `FileProvider` `ACTION_VIEW` launch, `REQUEST_INSTALL_PACKAGES` settings flow, and release-signed APK upgrade have **not** yet been tested on physical Android ARM64 hardware (verified only via unit/widget tests and release APK compilation).
2. **Windows Authenticode Code Signing:** `flixora-*-windows-x64-setup.exe` is unsigned (`NotSigned`); Windows SmartScreen may display a prompt on first run. Package integrity relies on HTTPS transport and `SHA256SUMS.txt` verification.
3. **Windows Elevated All-Users Mode (`Program Files`):** Live testing covered the default per-user installation mode (`PrivilegesRequired=lowest`); the optional elevated all-users mode (`PrivilegesRequiredOverridesAllowed=dialog`) was not exercised live.
4. **Portable Windows ZIP Detection:** Portable ZIP installations cannot be reliably distinguished from Setup-installed copies at runtime; Windows displays a conditional manual-update notice for portable ZIP users.
5. **Temporary Test Artifacts Retained:** The isolated `FlixoraInstallerTest` account, `C:\Users\Public\FlixoraTest\`, and test database backups remain intact pending final cleanup approval.
