# AetherMedia for iPhone

A standalone iOS 17+ media app with a touch interface, Real-Debrid device authorization, metadata/source providers, and bundled extended video playback.

This repository contains only AetherMedia. It starts with a fresh source snapshot and does not include other projects, previous repository history, account data, or old workflow logs.

Version 0.3.7 (build 10) removes Seren, keeps the Red Light source workflow, and adds durable resume and next-up history. VideoLAN starts once its surface is attached, supports seeking and resuming, and lets users return to the source picker after playback failure. The [hosted build](https://github.com/Kbryce0902/aethermedia-ios/actions/runs/44989628569) passed the core, iPhone simulator and real public discovery tests. The device IPA passed inspection. See [HANDOFF.md](HANDOFF.md) for live account and physical iPhone verification status.

See [app instructions](AetherMedia/README.md), [installation](AetherMedia/INSTALL_IPHONE.md), [current handoff](HANDOFF.md), and [publication review](PUBLICATION_REVIEW.md).

The build workflow uses a standard `macos-15` runner and runs only while this repository is public. It produces an unsigned device IPA for SideStore to sign. No Apple signing credentials are required by the hosted workflow. GitHub documents standard public-repository runner compute as free; account restrictions and service availability can still prevent jobs from starting.

The opt-in live test needs normal owner device authorization each time. Its raw logs, private pending grant, access/refresh tokens, signed playback URLs, and account response values are not published. Only a short-lived authorization display card and a sanitized result are uploaded.

Third-party components retain their own licenses. See [ThirdPartyNotices.txt](AetherMedia/Resources/ThirdPartyNotices.txt).
