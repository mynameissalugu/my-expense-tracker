FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

# Dependencies first, so this layer is cached until requirements change
COPY requirements-container.txt .
RUN pip install --no-cache-dir -r requirements-container.txt

COPY expense_core.py container_app.py ./

# Run as a non-root user
RUN useradd --create-home --uid 10001 appuser
USER appuser

EXPOSE 8000
CMD ["uvicorn", "container_app:app", "--host", "0.0.0.0", "--port", "8000"]
