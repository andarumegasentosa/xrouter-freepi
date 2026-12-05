FROM scratch

# Static Go binary — no libc needed
COPY bin/xrouter-linux-amd64 /xrouter

ENV DATA_DIR=/data
WORKDIR /app

EXPOSE 8080

ENTRYPOINT ["/xrouter"]
