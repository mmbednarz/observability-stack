# Changelog

Format: one section per version – **Changes** and **Requires action** (manual steps when upgrading from the previous version). Numbering follows [SemVer](https://semver.org/): major = a change that requires manual migration, minor = new features, patch = fixes.

## [0.13.0] – 2026-12-02

### Changes

- **HTTPS access to Grafana** (`-EnableHttps`, optional): Caddy reverse proxy as the `obs-caddy` service, Grafana stays on `127.0.0.1:3000`. Certificates without manual handling: Caddy local CA (default; the root certificate `config\caddy\caddy-root-ca.crt` is trusted on the stack machine and must be distributed to client machines), own PEM files (`-HttpsMode certificate`) or Let's Encrypt for public names (`-HttpsMode acme`). Port: 443 or the first free one of 8443, 9443, … (`-HttpsPort`), firewall rule `Observability - HTTPS`. Grafana `root_url` = the HTTPS address (links in alerts). All settings are kept between runs; `-EnableHttps:$false` removes the service and the rule (the local CA is kept).
- **MCP server for Grafana** (`-EnableMcp`, optional): AI clients (e.g. Claude Code) query metrics, logs, traces, dashboards and alerts read-only through `mcp-grafana` (service `obs-mcp-grafana`, `127.0.0.1:3001`); with `-EnableHttps` remotely at `<HTTPS address>/mcp`. Each client authenticates with the token of a Grafana service account with the Viewer role (`X-Grafana-Service-Account-Token` header); the installer creates the account `mcp-reader` with a token in `secrets\grafana-mcp-token.txt`. SQL tools for SQL data sources only with `-McpSql`. The smoke test checks the MCP server locally and through HTTPS. Client setup (trusting the root certificate, tokens, Claude Code / Desktop): new documentation page *HTTPS and AI clients (MCP)*.

- **Installer**: a failed service stop is retried (up to 3 attempts, waiting for the automatic restart by the service recovery action). WinSW 2.12 occasionally reports a failed stop although the process exited, which aborted an upgrade. Applies to the stack and agent installers.
- **Smoke test**: a missing agent test log (sent once at agent installation) is no longer an error while the agent metrics are fresh.

### Requires action

- None – HTTPS and the MCP server are disabled by default. When enabling it on a machine where Grafana was available remotely with `-GrafanaListenAll`, consider `-GrafanaListenAll:$false` (plain HTTP on port 3000 stays open otherwise).

## [0.12.1] – 2026-11-27

### Changes

- *WEBCON – Performance* (*Where the time goes* tables: paths, business rules, data sources, actions, form loading, form JS model build, slow SQL queries) and *WEBCON – Operations* (*Data sources by total time*): the approximate **p95** column is replaced by exact **Average** (Total time / Calls) and **Max**. Tempo calculated p95 from buckets that are powers of 2 and returned the upper bucket bound – e.g. p95 = 8.59 s for a path whose slowest transition took 6.3 s.
- Clicking an ID in these tables offers **Show spans slower than average** and **Show all spans** (a list of spans with their own duration instead of a list of traces).
- *WEBCON – Performance*: the rows *Where the time goes*, *SQL from the WEBCON perspective*, *WEBCON WorkFlow Service*, *.NET runtime* and *Logs* can be collapsed again – their panels were not assigned to the rows and were always displayed.
- *WEBCON – Performance*, *Where the time goes* row: new layout – tables with names (spans, data source types, actions, form steps) take the full width, *Paths* and *Business rules* side by side; ID and number columns have fixed widths, so all columns are visible without horizontal scrolling (previously three narrow tables per line).
- All dashboards: tables no longer need horizontal scrolling – the minimum column width is reduced (Grafana's default of 150 px per column made e.g. *Actions – top 10* and *Paths – top 10* in *WEBCON – Operations* wider than the screen), ID and number columns have fixed widths. *WEBCON – Performance*: *Routes by total time*, *Slow SQL queries* and *Slow queries by operation* take the full width. *Slow SQL queries* (*WEBCON – Performance*, *SQL Server – WEBCON*): narrower trace / span columns, technical columns hidden, more space for the query text.
- Charts in narrow panels (three in a line) show the legend as a list of series names instead of a table with mean / max / last – the table did not fit and needed horizontal scrolling; the values are in the tooltip. Wider charts keep the table legend.

### Requires action

- None – the installer updates the dashboards.

## [0.12.0] – 2026-11-26

### Changes

- **The installer keeps all settings of the stack between runs**: an upgrade with `-NonInteractive` alone (or a change of one parameter) no longer resets `-GrafanaListenAll`, `-OtlpListenAll`, retention (`-RetentionMetricsDays`, `-RetentionTracesDays`, `-RetentionLogsDays`), `-SqlSpanThresholdSeconds`, `-AlloyMemoryLimit`, `-EnvironmentName`, `-ServiceLogPath` and `-SkipCommunityDashboards` to the defaults. Previously e.g. Grafana silently became available only locally, and a shorter default retention deleted older metrics. Rule: explicit parameter > previous value > default; the installer lists the values it took over. A switch is disabled with `-Name:$false` (e.g. `-GrafanaListenAll:$false`).
- The firewall rules `Observability - Grafana` / `Observability - OTLP` are removed when the switch is disabled (previously they stayed open).
- Portal user counters: the *Users (7 days)* panels are removed – WEBCON counts users in the memory of the Portal process, so with IIS application pool recycling (e.g. nightly) the 7-day value was always equal to the value since the Portal start. One counter remains: **Users since Portal start** (with nightly recycling = users of the current day). *WEBCON – Operations*: the tile showed the largest daily value from the time range instead of the current one – fixed.

### Requires action

- None – on the upgrade from 0.11.0 or older the installer reads the values that were not saved (network access, metrics and logs retention, Alloy memory limit) from the current configuration. Check the `Kept from the previous installation` line in the installer output.

## [0.11.0] – 2026-11-24

### Changes

- **Tempo 3.1.1** (previously 2.10.7): the upgrade fixes the repeatedly corrupted Tempo block index on Windows (TraceQL panels: `reading parquet file metadata: missing required field`; a Tempo 2.x bug – grafana/tempo#5588) and the growing Tempo memory use. Traces and TraceQL metrics from before the upgrade remain available. The installer migrates automatically: it writes the last traces to storage, removes the Tempo 2.x working directories (`data\tempo\wal`, `data\tempo\generator\traces`) and starts Tempo 3 (live-store).
- Fix: “trace not found” after clicking an exemplar (e.g. *Portal response time*) or a trace link for a trace older than ~1 h – the Tempo data source no longer limits a trace-by-ID lookup to the Explore time range (`traceQuery.timeShiftEnabled: false`).
- Alert O4 (*Tempo – query errors*) counts only errors returned to Grafana (`api_*` routes) – internal sub-requests are retried by Tempo and the user gets a correct response.
- Smoke test: checks the running Tempo version and warns about Tempo working directories outside the data directory (`C:\var\tempo`).
- *WEBCON – Operations*, external API panels and alert W9: calls to Solr (port `8983`) and to the WEBCON host by IP address (resolved by the installer) are excluded as internal WEBCON communication – previously Solr called by IP (e.g. `10.0.0.5:8983`) appeared as an external API.
- Alert S3 (*SQL memory pressure*): `for` 15 → 30 min – short Page Life Expectancy drops during nightly SQL maintenance no longer raise the alert.

### Requires action

- None – the installer updates Tempo, the dashboard and the rules. Remote mode: the agents do not need to be updated.
- As with every upgrade, repeat the switches that are not saved (`-GrafanaListenAll`, `-OtlpListenAll`, retention, see *Upgrade*) – otherwise e.g. Grafana becomes available only locally.
- **No way back below 0.11.0** without deleting the trace data – Tempo 2.10 cannot read Tempo 3 blocks (see *Upgrade*). Copy `data\tempo` before the upgrade if you may need to return.

## [0.10.0] – 2026-11-23

### Changes

- Documentation published as a website: <https://mmbednarz.github.io/observability-stack/> – navigation, search, one copy per release (version selector; `latest` = newest release). The `.md` files stay in `docs/` of the package for offline reading.
- *Documentation* links in the dashboards and on the Start dashboard open the website pages of the installed version.

### Requires action

- None – the dashboard links are updated by the installer.

## [0.9.1] – 2026-11-22

### Changes

- User interface and documentation in English: script messages and help, comments, dashboards, alert rules, README, CHANGELOG, documentation. Documentation moved to `docs/installation/` and `docs/user-guide/` (English file names).
- Alert folders renamed to *Observability stack – alerts* and *WEBCON – alerts* (rule groups: *Stack*, *WEBCON*, *SQL Server and hosts*); the installer removes the old, empty folders. Rule UIDs and conditions are unchanged.
- SQL wait categories (`obs_wait_stats`) and labels in dashboard queries in English (e.g. `role`, `route_group`, `server`, `data_source`).
- `-RemoveFiles` confirmation: type `yes`.
- Fixed the color threshold of the *Deadlocks (range)* tile.
- Portal availability probe: new `-PortalUrl` parameter – the main Portal address (the installer asks, suggesting the address from an IIS binding with a host name). The probe connects locally on the Portal server, verifies the certificate for the host name from this address, and the Portal is shown under this address in panels and alerts. One probe instead of one per IIS binding.
- IIS bindings without a host name (`*`) are no longer replaced with the server name (this caused a false *Portal unavailable* alert when the certificate is issued for a different name) – without `-PortalUrl` the probe is skipped with a warning.
- Fix: with several IIS bindings of the Portal site (e.g. http + https) the probe got one concatenated address.

### Requires action

- Run the installer from the new package (`.\Install-ObservabilityStack.ps1 -NonInteractive`). Old empty alert folders are removed automatically; a folder that still contains alert rules is kept (the installer prints a warning) and is retried on the next run.
- SQL wait category series recorded before the upgrade keep the old (Polish) category names and are not merged with the new ones on the charts; they disappear with the retention period.
- Own scripts or bookmarks that rely on installer / smoke test output, alert folder names or documentation paths must be updated.
- Portal probe: the probe series are now labeled with the Portal address. Series under the previous addresses (from IIS bindings) stop updating; until they leave the dashboard time range, *WEBCON – Availability and backlog* still shows them, with their last state.
- Fixed: the *Errors and warnings* log panel failed with *Invalid regular expression* (the Loki `TraceId (body)` derived field used an inline `(?i)` flag that browsers do not support). Applied on upgrade.
- Servers where the Portal site has only bindings without a host name: run the installer with `-PortalUrl https://<Portal address>`; in remote mode, then run the WEBCON host script from the agent package again (`-SkipWebconConfig` – no WEBCON restart).

## [0.9.0] – 2026-11-19

First release.

### Changes

- Observability stack as Windows services: Grafana Alloy, Prometheus, Grafana Tempo, Grafana Loki, Grafana (versions in `versions.psd1`); idempotent installer, all services on `127.0.0.1` only.
- WEBCON 2026.2+ telemetry (OTLP): metrics, traces, and logs from the Portal and the Service; `scripts\Set-WebconTelemetry.ps1` configures WEBCON. Fixed service names `Portal` / `WebCon.WorkFlow` regardless of `ServiceName` in appsettings.
- Windows host and IIS metrics, SQL Server metrics (dedicated login), short SQL span filter, removal of the `webcon.db.cs` attribute (database connection details) from spans.
- Dashboards: Start, WEBCON – Performance, WEBCON – Operations, WEBCON – Availability and backlog, Windows – Host load, SQL Server – WEBCON.
- Portal availability probe (`/health`, addresses from IIS bindings) and metrics from the WEBCON content database (overdue timeouts, cyclical actions, email queue, sizes of queue and log tables).
- 30 Grafana alert rules (UI only).
- Remote mode: stack on a separate machine + agent bundle for WEBCON and SQL Server hosts (not verified on production hosts).
- Versioned releases: ZIP package, copy of the scripts in `C:\Observability\app` (smoke test, uninstall, parameter changes without the package), protection against downgrade (`-AllowDowngrade`) and against removing unrelated files with `-RemoveFiles`.

### Requires action

- Installations from before releases (repository clone): run the installer from the extracted package (`.\Install-ObservabilityStack.ps1 -NonInteractive`). If the repository is located in `C:\Observability`, the installer asks you to move it.
