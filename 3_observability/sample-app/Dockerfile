# Sample tenant app image. opentelemetry-bootstrap installs the instrumentation
# packages matching the installed libraries (Flask, logging, ...).
FROM python:3.13-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt && opentelemetry-bootstrap -a install
COPY app.py .
# Non-root, so it runs under Pod Security "restricted".
USER 10001
EXPOSE 8080
# ponytail: Flask dev server is fine for a demo; use gunicorn (with OTel post_fork hook) in prod.
CMD ["opentelemetry-instrument", "flask", "--app", "app", "run", "--host", "0.0.0.0", "--port", "8080"]
