# ADR 0001 — V0.1 core baseline

Status: provisional, 2026-12-06. Swift 6 SwiftPM, iOS 17 and macOS 14 deployment declarations; Apple SDK compatibility not yet tested. Linux Swift 6.2.1 executed the core tests. The iPhone application target is intentionally deferred to the UI stage.

Use Foundation XMLParser and system zlib, with a small original, bounded ZIP32/OCF adapter. This delegates DEFLATE and CRC rather than implementing compression algorithms. ZIPFoundation, EPUBKit, SwiftSoup and Readium remain candidates. Network/DNS was unavailable in the development runtime, so remote SPM packages could not be fetched or experimentally compared. Do not claim those libraries were integrated or rejected after a benchmark. Before production choose between a verified mature ZIP dependency and this adapter based on format coverage, security and streaming performance.

Baseline uses in-memory source and resources (128 MiB container/decoded aggregate, 32 MiB individual entry, 10,000 ZIP entries). STORE output, STORE/DEFLATE input, XML UTF-8 only, DTD/encryption/remote manifest resources rejected. No full XHTML/link validator, ZIP64, fixed layout handling or production memory guarantee. No third-party source copied, no new project license selected.

Next: strengthen container validation and stream storage; decide library versions with a network-enabled Apple environment. Preserve the API boundary and tests when replacing internals.
