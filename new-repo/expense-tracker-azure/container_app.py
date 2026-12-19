"""Web server for the container version (FastAPI + uvicorn).

POST /telegram   Telegram webhook (protected by a secret header)
GET  /health     liveness / readiness check

The bot logic is shared with the Azure Functions version (expense_core.py).
"""
import hmac
import logging

from fastapi import FastAPI, Header, Request, Response
from starlette.concurrency import run_in_threadpool

import expense_core as core

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")

# No interactive docs: the app only has two endpoints and one is public
app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)


@app.get("/health")
def health():
    return {"status": "ok"}


@app.post("/telegram")
async def telegram(
    request: Request,
    x_telegram_bot_api_secret_token: str | None = Header(default=None),
):
    # The URL is public, so every request must carry the secret set in setWebhook
    if not hmac.compare_digest(x_telegram_bot_api_secret_token or "", core.WEBHOOK_SECRET):
        logging.warning("rejected: secret header missing or wrong")
        return Response("forbidden", status_code=403)

    try:
        update = await request.json()
    except ValueError:
        return Response("bad request", status_code=400)

    # handle_update does blocking I/O (Gemini, Google Sheets, Telegram): keep it off the event loop
    await run_in_threadpool(core.handle_update, update)
    return Response("ok", status_code=200)  # always 200: no Telegram retries
