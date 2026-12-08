# Build context: backend/  -- one-shot job: fetch sources, build, sign, activate.
FROM python:3.12-slim
RUN useradd --system --uid 10002 pipeline && pip install --no-cache-dir "cryptography>=44,<51" "idna>=3.7"
WORKDIR /app
COPY blocklist-pipeline/ironguard_pipeline ./ironguard_pipeline
COPY blocklist-pipeline/config ./config
USER pipeline
CMD ["sh", "-c", "python -m ironguard_pipeline fetch --config config --cache /srv/cache && \
  python -m ironguard_pipeline build --config config --cache /srv/cache --releases /srv/releases \
  --key /run/secrets/signing_key --pub /etc/ironguard/signing_pub.json"]
