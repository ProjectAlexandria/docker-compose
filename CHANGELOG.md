# Changelog

All notable changes to this project are documented here.
Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Changed
- Traefik v2.6 to v3.8.3, Postgres 14.0 to 14.25, Grafana `main` to 13.4.1, SFTP image replaced (see below); all versions set in `.env` (FAB-215).
- Postgres port published on 127.0.0.1 by default; password variables are required (FAB-215).
- `.env` renamed to `.env.example` (`.env` is git-ignored); `filesystem-initiator` mount uses `PROJECTS_PATH` instead of a hard-coded Windows path (FAB-215).

### Security
- SFTP now runs SFTPGo v2.7.1 as non-root (uid 10001), key authentication only, in compose and Helm. `SFTP_PASSWORD` is replaced by `SFTP_PUBLIC_KEY`; the chart takes `sftp.authorizedKeys`. The SFTP port in compose is now 2222 inside the container (FAB-242).

### Added
- Helm chart `kubernetes/alexandria/` with kind smoke-test CI, run guide (`kubernetes/README.md`) and decision log (`kubernetes/DECISIONS.md`); runs side by side with compose (FAB-226).
- README with purpose, topic, configuration, build/run and tests (FAB-216).
