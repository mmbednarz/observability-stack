# AI analysis guide (Grafana MCP)

How an AI assistant connected to the stack through the MCP server for Grafana should look for WEBCON performance data. The same text is in the Grafana dashboard **WEBCON – AI analysis guide** (uid `webcon-ai-guide`) – an AI client reads it with the MCP tool `get_dashboard_by_uid`. Setup of the client: [HTTPS and AI clients](../installation/09-https-and-ai-clients.md).

Start every analysis here: pick the data source from the map, use a recipe, check the pitfalls before drawing a conclusion.

## Data sources

| uid | Type | Contents |
|---|---|---|
| `prometheus` | Prometheus | metrics: HTTP requests of the Portal (`http_server_request_duration_seconds`, `job="Portal"`, label `http_route`), spanmetrics from traces (`traces_spanmetrics_*`), SQL Server (`mssql_*`), Windows hosts (`windows_*`), Portal probe (`probe_success`), WEBCON database backlog (`webcon_db_*`), stack health (`up`) |
| `tempo` | Tempo | traces of the Portal (`resource.service.name = "Portal"`) and the WEBCON Service (`"WebCon.WorkFlow"`) |
| `loki` | Loki | logs of the Portal and the Service (OTLP, Serilog): only **Error** and **Warning** |
| `webcon-sql-<environment>` | SQL Server | one per environment (name *WEBCON SQL – <environment>*): content database for dashboards – active tasks, names of paths, steps, workflows, processes |
| `webcon-mcp-sql-<environment>` | SQL Server | optional (`-McpConfigSql`), one per environment (name *WEBCON MCP SQL – <environment>*): names of applications, processes, steps, paths, actions, rules, data sources and the logs of the configuration database |

## Environments

One stack can collect data from several WEBCON environments (e.g. TEST and PROD). Every signal carries the environment name: Prometheus label `environment`, Loki stream label `environment`, Tempo resource attribute `resource.environment`. List the environments with `label_values(up, environment)` (MCP `list_prometheus_label_values`, label `environment`) and **filter every query by one environment** – ids of rules, paths and actions are not unique across environments, and sums or percentiles over several environments mix unrelated systems:

```
sum by (span_name) (rate(traces_spanmetrics_calls_total{environment="PROD", service="Portal"}[1h]))
{environment="PROD", service_name="Portal"} | detected_level="Error"
{ resource.environment = "PROD" && name = "webcon.rule.execute" }
```

SQL data sources are separate per environment: uid `webcon-sql-<environment>` and `webcon-mcp-sql-<environment>` (a dot in the name becomes `_`; MCP `list_datasources` lists them). Query the data source of the same environment as the traces – an id from PROD traces has a different meaning (or none) in the TEST database. The recipes below write `webcon-mcp-sql` for the data source of the analysed environment and omit the filter for brevity. Data collected before the environment label was introduced (installations older than 0.14.0) has no `environment` – it is matched only without the filter.

## Where each identifier lives

Traces carry ids, names come from SQL (`webcon-mcp-sql`). Spanmetrics have only a few WEBCON dimensions.

| Identifier | Trace span (Tempo) | Spanmetrics label | Name in SQL (`webcon-mcp-sql`) |
|---|---|---|---|
| business rule `span.webcon.rule.id` | `webcon.rule.execute`, `webcon.rule.ux.execute` (`webcon.rule.name` is set on about 10% only) | – | `dbo.WFBusinessRuleDefinitions` (`BRD_ID`, `BRD_Name`, `BRD_DEFID`; empty `BRD_DEFID` = global rule – the process comes from the trace) |
| action `span.webcon.action.id`, `span.webcon.action.name` | `webcon.action.execute` | `webcon_action_id`, `webcon_action_name` | `dbo.WFActions` (`ACT_ID`, `ACT_Name`, `ACT_AUTMID`) → `dbo.Automations` (`AUTM_DEFID` = process); `ACT_STPID` is empty – see the recipe *Action → process and trigger* |
| path `span.webcon.path.id` | `webcon.elements_management.path.transitions` | `webcon_path_id` | `dbo.WFAvaiblePaths` (`PATH_ID`, `PATH_Name`, `PATH_STPID`) |
| process / step / form type / element `span.webcon.process.id`, `step.id`, `doctype.id`, `element.id` | `webcon.elements_management.element.model.load` only (request spans do not have them – follow the trace tree) | – | `dbo.WFDefinitions`, `dbo.WFSteps`, `dbo.WFDocTypes` |
| data source `span.webcon.data_source.id` | `webcon.data_source.data.load` | – | `dbo.WFDataSources` (`WFS_ID`, `WFS_Name`, `WFS_Type`); id `0` is not in the table – no data source definition (queries of form controls such as SQL grids and choice fields on the WEBCON database), break it down by the parent request span |
| application `span.webcon.app.id` | `webcon.report.data.load`, `webcon.report.open` | – | `dbo.WFApplications` (`APP_ID`, `APP_Name`) |
| SQL query `span.db.query.summary`, `db.query.text`, `db.namespace` | SQL spans (only queries of 1 s and longer) | – | – |
| Service work | `webcon.service.activity`, `webcon.service.thread.processing` (`service.name = "WebCon.WorkFlow"`) | `webcon_service_role_name` | – |

Spanmetrics labels: `service` (`Portal`, `WebCon.WorkFlow`), `span_name`, `span_kind` (`SPAN_KIND_SERVER` = HTTP requests), `status_code` (`STATUS_CODE_ERROR`), `environment` and the WEBCON labels above. Log fields (structured metadata, filter after the stream selector): `detected_level`, `trace_id`, `span_id`, `scope_name`, `exception_type`, `exception_message`, `RequestPath`, `StatusCode`, `Elapsed` (ms). Stream labels: `service_name`, `environment`.

## Recipes

**Slowest Portal operations (average, last hour)** – `prometheus`:

```promql
topk(10, sum by (span_name) (rate(traces_spanmetrics_latency_sum{service="Portal", span_kind="SPAN_KIND_SERVER"}[1h]))
       / sum by (span_name) (rate(traces_spanmetrics_latency_count{service="Portal", span_kind="SPAN_KIND_SERVER"}[1h])))
```

**Share of Portal requests slower than 2.5 s** – `prometheus`, HTTP metrics of the Portal (finer buckets than spanmetrics, without health checks; `sum by (http_route)` for routes):

```promql
1 - sum(rate(http_server_request_duration_seconds_bucket{job="Portal", http_route!~"/?health.*", le="2.5"}[1h]))
  / sum(rate(http_server_request_duration_seconds_count{job="Portal", http_route!~"/?health.*"}[1h]))
```

**Slow requests – example traces** – `tempo` (TraceQL search):

```traceql
{ resource.service.name = "Portal" && kind = server && duration > 3s }
```

**Business rules with the largest total time** – `tempo` (TraceQL metrics), then names from `webcon-mcp-sql`:

```traceql
{ name = "webcon.rule.execute" } | sum_over_time(duration) by (span.webcon.rule.id)
```

```sql
SELECT BRD_ID, BRD_Name, BRD_DEFID FROM dbo.WFBusinessRuleDefinitions WHERE BRD_ID IN (1794, 1883)
```

The same pattern for data sources (`webcon.data_source.data.load`, `span.webcon.data_source.id`) and processes (`webcon.elements_management.element.model.load`, `span.webcon.process.id`; `avg_over_time(duration)` for the average).

**Actions with the largest total time (24 h)** – `prometheus`:

```promql
topk(10, sum by (webcon_action_id, webcon_action_name) (increase(traces_spanmetrics_latency_sum{span_name="webcon.action.execute"}[24h])))
```

**Action → process and trigger** – `webcon-mcp-sql` (actions belong to automations; an automation is started by a path, a step, a process event or a recurrent action):

```sql
SELECT a.ACT_ID, a.ACT_Name, d.DEF_Name, m.AUTM_Name, r.RAD_Name, p.PATH_Name
FROM dbo.WFActions a
JOIN dbo.Automations m ON m.AUTM_ID = a.ACT_AUTMID
LEFT JOIN dbo.WFDefinitions d ON d.DEF_ID = m.AUTM_DEFID
LEFT JOIN dbo.WFRecurrentActionsDefinitions r ON r.RAD_AUTMID = m.AUTM_ID
LEFT JOIN dbo.WFAvaiblePaths p ON p.PATH_AUTMID = m.AUTM_ID
WHERE a.ACT_ID IN (2003, 1445)
```

Steps start automations through `STP_OnEntryAUTMID`, `STP_OnExitAUTMID`, `STP_OnSaveAUTMID` (`dbo.WFSteps`); nested automations have `AUTM_AUTMID`.

**Slow SQL queries** – `tempo`, plus the SQL Server load from `prometheus` (`mssql_batch_requests_total`, `mssql_blocked_sessions`, `mssql_wait_time_seconds_total`, `mssql_page_life_expectancy_seconds`):

```traceql
{ span.db.system.name = "microsoft.sql_server" } | select(span.db.query.summary, span.db.namespace)
```

**Errors** – `loki`, then the trace by `trace_id`:

```logql
sum by (exception_type) (count_over_time({service_name=~"Portal|WebCon.WorkFlow"} | detected_level="Error" [1h]))
```

```logql
{service_name="Portal"} | detected_level="Error" | keep trace_id, exception_type, scope_name
```

Failed traces: `{ resource.service.name = "Portal" && status = error }`; error rate per operation: `sum by (span_name) (rate(traces_spanmetrics_calls_total{status_code="STATUS_CODE_ERROR"}[1h]))`.

**WEBCON Service** – long work items: `{ resource.service.name = "WebCon.WorkFlow" && name = "webcon.service.thread.processing" && duration > 10s }`; logs of the configuration database (`webcon-mcp-sql`, three-part name):

```sql
SELECT TOP 20 WEL_ID, WEL_DateAndTime, WEL_Level, WEL_Name FROM [<configuration database>].dbo.AdminWFEventLogs WHERE WEL_Level >= 2 ORDER BY WEL_ID DESC
```

**Availability and backlog** – `prometheus`: `probe_success{probe="portal"}`, `webcon_db_timeouts_overdue`, `webcon_db_recurrent_actions_overdue`, `webcon_db_mails`, `webcon_db_table_rows`.

**Host load** – `prometheus`: CPU `100 - avg by (instance) (rate(windows_cpu_time_total{mode="idle"}[5m])) * 100`, memory `windows_memory_available_bytes`, disk queue `windows_logical_disk_requests_queued`.

**From a symptom to a configuration object** – slow request (Tempo) → spans in the trace (`webcon.rule.execute`, `webcon.action.execute`, SQL) → id → name and process (`webcon-mcp-sql`) → errors with the same `trace_id` (Loki).

## Pitfalls

- **SQL spans exist only for queries of 1 s and longer** (filter in the collector, threshold `-SqlSpanThresholdSeconds`). No SQL span does not mean a fast query, and SQL time cannot be summed from traces – use `mssql_*`.
- **Percentiles from spanmetrics are coarse** – buckets 0.01, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 15 s; `histogram_quantile` returns a bucket boundary. Prefer the average (`sum / count`), the share above a threshold, or exact durations from TraceQL. HTTP requests of the Portal have finer buckets in `http_server_request_duration_seconds` (0.005 … 10 s).
- **`webcon.rule.name` is missing on most rule spans** – resolve the id with SQL.
- **Volume is dominated by** `webcon.rule.node.execute`, `webcon.expression_tree.tags.replace` and framework spans (`webcon.portal.request.*`). Always filter TraceQL by `name` or `resource.service.name` first.
- Attributes `@WFD_*` are form field values – not useful for performance and may contain business data.
- `db.query.text` is also set on Solr spans (`webcon.solr.query.run`) – there it is a JSON search query, not SQL.
- **TraceQL metrics accept at most 168 h** (7 days) per query. `topk` in TraceQL metrics is applied per time step.
- Units: TraceQL `duration` (e.g. `3s`, `500ms`), spanmetrics in seconds, the log field `Elapsed` in milliseconds.
- **Logs contain only Error and Warning** – the absence of Information entries is normal.
- **The Portal logs an unhandled exception twice** (`scope_name` `…ExceptionHandlerMiddleware` and `…RequestLoggingMiddleware`) – count errors from one of them or by `trace_id`.
- **`webcon-mcp-sql` grants selected columns only** – `SELECT *` fails; name the columns. `INFORMATION_SCHEMA.COLUMNS` lists also the columns without permission. Not available on purpose: bodies of actions and rules (`ACT_Configuration`), connection strings, log message texts (`WEL_Details`, `SL_Message`, `Message` / `Exception` of `infrastructure.Logs` – use `MessageTemplate`), application data (`WFElements`).
- The log tables in SQL have no index on the date column – filter by the id column (`WEL_ID`, `SL_ID`, `WSAL_ID`, `Id`) and use `TOP`.
- Only read-only tools are available; `query_sql` runs exactly the query it is given – keep it small (`TOP`, narrow `WHERE`).

## Privacy

What enters the context of the AI client: logs contain user logins (`User`), client IP addresses (`ClientIp`), element ids and exception texts; traces contain request paths, user logins on some spans (`webcon.user.login`) and form field values (`@WFD_*`); SQL query texts of slow queries. The SQL data sources do not expose credentials, rule and action bodies, or application data. Give MCP tokens only to people who may see this data.
