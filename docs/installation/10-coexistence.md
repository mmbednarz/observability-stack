# Coexistence with existing monitoring

The stack can be installed next to monitoring that already exists in the environment: an APM platform (Datadog, Dynatrace, Elastic, Azure Monitor and others), an own OpenTelemetry Collector or Grafana Alloy, an own Grafana / Prometheus. The stack is then an **additional** destination of the WEBCON telemetry – the existing monitoring keeps working.

There are three ways to connect WEBCON to both systems:

| Pattern | Data flow | When to choose it |
|---|---|---|
| [A. WEBCON sends to both](#a-webcon-sends-to-both-systems) | WEBCON → stack, WEBCON → other system | WEBCON already has an exporter to the other system |
| [B. The stack forwards](#b-the-stack-forwards-to-the-other-system) | WEBCON → stack → other system | one exporter in WEBCON; the other system accepts OTLP |
| [C. The existing collector forwards](#c-the-existing-collector-forwards-to-the-stack) | WEBCON → existing collector → stack | all telemetry must go through the existing collector |

## Detecting existing telemetry

`scripts\Set-WebconTelemetry.ps1` reports, before it changes anything, the telemetry already configured on the host (section *Existing telemetry*):

- other enabled exporters in the `OpenTelemetry` section of the WEBCON appsettings (name and address),
- an exporter with the name the script uses (`Otlp`, `Loki`) that sends to another address – the script redirects it to the stack (to keep it, use other names for ours: `-MetricsExporterName`, `-TracingExporterName`, `-LogsExporterName`, together with `-KeepOtherExporters`),
- environment variables that change the export (`OTEL_EXPORTER_OTLP_*`, `OTEL_SERVICE_NAME`, `OTEL_SDK_DISABLED`, `OTEL_TRACES_EXPORTER` and similar) – in `web.config` of the Portal, in the WEBCON service registry key and in the system environment,
- .NET profilers of APM agents (`CORECLR_ENABLE_PROFILING`, `CORECLR_PROFILER`).

The script does not change these variables – it only describes their effect. Preview without changes: `.\scripts\Set-WebconTelemetry.ps1 -WhatIf`.

## A. WEBCON sends to both systems

WEBCON can have several enabled exporters for each signal (metrics, traces, logs). When the script finds other enabled exporters, it asks whether to keep them (WEBCON then sends to both systems) or disable them.

```powershell
# keep the other exporters without asking
.\scripts\Set-WebconTelemetry.ps1 -KeepOtherExporters

# disable them without asking
.\scripts\Set-WebconTelemetry.ps1 -KeepOtherExporters:$false
```

With `-Force` (no prompts, e.g. the agent installation in remote mode), other exporters are **disabled** with a warning – add `-KeepOtherExporters` to keep them.

Each exporter means additional work in the Portal and the Service (serialization and sending of every batch). With two exporters, check the CPU and memory usage of the Portal (`w3wp`) and the Service under load.

## B. The stack forwards to the other system

WEBCON has one exporter (to the stack), and Alloy of the stack sends a copy of the WEBCON telemetry to a secondary collector over OTLP.

```powershell
# OTLP/HTTP (default), plain text
.\Install-ObservabilityStack.ps1 -ForwardOtlpEndpoint 'http://collector.example.local:4318'

# OTLP gRPC with TLS, only traces and logs, with an API key
.\Install-ObservabilityStack.ps1 -ForwardOtlpEndpoint 'https://otlp.example.com:4317' -ForwardOtlpProtocol grpc `
    -ForwardSignals traces,logs -ForwardOtlpHeaders @{ 'Authorization' = 'Bearer <token>' }

# disable forwarding
.\Install-ObservabilityStack.ps1 -ForwardOtlpEndpoint ''
```

What the secondary collector receives:

- WEBCON data **as sent by WEBCON**: original service names (`ServiceName` from the appsettings), all SQL query spans (the SQL threshold of the stack does not apply), logs including the duplicates the stack drops,
- **without** the `webcon.db.cs` attribute (database connection details),
- only the OTLP telemetry from WEBCON – not the Windows / SQL Server metrics and not the Service log files.

Headers (e.g. an API key) are stored only in `C:\Observability\secrets\forward-otlp-headers.txt` (`Name=Value` lines, access: SYSTEM and Administrators). You can edit the file directly and run the installer again; `-ForwardOtlpHeaders @{}` removes the headers.

Reliability: forwarding has its own batch and send queue. When the secondary collector is unavailable, Alloy retries and then drops the forwarded data – the data of the stack is not affected. The Alloy memory limit (`-AlloyMemoryLimit`) is shared; errors of the forwarding exporter (`otelcol.exporter.*.forward`) are in the Application event log (source `Alloy`) and in the Alloy UI.

**Remote mode**: the copy is sent by the agent on the WEBCON host (the data before the agent filters), not by the stack VM. The WEBCON host needs network access to the secondary collector. After changing the forwarding settings, run the agent installation on the WEBCON host again (new agent bundle) – see [Remote mode](04-remote-mode.md#upgrades-and-changes).

## C. The existing collector forwards to the stack

When all telemetry must go through an existing OpenTelemetry Collector or Alloy, configure an additional OTLP exporter there that sends the WEBCON data to Alloy of the stack (`http://<stack>:4318`, or gRPC `<stack>:4317`). Alloy of the stack must accept connections from the network: `-OtlpListenAll` (firewall rule `Observability - OTLP`).

Example for the OpenTelemetry Collector:

```yaml
exporters:
  otlphttp/webcon-stack:
    endpoint: http://stack.example.local:4318
service:
  pipelines:
    traces:
      exporters: [otlphttp/webcon-stack, <existing exporters>]
```

Example for Grafana Alloy:

```text
otelcol.exporter.otlphttp "webcon_stack" {
  client {
    endpoint = "http://stack.example.local:4318"
  }
}
```

Requirements:

- Run `Set-WebconTelemetry.ps1 -OtlpEndpoint <address of the existing collector> -KeepOtherExporters` or set the WEBCON exporters manually; the `webcon.component` marker (`OTEL_RESOURCE_ATTRIBUTES`) must reach the stack – the collector must not remove resource attributes. Without the marker, the dashboards do not recognize the Portal and the Service (fallback: `-WebconPortalServiceName` / `-WebconServiceServiceName`).
- The filters of the stack (SQL threshold, removal of `webcon.db.cs`, duplicate logs) still run in Alloy of the stack – the existing collector receives the unfiltered data, including `webcon.db.cs`.

## Port conflicts

The installers check the ports and stop when one is in use. Alloy ports can be changed when another collector already uses them on the host:

| Port | Parameter (stack and agent installer) |
|---|---|
| 4317 – OTLP gRPC | `-OtlpGrpcPort` |
| 4318 – OTLP HTTP | `-OtlpHttpPort` |
| 12345 – Alloy UI | `-AlloyUiPort` |

```powershell
.\Install-ObservabilityStack.ps1 -OtlpGrpcPort 24317 -OtlpHttpPort 24318 -AlloyUiPort 22345
.\scripts\Set-WebconTelemetry.ps1 -OtlpEndpoint http://localhost:24318
```

The ports are kept for the next runs. The stack installer with `-ConfigureWebcon` and the agent installer configure WEBCON for the selected port themselves; the smoke test reads the ports from `C:\Observability\config\install-settings.json`. In remote mode, the agent ports are parameters of the host script, e.g. `.\02-Webcon-WEBCON01.ps1 -OtlpHttpPort 24318`.

The ports of Grafana (3000), Prometheus (9090), Loki (3100) and Tempo (3200) cannot be changed. When the host already runs these components (own Grafana / Prometheus), install the stack on a separate machine ([remote mode](04-remote-mode.md)).

Without conflicts:

- `windows_exporter` is built into Alloy (no port 9182) – an existing windows_exporter service does not interfere.
- The stack services have the `obs-` prefix (`obs-alloy`), so an existing `Alloy` service does not collide. Both Alloy instances log to the Application event log with the same source `Alloy` – tell them apart by the message content (component names).
