FROM scratch

# Static Go binary — no libc needed
COPY bin/xrouter-linux-amd64 /xrouter

ENV DATA_DIR=/data
WORKDIR /app

EXPOSE 8080

# Static HTTP liveness probe (scratch image: no shell, no curl)
# GET /api/health on $PORT must answer 2xx.
COPY bin/healthprobe /healthprobe
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 CMD ["/healthprobe"]

ENTRYPOINT ["/xrouter"]
