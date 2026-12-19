<div align="center">

# 💸 Expense Tracker on Azure

**Log expenses to Google Sheets with a one-line Telegram message.**
Serverless on Azure Functions, defined in Bicep, deployed (and destroyed) from GitHub Actions.

![Python](https://img.shields.io/badge/python-3.11-blue?logo=python&logoColor=white)
![Azure Functions](https://img.shields.io/badge/Azure-Functions-0062AD?logo=azurefunctions&logoColor=white)
![Bicep](https://img.shields.io/badge/IaC-Bicep-0078D4)
![Telegram](https://img.shields.io/badge/Telegram-bot-26A5E4?logo=telegram&logoColor=white)
![License](https://img.shields.io/badge/license-MIT-green)
[![CI](https://github.com/mynameissalugu/expense-tracker-azure/actions/workflows/ci.yml/badge.svg)](https://github.com/mynameissalugu/expense-tracker-azure/actions/workflows/ci.yml)

</div>

> This is the Azure port of [expense-tracker-aws](https://github.com/mynameissalugu/expense-tracker-aws).
> Same bot, same behavior, different cloud. It is a hands-on Azure learning path: **Stage 1**
> runs on Azure Functions, **Stage 2** runs the same code in a container on Azure Container Apps
> (see [Roadmap](#-roadmap)).

---

## 📖 Table of contents

- [What it does](#-what-it-does)
- [Architecture](#-architecture)
- [AWS to Azure mapping](#-aws-to-azure-mapping)
- [Project structure](#-project-structure)
- [Setup](#-setup)
- [Stage 2: containers](#-stage-2-containers)
- [Configuration](#%EF%B8%8F-configuration)
- [Usage examples](#-usage-examples)
- [Security](#-security)
- [Cost and cleanup](#-cost-and-cleanup)
- [Troubleshooting](#-troubleshooting)
- [Roadmap](#-roadmap)
- [License](#-license)

---

## ✨ What it does

Send a short message to your own Telegram bot and the expense lands in the right tab of your
Google Sheet.

- 💬 **One-line entries**: `swiggy 450 food`, `1000 phonepe to vihaa for books`
- 🗂️ **Automatic tab selection**: everyday purchases go to the daily tab; bills, rent and
  investments go to the month tab that matches the date
- 📅 **Smart dates**: `today`, `yesterday`, `2 days ago`, `last friday`, `2027-01-05`, `5/1/2027`
- 🧾 **Captures details**: payment mode, who was paid, and your original message
- ↩️ **Undo button** on every confirmation
- 🔒 **Only you can use it**: every other Telegram user is ignored

---

## 🏗️ Architecture

```
 You (Telegram)
      │  "swiggy 450 food"
      ▼
 Telegram ──webhook──► Azure Functions (Flex Consumption, Python)
                           │  1. check secret header + your user ID
                           │  2. Gemini extracts item, category, amount, payment details
                           │  3. Python decides the date and the tab
                           ▼
                      Google Sheets API ──► new row  ✅  (reply with Undo button)

 Supporting resources (all in one resource group, created by Bicep):

   Key Vault ──secrets──► read by the app through a user-assigned managed identity
   Storage account ─────► code package + host storage (Entra ID auth only, no keys)
   Application Insights + Log Analytics ──► requests, traces, exceptions (KQL)
```

The model only extracts the text fields. **The date and the tab are decided by plain Python**,
so they are predictable and never invented by the model.

---

## 🔁 AWS to Azure mapping

| AWS version | This repo |
|---|---|
| Lambda + Function URL | Azure Functions (Flex Consumption), HTTP trigger |
| SAM / CloudFormation stack | Bicep template (`infra/main.bicep`) |
| IAM role + GitHub OIDC | Entra ID app + federated credential, `azure/login` |
| Secrets as GitHub secrets → env vars | **Key Vault** + Key Vault references via a **managed identity** |
| Google key bundled in the zip | Google key stored in Key Vault, passed as JSON |
| CloudWatch Logs | Application Insights + Log Analytics (KQL) |
| Delete the stack | Delete the resource group (and purge the vault) |

---

## 📁 Project structure

```
expense-tracker-azure/
├── function_app.py            # Stage 1: Azure Functions entry point (/api/telegram, /api/health)
├── container_app.py           # Stage 2: FastAPI web server (/telegram, /health)
├── expense_core.py            # bot logic shared by both: parsing, dates, tabs, Sheets, Telegram
├── Dockerfile                 # Stage 2: container image
├── requirements.txt           # Stage 1 dependencies
├── requirements-container.txt # Stage 2 dependencies
├── host.json
├── .funcignore                # files left out of the deployment package
├── infra/
│   ├── main.bicep             # Stage 1: Functions, Key Vault, storage, monitoring
│   └── containerapp.bicep     # Stage 2: ACR, Container Apps, Key Vault, monitoring
├── .github/
│   ├── dependabot.yml         # weekly updates for Actions and pip packages
│   └── workflows/
│       ├── deploy.yml                 # Stage 1: manual "deploy" / "destroy"
│       ├── deploy-containerapp.yml    # Stage 2: build, push, deploy / destroy
│       └── ci.yml                     # lint, syntax, Bicep build + lint, docker build
├── docs/
│   ├── azure-setup.md         # one-time Azure setup
│   ├── containers.md          # Stage 2 guide, exercises, troubleshooting
│   └── operations.md          # runbook, KQL queries, incident playbooks
├── ruff.toml
├── .gitignore
├── LICENSE
└── README.md
```

---

## 🚀 Setup

### 1. Telegram bot

1. Open **@BotFather**, send `/newbot`, and copy the **token**.
2. Open **@userinfobot** and copy your numeric **user ID**.

### 2. Let the bot edit your Google Sheet

1. In [Google Cloud Console](https://console.cloud.google.com), create a project and enable the
   **Google Sheets API** and **Google Drive API**.
2. Create a **service account** and a **JSON key**. Keep the file private; its contents go into a GitHub secret.
3. **Share your Google Sheet with the `client_email`** in that file, as Editor.
4. Copy the sheet ID from the URL: `docs.google.com/spreadsheets/d/`**`<SHEET_ID>`**`/edit`

Your sheet needs a daily tab (default `Daily Expenses`) and month tabs named like `Dec`
(base year) and `Jan 2027` (other years), each with a header row. Columns are written **by
position**: `Date, Item, Category, Amount, Payment Mode, Paid To, Notes`.

### 3. Gemini API key

Create a key at [aistudio.google.com/apikey](https://aistudio.google.com/apikey). Model names and
free-tier limits change often; if you see a 404, update `geminiModel` in `infra/main.bicep`.

### 4. Azure and GitHub

Follow **[docs/azure-setup.md](docs/azure-setup.md)**: it creates the identity GitHub uses to
log in to Azure (no stored passwords) and lists the GitHub secrets and variables to add.

### 5. Deploy

**Actions → Deploy or destroy (Azure) → Run workflow → `deploy`.**

The workflow creates the resource group, deploys the Bicep template, uploads the code,
waits for `/api/health`, and registers the Telegram webhook. Then message your bot.

### 6. Destroy

**Actions → Deploy or destroy (Azure) → Run workflow → `destroy`.**

It removes the webhook, deletes the resource group, and purges the soft-deleted Key Vault
and Log Analytics workspace so a later deploy starts clean.

---

## 🐳 Stage 2: containers

The same bot packaged as a Docker image, stored in **Azure Container Registry**, and run on
**Azure Container Apps** with a managed identity pulling the image and reading secrets from
Key Vault. The pipeline builds the image, pushes it, and deploys in two phases.

1. Do the one-time additions in [docs/containers.md](docs/containers.md) (a GitHub variable with the
   pipeline's object ID, and two resource providers).
2. **Actions → Deploy or destroy (Container Apps) → Run workflow → `deploy`.**
3. Send your bot a message. Use **destroy** when you are done.

A bot has only one webhook, so deploying Stage 2 repoints the bot away from Stage 1.
The guide also covers running the container locally, KQL for container logs, and exercises
(scale to zero, revisions, breaking things on purpose).

---

## ⚙️ Configuration

Secrets come from GitHub (see the setup guide). Other settings are parameters in
[`infra/main.bicep`](infra/main.bicep); edit their defaults and redeploy.

| Parameter | Meaning | Default |
|---|---|---|
| `geminiModel` | Gemini model name | `gemini-3.5-flash-lite` |
| `dailyTab` | Tab for everyday purchases | `Daily Expenses` |
| `baseYear` | Year whose month tabs use the short name | `2026` |
| `monthTabFormat` | `strftime` format for month tabs in `baseYear` | `%b` → `Dec` |
| `monthTabFormatOtherYear` | Format for other years | `%b %Y` → `Jan 2027` |
| `dailyCols` / `monthlyCols` | Column order of each tab | `Date,Item,Category,Amount,Payment Mode,Paid To,Notes` |
| `appTz` | Timezone used to decide what "today" is | `Asia/Kolkata` |
| `instanceMemoryMB` | Memory per function instance | `512` |
| `dailyLogCapGb` | Daily Log Analytics ingestion cap | `1` |

Known column names are `Date`, `Item`, `Category`, `Amount`, `Payment Mode`, `Paid To` and
`Notes`; any other name is left blank.

---

## 💬 Usage examples

| You send | Saved to | Date |
|---|---|---|
| `swiggy 450 food` | Daily Expenses | today |
| `petrol 200 yesterday` | Daily Expenses | yesterday |
| `lunch 300 2 days ago` | Daily Expenses | 2 days back |
| `electricity bill 1800` | current month tab (e.g. `Dec`) | today |
| `rent 15000 5/1/2027` | `Jan 2027` | 2027-01-05 |
| `1000 phonepe to vihaa for books` | Daily Expenses | today |

```
✅ Daily Expenses: 2026-12-17 · books · Shopping · 1000.0
PhonePe · to Vihaa
[ ↩️ Undo ]
```

---

## 🔐 Security

- **No passwords in the pipeline.** GitHub logs in to Azure with OIDC; the federated credential
  only accepts this repo's `main` branch.
- **No secrets in app settings as plain text.** Secrets live in Key Vault and are resolved at
  runtime through a managed identity with the *Key Vault Secrets User* role.
- **No storage keys.** The storage account has shared-key access disabled; the app uses Entra ID.
- **Public URL, protected.** The function is anonymous because Telegram cannot send Azure
  keys, so every request must carry the Telegram secret header (`WEBHOOK_SECRET`), and only
  `ALLOWED_USER_ID` can use the bot.
- ⚠️ The pipeline identity has **Contributor + User Access Administrator on the subscription**.
  That is acceptable for a throwaway learning subscription only. See the note in
  [docs/azure-setup.md](docs/azure-setup.md) for how to tighten it.
- If your bot token leaks, send `/revoke` to @BotFather and update the GitHub secret.
- Free hosted LLM tiers may log prompts; think before sending sensitive data.

---

## 💰 Cost and cleanup

- Azure Functions Flex Consumption bills per execution and memory, and includes a monthly
  free grant; a bot used a few times a day should cost very little. Check the current
  [pricing page](https://azure.microsoft.com/pricing/details/functions/) for your region.
- Create a **budget alert** in Cost Management before you start.
- Log Analytics is capped at `dailyLogCapGb` per day and keeps data for 30 days.
- Run **destroy** when you finish a session. It deletes everything in the resource group.

---

## 🧰 Troubleshooting

See the full runbook in [docs/operations.md](docs/operations.md). Quick answers:

<details>
<summary><b>Login step fails with <code>AADSTS700213</code></b></summary>

The federated credential subject doesn't match the token. The error prints the subject Azure
received; create a credential with exactly that value (see step 5 in the setup guide).
</details>

<details>
<summary><b>Bot is silent</b></summary>

Check `curl https://<host>/api/health` and Telegram's `getWebhookInfo`. A 403 means the secret
header doesn't match: re-run **deploy**, which re-registers the webhook.
</details>

<details>
<summary><b>Gemini returns 404 or 429</b></summary>

404: the model name isn't available to your key; change `geminiModel`. 429: free-tier rate limit; wait a minute.
</details>

<details>
<summary><b>Settings show <code>@Microsoft.KeyVault(...)</code> instead of the value</b></summary>

The Key Vault reference isn't resolving. Check the managed identity's role on the vault,
wait a few minutes after a fresh deployment, then restart the function app.
</details>

<details>
<summary><b>Deploy fails with <code>VaultAlreadyExists</code></b></summary>

A previous destroy left a soft-deleted vault. Run
`az keyvault purge --name <name> --location <region>` and deploy again.
</details>

---

## 🗺️ Roadmap

1. ✅ **Stage 1:** Azure Functions + Bicep + Key Vault + managed identity + Application Insights (this repo)
2. ✅ **Stage 2:** containerize the bot, push to Azure Container Registry, run on Azure Container Apps ([guide](docs/containers.md))
3. ⬜ **Stage 3:** run it on AKS with a Helm chart, Flux CD (GitOps), ingress, Prometheus and Grafana
4. ⬜ **Stage 4:** break it on purpose, troubleshoot with KQL and `kubectl`, and write runbooks

---

## 📄 License

Released under the [MIT License](LICENSE).
