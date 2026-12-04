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
app.use(express.json());

const roomManager = new RoomManager(ROOM_IDLE_TTL_MS);

app.get('/health', (_req, res) => {
  res.json({
    service: 'bebineem-server', version: '2.3.0',
    status: 'ok',
    activeRooms: roomManager.getRoomCount(),
    serverTimeMs: Date.now(),
  });
});

const httpServer = http.createServer(app);
const io = new Server(httpServer, {
  cors: {
    origin: CORS_ORIGIN,
    methods: ['GET', 'POST'],
  },
  maxHttpBufferSize: Math.max(1024 * 1024, MAX_SUBTITLE_BYTES * 2),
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
