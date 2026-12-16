# Install Aether 0.4.7 on iPhone

The unsigned arm64 package requires iOS 17 or later. The source archive is for development.

1. Download the unsigned IPA. If downloading the GitHub Actions artifact named AetherMedia-iPhone, unzip its outer ZIP once.
2. Import the IPA into Monolith or PersonalSigner. Keep the same signing account, bundle mapping and installation container when updating. Install over the existing copy. Deleting it first may erase history. Switching from a standalone install to a hosted container may start with separate data.
3. Open Profile and check Real-Debrid. If necessary, connect through the device page shown in the app.
4. Open a title and tap **Play** or **Resume**. Tapping an episode or the featured **Play** button also starts automatic selection. Tap **Choose Stream** for manual control, including while Aether is searching. To use only Red Light, enter through **Red Light** on Home.
5. To find existing cloud files, sign in and use **Search → Cloud** after entering a title, or open **My Library → Cloud**. Your account and provider settings are behind the profile icon.

Aether includes its own VideoLAN framework. The installer needs to preserve and sign the embedded framework. A container host must also support loading embedded frameworks. No home server is required for playback. A physical installation using these signers is a separate check from the unsigned device archive.

## When a video fails to start

Aether checks one source at a time. Each batch stops after 16 candidates or eight attempts that did not receive a file refusal. Only source-specific failures and failed player startups advance to the next candidate. An account, usage-limit or network error stops the sequence. A source that is still preparing can take a minute or more. Real-Debrid may keep added entries in your cloud. You can stop with **Close**. If a cloud folder has several videos, choose the one you want.

If the picker reports an error, expand **Details**. Note the operation, HTTP status and service code. Never share tokens, personal links or account details. If a player reports a failure, use **Choose Another Source** to return to the picker.

An HTTP 451 with Real-Debrid code 35 at “Adding the source” means Real-Debrid refused that file before issuing a playback URL. Aether skips duplicate listings of that file in this picker. Tap **Try remaining streams** if offered, or use **Play from Files** for your own video. Use media you are authorized to play. A search result alone does not establish that a file is playable.

When comparing versions, use the same account, title, episode, provider and authorized file. Note whether the working result came from Search → Cloud, My Library, Red Light or the combined picker. Those paths can list different files for the same title.

## Picture in picture and TV playback

- Native AVKit video retains its system PiP and AirPlay buttons. The Cast button in Aether opens a video receiver picker for Chromecast and Google TV. The native AirPlay output picker is also available there.
- VLC-backed video (including MKV) has a PiP button in its timeline controls when the system and drawable report support. Tap it before leaving the app. Close PiP before casting.
- To cast, keep the video playing, tap the Cast to TV icon, grant Local Network access, and select a video-capable Chromecast or Google TV device on the same Wi-Fi. VideoLAN can remux/transcode for compatible receivers, without another source lookup. The phone must remain connected to the receiver. A receiver that cannot accept the video returns playback locally. Stop casting from the same output menu.
- Apple TV and AirPlay-capable televisions can play native AVPlayer streams through AirPlay. VLC-only formats may use Control Center > Screen Mirroring instead of direct video AirPlay. Hardware/codec compatibility, local network connectivity, background casting and PiP eligibility are not universal.

