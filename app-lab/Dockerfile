FROM node:22-alpine
RUN apk add --no-cache git docker-cli docker-cli-compose
WORKDIR /app
COPY server.js subjects.json models.json glossary.json ./
COPY public ./public
COPY cases ./cases
ENV DATA_DIR=/data CASE_HOST=host.docker.internal
EXPOSE 7071
CMD ["node", "server.js"]
