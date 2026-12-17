# One-time Azure setup

This lets GitHub Actions deploy and destroy the bot **without any stored Azure password**
(OpenID Connect, "workload identity federation"). Do it once per subscription.

Everything below runs in **Azure Cloud Shell** (Bash): open <https://shell.azure.com>,
or click the `>_` icon in the Azure portal. It is already logged in.

Replace `YOUR_USERNAME` and `YOUR_REPO` with your GitHub username and repository name.

## 1. Create an Azure account

Sign up for an [Azure free account](https://azure.microsoft.com/free). You need a phone
number, a credit or debit card (non-prepaid) for identity verification, and a Microsoft
or GitHub account. The free account has a **$200 credit that expires after 30 days** and
a set of always-free services. Check the current terms on the signup page.

Then, right away:

- Portal -> **Cost Management + Billing -> Budgets -> Add**: create a small monthly budget
  with an email alert.

## 2. Pick a region that supports Flex Consumption

```bash
az functionapp list-flexconsumption-locations --runtime python --runtime-version 3.11 \
  --query "sort_by(@, &name)[].name" -o tsv
```

If the command is not found, run `az upgrade` or check the Azure Functions documentation
for the current region list. Choose one near you, for example `westeurope`. You will put it
in the GitHub variable `AZURE_LOCATION`.

## 3. Register the resource providers (optional but avoids first-run errors)

```bash
for p in Microsoft.Web Microsoft.Storage Microsoft.KeyVault Microsoft.OperationalInsights \
         Microsoft.Insights Microsoft.ManagedIdentity Microsoft.Authorization; do
  az provider register --namespace $p
done
```

## 4. Create the identity GitHub will use

```bash
SUB_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)

# App registration + service principal
APP_ID=$(az ad app create --display-name github-expense-bot-deploy --query appId -o tsv)
SP_OBJECT_ID=$(az ad sp create --id $APP_ID --query id -o tsv)

# Wait ~30 seconds for the new identity to replicate, then grant roles
sleep 30
az role assignment create --assignee-object-id $SP_OBJECT_ID --assignee-principal-type ServicePrincipal \
  --role "Contributor" --scope /subscriptions/$SUB_ID
az role assignment create --assignee-object-id $SP_OBJECT_ID --assignee-principal-type ServicePrincipal \
  --role "User Access Administrator" --scope /subscriptions/$SUB_ID
```

Why two roles: **Contributor** creates and deletes the resource group and its resources
(and purges the Key Vault); **User Access Administrator** lets the Bicep template assign roles
to the app's managed identity.

> **This is broad.** Together these roles give the pipeline control of the whole
> subscription. That is acceptable for a throwaway learning subscription, with the
> federated credential below limited to your repo's `main` branch. Do not copy this pattern
> to a production subscription. A good follow-up exercise is to tighten it: keep a permanent
> resource group, grant Contributor and a *constrained* User Access Administrator only on
> that group, and add a custom role just for Key Vault purge.

## 5. Trust your repository (federated credential)

```bash
az ad app federated-credential create --id $APP_ID --parameters '{
  "name": "github-main",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "repo:YOUR_USERNAME/YOUR_REPO:ref:refs/heads/main",
  "audiences": ["api://AzureADTokenExchange"]
}'
```

The subject must match the token GitHub sends **exactly**. GitHub may include numeric IDs
in the subject, for example `repo:YOUR_USERNAME@OWNER_ID/YOUR_REPO@REPO_ID:ref:refs/heads/main`.
If the login step fails with error `AADSTS700213` ("No matching federated identity record
found"), the message prints the subject Azure received. Create a second credential with
exactly that value (use a different `name`):

```bash
az ad app federated-credential create --id $APP_ID --parameters '{
  "name": "github-main-ids",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "PASTE_THE_SUBJECT_FROM_THE_ERROR",
  "audiences": ["api://AzureADTokenExchange"]
}'
```

Print the three values you need for GitHub:

```bash
echo "AZURE_CLIENT_ID       = $APP_ID"
echo "AZURE_TENANT_ID       = $TENANT_ID"
echo "AZURE_SUBSCRIPTION_ID = $SUB_ID"
```

## 6. Add GitHub secrets and variables

Repo -> **Settings -> Secrets and variables -> Actions**:

| Type | Name | Value |
|---|---|---|
| Secret | `AZURE_CLIENT_ID` | printed above |
| Secret | `AZURE_TENANT_ID` | printed above |
| Secret | `AZURE_SUBSCRIPTION_ID` | printed above |
| Secret | `BOT_TOKEN` | Telegram bot token |
| Secret | `ALLOWED_USER_ID` | your numeric Telegram user ID |
| Secret | `SHEET_ID` | Google Sheet ID |
| Secret | `WEBHOOK_SECRET` | random string: `openssl rand -hex 24` |
| Secret | `GEMINI_API_KEY` | your Gemini key |
| Secret | `GOOGLE_CREDS_JSON` | entire contents of the Google service-account JSON |
| Variable | `AZURE_LOCATION` | region from step 2 |
| Variable | `RESOURCE_GROUP` | optional, default `rg-expense-bot` |

The three Azure IDs are not passwords, but keeping them as secrets is the usual convention.

## 7. Deploy and check

**Actions -> Deploy or destroy (Azure) -> Run workflow -> `deploy`.**

Then look at what was created (portal -> Resource groups -> your group): function app,
plan, storage account, Key Vault, managed identity, Application Insights and Log Analytics
workspace. Send a message to your bot.

Things worth inspecting while you are there:

- Function app -> **Environment variables**: the secrets show a green *Key Vault Reference* status.
- Function app -> **Identity**: the user-assigned managed identity.
- Key Vault -> **Access control (IAM)**: the identity has *Key Vault Secrets User*.
- Application Insights -> **Logs**: run the queries in [operations.md](operations.md).

## 8. Destroy

**Actions -> Deploy or destroy (Azure) -> Run workflow -> `destroy`.** This removes the Telegram
webhook, force-deletes the Log Analytics workspace, deletes the resource group and purges
the soft-deleted Key Vault, so the next deploy starts clean. If the purge step reports a
failure, run the command it prints in Cloud Shell.
