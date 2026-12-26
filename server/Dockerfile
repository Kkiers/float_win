FROM node:22-alpine

WORKDIR /app
COPY sync-server.mjs ./

ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=8787 \
    DATA_DIR=/data

RUN mkdir -p /data && chown node:node /data
USER node
VOLUME ["/data"]
EXPOSE 8787

CMD ["node", "sync-server.mjs"]
