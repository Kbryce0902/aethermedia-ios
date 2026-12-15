# Install Aether 0.4.0 on iPhone

The unsigned arm64 package requires iOS 17 or later. The source archive is for development.

1. Download the unsigned IPA. If downloading the GitHub Actions artifact named AetherMedia-iPhone, unzip its outer ZIP once.
2. Import the IPA into Monolith or PersonalSigner. Keep the same signing account, bundle mapping and installation container when updating. Install over the existing copy. Deleting it first may erase history. Switching from a standalone install to a hosted container may start with separate data.
3. Open Profile and check Real-Debrid. If necessary, connect through the device page shown in the app.
4. Choose a title and tap Play. To change a video manually, open the player options and choose Change Source.

Aether includes its own VideoLAN framework. The installer needs to preserve and sign the embedded framework. A container host must also support loading embedded frameworks. No home server is required for playback. A physical installation using these signers is a separate check from the unsigned device archive.

For troubleshooting, use Profile → Advanced → Playback Diagnostics. Do not post account credentials, private provider URLs or signed video links.
