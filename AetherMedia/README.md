# AetherMedia

Native SwiftUI app for iOS 17+, bundle `com.kellen.aethermedia`, version 0.4.3 (14).

## Build and install

The root GitHub Actions workflow compiles the app, runs portable and iOS simulator tests, archives an arm64 device app, and uploads `AetherMedia-iPhone`. Download its IPA and install through a compatible signer using the same signing account as an existing installation.

On a Mac with full Xcode:

```bash
cd AetherMedia
python3 scripts/check_public_snapshot.py
python3 scripts/verify_package.py
swift test --disable-swift-testing
bash scripts/test_ios.sh
bash scripts/build_ipa.sh
```

The output is `build/AetherMedia-unsigned.ipa`. Local packaging checks alone do not establish a successful device build.

## Providers and playback

Choose a result manually, as in 0.3.7. Home’s featured Play button leads to the picker. Detail pages offer Find Streams or Resume. Search includes matching Real-Debrid cloud files when signed in with the cloud provider enabled. Use the Cloud filter to limit results to that provider.

Cinemeta supplies metadata. Torrentio-style source discovery, Red Light native source services and optional AIOStreams, existing Debrid cloud files, and manual magnets are supported. The original Kodi Python add-ons and arbitrary provider packs do not run in this app.

Real-Debrid resolution preserves existing cloud file selections and validates source identity and file/link mappings. Compatible streams use AVPlayer. The bundled VideoLAN player handles extended formats. Extended-player PiP and AirPlay are not implemented.

## Verification and maintenance

Use `bash scripts/test_ios.sh --playback-flow` for UI tests with actual video on a loopback range server and controlled catalog and debrid responses. The public discovery test uses real endpoints without logging into an account. The separate live account workflow requires a new approval key and an explicit owner sign-in.

Regenerate the Xcode project with `python3 scripts/generate_xcode_project.py` after adding Swift files. Keep release versions in the generator. See the [changelog](../CHANGELOG.md), [handoff](../HANDOFF.md) and [installation guide](INSTALL_IPHONE.md).
