# AetherMedia for iPhone

A standalone iOS 17+ media app with a touch interface, Real-Debrid device authorization, metadata/source providers, and bundled extended video playback.

This repository contains only AetherMedia. It starts with a fresh source snapshot and does not include other projects, previous repository history, account data, or old workflow logs.

**Version 0.4.5 (build 16)** checks for matching cloud videos and skips duplicate listings when Real-Debrid declines a file. Use **Play** for automatic selection. In **Choose Stream**, use **Try remaining streams** after a failed selection or **Play from Files** for a local copy. Red Light keeps its own source list.

[Changelog](CHANGELOG.md) · [Test results](AetherMedia/verification/RESULTS.json)

See [app instructions](AetherMedia/README.md), [installation](AetherMedia/INSTALL_IPHONE.md), [current handoff](HANDOFF.md), and [publication review](PUBLICATION_REVIEW.md).

The build workflow uses a standard `macos-26` runner and runs only while this repository is public. It produces an unsigned device IPA for a compatible sideloading tool to sign. No Apple signing credentials are required by the hosted workflow. GitHub documents standard public-repository runner compute as free; account restrictions and service availability can still prevent jobs from starting.

The opt-in live test needs normal owner device authorization each time. Its raw logs, private pending grant, access/refresh tokens, signed playback URLs, and account response values are not published. Only an encrypted authorization card and a sanitized result are uploaded.

Third-party components retain their own licenses. See [ThirdPartyNotices.txt](AetherMedia/Resources/ThirdPartyNotices.txt).
