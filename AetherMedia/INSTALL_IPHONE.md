# Install Aether 0.4.2 on iPhone

The unsigned arm64 package requires iOS 17 or later. The source archive is for development.

1. Download the unsigned IPA. If downloading the GitHub Actions artifact named AetherMedia-iPhone, unzip its outer ZIP once.
2. Import the IPA into Monolith or PersonalSigner. Keep the same signing account, bundle mapping and installation container when updating. Install over the existing copy. Deleting it first may erase history. Switching from a standalone install to a hosted container may start with separate data.
3. Open Profile and check Real-Debrid. If necessary, connect through the device page shown in the app.
4. Choose a title and tap Play. To change a video manually, open the player options and choose Change Source.

Aether includes its own VideoLAN framework. The installer needs to preserve and sign the embedded framework. A container host must also support loading embedded frameworks. No home server is required for playback. A physical installation using these signers is a separate check from the unsigned device archive.

For troubleshooting, use Profile → Advanced → Playback Diagnostics. Do not post account credentials, private provider URLs or signed video links.


## When a video fails to start

In 0.4.2 the Recent Cloud filter shows matches from the first 100 account entries and explicitly ready sources. Leave All selected to include older sources. The app checks up to 25 pages for an exact match when resolving a selection. You can use Change Source to make a fresh manual selection after automatic playback stops.

An HTTP 451 with Real-Debrid code 35 at “Adding the source” means Real-Debrid refused that file before issuing a playback URL. Signing in again or changing video engines cannot change that decision. Use an authorized copy or a licensed viewing service. A list of search results alone does not establish that any are playable.

For a different failure, reproduce it and open Profile → Advanced → Playback Diagnostics before closing Aether. The operation, HTTP status and service code are enough to start an investigation. If the picker shows an error, expand Details. Keep tokens, private links and account details out of public issues.
