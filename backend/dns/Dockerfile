# Build context: backend/ -- one-shot job: sync verified release + enrolled ClientIDs into AdGuard Home.
FROM python:3.12-slim
RUN useradd --system --uid 10003 dnssync && pip install --no-cache-dir "cryptography>=44,<51"
WORKDIR /app
COPY blocklist-pipeline/ironguard_pipeline ./ironguard_pipeline
COPY control-plane/ironguard_control ./ironguard_control
COPY dns/sync_adguard.py dns/probe.py ./dns/
USER dnssync
CMD ["python", "dns/sync_adguard.py"]
