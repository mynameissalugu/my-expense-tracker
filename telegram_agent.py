"""Telegram bot that logs expenses into a Google Sheet.

Message -> local LLM (Ollama) extracts item/category/amount -> Python decides
the date and the tab -> row is appended through the Google Sheets API.
All settings come from environment variables (see .env.example).
"""
import os
import re
import json
import asyncio
import datetime

import gspread
import ollama
from dotenv import load_dotenv
from telegram import Update, InlineKeyboardButton, InlineKeyboardMarkup
from telegram.ext import (ApplicationBuilder, MessageHandler,
                          CallbackQueryHandler, filters, ContextTypes)

load_dotenv()

# ---------- Configuration (all from environment) ----------
BOT_TOKEN = os.environ["BOT_TOKEN"]
ALLOWED_USER_ID = int(os.environ["ALLOWED_USER_ID"])
SHEET_ID = os.environ["SHEET_ID"]
MODEL = os.environ.get("MODEL", "qwen2.5:3b")
CREDS = os.environ.get(
    "CREDS_PATH",
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "creds.json"),
)

# Tab used for everyday purchases
DAILY_TAB = os.environ.get("DAILY_TAB", "Daily Expenses")

# Month tabs: strftime formats. Dates in BASE_YEAR use MONTH_TAB_FORMAT
# (e.g. "Dec"); dates in any other year use MONTH_TAB_FORMAT_OTHER_YEAR
# (e.g. "Jan 2027"). If all your month tabs look the same, set both equal.
BASE_YEAR = int(os.environ.get("BASE_YEAR", datetime.date.today().year))
MONTH_TAB_FORMAT = os.environ.get("MONTH_TAB_FORMAT", "%b")
MONTH_TAB_FORMAT_OTHER_YEAR = os.environ.get("MONTH_TAB_FORMAT_OTHER_YEAR", "%b %Y")

# Column order must match the header row of each tab.
# Known names: Date, Item, Category, Amount. Unknown names are left blank.
def _cols(name, default):
    return [c.strip() for c in os.environ.get(name, default).split(",")]

DAILY_COLS = _cols("DAILY_COLS", "Date,Item,Category,Amount")
MONTHLY_COLS = _cols("MONTHLY_COLS", "Date,Item,Category,Amount")

SYSTEM = """You log expenses from a short message.
"kind": "daily" for everyday purchases (food, shopping, online orders,
transport), or "monthly" for rent, bills, EMI, construction, investments.
Extract: item (a short name, no numbers or date words in it), category, amount (number).
Reply ONLY with JSON: {"kind": "...", "item": "...", "category": "...", "amount": 0}"""

sheet = gspread.service_account(filename=CREDS).open_by_key(SHEET_ID)

WEEKDAYS = ["monday", "tuesday", "wednesday", "thursday",
            "friday", "saturday", "sunday"]


# ---------- Helpers ----------
def norm(s):
    return " ".join(s.lower().split())


def month_tab(d):
    fmt = MONTH_TAB_FORMAT if d.year == BASE_YEAR else MONTH_TAB_FORMAT_OTHER_YEAR
    return d.strftime(fmt)


def get_date(msg):
    """Work out the expense date from the message. Never asks the model."""
    today = datetime.date.today()
    m = msg.lower()
    if "day before yesterday" in m:
        return today - datetime.timedelta(days=2)
    if "yesterday" in m:
        return today - datetime.timedelta(days=1)
    ago = re.search(r"\b(\d+)\s*days?\s*ago\b", m)
    if ago:
        return today - datetime.timedelta(days=int(ago.group(1)))
    for i, name in enumerate(WEEKDAYS):
        if re.search(rf"\b{name}\b", m):
            back = (today.weekday() - i) % 7 or 7   # most recent past weekday
            return today - datetime.timedelta(days=back)
    iso = re.search(r"\b(\d{4})-(\d{1,2})-(\d{1,2})\b", m)
    if iso:
        return datetime.date(*map(int, iso.groups()))
    dm = re.search(r"\b(\d{1,2})[/-](\d{1,2})(?:[/-](\d{2,4}))?\b", m)  # day/month[/year]
    if dm:
        day, month, year = dm.groups()
        year = int(year) if year else today.year
        if year < 100:
            year += 2000
        return datetime.date(year, int(month), int(day))
    return today  # also covers the word "today"


DATE_WORDS = (r"\b(today|yesterday|day before yesterday|\d+\s*days?\s*ago|last|on|"
              + "|".join(WEEKDAYS) + r")\b")


def clean_item(item):
    item = re.sub(r"\d{1,4}[/-]\d{1,2}([/-]\d{2,4})?", "", item)
    item = re.sub(DATE_WORDS, "", item, flags=re.I)
    item = re.sub(r"\b\d+(\.\d+)?\b", "", item)
    return " ".join(item.split())


def parse(msg):
    r = ollama.chat(
        model=MODEL, format="json",
        messages=[{"role": "system", "content": SYSTEM},
                  {"role": "user", "content": msg}],
    )
    return json.loads(r["message"]["content"])


def save(msg):
    d = parse(msg)
    amount = float(d.get("amount") or 0)
    if amount <= 0:
        raise ValueError("I couldn't find an amount in that message.")

    date = get_date(msg)

    if d.get("kind") == "daily":
        wanted, cols = DAILY_TAB, DAILY_COLS
    else:
        wanted, cols = month_tab(date), MONTHLY_COLS

    tabs = {norm(ws.title): ws for ws in sheet.worksheets()}  # fresh every time
    ws = tabs.get(norm(wanted))
    if ws is None:
        raise ValueError(f"No tab named '{wanted}' in the sheet.")

    values = {
        "Date": date.isoformat(),
        "Item": clean_item(d.get("item", "")),
        "Category": d.get("category", ""),
        "Amount": amount,
    }
    row = [values.get(c, "") for c in cols]
    resp = ws.append_row(row, value_input_option="USER_ENTERED")
    row_num = int(re.search(r"!\D*(\d+)", resp["updates"]["updatedRange"]).group(1))
    return ws.title, values, row_num


def undo(tab, row_num):
    sheet.worksheet(tab).delete_rows(row_num)


# ---------- Telegram handlers ----------
async def on_message(update: Update, ctx: ContextTypes.DEFAULT_TYPE):
    if update.effective_user.id != ALLOWED_USER_ID:
        return
    try:
        tab, v, n = await asyncio.to_thread(save, update.message.text)
        kb = InlineKeyboardMarkup(
            [[InlineKeyboardButton("↩️ Undo", callback_data=f"undo|{tab}|{n}")]])
        await update.message.reply_text(
            f"✅ {tab}: {v['Date']} · {v['Item']} · {v['Category']} · {v['Amount']}",
            reply_markup=kb)
    except Exception as e:
        await update.message.reply_text(f"⚠️ {e}")


async def on_button(update: Update, ctx: ContextTypes.DEFAULT_TYPE):
    q = update.callback_query
    if q.from_user.id != ALLOWED_USER_ID:
        return
    _, tab, n = q.data.split("|")
    try:
        await asyncio.to_thread(undo, tab, int(n))
        await q.edit_message_text("↩️ Removed.")
    except Exception as e:
        await q.edit_message_text(f"⚠️ Undo failed: {e}")


def main():
    app = ApplicationBuilder().token(BOT_TOKEN).build()
    app.add_handler(MessageHandler(filters.TEXT & ~filters.COMMAND, on_message))
    app.add_handler(CallbackQueryHandler(on_button))
    print("Bot running. Press Ctrl+C to stop.")
    app.run_polling()


if __name__ == "__main__":
    main()
