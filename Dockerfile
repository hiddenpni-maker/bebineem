# Multi-stage production Dockerfile for Bebineem Sync Server
# Works out-of-the-box on Hugging Face Spaces (port 7860), Render, Liara, and any VPS.

FROM node:20-alpine AS builder
WORKDIR /app

COPY package*.json tsconfig.json ./
RUN npm install

COPY src ./src
RUN npm run build

FROM node:20-alpine AS runner
WORKDIR /app

ENV NODE_ENV=production
# Hugging Face Spaces routes traffic to port 7860 by default;
# Render/other platforms override PORT automatically.
ENV PORT=7860

COPY package*.json ./
RUN npm install --omit=dev

COPY --from=builder /app/dist ./dist

EXPOSE 7860
CMD ["node", "dist/index.js"]
