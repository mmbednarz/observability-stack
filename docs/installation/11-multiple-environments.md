# Multiple environments on one stack

One stack (Grafana, Prometheus, Tempo, Loki) can collect data from several WEBCON environments, e.g. TEST and PROD. Every metric, log and trace carries the environment name, and all dashboards and alerts have a filter for it.

```
WEBCON TEST hosts ─ agents (environment=TEST) ─┐
                                               ├─> stack VM ─> Grafana: Environment [TEST ▾ / PROD / All]
WEBCON PROD hosts ─ agents (environment=PROD) ─┘
```

## How it works

- **Environment name** – letters, digits, `.`, `_`, `-`, at most 24 characters (e.g. `PROD`, `TEST`, `dev-01`). It is set with `-EnvironmentName` when the environment is added; it is not derived from the computer name.
- **Label** – every signal gets `environment=<name>`: Prometheus label `environment`, Loki stream label `environment`, trace resource attribute `environment` (TraceQL `resource.environment`). The agent of the environment sets it (the name is stored in its bundle), so the stack does not need to know which host belongs where.
- **Data of the stack itself** (stack host, Grafana, Prometheus, Tempo, Loki, Alloy) – label `observability` (`-StackEnvironmentName`). In local mode the stack data belong to the local environment.
- **Modes:**

  | Mode | Environments |
  |---|---|
  | local (WEBCON on the stack machine) | exactly one – its name is asked for at the first installation (Enter = no WEBCON environment, only the stack) |
  | remote ([agents](04-remote-mode.md)) | any number, each with its own hosts, agent bundle, SQL data sources and secrets |

  Local and remote environments on one stack together are not supported: adding a remote environment to a stack in local mode switches it to remote mode (the installer warns and removes the local environment).

## Adding an environment (remote mode)

On the stack VM, specify the name and the hosts of the new environment:

```powershell
cd C:\Observability\app
.\Install-ObservabilityStack.ps1 -EnvironmentName TEST -WebconHost WEBCONTEST01 -SqlHost SQLTEST01 -PortalUrl https://bps-test.example.com
```

The parameters of the environment (`-WebconHost`, `-SqlHost`, `-SqlInstanceName`, `-SqlPort`, `-PortalProbe`, `-PortalUrl`, `-WebconSqlServer`, `-WebconContentDatabase`, `-WebconDbMetrics`, `-WebconSqlReaderLogin`, `-AgentAddress`, `-CreateSqlLogins`, `-McpConfigSql`) apply only to the environment named in `-EnvironmentName`; the other environments stay unchanged. A new environment without `-WebconHost` / `-SqlHost` = error.

The installer creates per environment:

| Item | Name |
|---|---|
| agent bundle | `C:\Observability\agent-bundle\TEST` and `C:\Observability\agent-bundle-TEST.zip` |
| secrets (SQL login passwords) | `C:\Observability\secrets\env\TEST` |
| Grafana data sources | *WEBCON SQL – TEST* (uid `webcon-sql-TEST`), with `-McpConfigSql` also *WEBCON MCP SQL – TEST* (uid `webcon-mcp-sql-TEST`); a dot in the name becomes `_` in the uid |
| firewall | one rule `Observability - Agenci` – addresses of the agents of all environments |

Then install the agents on the hosts of the environment from **its** bundle – [Remote mode, steps 2–4](04-remote-mode.md#step-2-sql-host). The first environment is added the same way (`-EnvironmentName` is required with `-WebconHost` / `-SqlHost`).

## Changing an environment and upgrading the stack

| Goal | Command |
|---|---|
| change a parameter of one environment | `.\Install-ObservabilityStack.ps1 -EnvironmentName PROD -PortalUrl https://bps.example.com` |
| upgrade the stack (all environments) | `.\Install-ObservabilityStack.ps1 -NonInteractive` – with several environments: the stack only, environment settings unchanged, all agent bundles generated again |
| one environment: environment parameters without the name | allowed – they apply to the only environment |
| several environments: environment parameters without `-EnvironmentName` | error – specify the environment |

After a stack upgrade to a new version, install the agents again from the new bundles (each environment from its own `agent-bundle-<name>.zip`).

## Removing an environment

```powershell
.\Install-ObservabilityStack.ps1 -RemoveEnvironment TEST
```

Removes the agent bundle, the secrets, the data sources and the addresses from the firewall rule of the environment. The collected data stay until the retention ends. On the hosts of the environment: [Uninstall → agent](06-uninstall.md#remote-mode--removing-the-agent). Only remote environments can be removed; the local environment is replaced by renaming it.

**Renaming** – local mode: `-EnvironmentName NEWNAME` (the data collected so far keep the old name). Remote mode: add the environment under the new name, install the agents from its bundle, then remove the old environment.

> After renaming or removing an environment, the alerts *W4 No Service heartbeat* and *O3 No telemetry from WEBCON WorkFlow Service* report the **old** name for up to 24 hours – they detect a source that sent data in the last 24 hours and stopped. The alerts resolve themselves.

## Dashboards and alerts

- **Environment** variable at the top of every dashboard:
  - *WEBCON – Performance*, *WEBCON – Operations*, *SQL Server*, *Windows – Host load*: **one** environment or *All* – sums, percentiles and tables by ID (paths, rules, actions – IDs repeat between environments) are meaningful for one environment; use *All* only with one environment.
  - *Start – WEBCON Observability* and *WEBCON – Availability and backlog*: several environments at once – tiles show one value per environment.
- *WEBCON – Operations*: the *Content database* variable selects the *WEBCON SQL – <environment>* data source of the selected environment.
- *SQL Server*: the *Instance* variable – SQL Server instances of the selected environment.
- **Alerts** are evaluated per environment; the summary starts with the environment name, e.g. `[PROD] Portal requests p95 4.2 s (threshold 3 s)`.
- Data from before the upgrade to 0.14.0 have no `environment` label: dashboards show them only with *All* (metrics and logs; TraceQL panels – traces – do not show them at all).

User guide: [Grafana in 10 minutes → Variables](../user-guide/01-grafana-in-10-minutes.md#variables-filters-at-the-top).

## Upgrading from 0.13.0 or older

- `-NonInteractive` alone migrates the configuration to one environment: name = the previous `-EnvironmentName` (none saved = computer name of the stack – continuity of the data), the hosts, SQL settings and secrets of the existing installation (secrets of a remote environment are moved to `secrets\env\<name>`). The `agent-bundle.zip` bundle is replaced by `agent-bundle-<name>.zip`; the data sources *WEBCON SQL* / *WEBCON MCP SQL* are replaced by *WEBCON SQL – <name>* / *WEBCON MCP SQL – <name>* (own dashboards that use the uid `webcon-sql` must be changed to `webcon-sql-<name>`).
- In remote mode the stack data change their label to `observability` (previously the environment name).
- **Install the agents again** from the new bundle. Until then the data sent by an old agent have no `environment` label (shown only with *All*); the smoke test reports it (`host metrics without environment=...`, `Metrics without the environment label from: ...`).

## Verification

```powershell
C:\Observability\app\Test-ObservabilityStack.ps1
```

The *Remote agents* section checks each environment separately (`[TEST] WEBCONTEST01 - host metrics`, SQL metrics, WEBCON telemetry, agent test log) and the *WEBCON SQL – <environment>* data sources.

## Limits

- Each environment multiplies the number of series (spanmetrics, alerts) – the Prometheus memory and disk grow roughly in proportion to the number of environments.
- One WEBCON server per environment role (farms – several Portals in one environment – are distinguished only by the `instance` / host name).
- Grafana permissions per environment are not configured – every user sees all environments.
