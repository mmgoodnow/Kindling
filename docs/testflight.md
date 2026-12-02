# TestFlight operations

Use the `asc` CLI (App Store Connect CLI) instead of browser automation. The local
`Kindling` authentication profile is stored in System Keychain. Never export keys
or print JWTs into logs. `asc auth status` checks the selected profile.

- App: `6736884213` (Kindling)
- Xcode Cloud workflow: `EA0DA085-BD09-4C4A-A5C5-08566604348C` (`Default`)
- Internal group: `111fecf9-28ab-4482-a951-731a93c45097` (`Kindling Users`)

## Inspect releases

```sh
asc builds list --app 6736884213 --limit 10 --sort=-uploadedDate --output table
asc xcode-cloud build-runs --workflow-id EA0DA085-BD09-4C4A-A5C5-08566604348C
asc xcode-cloud status --run-id RUN_ID
asc xcode-cloud actions --run-id RUN_ID
asc xcode-cloud issues list --action-id ACTION_ID
asc xcode-cloud artifacts list --action-id ACTION_ID
asc xcode-cloud artifacts download --id ARTIFACT_ID --path /tmp/kindling-logs.zip
```

## Restore distribution of an uploaded build

Select an explicit build ID after checking platform, source commit, build number,
processing status and expiration. Upload success alone does not mean testers can
install it. Even an internal group with `hasAccessToAllBuilds` can show apparent
membership while an Xcode Cloud build remains `READY_FOR_BETA_TESTING`.

```sh
asc builds build-beta-detail view --build-id BUILD_ID
asc builds add-groups --build-id BUILD_ID --group 111fecf9-28ab-4482-a951-731a93c45097
asc builds build-beta-detail view --build-id BUILD_ID
```

Verify `internalBuildState` is `IN_BETA_TESTING`. Do not use external beta review
or App Store submission commands for this internal-release workflow.

## Retry a failed release

```sh
asc xcode-cloud run --source-run-id RUN_ID --clean
asc xcode-cloud status --run-id NEW_RUN_ID
```

The workflow builds both iOS and macOS. A successful iOS upload may still need
explicit distribution if the required Mac action fails.

On December 1, 2026, iOS build 238 was restored by explicitly adding the internal
group. Its Mac action had failed during Developer ID export: no usable managed
certificate was found, and Apple's attempt to create one returned a conflict
stating that a certificate or pending request already existed. Inspect fresh logs
before changing signing settings; do not revoke certificates used by other apps
or disable required platform checks to hide a failure.
