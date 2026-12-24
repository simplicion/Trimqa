FROM node:20-alpine
RUN apk add --no-cache docker-cli ffmpeg openssl libc6-compat tar
RUN npm install -g tsx

WORKDIR /app
COPY package.json tsconfig.json ./
COPY src ./src

ENV NODE_ENV=production
CMD ["tsx", "src/index.ts"]
