# AetherMedia for iPhone

A standalone iOS 17+ media app with a touch interface, Real-Debrid device authorization, metadata/source providers, and bundled extended video playback.

This repository contains only AetherMedia. It starts with a fresh source snapshot and does not include other projects, previous repository history, account data, or old workflow logs.

Version 0.4.2 (build 13) restores the 0.3.7 cloud resolver and removes cached refusals. [Build and simulator verification](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49500342249) passed. See the [changelog](CHANGELOG.md) and [results](AetherMedia/verification/RESULTS.json).

Version 0.4.1 (build 12) prioritizes downloaded cloud matches and explains service refusals during automatic and manual playback. The [device build and seven simulator UI tests](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49451942178) passed with controlled Real-Debrid responses. See [results](AetherMedia/verification/RESULTS.json).

Version 0.4.0 (build 11) adds automatic playback and failover, native tab navigation, personalized browsing, new open-film providers, track and quality preferences, and next-episode autoplay. See the [changelog](CHANGELOG.md) for provider coverage and the selection policy.

The [0.4.0 device build and simulator tests](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49446773211) and [isolated live account check](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/49444128102) passed. Physical installation and hardware playback checks remain open.

See [app instructions](AetherMedia/README.md), [installation](AetherMedia/INSTALL_IPHONE.md), [current handoff](HANDOFF.md), and [publication review](PUBLICATION_REVIEW.md).

The build workflow uses a standard `macos-26` runner and runs only while this repository is public. It produces an unsigned device IPA for a compatible sideloading tool to sign. No Apple signing credentials are required by the hosted workflow. GitHub documents standard public-repository runner compute as free; account restrictions and service availability can still prevent jobs from starting.

The opt-in live test needs normal owner device authorization each time. Its raw logs, private pending grant, access/refresh tokens, signed playback URLs, and account response values are not published. Only an encrypted authorization card and a sanitized result are uploaded.

Third-party components retain their own licenses. See [ThirdPartyNotices.txt](AetherMedia/Resources/ThirdPartyNotices.txt).
