# AetherMedia handoff

## 0.4.7 (build 18) · PiP and casting

Owner confirmed 0.4.6 now finds actual picture and requested PiP and TV/Google Cast for both playback paths. Preserve source discovery/resolution, automatic recovery, watch progress and storage. The exact pinned VideoLAN binary includes its public PiP protocols, native sample-buffer PiP output, Bonjour renderer discovery and Chromecast stream output. Added a small Objective-C drawable bridge to use the supported VideoLAN PiP API, including playback controls, seek and state invalidation. AVKit still supplies native PiP. Added Cast discovery for video-capable Chromecast/Google TV receivers, with Local Network permission and same-stream transfer at the last confirmed position. Remote timeline activity is separate from local video-output verification; on receiver configuration error retain local playback, and on connection/stall failure restore the previous local engine and position. No new resolver requests. Native AirPlay uses the AVRoutePickerView; VLC-specific AirPlay TVs without Cast use iOS Screen Mirroring rather than pretending audio-only AirPlay is video casting. Chromecast may transcode/remux; real receiver formats, Wi-Fi isolation, hardware encoders, lock/background behavior and PiP availability vary.

Offline package checks and credential scan passed. Hosted simulator/device archive now verified below. The actual phone, physical Chromecast and AirPlay hardware remain unverified. Build tests target new drawable conformance and native/extended output controls plus existing playback regressions. First device test should be MKV PiP, MP4 PiP, then cast each to a video-capable Google receiver; verify disconnect restores the current title at the right timestamp.

Build 18 completed successfully: [run 49704886361](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49704886361), job 153110964366, source 4af9e571acb1e1481aaa110f53aa72cdbab1b8d4. Xcode 26.6 / Swift 6.3.3. 99 package checks, 111 portable core passed (1 opt-in skip), 132 hosted iOS tests passed (3 opt-in skips), all 7 simulator UI tests passed including `testOutputControlsAvailableFromNativeAndExtendedPlayers`. Existing audio-only video recovery and actual MKV decoder tests passed. Public film discovery accepted 128 results across four services, three did not return usable results. No account was used in the public discovery check.

Verified actual unsigned IPA (artifact 16958636021): 20480433 bytes, SHA-256 5e119afb55327c88018e552f625900f75f20312c286ab0d183c1d0936f4fdab8, device arm64, iOS 17+, unchanged bundle identity, archive CRC, embedded unchanged VLCKit binary, compiled PiP bridge, Bonjour declaration and unsigned state. Saved the inspected IPA to the owner's iOS Aether Library. Physical PiP, AirPlay, actual Chromecast/Google TV discovery and remote playback, transcode and background behavior remain owner device checks. No assertion of universal receiver support.

## 0.4.6 (build 17) · Video startup

The owner confirmed automatic selection in 0.4.5, then reported an advancing native clock with audio and a black screen. Gate local native progress on AVKit display readiness. Allow external playback. After four seconds of media without a picture, retry the same link from the requested position in VideoLAN. If VideoLAN never produces video, treat that as a startup failure. Retain the existing automatic queue and manual picker. Pause native playback to try VLC manually. Test with a silent AAC-only MP4 and a forced missing native frame after resume, plus both existing playback suites. No account, source ranking or storage changes.

Build 17 completed successfully in [run 49685799409](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49685799409), job 153046646133, source commit 1146f3f7a33270700acf9002f3f732f40467830f, Xcode 26.6. All 96 packaging checks passed. Portable suite: 111 passed, one skipped. Hosted iOS suite: 132 passed, three skipped. Six UI tests passed. Specifically verified native clock without a picture switching the same file to VLC at the saved position, and audio-only MP4 advancing to a real video source without false watch progress. No live account or physical iPhone test was performed.

Downloaded and inspected artifact 16950042489; archive digest matches GitHub. Verified IPA version 0.4.6/build 17, bundle com.kellen.aethermedia, minimum iOS 17.0, arm64 device executable and VLCKit (same binary digest as 0.4.5), archive CRC and unsigned state. 20,451,539 bytes; SHA-256 1bc2722acc09eebe449205aa79ec68fdebd9e73eba0ddbc8d29da0405c94d915. Saved the unsigned IPA to the owner's iOS Aether Library. Next: install in place with the same signing identity and reproduce the previously audio-only stream. No further code changes were made in the resumed conversation.

## 0.4.5 (build 16) · Playback recovery

The reported HTTP 451 and service code 35 occurred during addMagnet. Verified RealDebridClient.swift against the 0.3.7 release commit. Both Git blob IDs are 917ef6d142cb8f757b81b09678c65951524c0249. No ownership field is transmitted. Leave the request and account flow intact.

Build 16 is complete. [Run 49675482693](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49675482693) built commit 007ed9ae748dc87bf6d3d706d701569e7b016e82 with Xcode 26.6. All 96 packaging checks passed. The portable suite passed 111 tests and skipped one. Hosted iOS passed 131 and skipped three. All five UI flows passed using controlled account responses and real media. One reproduced addMagnet HTTP 451 with code 35, confirmed the unavailable row disappeared and finished playback after Try remaining streams. A model test reached the ninth candidate after eight refusals.

Normal catalog discovery checks for a unique ready cloud file. Red Light keeps its own discovery. The resolution parser now ignores 4K inside release group names. Automatic selection checks at most 16 candidates per batch with up to eight non-refused attempts. The picker excludes refused duplicates until closed. Play from Files can open a local video.

Verified archive integrity, arm64 iPhone binaries, VLCKit, bundle identity and version. See [results](AetherMedia/verification/RESULTS.json). The live discovery check returned 128 public film results from four services. Live account playback and physical installation remain unverified. Update in place with the same signer and test Play on an existing episode. A service refusal on a specific file remains effective.

## 0.4.4 (build 15) · December 15, 2026

The owner confirmed playback on 0.4.3. Keep its resolver, provider routing, manual picker and players. Rank the existing results for Play and Resume. Prefer already downloaded hashes and compatible HD MP4 files. Preserve the original source objects and retain manual selection as an override. Test automatic selection, failure recovery, exact episodes and relaunch before shipping. Base commit d4837f5afe64fc3970d358d591b6b6b13e56fc57.

### Build and behavior

[Source 10d73a9](https://github.com/Kbryce0902/aethermedia-ios/commit/10d73a925c8c92da14f73f024efa093dd79ba1c5) passed in [run 49536077427](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49536077427), job 152512583308. All 96 offline checks passed. The portable suite passed 107 tests with one opt-in skip. The hosted iOS suite passed 124 tests with three opt-in skips. All four simulator UI tests passed, including automatic startup recovery, MP4 selection, manual choice and resume after app relaunch. They used real media and controlled account responses. The public discovery check returned 128 results from four services.

The inspected unsigned IPA was saved. Its device arm64 executable, minimum iOS 17, unchanged bundle ID, embedded VideoLAN binary, notices and archive integrity passed verification. See [results](AetherMedia/verification/RESULTS.json). Installation and live resolution on the owner's phone remain unverified. Update over 0.4.3 with the same signing setup. Check a previously working movie and an episode using Play and Resume. Use Choose Stream to compare manual playback if needed.

StreamPreference ranks original provider results, preserving their resolver and file hints. A recent ready hash is a hint only. SourceSelectionModel keeps the automatic queue across failed startups and attempts up to eight distinct sources. A manual override retains all discovered choices, including duplicate provider routes. The same resolver can leave newly added entries in the cloud. Account and rate-limit errors stop automatic attempts. A cloud folder with multiple videos requires selection. The 0.3.7 exact blob check below describes the historical rollback only.

## 0.4.3 (build 14) · December 15, 2026

### Restore the working release

0.4.2 still failed on the phone. Its four automatic attempts received code 35. The manual screenshot shows a refusal when adding a source. The successful 0.3.7 selection and its route are unknown. The rollback uses the source commit of the actual 0.3.7 IPA, 7df9fa238de060c266d9713ee8a880d0082c539c. Verify the recorded Git blobs before packaging.

Restored provider management, Red Light, direct imports, cloud, Real-Debrid, both players, the selection model and sheet, and the original fixture tests. Removed the automatic session, stream ranking and automatic attempt loop. MediaDetailView keeps the 0.4.2 artwork and layout and presents the manual 0.3.7 picker. Search again calls ProviderManager for titles and includes a Cloud filter. Settings retains the current appearance switch. No account reauthorization or watch data reset is part of this change.

### Comparison checkpoint

Verified 26 exact Git blob IDs in the local index and published tree against the 0.3.7 device release. The file list and reference hashes are in [rollback-0.3.7.json](AetherMedia/verification/rollback-0.3.7.json). The original source request, picker dismissal, player cover and details loading sections also match inside MediaDetailView. Run `python3 AetherMedia/verification/verify_rollback.py` from the repository root to repeat this comparison using the recorded hashes. SourceSelectionSheet retains three original whitespace-only lines for exact parity.

The 0.4.2 catalog, richer metadata model, artwork, theme, home collections and library UI remain. Search uses the enabled providers again. The only addition to the old progress read in MediaDetailView supplies the per-episode progress bars. The existing signing identity and storage locations are unchanged. Original Red Light settings may load defaults if a 0.4-only service name is present in saved configuration. No migration overwrites the Keychain. The opt-in account test retains its isolated storage and public film checks. Removed its dependency on 0.4-specific discovery and ranking.

### Build checkpoint

The initial public macOS 26 job timed out waiting for a runner. The retry remained queued. Restored the exact 0.3.7 workflow file, changing only the standard runner label back to macOS 15. GitHub run [49510042637](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49510042637) passed project validation, core tests and Red Light public discovery.

### Release verification

Build 14 completed on GitHub using Xcode 16.4 and Swift 6.1.2 at commit ea1c1a77cbabe5b802da988fec75852b192437c5. All 94 packaging checks passed. The core suite passed 103 and skipped one opt-in test. The hosted iOS suite passed 117 and skipped three opt-in tests. All three interactive simulator tests passed with real local media and controlled catalog and account responses. They covered Red Light selection, MKV failure recovery, controls and relaunch resume, next-season progression after reopening, and MP4 completion.

The separate network check accepted 128 public film results across Comet, MediaFusion, Torrentio and APIBay. Torrent Downloads, Torz and Zilean failed during this check. No live account was used in 0.4.3. See [RESULTS.json](AetherMedia/verification/RESULTS.json) for the exact scope.

The unsigned device archive passed CRC, iPhoneOS arm64, minimum iOS, version, bundle identity, embedded framework and signing checks. Its VLCKit binary hash matches the original 0.3.7 package. The release executable contains the manual picker and extended player. The automatic playback session and ranking symbols are absent.

For physical verification, update in place using the same signer and container. Check login, library and watch progress. Compare the same authorized file through the same entry point and provider on both versions. Confirm that one selection causes only that file to be resolved. Check a saved cloud file and also a fresh authorized source. If a request fails, record the step and status privately. Never post credentials, private URLs or account data. Live resolution on the reported account, installation, hardware playback, PiP and AirPlay remain unverified on this build.

## 0.4.2 (build 13) · December 15, 2026

### Investigation

Compared public 0.3.7 (4f886d31) and 0.4.1 (c8952591). The addMagnet payload, Red Light resolution, exact episode, file mapping, selection and link operations were unchanged. The newer client substituted a single 2,500-entry snapshot for 25 fresh pages of 100. A stale or shortened response could miss an existing entry. The 0.4.1 manager could replay a prior refusal for 15 minutes without consulting the account. That was an app decision. The earlier screenshot establishes a real code 35 on one addition. There is no evidence that every new failure has that cause.

### Implementation checkpoint

- Restored 0.3.7 reusableTorrent, prepareTorrent and final link conversion verbatim. Kept automatic rate-limit backoff behavior and a separate advisory first-page ranking result. Both modes query the current cloud on resolution. ProviderManager no longer stores refusals and again distinguishes provider-specific picker routes.
- AutomaticPlayback counts only fresh code 35 responses at source operations for the current lookup. RealDebridRequestFailure keeps the raw stage and codes. SourceSelectionModel, SourceSelectionSheet and WatchSessionView allow a manual check after automatic failure. Automatic attempts still deduplicate.
- PlaybackFlowFixture, PlaybackFlowTests, AutomaticPlaybackTests and SourceResolutionRegressionTests cover second-page reuse, changes in cloud state after a refusal, unrelated errors, manual retry and session boundaries. Version set in project generator and project. 100 offline checks and credential scan passed. Hosted results follow.

### Build verification

[Run 49500342249](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49500342249) passed at `d9e81ad4b331a3e0d2d81d5c5c62f01cae20df98`. The original macOS 15 job timed out in the queue. Both workflows now use the standard public macOS 26 runner. Xcode 26.6 and Swift 6.3.3. Preserve protective live-test concurrency so new requests do not interrupt account cleanup.

- 137 core tests passed (1 skipped), 156 hosted iOS tests passed including core (3 skipped), 7 UI tests passed. New refusal and second-page cases passed. API fixtures and real loopback video exercised both players. Red Light live public discovery accepted 126 results across six services before deduplication. Torrent Downloads, Torz and Zilean did not return usable results.
- Verified unsigned arm64 device build, embedded VLCKit, CRC, bundle identity, no simulator fixtures or provisioning profile. 20,566,749 bytes. SHA-256 `3552bc40e10853995ea1f01cdb2c96475af2dd340e9eb2e95edf6a3cf6bda32a`.
- Physical device checks still pending. Update in place and compare playback of the same authorized file on the same account. Check Profile → Advanced → Playback Diagnostics for fresh responses and compare the operation and service code. A genuine refusal can still occur. No personal title was tested.

### Live verification

[Live check 49500511469, attempt 2](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49500511469/attempts/2) passed. The first device-code request failed before authorization. On a fresh runner the owner approved a short-lived code. Verified profile, one cloud page, public film discovery, temporary addition, file details, preparation, unrestriction, AVPlayer video with advancing time and pause. Confirmed removal of the test entry and revocation of the test token. The app sources match the device build. The staged live check used Big Buck Bunny only. It did not reproduce a personal source refusal or exercise a second live account page. Page-two playback, stale refusals and the full automatic interface were tested against controlled responses. See [sanitized result](AetherMedia/verification/live-real-debrid-49500511469.json).

## 0.4.1 (build 12) · December 14, 2026

### Release verification

[Build 49451942178](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49451942178) succeeded at `a305141a9103bd0a1bef96b3572f2c2d0d2ec516`. Xcode 16.4, Swift 6.1.2. See [results](AetherMedia/verification/RESULTS.json) and [changelog](CHANGELOG.md).

- 100 package checks, 134 portable tests passed (1 skipped), 153 hosted iOS tests passed including core (3 skipped), all 7 UI tests passed. Controlled 451/code 35 responses at addMagnet reproduced the refusal on movie and episode screens. Verified automatic explanation → Change Source → disabled blocked choice, manual explanation with another enabled row, recovery to a playable alternative in core, slow inventory preference, timeout and account limit classification. Existing UI playback tests exercised real MP4 and MKV video served over loopback.
- Public discovery found 125 accepted results before deduplication for Big Buck Bunny. Five services returned matches. Archive metadata, Torrent Downloads RSS, Torz and Zilean redirects still failed. See the [report](AetherMedia/verification/redlight-public-source-49451942178.json).
- Verified artifact digest and ZIP integrity, device platform arm64 iOS 17+, same bundle and VLCKit checksum, no simulator fixtures, signing profile or app signature. Unsigned IPA is 20,558,274 bytes. SHA-256 `fcd834a2f5a615d275ea2c83a69fc82f90105ad16f86488fa66f89a97392c5e0`.
- This build did not access the owner's live account or play the reported title. A service restriction remains binding. Physical checks still pending include in-place upgrade, playback of an authorized, downloaded episode, and a comparison of automatic diagnostics with the manual failure stage if it recurs. Preserve the older device checklist below.

### Investigation checkpoint

The reported manual failure is an HTTP 451 with Real-Debrid code 35 at addMagnet. Discovery already succeeded and no video URL was issued. No evidence of decoder failure or expired login in this response. The automatic catch-all discarded service refusals, and the manual picker forgot failures on refresh or re-entry. The 400 ms first-result window could also drop cloud ranking hints. Reproduce with synthetic responses, never include account data or user media in the public tree. Results appear above.

### Implementation checkpoint

- AutomaticPlayback and ProviderManager share temporary source refusals across automatic and manual attempts within the same manager. An add refusal covers a hash, a link refusal covers the file, and cloud/account failures do not mark individual files. The four-candidate limit remains. Service codes are logged without response bodies or links.
- StreamRanking and RealDebridClient prefer downloaded account matches and reuse a fresh, generation-checked inventory. Discovery can wait up to 1.2 s from launch for a cloud preference before closing the normal 400 ms window. Existing timeouts and exact file checks remain.
- WatchSessionView, SourceSelectionModel and SourceSelectionSheet distinguish blocked files, mixed failures, account limits and timeouts. The picker wraps the full error, scrolls to it, labels cloud matches, and moves blocked rows to the bottom. RealDebridRequestFailure keeps numeric diagnostics.
- Added rejection, recovery and delayed inventory cases in AutomaticPlaybackTests and two tap-through cases in PlaybackFlowTests using PlaybackFlowFixture. Updated the version in the generator and Xcode project.

## 0.4.0 (build 11) · December 14, 2026

### Release verification

[Build 49446773211](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49446773211) passed at `a82da2729229856669233684522639d30b3bb10f`. Xcode 16.4, Swift 6.1.2, standard public macOS 15 runner. The final documentation and reports do not change built code. See [changelog](CHANGELOG.md), [results](AetherMedia/verification/RESULTS.json) and [installation](AetherMedia/INSTALL_IPHONE.md).

- 100 packaging checks, 128 active portable tests, 147 active hosted iOS tests and all five simulator UI tests passed. The hosted suite includes the core cases. One portable and three hosted opt-in tests were skipped by design. The public and owner-approved checks ran separately.
- The accessibility correction passed. Autoplay reached the next season and the detail page offered Resume S02E01. The controlled UI runs also verified movie playback without a picker, manual selection, process relaunch, movie and episode completion, an HTTP 403 MKV followed by automatic recovery, pause, seek, skip and resume. Light and dark appearances were exercised. Tests used controlled API responses with actual MP4 and MKV files on a local HTTP server. Hosted tests separately verified MKV/AAC and MKV/DTS output, MP4 controls, weak-network ranking, cancellation, empty results, legacy data decoding, timeout and expired-link recovery.
- Public discovery accepted 125 entries before deduplication for Big Buck Bunny. Comet 83, MediaFusion 20, APIBay 4, Torrentio 17 and WebTorrent 1. Internet Archive could not read the film metadata, Torrent Downloads returned invalid RSS, Torz and Zilean returned redirects. Maintain the same-origin guard for private configurations. Check service health before revising endpoints. Optional custom and authenticated endpoints and anime sources were not live-tested.
- The separate live account test below passed before the final accessibility-only app change. No provider, resolution, player engine or account behavior changed afterward. Raw account data and links stayed private.
- Inspected unsigned archive, arm64 iPhoneOS 17+, bundle `com.kellen.aethermedia`, 20,538,104 bytes. SHA-256 `12eeb049c438cf65b25a7a97c36002187d038c6e2bb18157893eb1fa7efb63ce`. Verified artifact digest, ZIP CRC, device platform, embedded arm64 VideoLAN framework, notices, absence of app signature, profile and simulator fixtures.

### Next physical checks

1. Update in place with the same signing account, bundle mapping and container. Verify Keychain access, My List, history, preferences and profile. A hosted copy may have a different sandbox. Monolith and PersonalSigner installations were not exercised.
2. Play authorized long-form MP4 and MKV via the account. Measure cold and warm tap-to-first-frame on Wi-Fi, weak networks and cellular. The 3–5 second cached target remains unverified. Confirm stall recovery and exact position under real network changes. Automatic attempts can create up to four cloud entries, which are retained.
3. Exercise native PiP and AirPlay, background audio, rotation lock, headphones, subtitle and audio choices, Dynamic Type and hardware-specific HEVC, AV1, HDR and Dolby Vision. VideoLAN has no native video PiP or AirPlay. Seeking requires server and file support. Intro and credits actions depend on supplied markers. No guessed cuts. Movie progression still requires known collection order.

### Review checkpoint

Verified all 109 paths including binary fixtures and their modes against the 0.3.7 public tree `0aff8f50745be7be211561f12251120fc8c049e5`. Keep the iOS 17 deployment floor, bundle and Keychain identifiers, existing JSON stores, cloud selections, watch contexts and preference keys. Keep the pinned VLCKit binary and notices for reproducibility. No new external runtime or signing service.

- Discovery waited for nested task groups, even after playable results. Duplicate identity included provider ID. Built-in Torrentio dropped episode targeting before resolution. The same default endpoint was queried through two paths.
- Cloud reuse inspected up to 25 pages per attempt. Global instant availability is unavailable. A listed hash is only a ranking hint until the selected file and link are verified.
- The player could retry a bad link in a different engine but had no session coordinator. Preserve the last position across failures and single-use expired-link renewal.
- Home fetched sequentially and loaded account data during browsing. Tabs destroyed their navigation state. Catalog parsing, repeated image downloads, inaccessible gestures and manual source selection all affected ordinary browsing.
- Initial changes cover optional model fields, episode forwarding, versioning and the existing verified public-film test. Build, UI and account tests pending.


### Implementation checkpoint

- New AutomaticPlayback actor and StreamRanking policy drive WatchSessionView. Red Light streams independent backend batches. ProviderManager skips duplicate automatic Torrentio calls. RealDebridClient reuses a short-lived account-bound inventory for automatic requests.
- Home, Search, MainTabView, ArtworkCard, CataloguePlan, StremioMetadataClient and detail screens share artwork, lazy rows and metadata. Library and Profile separate everyday controls from advanced options.
- PlaybackEngine, ExtendedPlaybackController, PlayerView and ExtendedVideoPlayer handle automatic recovery, track selection, playback controls, rotation and next-episode handoff. Added portable and hosted tests and adapted PlaybackFlowTests. Hosted build pending.

### Verification checkpoint

The initial 0.4.0 run passed 100 package checks, portable tests and live public discovery. Second revision keeps a stable playback container across automatic source changes, guards manual cloud packs and tests conflicting resolved filenames. The opt-in account runner encrypts its approval card for this run, keeps raw results private and restricts playback to the known Creative Commons film. Only a public encryption key is committed. A fresh run requires a new keypair and approval.

### Live account and simulator checkpoint

- [Live account run](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49444128102) passed. Owner-approved OAuth, profile and cloud decoding, Red Light discovery and exact published film hash matching, add/inspect/select, link resolution, advancing AVPlayer video output and pause all passed. The isolated test removed its own new torrent and revoked only its own access token. No unrelated cloud content was played. The encrypted approval key has been retired. See `AetherMedia/verification/live-real-debrid-49444128102.json`. This staged test used real requests and a fixed public hash to constrain account writes. Automatic retries use fixtures.
- [Simulator run](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49443800044) passed 128 active portable tests and 147 active hosted tests, including the real media decoders. Four of five UI tests passed. Video showed S01E01 finishing, the countdown and S02E01 starting, but the accessibility tree showed that the completion panel overwrote its child button identifier. Moved the identifier to the status label in PlayerView and added an exact Resume S02E01 assertion in PlaybackFlowTests. Full retest pending.

## 0.3.7 (build 10) — verified device build


The [0.3.7 public build](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/44989628569) passed at source `7df9fa238de060c266d9713ee8a880d0082c539c`. The unsigned device IPA was inspected and saved for SideStore. Bundle `com.kellen.aethermedia`, arm64, iOS 17+, 20,271,915 bytes, SHA-256 `5d1ef07f96fefe411c056e42cfcd488bd8ab99c77d0d9d42010e5a3339201970`. It includes the arm64 VLCKit framework and LGPL notices. Simulator fixtures and the debug test launch mode are absent from the device package.

### Verified

- 98 active portable tests, 112 active iOS hosted tests and 3 iPhone simulator UI tests passed. Optional account and public source tests were skipped in the default suites and the real public source check ran separately. All 93 packaging checks and the arm64 archive passed. See `AetherMedia/verification/RESULTS.json`.
- The simulator opened Red Light through Home, selected sources, called the production discovery and Real-Debrid resolution code with controlled API responses, and played actual video from a loopback HTTP range server. A resolved but blocked MKV returned HTTP 403 and the player let the test choose another source. The good MKV could pause, skip both ways, scrub and resume after an actual process termination and relaunch. A separate playback test confirmed MP4 play/pause, seek, skip and reapplication of stored resume. MKV/AAC and MKV/DTS produced decoded video and advancing time.
- The UI suite verified an episode finishing and the first episode of the next season appearing after relaunch. It verified finished standalone movie removal from the rail. Persistence tests verified that completed history survives, legacy progress still opens the exact episode, previously watched/unaired episodes are skipped, and an explicit ordered movie collection advances.
- Real Red Light public discovery returned 135 accepted entries across five services for Big Buck Bunny. Zilean returned an empty list and Torrent Downloads returned invalid RSS. Neither blocked the source check. The exact counts and failures are in `AetherMedia/verification/redlight-public-source-44989628569.json`.

### Still to verify on an iPhone

- Use the same SideStore signing account to install over the existing app, then play a Red Light source through the user's Real-Debrid account. A fresh account authorization is required for a separate live simulator test. The real discovery run did not log in or resolve a debrid link. The simulator's resolver checks used fixture responses.
- Try an original MKV that failed on the phone, exercise pause/scrub/skip and resume after reopening. The tested failure used a controlled HTTP 403. No URL or device log for the original failure was supplied. Hardware codec profiles and server seek support can differ.
- Already saved legacy progress migrates. History deleted at EOF by older versions cannot be reconstructed. Movie next-up requires an explicit collection supplied to the app. Cinemeta currently provides no collection order.


Base: public main `5810647386158a6191db09ebdbcc9d1856bc5ef1` (verified 0.3.6 / build 9). The working source hashes match the published tree at the start of this update. The owner requested Seren removal, durable Continue Watching with next unwatched items, and reliable MKV controls and failure recovery.

Initial trace:

- Seren has its own adapter, settings view and source filter. Its file also contains the episode-token matcher used by Red Light and Real-Debrid. Preserve that exact shared matcher when removing Seren.
- `PlaybackEngine.swift` cleared progress on EOF, saved incomplete data with a 92% completion threshold, and could write startup time over a resume position. Home filtered for partial progress and lost the exact episode when opening the detail view.
- `ExtendedPlaybackController.swift` started before the SwiftUI video surface attached and consumed the resume request as soon as a media length appeared, even if VLC could not yet seek. It used only media metadata length and left early stops/loading hangs without a useful recovery path.
- The catalogue currently has no movie collection feed. Use explicit ordered movies when present in the app's metadata. Finish standalone films without inventing a sequel.
- Plan: deterministic simulator tests through actual picker, player and relaunch, plus the real public-fixture Red Light discovery check. Report real-account and physical-device results separately. An exact failing phone stream URL or diagnostic was not supplied.


### Implementation checkpoint

- Removed the Seren registry entry, adapter, settings, picker chip and its tests. Moved the episode release token matcher to `Core/Models/EpisodeReleaseMatcher.swift`, used by Red Light and Real-Debrid.
- `UserWatchProgress.swift`, `ContinueWatchingEntry.swift`, `MediaItem.swift`, and `PersistenceService.swift` preserve legacy progress, retain completed history and derive one resume/next entry per title or known collection. `watch_contexts.json` stores resolved episode lists and explicit collection order. Home and media detail route the chosen episode and look up its exact resume position when a source is selected.
- Playback resolves an exact stem when the source omits the extension and uses selected-file, MIME or URL format hints. The player waits for VideoLAN's drawable and seek capabilities, confirms a resume seek, bounds stalls, switches from AVPlayer to VideoLAN on native failure, and exposes source recovery in the player. Checkpoints save during playback, on pause/seek/exit and during scene suspension. EOF records completion.
- Regenerated the project at version 0.3.7, build 10. Added portable migration/next-item regressions, an actual MP4 decoder/control test, and a separate `AetherMediaPlaybackFlow` simulator suite. The UI suite uses real MP4/MKV bytes via a loopback HTTP range server and controlled metadata, Red Light, and Real-Debrid API responses. It covers failed MKV recovery, pause/seek/skip, resume after relaunch, next season and completed movie removal.
- Local source credential scan and 93 offline packaging checks pass. Hosted build and simulator results are shown above. Live account testing requires a fresh authorized grant and uses the opt-in workflow with a public fixture.

### Build checkpoints

- Source: `7df9fa238de060c266d9713ee8a880d0082c539c`. [Run 44989628569](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/44989628569).
- Portable tests, real Red Light public discovery, iOS hosted tests, source picker/player/relaunch UI tests, and the device archive passed. Inspected IPA saved and delivered.
- Verified separately that Red Light's Comet instance currently returns WebTorrent's exact public Big Buck Bunny torrent. Live Real-Debrid testing needs the owner to approve a new device code. The last account authorization in the previous release had expired.

## Previous release checkpoint

Version 0.3.6 (9), October 25, 2026. Public source2be86e7d8c53ac1caae9048dc366d655bcdead9d compiled, passed99 active core tests (100 total/1 opt-in skip),112 active iOS tests (115 total/3 opt-in skips), a separate real-network public-source test,92 packaging checks and the arm64 device archive. Device IPA inspection passed; Real-Debrid account and physical-iPhone playback remain unconfirmed.

Latest build: https://github.com/Kbryce0902/aethermedia-ios/actions/runs/40242234176, job121316295909, standard public macos-15. Real Swift source-client check accepted121 entries: Comet81, MediaFusion25, PirateBay4, Torrentio7, Torz4. Zilean returned0; Torrent Downloads did not return a valid RSS feed to that runner and was reported failed without erasing other services. Counts are before cross-service/provider-manager deduplication. This is source discovery, not account/player verification. AIOStreams has only isolated protocol tests, not a live owner-instance test.

Inspected/delivered AetherMedia-0.3.6-unsigned.ipa:20201922 bytes, SHA25666b1fbaf632902514adf04835e61ddec22de1bf872d0b1f46bf8970f4d92b246. Bundle com.kellen.aethermedia, devicearm64/iOS17+, embedded VLCKit SHA256456334664f2ed1964d563747d2c868169c2a6bf4fbb2e28ed1dfaba2e8bb34e9 and LGPL notices verified. Unsigned/no embedded profile; SideStore re-signs it. Public build-source snapshot99files and final report snapshot101files scanned with zero credential findings. IPA and sanitized source report identities are in AetherMedia/verification/RESULTS.json. Source code is unchanged after the passed build; this checkpoint only updates documentation/reports.

Home → Red Light opens a dedicated Movies/TV browser using the native source-services provider. Settings → Red Light Settings configures instances/toggles and optional AIOStreams Search API credentials, stored only in Keychain. The old single APIBay adapter is gone. Full Kodi Python/Coco/Gears add-on parity remains unimplemented; do not claim an actual Kodi runtime or complete Diggz/Red Light menus. Nyaa/AnimeTosho run only for MediaItems explicitly classified as anime; the current Cinemeta catalogue normally labels series as TV. The main practical movie/TV workflow uses the seven general source services. Exact episode pack selection preserves cloud files/selections and rejects ambiguity. See docs/SOURCE_COVERAGE.md.

The prior0.3.5 history and account-test observations follow.

## Current work

The owner authorized publishing only AetherMedia in a separate public repository. The owner created `Kbryce0902/aethermedia-ios`, default branch `main`. Its public visibility and write access have been verified. App, resources, tests, fixtures, build scripts and reviewed workflows are included. Other projects, old repository history, historical reports, local data and private logs are excluded.

Publication is complete. Source commit `7eaffd7c30fc52ed070b2b35da508440c494aee1` contains87 reviewed app-only files and has only the new repository's initial README commit as its parent. Public source/test blob hashes and paths were verified. No private ancestor commits or other project files were transferred.

The public Mac build passed: https://github.com/Kbryce0902/aethermedia-ios/actions/runs/40234556260, job121293224954, source7eaffd7c30fc52ed070b2b35da508440c494aee1. Actual results:87 core tests,100 active iOS tests plus2 explicit live skips (102 total), zero failures;82 packaging checks; real MKV/AAC and MKV/DTS video-output/time tests; arm64 device archive. Toolchain: Xcode16.4 / Swift6.1.2.

Inspected AetherMedia-0.3.5-unsigned.ipa:20112346 bytes, SHA256049b90c83b4f0c772a7b73453551c15bccfd9260a24db75b39e51a44543a7632. Bundle com.kellen.aethermedia, version0.3.5/build8, iOS17+, devicearm64. Embedded VLCKit device binary and LGPL notices verified. Unsigned/no embedded profile; SideStore signs it. Device IPA artifact12614558069; artifact ZIP SHA2565d0def3670f280d93addd04e5c61bdde9c31f6c7931a7712cd3670d768a11c75. See AetherMedia/verification/RESULTS.json and cloud-device-ipa-0.3.5.json.

The authorized live run is https://github.com/Kbryce0902/aethermedia-ios/actions/runs/40235605030, job121296396243, source8b911b989c07bc9721aab86609e91bab26a45a21 (same Swift sources as the passed ordinary build). The isolated iPhone build and actual app-client device-code request passed. The run then ended after its device-code deadline without receiving authorization. The sanitized report records approval_not_completed_in_time,163 pending device-credential polls, and no token exchange, profile/cloud requests, torrent mutations or playback. Cleanup succeeded. Report artifact12615417606, ZIP SHA2561b0a57a3e33890a1ddfb61d1d06f9e92381c92c83511c8185caa709fbb9b5785; exact report AetherMedia/verification/live-real-debrid-40235605030.json. This attempt establishes no new playback result. The previous display code is expired. Do not start another grant until the owner is ready to approve a fresh normal code.

## 0.3.5 behavior and validation

The real account test observed public addMagnet201 followed by first-info404/code7. Delayed visibility is a hypothesis to test, not a proven server cause. `getNewTorrentInfo` now retries the same newly created ID at most six times (also capped by preparation attempts), only for exact HTTP404/service7. It preserves cancellation and account checks, never submits a second magnet, and keeps hash/file validation and existing cloud selections intact. Persistent404 and other refusals retain typed errors.

Five new regression cases cover startup recovery, bounded persistent404, ordinary stale detail behavior, other refusals and malformed identity. Actual passed test totals are87 core and100 active iOS, with2 opt-in live skips. Source inventory is 43 app Swift files and 15 test Swift files.

The earlier compiled app's empty204 cloud-list repair and actual MKV/AAC and MKV/DTS decoding tests passed. Live OAuth, Premium profile, empty204 cloud handling and public torrent creation were verified, but network playback was not reached. An independent HTTP451/code35 source refusal is not solved by retries.

## Build and live-test sequence

1. Publish this reviewed snapshot with fresh history, confirm public visibility and no unrelated files or ancestors.
2. Run the ordinary build on the standard `macos-15` runner. The workflow refuses private-repository or differently named repository runs. Inspect tests, device archive, IPA bundle/version/arm64 platform, embedded VLCKit and notices.
3. Only after the build passes, explicitly request the opt-in live run by changing `AetherMedia/verification/LIVE_TEST_REQUEST.json` or using the manual workflow. Obtain a fresh normal display code and await owner authorization. Prior codes cannot be reused.
4. Use the real HTTP client; preserve existing cloud files/selections. Only delete the public test entry created by this run and disable its temporary access token. Keep raw logs, grants and signed URLs out of public output.
5. Record actual results here, and deliver the inspected device IPA for SideStore.

No billing/payment/spending setting is changed by this repository. If an account restriction still blocks public jobs, report the actual annotation and stop retrying. Do not add paid runners or increase a budget.


## Source coverage review

The owner reports mostly Cinemeta & Torrentio sources and asks for Red Light magnets. Current0.3.5 Red Light Native is a single APIBay HTTP adapter, not the Kodi Red Light runtime/provider ecosystem. Seren Native is limited to YTS/EZTV. The combined Cinemeta & Torrentio provider gets catalog/search metadata from Cinemeta and source results from Torrentio. ProviderManager queries all enabled source providers concurrently and retains provider IDs during deduplication; it does not intentionally replace native results with Torrentio.

Strict title, year/IMDb and exact-episode checks plus excluded season packs can reduce native coverage. This is a verified implementation limitation; specific lookup failure needs the exact requested title/episode and the phone's provider warning. A public-fixture APIBay query from the authorized Windows desktop returned200 valid JSON with12 records; that does not establish phone connectivity or another title's coverage. No Real-Debrid credential was used. See AetherMedia/docs/SOURCE_COVERAGE.md. No provider code or new build was changed during this review.


## Active 0.3.6 Red Light integration

The owner explicitly wants Red Light access comparable to Kodi Diggz, not manual magnets. Inspected official Red Light 2.9.1 package (SHA2563556c1c7896f2940ee673a89fbf4f38cea8a598e7322dcc46ef55bf06095db1f). Added native HTTP source services: Comet, MediaFusion, Zilean, Torz, Torrentio, PirateBay, Torrent Downloads RSS, AnimeTosho and Nyaa; optional AIOStreams Search API with Keychain configuration. Dedicated Home → Red Light movie/TV browser uses only that source provider. Ordinary discovery retains all providers and reports backend counts/failures. Added unique requested-episode selection from packs; existing cloud selections remain protected. See docs/SOURCE_COVERAGE.md for exact boundaries. This does not implement Kodi Python/Coco/Gears, skins or full add-on menus; do not claim full parity.

Version0.3.6/build9 is prepared for a public standard-Mac build, with isolated regressions and a separate real-network Swift public-source check using Blender's CC film. Initial protocol preflight returned candidates from six services and empty Zilean. No new RD authorization, account mutation or paid service was used. New compilation/test/device archive results are pending. The delivered0.3.5IPA remains the last verified release until0.3.6passes and is inspected. No new live-account authorization run is requested by this commit.


## 0.3.6 completion

The build source2be86e7d8c53ac1caae9048dc366d655bcdead9d and run40242234176 passed. Initial run40242101634 stopped on a test fixture name colliding with NSObject.hash; only the fixture name changed for the successful run. Both real MKV decoder tests passed. Exact sanitized source report: verification/redlight-public-source-40242234176.json. Device report: verification/cloud-device-ipa-0.3.6.json. The inspected0.3.6IPA was saved and linked to the owner. No new RD device code was requested; the last account authorization expired. No billing settings, private repository visibility or unrelated projects were changed.
