# Build context: backend/
FROM python:3.12-slim AS base
# Pin by digest at deploy time: FROM python:3.12-slim@sha256:<digest>
RUN useradd --system --uid 10001 ironguard && pip install --no-cache-dir "cryptography>=44,<51" "gunicorn>=23,<24"
WORKDIR /app
COPY blocklist-pipeline/ironguard_pipeline ./ironguard_pipeline
COPY control-plane/ironguard_control ./ironguard_control
USER ironguard
EXPOSE 8787
CMD ["gunicorn", "--bind", "0.0.0.0:8787", "--workers", "2", "--threads", "4", "--access-logfile", "-", \
     "--access-logformat", "%(t)s %(m)s %(U)s %(s)s %(L)s", "ironguard_control.serve:application"]
