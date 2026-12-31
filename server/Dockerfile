# Un file solo e nessuna dipendenza: niente multi-stage, non c'è nulla da compilare.
FROM node:22-alpine
WORKDIR /app
COPY server.js .
USER node
EXPOSE 3000
CMD ["node", "server.js"]
