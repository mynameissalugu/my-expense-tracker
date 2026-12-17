# Operations runbook

Practical notes for running the bot and troubleshooting it like an incident. Open
**Application Insights -> Logs** in the portal to run the queries below.

## Health checks

```bash
curl -i https://<function-host>/api/health          # expect HTTP 200 and "ok"
curl "https://api.telegram.org/bot<TOKEN>/getWebhookInfo"   # check last_error_message
```

`<function-host>` is shown on the function app's overview page (`func-...azurewebsites.net`).

## Useful KQL queries

Recent requests and their result codes:

```kusto
requests
| where timestamp > ago(1h)
| project timestamp, name, resultCode, duration
| order by timestamp desc
```

Failures only:

```kusto
requests
| where timestamp > ago(24h) and success == false
| summarize count() by name, resultCode
```

Application errors (save failures, Gemini or Sheets problems):

```kusto
traces
| where timestamp > ago(24h) and severityLevel >= 3
| project timestamp, message
| order by timestamp desc
```

Rejected webhook calls (wrong secret):

```kusto
traces
| where message has "rejected: secret header"
| summarize count() by bin(timestamp, 1h)
```

Unhandled exceptions:

```kusto
exceptions
| where timestamp > ago(24h)
| project timestamp, type, outerMessage
| order by timestamp desc
```

## Incident playbooks

### Bot is silent

1. `getWebhookInfo`: is `url` set and is there a `last_error_message`?
2. `curl .../api/health`: if it is not 200, check the function app is running and the last
   deployment succeeded (Deployment Center / GitHub Actions run).
3. Run the "Failures only" query. A `403` means the secret header does not match: redeploy
   (the workflow re-registers the webhook with the current `WEBHOOK_SECRET`).

### Bot replies with an error message

| Message contains | Likely cause | Fix |
|---|---|---|
| `404` from `generativelanguage.googleapis.com` | Gemini model name not available | Change `geminiModel` in `infra/main.bicep`, redeploy |
| `429` | Gemini free-tier rate limit | Wait, or use a different model |
| `No tab named` | Tab name or month format mismatch | Check `dailyTab`, `baseYear`, month formats |
| `SpreadsheetNotFound` / 404 from Sheets | Wrong `SHEET_ID`, or sheet not shared with the service account | Share the sheet with the `client_email` in the Google key |
| `KeyError: 'BOT_TOKEN'` (or another setting) | Setting missing or Key Vault reference failed | See the next playbook |

### Key Vault reference not resolving

Symptoms: the app starts but a setting still contains the text `@Microsoft.KeyVault(...)`,
or you see `KeyError` in the logs.

1. Function app -> **Environment variables**: the status icon next to the setting shows why.
2. Confirm the managed identity has **Key Vault Secrets User** on the vault (Key Vault -> Access control).
3. Role assignments can take a few minutes to propagate on a fresh deployment. Restart the
   function app and check again.
4. Confirm the secret exists and is enabled (Key Vault -> Secrets).

### Deployment fails

- `AADSTS700213` at login: the federated credential subject does not match. See step 5 in
  [azure-setup.md](azure-setup.md).
- `AuthorizationFailed` on a role assignment: the pipeline identity lacks
  *User Access Administrator*.
- `VaultAlreadyExists` or a soft-deleted workspace error: a previous destroy did not purge.
  Run `az keyvault purge --name <name> --location <region>` and, for Log Analytics,
  `az monitor log-analytics workspace delete --force true ...`.

## Writing it up

For each incident you practise, add a short post-incident note: timeline, impact, root
cause, fix, and what you would change to prevent it. Keeping these in `docs/` makes a good record.
