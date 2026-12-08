FROM python:3.12-slim

WORKDIR /app

COPY backend/requirements.txt /app/backend/requirements.txt
RUN pip install --no-cache-dir -r /app/backend/requirements.txt

COPY shared /app/shared
COPY backend /app/backend
COPY web /app/web

ENV PYTHONPATH=/app/backend
ENV LUZANG_HOST=0.0.0.0
ENV LUZANG_PORT=8000

EXPOSE 8000

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
