# Small, and no build toolchain in the final image.
FROM python:3.12-slim

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .

# The image carries no configuration. APPCONFIG_ENDPOINT, AZURE_CLIENT_ID and
# CONFIG_LABEL come from the container app; everything the page displays is
# read from App Configuration at request time.
ARG BUILD_SHA=unknown
ENV BUILD_SHA=$BUILD_SHA

EXPOSE 8080
CMD ["gunicorn", "--bind", "0.0.0.0:8080", "--workers", "1", "--threads", "4", "app:app"]
