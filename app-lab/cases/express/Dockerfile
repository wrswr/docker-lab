FROM node:22.14-alpine
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund && npm cache clean --force
COPY server.js ./
USER node
EXPOSE 3000
HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=12 CMD wget -qO- http://127.0.0.1:3000/health || exit 1
CMD ["node", "server.js"]
