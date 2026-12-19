# Stage 2: containers, Azure Container Registry and Container Apps

Same bot, packaged as a Docker image and run on **Azure Container Apps**. The bot logic is
unchanged (`expense_core.py`); `container_app.py` is a small FastAPI web server around it.

```
GitHub Actions ──build──► image ──push──► Azure Container Registry
                                              │ pulled with a managed identity (AcrPull)
Telegram ──https──► Container Apps ingress ──► container (FastAPI, port 8000)
                                              │ secrets from Key Vault (managed identity)
                                              └─► Gemini, Google Sheets
```

| Stage 1 (Functions) | Stage 2 (Container Apps) |
|---|---|
| Code zip deployed to the platform | Docker image stored in ACR |
| Platform provides the Python runtime | You define the runtime in the `Dockerfile` |
| Key Vault references in app settings | Key Vault references in Container Apps secrets |
| Scales to zero by default | Scales to zero with a rule you control (`minReplicas`, HTTP rule) |
| `/api/telegram` | `/telegram` |

## 1. One-time additions

Run these in Azure Cloud Shell (they need directory access that the pipeline identity does not have).

```bash
# Resource providers used by this stage
for p in Microsoft.App Microsoft.ContainerRegistry; do az provider register --namespace $p; done

# Object ID of the pipeline's service principal (NOT the client/app ID)
az ad sp show --id <AZURE_CLIENT_ID> --query id -o tsv
```

Add it as a GitHub **variable** named `AZURE_SP_OBJECT_ID`. The template uses it to give the
pipeline the **AcrPush** role on the registry it creates. (`AZURE_LOCATION` is reused; set the
optional variable `ACA_RESOURCE_GROUP` to override the default `rg-expense-bot-aca`.)

All secrets and other settings are the same as in Stage 1.

## 2. One bot, one webhook

A Telegram bot can only have **one webhook**. If Stage 1 is still deployed, running this stage
repoints the bot to the container app, and the Functions app stops receiving messages. Run
**destroy** on the stage you are not using, or use a second bot token for experiments.

## 3. Deploy and destroy

**Actions -> Deploy or destroy (Container Apps) -> Run workflow -> `deploy` / `destroy`.**

Deploy runs in phases, because the Container App needs an image that must already exist:

1. **Phase 1:** registry, managed identity, Key Vault, Log Analytics, Container Apps environment.
2. **Build and push** the image to the new registry (retries while the AcrPush role propagates).
3. **Phase 2:** the Container App, running that image, then a health check and `setWebhook`.

Destroy removes the webhook, force-deletes the workspace, deletes the resource group and purges the vault.

## 4. Run the container locally

```bash
docker build -t expense-bot .

# container.env (never commit it): one KEY=value per line, the Google key on ONE line:
#   GOOGLE_CREDS_JSON=$(jq -c . creds.json)
# plus BOT_TOKEN, WEBHOOK_SECRET, GEMINI_API_KEY, ALLOWED_USER_ID, SHEET_ID
docker run --rm -p 8000:8000 --env-file container.env expense-bot

curl http://localhost:8000/health
```

## 5. Look around (and learn)

In the portal, open the resource group and inspect: the registry's **Repositories**, the
Container App's **Revisions and replicas**, **Containers** (image, probes), **Secrets**
(the Key Vault references), **Identity**, and the environment's **Log stream**.

CLI examples (Cloud Shell):

```bash
az containerapp revision list -g rg-expense-bot-aca -n ca-expense -o table
az containerapp replica list  -g rg-expense-bot-aca -n ca-expense -o table
az containerapp logs show     -g rg-expense-bot-aca -n ca-expense --follow
```

KQL in the Log Analytics workspace -> Logs:

```kusto
ContainerAppConsoleLogs_CL
| where TimeGenerated > ago(1h)
| project TimeGenerated, ContainerAppName_s, Log_s
| order by TimeGenerated desc
```

```kusto
ContainerAppSystemLogs_CL
| where TimeGenerated > ago(1h)
| project TimeGenerated, Reason_s, Log_s
| order by TimeGenerated desc
```

### Exercises

- **Scale to zero:** wait ~10 minutes with no traffic, check `replica list` (empty), then send a
  message and time the first reply (cold start). Set `minReplicas` to 1 in the Bicep and compare.
- **Revisions:** change an environment variable or push a new image tag, redeploy, and watch a new revision replace the old one.
- **Break it on purpose:** use a wrong image tag, remove the AcrPull role, or make a Key Vault secret
  unreadable. Diagnose each from the system logs and the portal, and note the symptoms.
- **Multiple-revision mode:** switch `activeRevisionsMode` to `Multiple` and split traffic 90/10 between two revisions.
- **Security:** run an image scan (Defender for Containers or Trivy) on the image and read the findings.

## 6. Troubleshooting

| Symptom | Likely cause and fix |
|---|---|
| Workflow stops at "Check required settings" | Add the `AZURE_SP_OBJECT_ID` variable (step 1). |
| Push to ACR keeps failing (`unauthorized`) | `AZURE_SP_OBJECT_ID` must be the service principal's **object ID**, not the client ID. If it is right, the role may still be propagating; re-run. |
| Phase 2 fails pulling the image | The image tag in the app must exist in the registry, and the identity needs AcrPull (created in phase 1). Check Repositories in the registry. |
| Container starts then crashes | Read `ContainerAppConsoleLogs_CL`. A `KeyError` means a setting or secret is missing. |
| Secret from Key Vault fails to load | The identity needs *Key Vault Secrets User* on the vault. Wait a few minutes after phase 1 and redeploy. |
| First reply after idle is slow | Cold start from scale-to-zero. Set `minReplicas` to 1 (costs more). |
| Region or SKU error | Try another region in `AZURE_LOCATION`. |
