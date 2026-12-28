# HTTPS and AI clients (MCP)

How to open Grafana over HTTPS from other machines and connect AI clients (Claude Code, Claude Desktop) to the read-only MCP server. Enabling: `-EnableHttps` and `-EnableMcp` ([parameters](08-installer-parameters.md#https)).

In the examples `stack.example.com` is the HTTPS address of the stack and `8443` the port selected by the installer – replace them with your values.

## HTTPS address

The installer prints the addresses at the end of the run (lines `Grafana:` and `MCP:`); they are also stored in `C:\Observability\config\install-settings.json` (`HttpsUrl`, `McpUrl`).

- Grafana: `https://stack.example.com:8443`
- MCP server: `https://stack.example.com:8443/mcp`

Port 443 is used when it is free. On a machine that also hosts the WEBCON Portal, IIS usually holds it – the installer then selects 8443 (or 9443, …) and the port is part of the address. The port is kept between runs (`-HttpsPort` changes it).

## Trusting the root certificate

Applies to `-HttpsMode internal` (default): the certificates are issued by the Caddy local CA, so every client machine must trust its root certificate. With `-HttpsMode certificate` (own certificate from your CA) and `acme` (Let's Encrypt) clients usually need nothing.

The certificate is `C:\Observability\config\caddy\caddy-root-ca.crt` (public – it contains no private key). The stack machine already trusts it. Copy it to the client machine and import it:

```powershell
# one machine, as administrator
Import-Certificate -FilePath .\caddy-root-ca.crt -CertStoreLocation Cert:\LocalMachine\Root
```

Many machines: distribute the file with a Group Policy (*Computer Configuration* → *Policies* → *Windows Settings* → *Security Settings* → *Public Key Policies* → *Trusted Root Certification Authorities* → *Import*).

Chrome and Edge use the Windows store. Firefox has its own store (*Settings* → *Privacy & Security* → *View Certificates* → *Authorities* → *Import*) unless `security.enterprise_roots.enabled` is set.

The root certificate is created once and kept when HTTPS is disabled and enabled again; removing the installation with `-RemoveFiles` deletes it (clients have to import the new one).

## Tokens

The MCP server accepts only requests with a token of a Grafana service account in the `X-Grafana-Service-Account-Token` header, and the token's permissions are the permissions of the account.

- The installer creates the account `mcp-reader` (role **Viewer**) and saves its token in `C:\Observability\secrets\grafana-mcp-token.txt`. Use it for the smoke test and the client on the stack machine.
- Give every person **an own account and token** – tool calls are logged per account (`C:\Observability\logs\mcp-grafana\obs-mcp-grafana.err.log`, lines `Tool call` with `grafana_user=sa-<n>-<account>`), so you can tell who asked for what, and a token can be revoked without affecting others. Grafana → *Administration* → *Users and access* → *Service accounts* → *Add service account* (role **Viewer**) → *Add service account token* (set an expiration date). The token is shown once.
- Do not use the Editor / Admin role – the server is started without write tools, but a Viewer token limits the damage if the setting is ever changed.

## Claude Code

```powershell
claude mcp add --transport http grafana https://stack.example.com:8443/mcp `
    --header "X-Grafana-Service-Account-Token: <token>" --scope user
```

Claude Code trusts the operating system certificate store, so importing the root certificate ([above](#trusting-the-root-certificate)) is enough – this applies to the native installer and to the npm installation on Node.js 22.15 or later. With older Node.js versions (or when `CLAUDE_CODE_CERT_STORE` excludes `system`), point Claude Code to the certificate file; without it the connection fails with a certificate error, e.g. `self-signed certificate in certificate chain`:

```powershell
setx NODE_EXTRA_CA_CERTS "C:\certs\caddy-root-ca.crt"   # new terminal windows
```

Check in Claude Code: `/mcp` lists the server `grafana` as connected. Then ask, e.g.:

- *Which WEBCON Portal paths were the slowest in the last 24 hours?*
- *Show errors from the Portal logs from the last hour.*
- *Which alerts are firing now?*
- *List the dashboards in the WEBCON folder.*

Other clients that support remote MCP servers with custom headers use the same URL and header.

## Claude Desktop

Claude Desktop connects to remote servers added in the application settings (connectors) through the Anthropic cloud, which cannot reach a server in your network. Use a local bridge in `claude_desktop_config.json` (requires Node.js on the client):

```json
{
  "mcpServers": {
    "grafana": {
      "command": "npx",
      "args": ["-y", "mcp-remote", "https://stack.example.com:8443/mcp",
               "--header", "X-Grafana-Service-Account-Token:${GRAFANA_TOKEN}"],
      "env": {
        "GRAFANA_TOKEN": "<token>",
        "NODE_EXTRA_CA_CERTS": "C:\\certs\\caddy-root-ca.crt"
      }
    }
  }
}
```

The file is `%APPDATA%\Claude\claude_desktop_config.json`; backslashes in JSON paths are doubled. After saving it, quit Claude Desktop completely (also from the notification area) and start it again.

## Instructions for the AI client

Paste this into the instructions of the AI client (Claude Code: the project memory file; Claude Desktop: project instructions), so that the model starts from the description of the data instead of guessing:

```text
WEBCON performance data is available through the Grafana MCP server "grafana" (read-only).
Before the first query read the dashboard with uid "webcon-ai-guide" (get_dashboard_by_uid):
it describes the data sources, where each WEBCON identifier lives, query recipes and pitfalls.
Resolve ids from traces (rule, action, path, process) to names with SQL on the data source "webcon-mcp-sql-<environment>"
of the analysed environment, if present.
Keep SQL queries small (TOP, narrow WHERE). Report numbers with the time range and the data source used.
Grafana returns times in UTC - state the time zone. Data of other monitoring tools does not describe this environment.
```

The same text as a page: [AI analysis guide](../user-guide/10-ai-analysis.md).

## What the model sees

- Read-only: metrics (PromQL), logs (LogQL), traces (TraceQL), dashboards, alert rules and their state, annotations. No tool creates or changes anything in Grafana.
- Logs and traces contain user logins, request paths and other application data – they enter the context of the AI client and its provider. Give tokens only to people who may see this data.
- `-McpSql` adds tools running SQL queries on SQL data sources such as *WEBCON SQL – <environment>*. The query is written by the model and sent unchanged: the data source login must have read-only permissions on the minimum set of tables ([permissions](02-requirements-and-preparation.md#2-grafana-login-to-the-content-database--svc_obs_grafana_reader)), and expensive queries on a production database are possible. Enable it only for a database where this is acceptable.
- `-McpConfigSql` adds the data source *WEBCON MCP SQL – <environment>* (uid `webcon-mcp-sql-<environment>`, login `svc_obs_mcp_reader`): names of processes, steps, paths, actions and rules from the content database and the logs of the configuration database (`AdminWFEventLogs`, `AdminServiceLogs`, `AdminAPILogs`, `infrastructure.Logs`), see [permissions](02-requirements-and-preparation.md#4-ai-assistant-login-to-configuration-and-logs--svc_obs_mcp_reader). Message and exception texts, credentials and application data are not readable. Example questions: *which business rule is `webcon.rule.id` 123 and in which process?* – `SELECT BRD_ID, BRD_Name, BRD_DEFID FROM dbo.WFBusinessRuleDefinitions WHERE BRD_ID = 123`; *the last errors of the Service* – `SELECT TOP 20 WEL_ID, WEL_DateAndTime, WEL_Name FROM [<configuration database>].dbo.AdminWFEventLogs WHERE WEL_Level >= 2 ORDER BY WEL_ID DESC`. The log tables have no index on the date – filter by the id.
- The firewall rule `Observability - HTTPS` is open for the Domain and Private profiles; restrict the source addresses if the stack machine is reachable from a wider network.

## Problems

See [Troubleshooting](07-troubleshooting.md#https-and-mcp).
