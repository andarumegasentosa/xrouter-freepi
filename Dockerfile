FROM node:24-bookworm-slim

WORKDIR /app

# fc-list/fonts: sharp renders SVG text for the voucher anti-abuse engine; without
# fontconfig it logs "Cannot load default config file" and falls back to a degraded face.
RUN apt-get update \
 && apt-get install -y --no-install-recommends fontconfig \
 && rm -rf /var/lib/apt/lists/*

# Copy standalone build (already self-contained: src/, scripts/, node_modules/, .next/)
COPY xrouter-standalone.tar.gz /tmp/
RUN mkdir -p /app && tar -xzf /tmp/xrouter-standalone.tar.gz -C /app && rm /tmp/xrouter-standalone.tar.gz

# Persistent data dir (sqlite DB, uploads)
ENV DATA_DIR=/app/data
RUN mkdir -p /app/data

ENV NODE_ENV=production
ENV PORT=3000
ENV HOSTNAME=0.0.0.0
ENV TRUST_PROXY=true
ENV NODE_OPTIONS="--expose-gc --max-old-space-size=512 --disable-warning=MODULE_TYPELESS_PACKAGE_JSON"

EXPOSE 3000

# Liveness: node answers /api/health. 503 = auth guard fail-closed, process still alive.
HEALTHCHECK --interval=30s --timeout=10s --start-period=20s --retries=3 \
  CMD node -e 'const h=require("http");const r=h.get({host:"127.0.0.1",port:Number(process.env.PORT||3000),path:"/api/health",timeout:8000},res=>{process.exit([200,204,503].includes(res.statusCode)?0:1)});r.on("error",()=>process.exit(1));r.on("timeout",()=>{r.destroy();process.exit(1)})'

CMD ["node", "custom-server.js"]
