# Contributing

Issues in French or English are welcome. This repository is public: never post IP addresses, serial numbers, keys, tokens or a location.

## How work is tracked

- **Issues** hold the work; an `epic` issue lists the steps of a larger theme.
- **Milestones** follow the themes of the [roadmap](ROADMAP.md).
- **Labels** give the area (`mac`, `iphone`, `collecteur`, `calculs`, `soleil`, `ci`) and the priority (`P0` to `P2`).

## Making a change

1. Branch from `main` (`feat/…`, `fix/…`, `chore/…`). Nothing is pushed directly to `main`.
2. Build and test: see [Build from source](README.md#build-from-source).
3. Use [Conventional Commits](https://www.conventionalcommits.org), in English.
4. Open a pull request with `Closes #<issue>`: merging it closes the issue.
5. CI must be green. Pull requests are squash-merged.

CI runs the collector tests, the Mac build and tests, and the iPhone tests. Its runner lacks the iOS 27.1 SDK, so code using the iPhone Duo APIs must also be built locally with Xcode 27.1. Signing, notarization and TestFlight uploads run locally, never in CI.
