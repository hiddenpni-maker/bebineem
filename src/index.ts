import 'dotenv/config';
import http from 'http';
import express from 'express';
import cors from 'cors';
import { Server } from 'socket.io';
import { RoomManager } from './rooms/roomManager';
import { registerSocketHandlers } from './socket/registerHandlers';

const PORT = Number(process.env.PORT || 3000);
const CORS_ORIGIN = process.env.CORS_ORIGIN || '*';
const MAX_SUBTITLE_BYTES = Number(process.env.MAX_SUBTITLE_BYTES || 524288);
const ROOM_IDLE_TTL_MS = Number(process.env.ROOM_IDLE_TTL_MS || 7200000);

const app = express();
app.use(cors({ origin: CORS_ORIGIN }));
app.use(express.json({ limit: '256kb' }));
app.use((_req, res, next) => {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('X-Frame-Options', 'DENY');
  res.setHeader('Referrer-Policy', 'no-referrer');
  next();
});

const roomManager = new RoomManager(ROOM_IDLE_TTL_MS);

interface IceServerEntry {
  urls: string | string[];
  username?: string;
  credential?: string;
}

let cachedMeteredServers: { expiresAt: number; servers: IceServerEntry[] } | null = null;

async function getIceServers(): Promise<IceServerEntry[]> {
  const servers: IceServerEntry[] = [
    { urls: 'stun:stun.l.google.com:19302' },
    { urls: 'stun:stun1.l.google.com:19302' },
    { urls: 'stun:stun.cloudflare.com:3478' },
    { urls: 'stun:stun.expressturn.com:3478' },
  ];

  // Primary TURN (e.g. ExpressTURN via Railway env vars)
  const turnUsername = (process.env.TURN_USERNAME || '').trim();
  const turnCredential = (process.env.TURN_CREDENTIAL || '').trim();
  if (turnUsername && turnCredential) {
    const rawUrls = (process.env.TURN_URLS || '').trim();
    const urls = rawUrls
      ? rawUrls.split(',').map((u) => u.trim()).filter(Boolean)
      : [
          'turn:free.expressturn.com:3478?transport=udp',
          'turn:free.expressturn.com:3478?transport=tcp',
        ];
    servers.push({
      urls,
      username: turnUsername,
      credential: turnCredential,
    });
  }

  // Optional Metered Open Relay (port 443 TURNS/TLS) via Railway env vars
  const meteredKey = (process.env.METERED_API_KEY || '').trim();
  const meteredApp = (process.env.METERED_APP_NAME || '').trim();
  if (meteredKey && meteredApp) {
    const now = Date.now();
    if (cachedMeteredServers && cachedMeteredServers.expiresAt > now) {
      servers.push(...cachedMeteredServers.servers);
    } else {
      try {
        const resp = await fetch(
          `https://${encodeURIComponent(meteredApp)}.metered.live/api/v1/turn/credentials?apiKey=${encodeURIComponent(meteredKey)}`
        );
        if (resp.ok) {
          const data = (await resp.json()) as IceServerEntry[];
          if (Array.isArray(data) && data.length > 0) {
            cachedMeteredServers = { expiresAt: now + 10 * 60 * 1000, servers: data };
            servers.push(...data);
          }
        }
      } catch (_) {
        // Ignore transient Metered fetch errors and fall back to configured TURN/STUN
      }
    }
  }

  return servers;
}

app.get('/health', (_req, res) => {
  const activeRooms = roomManager.getRoomCount();
  res.json({
    ok: true,
    service: 'bebineem-server',
    version: '2.9.4',
    status: 'ok',
    turnConfigured: Boolean(
      (process.env.TURN_USERNAME && process.env.TURN_CREDENTIAL) ||
        (process.env.METERED_API_KEY && process.env.METERED_APP_NAME)
    ),
    rooms: activeRooms,
    activeRooms,
    uptime: Math.floor(process.uptime()),
    serverTimeMs: Date.now(),
  });
});

app.get('/ice-config', async (_req, res) => {
  const iceServers = await getIceServers();
  res.setHeader('Cache-Control', 'no-store');
  res.json({ iceServers, iceTransportPolicy: 'all' });
});

const httpServer = http.createServer(app);
const io = new Server(httpServer, {
  cors: {
    origin: CORS_ORIGIN,
    methods: ['GET', 'POST'],
  },
  maxHttpBufferSize: Math.max(4 * 1024 * 1024, MAX_SUBTITLE_BYTES * 2),
});

registerSocketHandlers(io, roomManager, { maxSubtitleBytes: MAX_SUBTITLE_BYTES });

// Periodically prune abandoned rooms to keep memory footprint tiny.
const pruneTimer = setInterval(() => {
  roomManager.cleanupIdleRooms();
}, 10 * 60 * 1000);

httpServer.listen(PORT, () => {
  console.log(`[Bebineem] Sync server listening on http://localhost:${PORT}`);
});

function shutdown() {
  clearInterval(pruneTimer);
  io.close(() => {
    httpServer.close(() => process.exit(0));
  });
}

process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
