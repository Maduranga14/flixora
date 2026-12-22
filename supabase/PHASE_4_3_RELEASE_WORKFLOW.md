# Flixora — Phase 4.3: Controlled Release Workflow

Workflow file: [release.yml](file:///d:/Flixora/.github/workflows/release.yml)

---

## 1. Triggers & Job Dependencies

- **Triggers:**
  - `push` on tags matching `v*.*.*` (always creates a **stable** draft release, never marked prerelease).
  - `workflow_dispatch` with required `tag` input (validated against `^v[0-9]+\.[0-9]+\.[0-9]+$` and checked out from `refs/tags/<tag>`) and optional `prerelease` boolean (`default: false`, explicit opt-in for beta/prerelease drafts).
- **Exact Tag Checkout Across All Runners:**
  - `verify` resolves and validates the tag (and detaches HEAD to `refs/tags/<tag>` on `workflow_dispatch`) and exports `release_tag`.
  - Both `build-windows` and `build-android` explicitly check out `ref: refs/tags/${{ needs.verify.outputs.release_tag }}` on their own runners so all jobs build from the exact same tag.
- **Job Graph:**
  1. `verify` (`ubuntu-latest`) — validates tag format, confirms tag exists on manual runs, verifies `v<pubspec.yaml semver>` matches the tag (ignoring `+build_number`), and runs `flutter analyze --no-pub`, `flutter test --no-pub`, `deno check`, and `deno test --allow-env supabase/functions/_shared/admin_guard_test.ts`.
  2. `build-windows` (`windows-latest`, `needs: verify`) — builds Windows x64 release, packages `flixora-<tag>-windows-x64.zip`, generates `.sha256`, and uploads `windows-release`.
  3. `build-android` (`ubuntu-latest`, `needs: verify`) — decodes temporary keystore, builds signed ARM64 APK, verifies release certificate (rejects `CN=Android Debug`), generates `.sha256`, removes temporary keystore unconditionally, and uploads `android-release`.
  4. `draft-release` (`ubuntu-latest`, `needs: [verify, build-windows, build-android]`, `permissions: contents: write`) — downloads both artifacts, verifies checksums, creates `SHA256SUMS.txt`, and creates a **draft** GitHub Release (`--draft`).

---

## 2. Required GitHub Secrets & Variables (Names Only)

- **Android Signing Secrets (all 4 required; job fails immediately if any is missing):**
  - `ANDROID_KEYSTORE_BASE64`
  - `FLIXORA_KEYSTORE_PASSWORD`
  - `FLIXORA_KEY_ALIAS`
  - `FLIXORA_KEY_PASSWORD`
- **Client Build Configuration (GitHub Secrets or Variables; job fails clearly if any is missing):**
  - `SUPABASE_URL`
  - `SUPABASE_ANON_KEY`
  - `TMDB_API_KEY`
- **Never Used:** `SUPABASE_SERVICE_ROLE_KEY` and provider secrets are never passed to or referenced by `release.yml`.

---

## 3. Signing Validation & Cleanup

- `build-android` checks all 4 signing secrets before setup; missing values abort the job immediately rather than falling back to debug signing.
- `ANDROID_KEYSTORE_BASE64` is decoded to `${{ runner.temp }}/flixora-release.jks` (`chmod 600`) and passed via `FLIXORA_KEYSTORE_PATH` to `android/app/build.gradle.kts`.
- `keytool -list -v` extracts the expected SHA-256 certificate fingerprint from `${{ runner.temp }}/flixora-release.jks` (`FLIXORA_KEY_ALIAS`), and Android SDK `apksigner verify --print-certs` cryptographically verifies the APK (covering APK Signature Schemes v1, v2, and v3) and compares the normalized SHA-256 certificate fingerprint against the keystore (while also rejecting `CN=Android Debug`), without printing passwords, keystore contents, or certificate/private-key material.
- An `if: always()` step removes `${{ runner.temp }}/flixora-release.jks` regardless of build outcome.

---

## 4. Artifact Names, Checksums & Draft Behavior

- **Artifacts:**
  - `flixora-<tag>-android-arm64.apk`
  - `flixora-<tag>-windows-x64.zip`
  - `SHA256SUMS.txt`
- `draft-release` validates individual `.sha256` files with `sha256sum -c`, merges them into `SHA256SUMS.txt`, re-verifies `sha256sum -c SHA256SUMS.txt`, and runs `gh release create ... --draft`.
- **Permissions:** Top-level `permissions: contents: read`; `contents: write` is scoped solely to `draft-release`. Releases are **never** auto-published.

---

## 5. Manual Testing Instructions

1. Configure the 4 Android signing Secrets and 3 client build Secrets/Variables (`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `TMDB_API_KEY`) in GitHub repository settings.
2. Bump `pubspec.yaml` to the next release version (e.g., `0.5.1+1`), commit, push, and create/push a matching tag (`v0.5.1`) — **do not move `v0.5.0`**.
3. Alternatively, after pushing a matching tag, trigger **Actions → Flixora Release (Draft) → Run workflow** (`workflow_dispatch`) with `tag: v0.5.1`.
4. Inspect the resulting **Draft** GitHub Release, download the APK/ZIP/checksums, verify `SHA256SUMS.txt`, and manually publish only after testing.

---

## 6. Known Limitations

- `v0.5.0` (`6f75cb4`) predates the `0.5.0+1` `pubspec.yaml` and `build.gradle.kts` signing changes, so `workflow_dispatch` on `v0.5.0` will fail the `pubspec.yaml` version check (`1.0.0` vs `v0.5.0`). A new tag (e.g., `v0.5.1`) is required for the first automated release.
- Windows targets must have Microsoft Edge WebView2 Runtime installed.
- `admin-test-provider` automated health probing remains postponed (`services/probe/` inactive).
