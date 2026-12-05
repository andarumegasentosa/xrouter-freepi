FROM node:20-alpine

WORKDIR /app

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

EXPOSE 3000

CMD ["node", "custom-server.js"]
