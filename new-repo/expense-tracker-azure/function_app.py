"""Azure Functions entry point (Python v2 programming model).

POST /api/telegram   Telegram webhook (protected by a secret header)
GET  /api/health     simple liveness check
"""
import logging

import azure.functions as func

import expense_core as core

app = func.FunctionApp(http_auth_level=func.AuthLevel.ANONYMOUS)


@app.route(route="health", methods=["GET"])
def health(req: func.HttpRequest) -> func.HttpResponse:
    return func.HttpResponse("ok", status_code=200)


@app.route(route="telegram", methods=["POST"])
def telegram(req: func.HttpRequest) -> func.HttpResponse:
    # The URL is public, so every request must carry the secret set in setWebhook
    if req.headers.get("x-telegram-bot-api-secret-token") != core.WEBHOOK_SECRET:
        logging.warning("rejected: secret header missing or wrong")
        return func.HttpResponse("forbidden", status_code=403)

    try:
        update = req.get_json()
    except ValueError:
        return func.HttpResponse("bad request", status_code=400)

    core.handle_update(update)
    return func.HttpResponse("ok", status_code=200)  # always 200: no Telegram retries
