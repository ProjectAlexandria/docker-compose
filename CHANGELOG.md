# Changelog

All notable changes to this project are documented here.
Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Changed
- Traefik v2.6 to v3.8.3, Postgres 14.0 to 14.25, Grafana `main` to 13.4.1, openssh-server pinned to 10.3_p1-r2-ls249; all versions set in `.env` (FAB-215).
- Postgres port published on 127.0.0.1 by default; password variables are required (FAB-215).
- `.env` renamed to `.env.example` (`.env` is git-ignored); `filesystem-initiator` mount uses `PROJECTS_PATH` instead of a hard-coded Windows path (FAB-215).

### Added
- Helm chart `kubernetes/alexandria/` with kind smoke-test CI, run guide (`kubernetes/README.md`) and decision log (`kubernetes/DECISIONS.md`); runs side by side with compose (FAB-226).
- README with purpose, topic, configuration, build/run and tests (FAB-216).
