# Bebineem Sync Server (ببینیم)

Real-time watch-party signaling, playback synchronization, Persian subtitle relay, voice chat relay, and polling server for **[Bebineem App](https://github.com/hiddenpni-maker/bebineem-app)**.

> Looking for the Android / Windows application? Visit [**hiddenpni-maker/bebineem-app**](https://github.com/hiddenpni-maker/bebineem-app).

## Features

- **Room & Host Controls:** Create/join watch rooms with approval queue, host-only playback control, chat lock, playlist queue, and live polls.
- **Smooth Playback Sync:** Broadcasts playback state, buffering pauses, subtitle files, and subtitle timing offsets across participants.
- **Voice & Relay Transport:** Built-in Socket.IO WSS relay for voice notes, push-to-talk audio, and local media chunk relay without peer-to-peer NAT failures.
- **Health & Config Endpoints:** `GET /`, `GET /health`, and `GET /ice-config`.

## Environment Variables

Copy `.env.example` to `.env` if needed:

- `PORT` — HTTP/WebSocket port (default: `3000`)
- `MAX_ROOMS` — Maximum concurrent active rooms (default: `150`)
- `ALLOWED_ORIGINS` — Comma-separated CORS allowlist (defaults to `https://hiddenpni-maker.github.io`, localhost dev origins)
- `PROTOCOL_COMPAT` — Keep legacy v2.9 compatibility (`1` by default, set `0` when all clients use v3.0+)

## Local Development & Build

```bash
npm ci
npm run typecheck
npm run build
npm start
```

For Railway / Render deployment, use the included `Dockerfile`, `railway.json`, or `render.yaml` (`DEPLOY_FREE.md`).
