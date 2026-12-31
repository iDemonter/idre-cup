FROM node:22-alpine

WORKDIR /app
ENV NODE_ENV=production

COPY package.json server.js phones.js page.html phone.html answer.html style.css ./
# Том получает владельца этой папки: процесс работает не от root.
RUN mkdir /data && chown node:node /data

USER node
EXPOSE 8081
CMD ["node", "server.js"]
