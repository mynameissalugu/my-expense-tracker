<div align="center">

# 💸 Expense Agent

**Log expenses to Google Sheets with a one-line Telegram message.**
Free, private, and powered by a local LLM.

![Python](https://img.shields.io/badge/python-3.9%2B-blue?logo=python&logoColor=white)
![Telegram](https://img.shields.io/badge/Telegram-bot-26A5E4?logo=telegram&logoColor=white)
![Google Sheets](https://img.shields.io/badge/Google-Sheets-34A853?logo=googlesheets&logoColor=white)
![Ollama](https://img.shields.io/badge/LLM-Ollama-black)
![License](https://img.shields.io/badge/license-MIT-green)

</div>

---

## 📖 Table of contents

- [What it does](#-what-it-does)
- [How it works](#-how-it-works)
- [Quick start](#-quick-start)
- [Configuration](#%EF%B8%8F-configuration)
- [Usage examples](#-usage-examples)
- [Project structure](#-project-structure)
- [Security](#-security)
- [Limitations and FAQ](#-limitations-and-faq)
- [License](#-license)

---

## ✨ What it does

Stop opening your spreadsheet every time you spend money. Send a short message
to your own Telegram bot and the expense lands in the right tab of your Google Sheet.

- 💬 **One-line entries**: `swiggy 450 food`
- 🗂️ **Automatic tab selection**: everyday purchases go to your daily tab, bills and
  investments go to the month tab matching the date
- 📅 **Smart dates**: `today`, `yesterday`, `2 days ago`, `last friday`, `2027-01-05`, `5/1/2027`
- ↩️ **Undo button** on every confirmation
- 🔒 **Private**: runs a local model with [Ollama](https://ollama.com), and only answers your Telegram user ID
- 🆓 **Free**: no paid APIs

---

## 🔧 How it works

```
 You (Telegram)
      │  "swiggy 450 food"
      ▼
 ┌─────────────┐   item, category, amount   ┌──────────────────┐
 │   Ollama    │ ─────────────────────────► │      Python      │
 │ (local LLM) │                            │ date + tab logic │
 └─────────────┘                            └────────┬─────────┘
                                                     │ append row
                                                     ▼
                                            ┌──────────────────┐
                                            │   Google Sheet   │
                                            └──────────────────┘
```

The model only extracts **item, category and amount** and guesses whether the
entry is *daily* or *monthly*. The **date and the tab are decided by plain Python
code**, so they are predictable and never invented by the model.

---

## 🚀 Quick start

### Requirements

- Python 3.9+
- [Ollama](https://ollama.com/download) with a small model: `ollama pull qwen2.5:3b`
- A Telegram account and a Google account

### 1. Create the Telegram bot

1. Open **@BotFather** in Telegram, send `/newbot`, and copy the **token**.
2. Open **@userinfobot** and copy your numeric **user ID**.

### 2. Give the bot access to your Google Sheet

1. In [Google Cloud Console](https://console.cloud.google.com), create a project.
2. Enable the **Google Sheets API** and the **Google Drive API**.
3. Create a **service account**, add a **JSON key**, and save it as `creds.json` in this folder.
4. Copy the `client_email` from `creds.json` and **share your Google Sheet with it as Editor**.
5. Copy the sheet ID from the URL: `docs.google.com/spreadsheets/d/`**`<SHEET_ID>`**`/edit`

### 3. Install

```bash
git clone https://github.com/YOUR_USERNAME/expense-agent.git
cd expense-agent
pip3 install -r requirements.txt
cp .env.example .env        # then fill in your values
```

### 4. Run

Make sure the Ollama app is running, then:

```bash
python3 telegram_agent.py
```

> 💡 To stop your Mac from sleeping while the bot runs:
> `caffeinate -i python3 telegram_agent.py`

Send a message to your bot in Telegram. You should see a ✅ confirmation and a new row in your sheet.

---

## ⚙️ Configuration

All settings live in `.env` (copy `.env.example` to get started).

| Variable | Description | Default |
|---|---|---|
| `BOT_TOKEN` | Telegram bot token | *required* |
| `ALLOWED_USER_ID` | The only Telegram user allowed to use the bot | *required* |
| `SHEET_ID` | Google Sheet ID | *required* |
| `MODEL` | Ollama model name | `qwen2.5:3b` |
| `DAILY_TAB` | Tab for everyday purchases | `Daily Expenses` |
| `BASE_YEAR` | Year whose month tabs use the short name | current year |
| `MONTH_TAB_FORMAT` | `strftime` format for month tabs in `BASE_YEAR` | `%b` → `Dec` |
| `MONTH_TAB_FORMAT_OTHER_YEAR` | Format for other years | `%b %Y` → `Jan 2027` |
| `DAILY_COLS` | Column order of the daily tab | `Date,Item,Category,Amount` |
| `MONTHLY_COLS` | Column order of month tabs | `Date,Item,Category,Amount` |
| `CREDS_PATH` | Path to the service-account key | `./creds.json` |

**Columns are written by position**, so the lists must match your header rows.
Known names are `Date`, `Item`, `Category` and `Amount`; any other name is left blank.
For example, a tab with `Date | Item | Amount | Notes` uses `DAILY_COLS=Date,Item,Amount,Notes`.

---

## 💬 Usage examples

| You send | Saved to | Date |
|---|---|---|
| `swiggy 450 food` | Daily Expenses | today |
| `petrol 200 yesterday` | Daily Expenses | yesterday |
| `lunch 300 2 days ago` | Daily Expenses | 2 days back |
| `electricity bill 1800` | current month tab (e.g. `Dec`) | today |
| `rent 15000 5/1/2027` | `Jan 2027` | 2027-01-05 |

The bot replies with what it saved, plus an **↩️ Undo** button:

```
✅ Daily Expenses: 2026-12-12 · swiggy · food · 450.0
[ ↩️ Undo ]
```

---

## 📁 Project structure

```
expense-agent/
├── telegram_agent.py      # the bot
├── requirements.txt       # Python dependencies
├── .env.example           # configuration template
├── .gitignore             # keeps secrets out of git
├── .github/workflows/
│   └── ci.yml             # lint + syntax check on every push
└── README.md
```

Not in the repo (gitignored): `.env` and `creds.json`.

---

## 🔐 Security

- ❌ **Never commit** `.env` or `creds.json`. Both are listed in `.gitignore`.
- 🔑 If your bot token leaks, send `/revoke` to @BotFather and update `.env`.
- 🗝️ If the Google key leaks, delete it in Cloud Console and create a new one.
- 🙈 Keep your Google Sheet private and share it only with the service account.
- 👤 The bot ignores every Telegram user except `ALLOWED_USER_ID`.

---

## ❓ Limitations and FAQ

<details>
<summary><b>Can GitHub Actions run the bot?</b></summary>

No. Actions jobs are short-lived and have no access to a local model, while the bot
must keep running. The included workflow only lints the code. Run the bot on a
machine that stays on, with Ollama running.
</details>

<details>
<summary><b>The bot put an entry in the wrong tab.</b></summary>

The daily-vs-monthly decision comes from a small model and is occasionally wrong.
Tap **Undo**, try a larger model (`ollama pull qwen2.5:7b`, then set `MODEL`), or add
examples to the `SYSTEM` prompt in `telegram_agent.py`.
</details>

<details>
<summary><b>"No tab named ..." error</b></summary>

The tab name must match your sheet (case and extra spaces are ignored). Check
`DAILY_TAB`, `BASE_YEAR` and the month format settings.
</details>

<details>
<summary><b>Rows land in the wrong place</b></summary>

`append_row` adds after the last row of the table. Keep totals and notes out of the
area directly below your data.
</details>

<details>
<summary><b>I get an <code>invalid_grant</code> error</b></summary>

Your computer's clock is wrong. Turn on automatic date and time in your system settings.
</details>

---

## 📄 License

Released under the [MIT License](LICENSE).