# AetherMedia

Native SwiftUI app for iOS 17+, bundle `com.kellen.aethermedia`, version 0.4.7 (18).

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

Play, Resume, episode taps and the featured Play action use automatic selection. Choose Stream opens the manual picker. During normal catalog discovery, the cloud provider checks the first 250 entries and inspects up to five matching downloads for a unique file. When multiple results include magnets and none is marked ready, the ranker checks the first 100 cloud entries for downloaded hashes. The resolver still verifies file identity. Among comparable results, HD MP4/M4V takes priority, then resolution, codec compatibility, release quality and seed count. Provider labels are hints. The file and player determine actual support.

A batch tries at most 16 distinct candidates and counts up to eight attempts that did not return a file refusal. Use **Try remaining streams** when more candidates are available after a source failure. **Play from Files** accepts a readable local video. Startup failure before playback can advance to the next candidate using the original episode and resume position. A later interruption offers manual recovery. Search includes matching Real-Debrid cloud files when signed in with the cloud provider enabled. Use the Cloud filter to limit results to that provider.

Cinemeta supplies metadata. Torrentio-style source discovery, Red Light native source services and optional AIOStreams, existing Debrid cloud files, and manual magnets are supported. The original Kodi Python add-ons and arbitrary provider packs do not run in this app.

Real-Debrid resolution preserves existing cloud file selections and validates source identity and file/link mappings. Compatible streams use AVPlayer. The bundled VideoLAN player handles extended formats. Extended-player PiP and AirPlay are not implemented.

## Verification and maintenance

Use `bash scripts/test_ios.sh --playback-flow` for UI tests with actual video on a loopback range server and controlled catalog and debrid responses. The public discovery test uses real endpoints without logging into an account. The separate live account workflow requires a new approval key and an explicit owner sign-in.

Regenerate the Xcode project with `python3 scripts/generate_xcode_project.py` after adding Swift files. Keep release versions in the generator. See the [changelog](../CHANGELOG.md), [handoff](../HANDOFF.md) and [installation guide](INSTALL_IPHONE.md).

## Picture in picture and TV playback

- Native AVKit video retains its system PiP and AirPlay buttons. The Cast button in Aether opens a video receiver picker for Chromecast and Google TV. The native AirPlay output picker is also available there.
- VLC-backed video (including MKV) has a PiP button in its timeline controls when the system and drawable report support. Tap it before leaving the app. Close PiP before casting.
- To cast, keep the video playing, tap the Cast to TV icon, grant Local Network access, and select a video-capable Chromecast or Google TV device on the same Wi-Fi. VideoLAN can remux/transcode for compatible receivers, without another source lookup. The phone must remain connected to the receiver. A receiver that cannot accept the video returns playback locally. Stop casting from the same output menu.
- Apple TV and AirPlay-capable televisions can play native AVPlayer streams through AirPlay. VLC-only formats may use Control Center > Screen Mirroring instead of direct video AirPlay. Hardware/codec compatibility, local network connectivity, background casting and PiP eligibility are not universal.

