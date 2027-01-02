FROM node:22-alpine
RUN apk add --no-cache git docker-cli docker-cli-compose
WORKDIR /app
COPY server.js subjects.json models.json glossary.json ./
COPY public ./public
COPY cases ./cases
ENV DATA_DIR=/data CASE_HOST=host.docker.internal
EXPOSE 7071
HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=5 \
  CMD wget -qO- http://127.0.0.1:7071/healthz || exit 1
CMD ["node", "server.js"]
