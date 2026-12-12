# Copy this file to .env and fill in your own values. Never commit .env.

# Telegram
BOT_TOKEN=your-telegram-bot-token
ALLOWED_USER_ID=your-numeric-telegram-id

# Google Sheet (the long ID from the sheet URL, between /d/ and /edit)
SHEET_ID=your-google-sheet-id

# Local model served by Ollama
MODEL=qwen2.5:3b

# Tab for everyday purchases
DAILY_TAB=Daily Expenses

# Month tabs. Dates in BASE_YEAR use MONTH_TAB_FORMAT (-> "Dec"),
# other years use MONTH_TAB_FORMAT_OTHER_YEAR (-> "Jan 2027").
BASE_YEAR=2026
MONTH_TAB_FORMAT=%b
MONTH_TAB_FORMAT_OTHER_YEAR=%b %Y

# Column order of each tab (must match your header rows).
# Known names: Date, Item, Category, Amount. Others are left blank.
DAILY_COLS=Date,Item,Category,Amount
MONTHLY_COLS=Date,Item,Category,Amount

# Optional: path to the Google service-account key (default: ./creds.json)
# CREDS_PATH=/path/to/creds.json