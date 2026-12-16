# AetherMedia 0.4.7 · build 18

- Native and VLC-backed Picture-in-Picture using AVKit and VideoLAN's public video output protocols.
- Discover video-capable Google Cast receivers on Wi-Fi, transfer the existing stream at the saved position, and return to local playback if disconnected or failed.
- Native AirPlay route picker and VLC screen-mirroring guidance. Receiver hardware and supported formats determine availability.
- Preserve the existing source, account and watch progress logic.

# AetherMedia 0.4.6 · build 17

- Detect audio-only native playback and retry the same source in VLC at the saved position. Advance to another source if VLC cannot show video. Avoid false progress. Manual Try VLC is available when paused.

# AetherMedia 0.4.5 · build 16

- Skip duplicate listings of a refused file during the current selection. Allow the automatic queue to continue past eight refusals and offer **Try remaining streams** for further choices.
- Prefer an exact downloaded cloud match in regular catalog discovery. Check the title and year or requested episode. Keep Red Light discovery scoped to its own sources.
- Correct false 4K labels from release group names. Add **Play from Files** to the picker.
- Keep the same Real-Debrid client as 0.3.7. The service still controls availability for each file.

# AetherMedia 0.4.4 · build 15

- Play, Resume, featured Play and episode taps now pick a stream. Choose Stream keeps the working manual path available.
- Prefer ready cloud matches and HD MP4/M4V. Skip known archives, previews and duplicate hashes. Consider resolution, audio, video, release quality and seed count.
- Reuse the same 0.4.3 provider result, account resolver, file hints and playback engines. Automatically advance after a source-specific failure or failed startup, up to eight candidates. Keep the same episode and resume position. Stop on account or rate-limit errors.
- Keep explicit file selection when a cloud folder contains multiple videos. No credential or watch-history migration.

# AetherMedia 0.4.3 · build 14

## Restore the 0.3.7 playback flow

- Restored the provider manager, source order, Red Light services, Torrentio, cloud and manual imports, source picker, Real-Debrid client, login, AVPlayer and bundled VideoLAN player code from the source commit used for the 0.3.7 IPA. See the [file comparison](AetherMedia/verification/rollback-0.3.7.json).
- Removed automatic ranking, the four-source retry loop, automatic next-episode playback and the associated quality, language and engine overrides. Existing settings for those features have no effect in this version. The picker waits for a selection. Failed playback offers a return to the list.
- Restored the original search through enabled providers, including cloud files. Added a Cloud filter in the current Search layout. Red Light’s dedicated page still searches only its own services for streams.
- Retained the newer five tabs, rotating artwork, detail layouts, trailers, episode progress, My List, library and appearance controls. Continue Watching still offers the next unwatched episode once a show episode finishes.
- Retained the bundle identifier, local storage and Keychain names. The original Red Light settings reader uses defaults when a newer configuration contains unrecognized services. Check any custom settings before saving. The 0.4-only WebTorrent, Archive and custom provider choices are absent.
- This release restores client behavior. Real-Debrid can still decline a source. The previous screenshots do not establish that both versions selected the same file or followed the same provider route.

# AetherMedia 0.4.2 · build 13

## Cloud playback compatibility

- Restored the 0.3.7 resolver. Each selection checks the current account in pages of 100, up to 2,500 entries. Existing exact selections take precedence over adding a new entry. A first-page preview helps order results but cannot decide that a file is missing. Large accounts may take longer to check.
- Removed the 15-minute refusal cache. Change Source and a new Play action check the current service response. Manual selection preserves separate provider routes, as in 0.3.7. Automatic mode still avoids duplicate attempts within a single playback session.
- Automatic playback counts source-specific code 35 responses for this lookup only. A bare HTTP 451, an account lookup error and a timeout are distinct. Manual failures now record sanitized service details in Profile → Advanced → Playback Diagnostics.
- Kept the 0.4 interface, automatic ranking, refusal and rate-limit handling, watch history, bookmarks, account Keychain and both playback engines. A genuine service refusal ends that file attempt.
- Added regression coverage for changes in cloud state between attempts and for a second-page file missed by a single truncated response. Simulator playback fixtures require page two for both MP4 and MKV.

# AetherMedia 0.4.1 · build 12

## Playback and source selection

- Automatic playback now distinguishes a Real-Debrid content restriction from a timeout, an account limit and a cloud access problem. If only some attempts were blocked, the message makes that distinction. The session still tries up to four independent matches.
- Aether remembers explicit content refusals for 15 minutes in the current provider manager. Refused additions are identified across provider and index variants by torrent hash. A file-level refusal leaves other file IDs and episodes available. A new session with a new manager or an app restart discards this temporary information.
- Change Source moves known blocked results to the bottom, disables them, and keeps the full error and other controls scrollable. When a selection fails, the picker scrolls back to the explanation. A blocked file cannot be made playable by switching players or refreshing credentials.
- “In Cloud” identifies downloaded account matches for returned sources. The file and link still need verification. Matches already in the cloud, confirmed ready files and direct streams take precedence over speculative additions. The normal 400 ms ranking window can extend to 1.2 seconds from search start to include cloud matches. A fresh account inventory is reused for up to ten seconds after checking the account generation.
- Profile → Advanced → Playback Diagnostics shows the failed automatic request stage, HTTP status and Real-Debrid code when provided. Raw response bodies, magnets and credentials are excluded.
- No changes to signing identity, watch history, preferences, Keychain schema, codecs or player engines. Service restrictions remain in force.

# AetherMedia 0.4.0 · build 11

## Watching

- Play and Resume now find a compatible source automatically. The loading screen shows the selected artwork and short progress messages. The player menu includes Change Source. Profile → Advanced restores the full picker as the default.
- The playback session retains position while changing sources. Each session tries at most four distinct automatic choices and allows one fresh link for an eligible failed choice. Identical failed links are excluded. A manual cloud folder never advances into an arbitrary neighboring file.
- Resume uses a fresh stream and the saved episode. Finishing an episode starts a six-second countdown for the next released, unwatched episode, including across seasons. Done exits. Disable Autoplay Next Episode in Profile for manual continuation.
- Native playback retains AVKit controls, speed, track selection, AirPlay and picture-in-picture. VideoLAN adds speed, fit/fill, preferred tracks and controls that hide during playback. Both surfaces have double-tap seeking, screen rotation lock and a way to change sources. Intro and credit actions require explicit episode timing markers.
- A watchdog detects stalls, extended audio without video in the native player, broken links and attempts to resume beyond a replacement's length. Opening a short file no longer silently marks a longer program watched.

## Discovery and selection

- Red Light remains available on its own from Home and participates in automatic playback. New sources include WebTorrent's four open films and Creative Commons or public-domain movies on Internet Archive. An optional HTTPS Stremio-compatible torrent service accepts a private instance or manifest URL. Existing saved service lists are preserved. Enable new sources under Profile → Advanced → Red Light Services if you previously saved custom settings.
- The other Red Light services are Comet, MediaFusion, Zilean, StremThru Torz, Torrentio, PirateBay via APIBay, Torrent Downloads, AnimeTosho, Nyaa and optional AIOStreams. Anime-only backends require an anime title. The public search check reports live availability separately from parser support.
- Cinemeta supplies titles and metadata. Aether also retains the built-in Torrentio adapter, Real-Debrid Cloud and manual magnet import. No Kodi process or home computer is required.
- Playback queries enabled providers concurrently. Red Light emits each backend independently. The automatic path avoids a duplicate default Torrentio search, gives competing results 400 ms after the first eligible match and ends discovery after eight seconds. Two failed searches temporarily cool a service. An empty result alone is healthy.
- Reject misleading titles, conflicting years, wrong episodes, ambiguous packs, unsupported archives, samples, trailer labels, common low-quality release markers and incompatible dubs. Verify the selected filename again after resolution. Checks depend on available metadata. A mislabeled or damaged video may only be detected by the decoder.
- Rank by known file readiness, matching downloaded account hashes, direct playback, target resolution, release quality, estimated bitrate from size and runtime, recent measured native throughput, network constraints, codec and device support, audio, language and subtitle hints, response latency and seeds. A downloaded hash is only a hint. Real-Debrid must confirm the requested file and link. Unknown cache status stays unknown.
- Auto balances quality against recent throughput and network cost. Maximum Quality increases the weight of fidelity. 4K, Full HD and HD target 2160p, 1080p and 720p. Data Saver favors smaller files and lower bitrates. All allow fallback. Bandwidth estimates and release labels cannot guarantee playback speed, HDR or subtitles.
- The resolver has a seven-second automatic attempt budget and stops on account or rate-limit errors. New matches can add entries to the connected account. Pending downloads stay in the cloud. Aether preserves existing selections and does not delete failed candidates.

## Browsing and storage

- Home, Movies, TV Shows, Search and My Library use native tabs. Home adds a rotating spotlight, horizontal shelves, My List, Continue Watching, genre rows and local recommendations. Trending interleaves popular movie and series feeds. Recently Added uses first appearance on this device. Recommendations need available genres and library history.
- Detail pages present artwork, logos, ratings, runtime, cast, crew, synopsis, trailers and similar titles where available. Trailers open in an in-app web player. Episodes include thumbnails, progress, watched state and summaries. Missing metadata is omitted.
- Public artwork is downsampled and cached separately from account requests. Public catalog and detail records have a bounded memory cache. Search tolerates a single unavailable catalog. Current featured details are prefetched. Standard search no longer lists private cloud files. Search those in My Library → Cloud.
- Profile groups quality, language, appearance, cellular use, history and account access. Advanced contains service settings, ranking, file-size preferences, codec and player controls, cache clearing and in-memory diagnostics.
- Same bundle ID, local stores, provider keys and Keychain service as 0.3.7. New persistent fields on saved items and episodes are optional. Existing data can only be retained when the installer preserves the application container and Keychain access group.

See [HANDOFF.md](HANDOFF.md) for verification, known limitations and build references.
