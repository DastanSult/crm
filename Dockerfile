# Образ CRM для сервера. Собирается из server/setup.sh, вручную ничего запускать не нужно.
FROM python:3.13-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 TZ=Asia/Bishkek CRM_DB=/data/crm.db
WORKDIR /app/backend
COPY backend/requirements.txt .
RUN pip install --no-cache-dir --root-user-action=ignore -r requirements.txt
COPY backend/app app
COPY web /app/web
USER 10001:10001
CMD ["python", "-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
