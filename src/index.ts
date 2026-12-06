import http from "http";
import crypto from "crypto";
import express, { NextFunction, Request, Response } from "express";
import { Server, Socket } from "socket.io";

// ---------- Config ----------
const PORT = Number(process.env.PORT || 3000);
const MAX_ROOMS = Number(process.env.MAX_ROOMS || 150);
const ROOM_IDLE_MS = 6 * 60 * 60 * 1000;
const MAX_RELAY_CHUNK = 1536 * 1024;
const MAX_RELAY_INIT = 256 * 1024;
const MAX_VOICE_CHUNK = 64 * 1024;
const MAX_PTT_BYTES = 512 * 1024;
const MAX_VOICE_NOTE_B64 = 900_000;
const MAX_SUBTITLE_BYTES = 512 * 1024;
const PTT_THROTTLE_MS = 300;
const MAX_HISTORY = 50;
// Emit legacy v2.9.3 event/field names too. Set PROTOCOL_COMPAT=0 once every
// client is on v3.0.0 to drop the extra base64 conversion on each voice packet.
const COMPAT_V29 = (process.env.PROTOCOL_COMPAT || "1") !== "0";
const ALLOWED_ORIGINS = (
  process.env.ALLOWED_ORIGINS ||
  "https://hiddenpni-maker.github.io,http://localhost:8080,http://localhost:3000"
)
  .split(",")
  .map((s) => s.trim())
  .filter(Boolean);
const PTT_MIMES = new Set([
  "audio/wav", "audio/x-wav", "audio/wave",
  "audio/mp4", "audio/aac",
  "audio/webm", "audio/ogg",
]);
const NOTE_MIMES = new Set([
  "audio/mp4", "audio/x-m4a", "audio/aac",
  "audio/webm", "audio/ogg",
  "audio/wav", "audio/x-wav",
]);
const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

// ---------- Types ----------
type Ack = (res: Record<string, unknown>) => void;

interface Participant {
  id: string;
  name: string;
  isHost: boolean;
  isMutedByHost: boolean;
}
interface QueueItem { id: string; title: string; url: string }
interface Poll {
  id: string;
  question: string;
  options: string[];
  votes: Record<string, number>;
  closed: boolean;
}
interface ChatRecord {
  id: string;
  senderId: string;
  name: string;
  text: string;
  ts: number;
  voiceNote?: boolean;
  audioMime?: string;
  durationSec?: number;
}
interface Room {
  code: string;
  hostId: string;
  participants: Map<string, Participant>;
  pending: Map<string, string>;
  requireApproval: boolean;
  hostOnlyControl: boolean;
  chatLocked: boolean;
  media: { kind: "local" | "url"; name: string; size: number; url: string } | null;
  playback: { playing: boolean; position: number; rate: number; updatedAt: number };
  buffering: Set<string>;
  autoPaused: boolean;
  queue: QueueItem[];
  poll: Poll | null;
  subtitle: { name: string; content: string } | null;
  subtitleOffsetMs: number;
  voiceParticipants: Set<string>;
  sharerId: string | null;
  relayInit: Buffer | null;
  recentMessages: ChatRecord[];
  lastActive: number;
}

// ---------- App ----------
const app = express();
app.disable("x-powered-by");
app.set("trust proxy", 1);
app.use((req: Request, res: Response, next: NextFunction) => {
  const origin = req.headers.origin;
  if (origin && ALLOWED_ORIGINS.includes(origin)) {
    res.setHeader("Access-Control-Allow-Origin", origin);
    res.setHeader("Vary", "Origin");
    res.setHeader("Access-Control-Allow-Methods", "GET,OPTIONS");
    res.setHeader("Access-Control-Allow-Headers", "Content-Type");
    res.setHeader("Access-Control-Max-Age", "86400");
  }
  res.setHeader("X-Content-Type-Options", "nosniff");
  res.setHeader("X-Frame-Options", "DENY");
  res.setHeader("Referrer-Policy", "no-referrer");
  if (req.method === "OPTIONS") {
    res.sendStatus(204);
    return;
  }
  next();
});

const rooms = new Map<string, Room>();

app.get("/", (_req, res) => res.type("text/plain").send("Bebineem server OK"));
app.get("/health", (_req, res) =>
  res.json({ ok: true, rooms: rooms.size, uptime: Math.round(process.uptime()), time: Date.now() })
);
app.get("/ice-config", (_req, res) =>
  res.json({ iceServers: [], transport: "wss-443-relay", maxRooms: MAX_ROOMS })
);

const server = http.createServer(app);
const io = new Server(server, {
  maxHttpBufferSize: 2 * 1024 * 1024,
  pingInterval: 20000,
  pingTimeout: 25000,
  transports: ["websocket", "polling"],
  cors: {
    origin: (origin, cb) => {
      if (!origin || ALLOWED_ORIGINS.includes(origin)) return cb(null, true);
      cb(new Error("origin not allowed"));
    },
  },
});

// ---------- Helpers ----------
function ack(cb: unknown, res: Record<string, unknown>): void {
  if (typeof cb === "function") (cb as Ack)(res);
}
function clean(v: unknown, max: number): string {
  return typeof v === "string" ? v.replace(/[\u0000-\u001f]/g, "").trim().slice(0, max) : "";
}
function num(v: unknown, min: number, max: number, def: number): number {
  const n = Number(v);
  return Number.isFinite(n) ? Math.min(max, Math.max(min, n)) : def;
}
function genCode(): string {
  for (let tries = 0; tries < 50; tries++) {
    let c = "";
    const bytes = crypto.randomBytes(6);
    for (let i = 0; i < 6; i++) c += CODE_ALPHABET[bytes[i] % CODE_ALPHABET.length];
    if (!rooms.has(c)) return c;
  }
  throw new Error("code exhausted");
}
function rateOk(socket: Socket, key: string, limit: number, windowMs: number): boolean {
  const rl: Record<string, number[]> = (socket.data.rl ||= {});
  const now = Date.now();
  const arr = (rl[key] = (rl[key] || []).filter((t) => now - t < windowMs));
  if (arr.length >= limit) return false;
  arr.push(now);
  return true;
}
function throttleOk(socket: Socket, key: string, minGapMs: number): boolean {
  const th: Record<string, number> = (socket.data.th ||= {});
  const now = Date.now();
  if (th[key] && now - th[key] < minGapMs) return false;
  th[key] = now;
  return true;
}
function getRoom(socket: Socket): Room | undefined {
  const code = socket.data.roomCode as string | undefined;
  return code ? rooms.get(code) : undefined;
}
function touch(room: Room): void {
  room.lastActive = Date.now();
}
function currentPosition(room: Room): number {
  const p = room.playback;
  return p.playing ? p.position + ((Date.now() - p.updatedAt) / 1000) * p.rate : p.position;
}
function canControl(room: Room, socketId: string): boolean {
  return !room.hostOnlyControl || room.hostId === socketId;
}
function pollView(p: Poll | null) {
  if (!p) return null;
  const counts = p.options.map(() => 0);
  for (const idx of Object.values(p.votes)) if (counts[idx] !== undefined) counts[idx]++;
  return { id: p.id, question: p.question, options: p.options, counts, closed: p.closed };
}
function pushHistory(room: Room, msg: Record<string, unknown>): void {
  const rec: ChatRecord = {
    id: String(msg.id),
    senderId: String(msg.senderId),
    name: String(msg.name),
    text: String(msg.text || ""),
    ts: Number(msg.ts) || Date.now(),
  };
  if (msg.audioMime) {
    rec.voiceNote = true;
    rec.audioMime = String(msg.audioMime);
    rec.durationSec = Number(msg.durationSec) || 0;
  }
  room.recentMessages.push(rec);
  if (room.recentMessages.length > MAX_HISTORY) room.recentMessages.shift();
}
function onAliases(socket: Socket, names: string[], handler: (...args: any[]) => void): void {
  for (const n of names) socket.on(n, handler);
}
function stateFor(room: Room, forId: string) {
  const isHost = room.hostId === forId;
  return {
    code: room.code,
    hostId: room.hostId,
    requireApproval: room.requireApproval,
    hostOnlyControl: room.hostOnlyControl,
    chatLocked: room.chatLocked,
    media: room.media,
    playback: { ...room.playback, position: currentPosition(room), updatedAt: Date.now() },
    participants: [...room.participants.values()],
    pendingRequests: isHost ? [...room.pending].map(([id, name]) => ({ id, name })) : [],
    voiceParticipants: [...room.voiceParticipants],
    queue: room.queue,
    poll: pollView(room.poll),
    subtitle: room.subtitle,
    subtitleOffsetMs: room.subtitleOffsetMs,
    sharerId: room.sharerId,
    serverTime: Date.now(),
  };
}
function emitState(room: Room): void {
  for (const id of room.participants.keys()) {
    const s = stateFor(room, id);
    io.to(id).emit("room:state", s);
    if (COMPAT_V29) io.to(id).emit("room:updated", s);
  }
}
function broadcastSync(room: Room, reason: string, by: string): void {
  io.to(room.code).emit("sync:update", {
    playing: room.playback.playing,
    position: room.playback.position,
    rate: room.playback.rate,
    serverTime: room.playback.updatedAt,
    reason,
    by,
  });
}
function freezePosition(room: Room): void {
  room.playback.position = currentPosition(room);
  room.playback.updatedAt = Date.now();
}

function admit(room: Room, socket: Socket, name: string): void {
  socket.join(room.code);
  socket.data.roomCode = room.code;
  socket.data.pendingCode = undefined;
  room.participants.set(socket.id, {
    id: socket.id,
    name,
    isHost: socket.id === room.hostId,
    isMutedByHost: false,
  });
  touch(room);
  emitState(room);
  io.to(room.code).emit("room:user_joined", { id: socket.id, name });
  if (room.relayInit && room.sharerId) socket.emit("relay:init", { data: room.relayInit, sharerId: room.sharerId });
  if (room.recentMessages.length) socket.emit("chat:history", { messages: room.recentMessages });
  if (room.voiceParticipants.size > 0) io.to(room.code).emit("voice:peer_joined", { id: socket.id, name });
}

function closeRoom(room: Room, reason: string): void {
  io.to(room.code).emit("room:closed", { reason });
  for (const id of room.pending.keys()) io.to(id).emit("room:closed", { reason });
  for (const id of [...room.participants.keys(), ...room.pending.keys()]) {
    const s = io.sockets.sockets.get(id);
    if (s) {
      s.leave(room.code);
      s.data.roomCode = undefined;
      s.data.pendingCode = undefined;
    }
  }
  rooms.delete(room.code);
}

function leaveRoom(socket: Socket): void {
  const pendingCode = socket.data.pendingCode as string | undefined;
  if (pendingCode) {
    const pr = rooms.get(pendingCode);
    if (pr && pr.pending.delete(socket.id)) emitState(pr);
    socket.data.pendingCode = undefined;
  }
  const room = getRoom(socket);
  if (!room) return;
  if (room.hostId === socket.id) return closeRoom(room, "host_left");
  room.participants.delete(socket.id);
  room.voiceParticipants.delete(socket.id);
  room.buffering.delete(socket.id);
  if (room.sharerId === socket.id) {
    room.sharerId = null;
    room.relayInit = null;
    io.to(room.code).emit("relay:stopped", { sharerId: socket.id });
  }
  socket.leave(room.code);
  socket.data.roomCode = undefined;
  io.to(room.code).emit("voice:left", { id: socket.id });
  io.to(room.code).emit("room:user_left", { id: socket.id });
  resolveBuffering(room);
  emitState(room);
}

function resolveBuffering(room: Room): void {
  if (room.buffering.size === 0 && room.autoPaused) {
    room.autoPaused = false;
    room.playback.playing = true;
    room.playback.updatedAt = Date.now();
    broadcastSync(room, "buffer_done", "server");
  }
}

// ---------- Sockets ----------
io.on("connection", (socket: Socket) => {
  socket.on("time:ping", (clientTs: unknown, cb: unknown) => {
    ack(cb, { clientTs: Number(clientTs) || 0, serverTs: Date.now() });
  });

  socket.on("room:create", (data: any, cb: unknown) => {
    if (!rateOk(socket, "create", 5, 60_000)) return ack(cb, { ok: false, error: "rate", message: "کمی صبر کنید و دوباره امتحان کنید." });
    if (rooms.size >= MAX_ROOMS) return ack(cb, { ok: false, error: "full", message: "سرور فعلاً پر است. کمی بعد دوباره بیایید." });
    leaveRoom(socket);
    const name = clean(data?.name, 24) || "مهمان";
    const room: Room = {
      code: genCode(),
      hostId: socket.id,
      participants: new Map(),
      pending: new Map(),
      requireApproval: !!data?.requireApproval,
      hostOnlyControl: !!data?.hostOnlyControl,
      chatLocked: false,
      media: null,
      playback: { playing: false, position: 0, rate: 1, updatedAt: Date.now() },
      buffering: new Set(),
      autoPaused: false,
      queue: [],
      poll: null,
      subtitle: null,
      subtitleOffsetMs: 0,
      voiceParticipants: new Set(),
      sharerId: null,
      relayInit: null,
      recentMessages: [],
      lastActive: Date.now(),
    };
    rooms.set(room.code, room);
    admit(room, socket, name);
    ack(cb, { ok: true, code: room.code, state: stateFor(room, socket.id) });
  });

  socket.on("room:join", (data: any, cb: unknown) => {
    const code = clean(data?.code, 6).toUpperCase();
    const name = clean(data?.name, 24) || "مهمان";
    const room = rooms.get(code);
    if (!room) return ack(cb, { ok: false, error: "not_found", message: "اتاقی با این کد پیدا نشد." });
    if (socket.data.roomCode === code) return ack(cb, { ok: true, code, state: stateFor(room, socket.id) });
    leaveRoom(socket);
    if (room.requireApproval) {
      room.pending.set(socket.id, name);
      socket.data.pendingCode = code;
      io.to(room.hostId).emit("room:join_request", { id: socket.id, name });
      emitState(room);
      return ack(cb, { ok: true, pending: true, code });
    }
    admit(room, socket, name);
    ack(cb, { ok: true, code, state: stateFor(room, socket.id) });
  });

  socket.on("room:approve_join", (data: any) => {
    const room = getRoom(socket);
    if (!room || room.hostId !== socket.id) return;
    const id = clean(data?.id, 64);
    const name = room.pending.get(id);
    const target = io.sockets.sockets.get(id);
    if (!name || !target) return;
    room.pending.delete(id);
    admit(room, target, name);
    target.emit("room:approved", { code: room.code, state: stateFor(room, id) });
  });

  socket.on("room:reject_join", (data: any) => {
    const room = getRoom(socket);
    if (!room || room.hostId !== socket.id) return;
    const id = clean(data?.id, 64);
    if (!room.pending.delete(id)) return;
    const t = io.sockets.sockets.get(id);
    if (t) t.data.pendingCode = undefined;
    io.to(id).emit("room:rejected", { code: room.code });
    emitState(room);
  });

  socket.on("room:cancel_join", () => {
    const code = socket.data.pendingCode as string | undefined;
    const room = code ? rooms.get(code) : undefined;
    if (room && room.pending.delete(socket.id)) emitState(room);
    socket.data.pendingCode = undefined;
  });

  socket.on("room:leave", () => leaveRoom(socket));
  socket.on("room:close", () => {
    const room = getRoom(socket);
    if (room && room.hostId === socket.id) closeRoom(room, "host_closed");
  });

  socket.on("room:set_options", (data: any) => {
    const room = getRoom(socket);
    if (!room || room.hostId !== socket.id) return;
    if (typeof data?.requireApproval === "boolean") room.requireApproval = data.requireApproval;
    if (typeof data?.hostOnlyControl === "boolean") room.hostOnlyControl = data.hostOnlyControl;
    touch(room);
    emitState(room);
  });
  socket.on("room:set_chat_locked", (data: any) => {
    const room = getRoom(socket);
    if (!room || room.hostId !== socket.id) return;
    room.chatLocked = !!(data?.locked ?? data);
    emitState(room);
  });
  socket.on("room:mute_user", (data: any) => {
    const room = getRoom(socket);
    if (!room || room.hostId !== socket.id) return;
    const p = room.participants.get(clean(data?.id, 64));
    if (!p || p.isHost) return;
    p.isMutedByHost = !!data?.muted;
    if (p.isMutedByHost && room.voiceParticipants.delete(p.id)) io.to(room.code).emit("voice:left", { id: p.id });
    emitState(room);
  });
  socket.on("room:kick", (data: any) => {
    const room = getRoom(socket);
    if (!room || room.hostId !== socket.id) return;
    const id = clean(data?.id, 64);
    if (id === socket.id || !room.participants.has(id)) return;
    const t = io.sockets.sockets.get(id);
    io.to(id).emit("room:kicked", { code: room.code });
    if (t) leaveRoom(t);
  });

  // ----- Media & sync -----
  socket.on("media:set", (data: any) => {
    const room = getRoom(socket);
    if (!room || !canControl(room, socket.id)) return;
    const kind = data?.kind === "url" ? "url" : "local";
    const url = kind === "url" ? clean(data?.url, 2048) : "";
    if (kind === "url" && !/^https?:\/\//i.test(url)) return;
    room.media = { kind, name: clean(data?.name, 200), size: num(data?.size, 0, 1e13, 0), url };
    room.playback = { playing: false, position: 0, rate: 1, updatedAt: Date.now() };
    room.buffering.clear();
    room.autoPaused = false;
    touch(room);
    io.to(room.code).emit("media:set", { media: room.media, by: socket.id });
    emitState(room);
  });

  socket.on("sync:state", (data: any) => {
    const room = getRoom(socket);
    if (!room || !canControl(room, socket.id)) return;
    room.playback = {
      playing: !!data?.playing,
      position: num(data?.position, 0, 1e6, 0),
      rate: num(data?.rate, 0.25, 4, 1),
      updatedAt: Date.now(),
    };
    room.autoPaused = false;
    touch(room);
    socket.to(room.code).emit("sync:update", {
      playing: room.playback.playing,
      position: room.playback.position,
      rate: room.playback.rate,
      serverTime: room.playback.updatedAt,
      reason: "user",
      by: socket.id,
    });
  });

  socket.on("sync:buffer", (data: any) => {
    const room = getRoom(socket);
    if (!room) return;
    if (data?.buffering) {
      room.buffering.add(socket.id);
      if (room.playback.playing) {
        freezePosition(room);
        room.playback.playing = false;
        room.autoPaused = true;
        broadcastSync(room, "buffering", socket.id);
      }
    } else {
      room.buffering.delete(socket.id);
      resolveBuffering(room);
    }
  });

  socket.on("room:countdown", (data: any) => {
    const room = getRoom(socket);
    if (!room || !canControl(room, socket.id)) return;
    const seconds = Math.round(num(data?.seconds, 3, 5, 3));
    io.to(room.code).emit("room:countdown", { seconds, startAt: Date.now() + seconds * 1000, serverTime: Date.now() });
  });

  // ----- Queue -----
  socket.on("queue:add", (data: any) => {
    const room = getRoom(socket);
    if (!room || room.queue.length >= 30) return;
    const url = clean(data?.url, 2048);
    if (!/^https?:\/\//i.test(url)) return;
    room.queue.push({ id: crypto.randomBytes(4).toString("hex"), title: clean(data?.title, 120) || url, url });
    emitState(room);
  });
  socket.on("queue:remove", (data: any) => {
    const room = getRoom(socket);
    if (!room || !canControl(room, socket.id)) return;
    room.queue = room.queue.filter((q) => q.id !== clean(data?.id, 16));
    emitState(room);
  });
  socket.on("queue:play_next", () => {
    const room = getRoom(socket);
    if (!room || !canControl(room, socket.id)) return;
    const next = room.queue.shift();
    if (!next) return;
    room.media = { kind: "url", name: next.title, size: 0, url: next.url };
    room.playback = { playing: false, position: 0, rate: 1, updatedAt: Date.now() };
    io.to(room.code).emit("media:set", { media: room.media, by: socket.id });
    emitState(room);
  });

  // ----- Polls -----
  socket.on("poll:create", (data: any) => {
    const room = getRoom(socket);
    if (!room || room.hostId !== socket.id) return;
    const options = Array.isArray(data?.options) ? data.options.map((o: unknown) => clean(o, 60)).filter(Boolean).slice(0, 6) : [];
    const question = clean(data?.question, 140);
    if (!question || options.length < 2) return;
    room.poll = { id: crypto.randomBytes(4).toString("hex"), question, options, votes: {}, closed: false };
    io.to(room.code).emit("poll:update", pollView(room.poll));
  });
  socket.on("poll:vote", (data: any) => {
    const room = getRoom(socket);
    const p = room?.poll;
    if (!room || !p || p.closed) return;
    const idx = Math.floor(Number(data?.optionIndex));
    if (!(idx >= 0 && idx < p.options.length)) return;
    p.votes[socket.id] = idx;
    io.to(room.code).emit("poll:update", pollView(p));
  });
  socket.on("poll:close", () => {
    const room = getRoom(socket);
    if (!room?.poll || room.hostId !== socket.id) return;
    room.poll.closed = true;
    io.to(room.code).emit("poll:update", pollView(room.poll));
  });

  // ----- Subtitles -----
  socket.on("subtitle:upload", (data: any, cb: unknown) => {
    const room = getRoom(socket);
    if (!room || !canControl(room, socket.id)) return;
    const content = typeof data?.content === "string" ? data.content : "";
    if (!content || Buffer.byteLength(content, "utf8") > MAX_SUBTITLE_BYTES)
      return ack(cb, { ok: false, error: "too_large", message: "فایل زیرنویس باید کمتر از ۵۱۲ کیلوبایت باشد." });
    room.subtitle = { name: clean(data?.name, 120), content };
    room.subtitleOffsetMs = 0;
    io.to(room.code).emit("subtitle:upload", { subtitle: room.subtitle, offsetMs: 0 });
    ack(cb, { ok: true });
  });
  socket.on("subtitle:offset", (data: any) => {
    const room = getRoom(socket);
    if (!room || !canControl(room, socket.id)) return;
    room.subtitleOffsetMs = Math.round(num(data?.offsetMs, -600_000, 600_000, 0));
    io.to(room.code).emit("subtitle:offset", { offsetMs: room.subtitleOffsetMs });
  });

  // ----- Chat (chat:send is the legacy v2.9.3 alias) -----
  onAliases(socket, ["chat:message", "chat:send"], (data: any) => {
    const room = getRoom(socket);
    const me = room?.participants.get(socket.id);
    if (!room || !me || !rateOk(socket, "chat", 20, 10_000)) return;
    if (me.isMutedByHost || (room.chatLocked && !me.isHost)) return;
    const text = clean(data?.text, 500);
    if (!text) return;
    touch(room);
    const msg = { id: crypto.randomBytes(5).toString("hex"), senderId: socket.id, name: me.name, text, ts: Date.now() };
    pushHistory(room, msg);
    io.to(room.code).emit("chat:message", msg);
  });
  socket.on("chat:reaction", (data: any) => {
    const room = getRoom(socket);
    if (!room || !rateOk(socket, "react", 10, 5_000)) return;
    const emoji = clean(data?.emoji, 8);
    if (emoji) io.to(room.code).emit("chat:reaction", { senderId: socket.id, emoji });
  });
  onAliases(socket, ["chat:voice", "chat:voice_note"], (data: any, cb: unknown) => {
    const room = getRoom(socket);
    const me = room?.participants.get(socket.id);
    if (!room || !me || !rateOk(socket, "voicenote", 5, 30_000)) return;
    if (me.isMutedByHost || (room.chatLocked && !me.isHost)) {
      socket.emit("chat:error", { code: "voice_blocked", message: "اجازهٔ ارسال پیام صوتی نداری." });
      return ack(cb, { ok: false });
    }
    const b64 = typeof data?.audioBase64 === "string" ? data.audioBase64 : "";
    const mime = clean(data?.audioMime, 40).split(";")[0].toLowerCase();
    if (!b64 || b64.length > MAX_VOICE_NOTE_B64 || !NOTE_MIMES.has(mime)) {
      socket.emit("chat:error", { code: "voice_rejected", message: "فرمت یا حجم پیام صوتی پشتیبانی نمی‌شود." });
      return ack(cb, { ok: false });
    }
    touch(room);
    const msg = {
      id: crypto.randomBytes(5).toString("hex"),
      senderId: socket.id,
      name: me.name,
      text: "",
      audioBase64: b64,
      audioMime: mime,
      durationSec: Math.round(num(data?.durationSec, 0, 60, 0)),
      ts: Date.now(),
    };
    pushHistory(room, msg);
    io.to(room.code).emit("chat:message", msg);
    ack(cb, { ok: true });
  });

  // ----- Screen-share relay (WSS 443) -----
  socket.on("relay:start", (data: any) => {
    const room = getRoom(socket);
    if (!room || !canControl(room, socket.id) || (room.sharerId && room.sharerId !== socket.id)) return;
    room.sharerId = socket.id;
    room.relayInit = null;
    io.to(room.code).emit("relay:started", { sharerId: socket.id, mime: clean(data?.mime, 80) });
    emitState(room);
  });
  socket.on("relay:stop", () => {
    const room = getRoom(socket);
    if (!room || room.sharerId !== socket.id) return;
    room.sharerId = null;
    room.relayInit = null;
    io.to(room.code).emit("relay:stopped", { sharerId: socket.id });
    emitState(room);
  });
  socket.on("relay:chunk", (payload: any) => {
    const room = getRoom(socket);
    if (!room || room.sharerId !== socket.id) return;
    const raw = payload?.data ?? payload;
    const buf: Buffer | null = Buffer.isBuffer(raw) ? raw : raw instanceof ArrayBuffer ? Buffer.from(raw) : null;
    if (!buf || buf.byteLength === 0 || buf.byteLength > MAX_RELAY_CHUNK) return;
    if (payload?.init === true && buf.byteLength <= MAX_RELAY_INIT) room.relayInit = buf;
    touch(room);
    socket.to(room.code).emit("relay:chunk", { senderId: socket.id, data: buf, init: payload?.init === true });
  });

  // ----- Voice -----
  socket.on("voice:join", () => {
    const room = getRoom(socket);
    const me = room?.participants.get(socket.id);
    if (!room || !me || me.isMutedByHost || !rateOk(socket, "voicectl", 20, 10_000)) return;
    room.voiceParticipants.add(socket.id);
    io.to(room.code).emit("voice:joined", { id: socket.id, name: me.name });
    io.to(room.code).emit("voice:peer_joined", { id: socket.id, name: me.name });
    emitState(room);
  });
  socket.on("voice:leave", () => {
    const room = getRoom(socket);
    if (!room || !room.voiceParticipants.delete(socket.id)) return;
    io.to(room.code).emit("voice:left", { id: socket.id });
    emitState(room);
  });
  socket.on("voice:mute", (data: any) => {
    const room = getRoom(socket);
    if (!room || !room.voiceParticipants.has(socket.id) || !rateOk(socket, "voicectl", 20, 10_000)) return;
    socket.to(room.code).emit("voice:mute", { id: socket.id, muted: !!data?.muted });
  });
  socket.on("voice:chunk", (payload: any) => {
    const room = getRoom(socket);
    const me = room?.participants.get(socket.id);
    if (!room || !me || me.isMutedByHost || !room.voiceParticipants.has(socket.id)) return;
    if (!rateOk(socket, "vchunk", 20, 1_000)) return;
    const raw = payload?.data ?? payload;
    const buf: Buffer | null = Buffer.isBuffer(raw) ? raw : raw instanceof ArrayBuffer ? Buffer.from(raw) : null;
    if (!buf || buf.byteLength === 0 || buf.byteLength > MAX_VOICE_CHUNK) return;
    socket.to(room.code).emit("voice:chunk", {
      senderId: socket.id,
      data: buf,
      mime: clean(payload?.mime, 60),
      init: payload?.init === true,
    });
  });
  socket.on("voice:ptt", (payload: any) => {
    const room = getRoom(socket);
    const me = room?.participants.get(socket.id);
    if (!room || !me || me.isMutedByHost || !throttleOk(socket, "ptt", PTT_THROTTLE_MS)) return;
    const mime = clean(payload?.mime, 60).split(";")[0].toLowerCase();
    if (!PTT_MIMES.has(mime)) return;
    const raw = payload?.data;
    let data: Buffer | string | null = null;
    if (Buffer.isBuffer(raw)) data = raw.byteLength <= MAX_PTT_BYTES ? raw : null;
    else if (raw instanceof ArrayBuffer) data = raw.byteLength <= MAX_PTT_BYTES ? Buffer.from(raw) : null;
    else if (typeof raw === "string") data = raw.length <= Math.ceil((MAX_PTT_BYTES * 4) / 3) ? raw : null;
    if (!data) return;
    const out: Record<string, unknown> = { senderId: socket.id, name: me.name, mime, data };
    if (COMPAT_V29) {
      out.audioMime = mime;
      out.audioBase64 = typeof data === "string" ? data : (data as Buffer).toString("base64");
    }
    // socket.to(...) never includes the sender => zero echo.
    socket.to(room.code).emit("voice:ptt", out);
  });

  socket.on("disconnect", () => leaveRoom(socket));
});

// ---------- Idle cleanup ----------
const cleanup = setInterval(() => {
  const now = Date.now();
  for (const room of rooms.values()) {
    if (room.participants.size === 0 || now - room.lastActive > ROOM_IDLE_MS) closeRoom(room, "idle");
  }
}, 60_000);

function shutdown(): void {
  clearInterval(cleanup);
  io.close(() => server.close(() => process.exit(0)));
  setTimeout(() => process.exit(0), 5000).unref();
}
process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);

server.listen(PORT, () => console.log(`Bebineem server listening on :${PORT}`));