FROM node:20-alpine AS builder
WORKDIR /app

COPY package*.json tsconfig.json ./
RUN npm install

RUN mkdir -p src/types src/rooms src/socket
COPY index.ts ./src/index.ts
COPY room.ts ./src/types/room.ts
COPY roomManager.ts ./src/rooms/roomManager.ts
COPY registerHandlers.ts ./src/socket/registerHandlers.ts

RUN npm run build

FROM node:20-alpine AS runner
WORKDIR /app

ENV NODE_ENV=production
ENV PORT=7860

COPY package*.json ./
RUN npm install --omit=dev
COPY --from=builder /app/dist ./dist

EXPOSE 7860
CMD ["node", "dist/index.js"]
