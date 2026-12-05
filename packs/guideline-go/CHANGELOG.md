# Changelog

All notable changes to the `guideline-go` pack are recorded here. The
format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and
the pack follows [Semantic Versioning](https://semver.org/spec/v2.0.0/): the
version moves if and only if the pack's shipped content changed. Each release
is tagged `packs-guideline-go-v<version>`.

## [1.0.0] - 2026-12-05

Baseline. Nine rule references behind a `gofmt` + `go vet` + pinned
`golangci-lint v2.15.0` + `go test -race` gate, with a `go 1.27` floor for
generic methods.

[1.0.0]: https://github.com/airsstack/agentstacks/tree/packs-guideline-go-v1.0.0
