# Apple's PIR reference server (apple/pir-service-example, Apache-2.0), built from a pinned commit.
# README states: requires Swift 6.1+, 64-bit little-endian Linux/macOS; "not for production" as shipped.
# STATUS: not built on the development machine (no Docker). Verify before use.
ARG SWIFT_IMAGE=swift:6.1-noble
FROM ${SWIFT_IMAGE} AS build
ARG PIR_COMMIT
RUN test -n "$PIR_COMMIT" || (echo "PIR_COMMIT required" && exit 1)
RUN git clone https://github.com/apple/pir-service-example.git /src && cd /src && git checkout "$PIR_COMMIT"
WORKDIR /src
RUN swift build -c release

FROM ${SWIFT_IMAGE}-slim
RUN useradd --system --uid 10004 pir
COPY --from=build /src/.build/release/PIRService /usr/local/bin/PIRService
COPY --from=build /src/.build/release/PIRProcessDatabase /usr/local/bin/PIRProcessDatabase
COPY entrypoint.sh service-config.template.json url-config.template.json /opt/pir/
USER pir
EXPOSE 8080
ENTRYPOINT ["/opt/pir/entrypoint.sh"]
