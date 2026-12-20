# Freon TankTracker server image. Data (SQLite database, photos, scan snapshots
# and the SMS code key) lives in /data: mount a volume there and back it up.
FROM node:22.23.5-bookworm-slim

WORKDIR /app
ENV NODE_ENV=production DATA_DIR=/data PORT=3000

COPY package.json package-lock.json ./
COPY scripts ./scripts
# postinstall copies jsQR and Leaflet into public/vendor, so create it first
RUN mkdir -p public && npm ci --omit=dev --no-audit --no-fund && npm cache clean --force

COPY server ./server
COPY public ./public
RUN node scripts/vendor.js \
 && mkdir -p /data && chown node:node /data

USER node
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:3000/api/config').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "--disable-warning=ExperimentalWarning", "server/index.js"]
