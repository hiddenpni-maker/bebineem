import { Server, Socket } from 'socket.io';
import { RoomManager } from '../rooms/roomManager';
import { MediaMode } from '../types/room';

const ALLOWED_REACTIONS = new Set(['😂', '😮', '😢', '🔥', '❤️', '👏', '🍿', '🤯']);

interface HandlerOptions {
  maxSubtitleBytes: number;
}

export function registerSocketHandlers(
  io: Server,
  roomManager: RoomManager,
  options: HandlerOptions,
): void {
  const lastReactionAt = new Map<string, number>();
  const lastChatAt = new Map<string, number>();
  const lastCreateAt = new Map<string, number>();
  const lastPttAt = new Map<string, number>();
  const MAX_VOICE_CHUNK_BYTES = 64 * 1024;
  const MAX_RELAY_CHUNK_BYTES = 1536 * 1024;

  io.on('connection', (socket: Socket) => {
    // NTP-style clock offset ping so clients stay synchronized despite local clock drift.
    socket.on('time:ping', (payload: { clientTimeMs?: number }, ack?: (res: unknown) => void) => {
      if (typeof ack === 'function') {
        ack({
          clientTimeMs: payload?.clientTimeMs ?? Date.now(),
          serverTimeMs: Date.now(),
        });
      }
    });

    socket.on(
      'room:create',
      (payload: { name?: string }, ack?: (res: unknown) => void) => {
        const now = Date.now();
        if (now - (lastCreateAt.get(socket.id) ?? 0) < 3000) {
          if (typeof ack === 'function') {
            ack({ ok: false, error: 'لطفاً چند ثانیه صبر کن و دوباره امتحان کن.' });
          }
          return;
        }
        lastCreateAt.set(socket.id, now);
        const room = roomManager.createRoom(socket.id, payload?.name ?? '');
        if (!room) {
          if (typeof ack === 'function') {
            ack({ ok: false, error: 'ظرفیت سرور موقتاً پر است. لطفاً کمی بعد تلاش کن.' });
          }
          return;
        }
        socket.join(room.code);
        const serialized = roomManager.serializeRoom(room);
        if (typeof ack === 'function') {
          ack({ ok: true, room: serialized });
        }
      },
    );

    socket.on(
      'room:join',
      (payload: { code?: string; name?: string }, ack?: (res: unknown) => void) => {
        const code = (payload?.code ?? '').replace(/\s+/g, '').toUpperCase().slice(0, 6);
        if (!code) {
          if (typeof ack === 'function') {
            ack({ ok: false, error: 'کد اتاق وارد نشده است.' });
          }
          return;
        }

        const result = roomManager.requestJoin(socket.id, code, payload?.name ?? '');
        if (result.status === 'not_found') {
          if (typeof ack === 'function') {
            ack({ ok: false, error: 'اتاقی با این کد پیدا نشد یا بسته شده است.' });
          }
          return;
        }

        if (result.status === 'pending') {
          if (typeof ack === 'function') {
            ack({ ok: true, pending: true, code: result.room.code });
          }
          io.to(result.room.hostId).emit('room:join_request', result.request);
          io.to(result.room.hostId).emit('room:updated', roomManager.serializeRoom(result.room));
          return;
        }

        const room = result.room;
        socket.join(room.code);
        const serialized = roomManager.serializeRoom(room);
        if (typeof ack === 'function') {
          ack({ ok: true, room: serialized });
        }
        socket.to(room.code).emit('room:updated', serialized);
        if (room.voiceParticipants.size > 0) {
          socket.to(room.code).emit('voice:peer_joined', { peerId: socket.id, name: payload?.name ?? 'کاربر' });
        }
      },
    );

    socket.on('room:cancel_join', () => {
      const affected = roomManager.removePendingBySocket(socket.id);
      for (const room of affected) {
        io.to(room.hostId).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('room:set_approval_mode', (payload: { requireApproval?: boolean }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      if (roomManager.setRequireApproval(room, socket.id, Boolean(payload?.requireApproval))) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('room:approve_join', (payload: { targetId?: string }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || !payload?.targetId) return;
      const targetSocket = io.sockets.sockets.get(payload.targetId);
      if (!targetSocket) {
        roomManager.rejectJoin(room, socket.id, payload.targetId);
        io.to(room.hostId).emit('room:updated', roomManager.serializeRoom(room));
        return;
      }
      const res = roomManager.approveJoin(room, socket.id, payload.targetId);
      if (res.ok) {
        targetSocket.join(room.code);
        const serialized = roomManager.serializeRoom(room);
        targetSocket.emit('room:join_approved', { room: serialized });
        io.to(room.code).emit('room:updated', serialized);
        if (room.voiceParticipants.size > 0) {
          targetSocket.to(room.code).emit('voice:peer_joined', { peerId: payload.targetId, name: 'کاربر' });
        }
      }
    });

    socket.on('room:reject_join', (payload: { targetId?: string }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || !payload?.targetId) return;
      if (roomManager.rejectJoin(room, socket.id, payload.targetId)) {
        io.to(payload.targetId).emit('room:join_rejected', { message: 'میزبان اجازه ورود به اتاق نداد.' });
        io.to(room.hostId).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('room:kick', (payload: { targetId?: string }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || !payload?.targetId) return;
      if (roomManager.kickParticipant(room, socket.id, payload.targetId)) {
        const targetSocket = io.sockets.sockets.get(payload.targetId);
        if (targetSocket) {
          targetSocket.leave(room.code);
          targetSocket.emit('room:closed', { reason: 'میزبان شما را از اتاق خارج کرد.' });
        }
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    const handleCloseRoomByHost = () => {
      const closed = roomManager.closeRoomByHost(socket.id);
      if (!closed) return false;
      for (const pid of closed.participantIds) {
        const s = io.sockets.sockets.get(pid);
        if (s) {
          s.leave(closed.roomCode);
          if (pid !== socket.id) {
            s.emit('room:closed', { reason: 'میزبان اتاق را بست و جلسه پایان یافت.' });
          }
        }
      }
      for (const pendingId of closed.pendingIds) {
        io.to(pendingId).emit('room:join_rejected', { message: 'میزبان اتاق را بست.' });
      }
      return true;
    };

    socket.on('room:close', () => {
      handleCloseRoomByHost();
    });

    socket.on('room:leave', () => {
      // If the host explicitly leaves/closes the room, close it for everyone!
      if (handleCloseRoomByHost()) return;
      const { room, roomCode } = roomManager.leaveRoom(socket.id);
      if (roomCode) {
        socket.leave(roomCode);
      }
      if (room) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('room:set_chat_locked', (payload: { chatLocked?: boolean }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      if (roomManager.setChatLocked(room, socket.id, Boolean(payload?.chatLocked))) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('room:mute_user', (payload: { targetId?: string; muted?: boolean }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || !payload?.targetId) return;
      const muted = Boolean(payload?.muted);
      if (roomManager.setUserMutedByHost(room, socket.id, payload.targetId, muted)) {
        io.to(payload.targetId).emit('room:error', {
          message: muted
            ? '🔇 میزبان میکروفون و صدای شما را بست.'
            : '🔊 میزبان محدودیت صدای شما را برداشت.',
        });
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('room:set_control_mode', (payload: { hostOnlyControl?: boolean }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      const updated = roomManager.setHostOnlyControl(
        room,
        socket.id,
        Boolean(payload?.hostOnlyControl),
      );
      if (updated) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('room:countdown', (payload?: { seconds?: number }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      if (!roomManager.canControl(room, socket.id)) {
        socket.emit('room:error', { message: 'فقط میزبان می‌تواند شمارش معکوس شروع کند.' });
        return;
      }
      const seconds = Math.max(3, Math.min(5, Math.round(Number(payload?.seconds ?? 3))));
      const sender = room.participants.get(socket.id);
      io.to(room.code).emit('room:countdown', {
        seconds,
        startedAtMs: Date.now(),
        actorName: sender?.name ?? 'میزبان',
      });
    });

    socket.on(
      'media:set',
      (payload: { mode?: MediaMode; title?: string; url?: string; durationSec?: number }) => {
        const room = roomManager.getRoomBySocket(socket.id);
        if (!room) return;

        const mode: MediaMode =
          payload?.mode === 'url' || payload?.mode === 'local' ? payload.mode : 'none';

        if (mode === 'url') {
          const url = (payload?.url ?? '').trim();
          if (!/^https?:\/\/.+/i.test(url)) {
            socket.emit('room:error', { message: 'لینک مستقیم باید با http یا https شروع شود.' });
            return;
          }
          const ok = roomManager.setMediaSource(room, socket.id, {
            mode: 'url',
            title: (payload?.title ?? 'لینک مستقیم').trim().slice(0, 140),
            url,
            durationSec: payload?.durationSec,
          });
          if (ok) {
            io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
          }
          return;
        }

        const ok = roomManager.setMediaSource(room, socket.id, {
          mode,
          title: (payload?.title ?? 'فایل محلی').trim().slice(0, 140),
          durationSec: payload?.durationSec,
        });
        if (ok) {
          io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
        }
      },
    );

    socket.on('media:duration', (payload: { durationSec?: number }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || typeof payload?.durationSec !== 'number') return;
      if (roomManager.reportLocalDuration(room, socket.id, payload.durationSec)) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    // --- Playlist Queue ---
    socket.on('queue:add', (payload: { url?: string; title?: string }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      const added = roomManager.addToQueue(
        room,
        socket.id,
        payload?.url ?? '',
        payload?.title ?? '',
      );
      if (!added) {
        socket.emit('room:error', { message: 'امکان افزودن لینک به صف وجود ندارد.' });
        return;
      }
      io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
    });

    socket.on('queue:remove', (payload: { id?: string }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || !payload?.id) return;
      if (roomManager.removeFromQueue(room, socket.id, payload.id)) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('queue:play_next', () => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      const next = roomManager.playNextFromQueue(room, socket.id);
      if (next) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    // --- Live Movie Polls ---
    socket.on('poll:create', (payload: { question?: string; options?: string[] }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      const poll = roomManager.createPoll(
        room,
        socket.id,
        payload?.question ?? '',
        Array.isArray(payload?.options) ? payload.options : [],
      );
      if (!poll) {
        socket.emit('room:error', { message: 'سؤال و حداقل ۲ گزینه برای نظرسنجی لازم است.' });
        return;
      }
      io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
    });

    socket.on('poll:vote', (payload: { optionId?: string }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || !payload?.optionId) return;
      if (roomManager.votePoll(room, socket.id, payload.optionId)) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('poll:close', () => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      if (roomManager.closePoll(room, socket.id)) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on(
      'sync:state',
      (payload: { isPlaying?: boolean; positionSec?: number }) => {
        const room = roomManager.getRoomBySocket(socket.id);
        if (!room) return;
        const pos = Number(payload?.positionSec ?? 0);
        if (!Number.isFinite(pos) || pos < 0) return;

        const ok = roomManager.updatePlayback(room, socket.id, Boolean(payload?.isPlaying), pos);
        if (!ok) {
          socket.emit('room:error', { message: 'در این اتاق فقط میزبان مجاز به کنترل پخش است.' });
          return;
        }

        io.to(room.code).emit('sync:update', {
          playback: room.playback,
          actorId: socket.id,
          serverTimeMs: Date.now(),
        });
      },
    );

    socket.on('sync:buffer', (payload: { isBuffering?: boolean }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      const result = roomManager.setParticipantBuffering(
        room,
        socket.id,
        Boolean(payload?.isBuffering),
      );
      if (result.changed) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on(
      'subtitle:upload',
      (payload: { fileName?: string; content?: string }) => {
        const room = roomManager.getRoomBySocket(socket.id);
        if (!room) return;
        const content = payload?.content ?? '';
        const byteLength = Buffer.byteLength(content, 'utf8');

        if (!content || byteLength > options.maxSubtitleBytes) {
          socket.emit('room:error', {
            message: 'حجم فایل زیرنویس بیش از حد مجاز است (حداکثر ۵۱۲ کیلوبایت).',
          });
          return;
        }

        const subtitle = roomManager.setSubtitle(
          room,
          socket.id,
          payload?.fileName ?? 'subtitle.srt',
          content,
        );
        if (!subtitle) {
          socket.emit('room:error', { message: 'فقط میزبان می‌تواند زیرنویس اتاق را تغییر دهد.' });
          return;
        }

        io.to(room.code).emit('subtitle:broadcast', subtitle);
      },
    );

    socket.on('subtitle:offset', (payload: { offsetSec?: number }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || typeof payload?.offsetSec !== 'number') return;

      const updatedOffset = roomManager.setSubtitleOffset(room, socket.id, payload.offsetSec);
      if (updatedOffset === null) {
        socket.emit('room:error', { message: 'فقط میزبان می‌تواند تأخیر زیرنویس را تنظیم کند.' });
        return;
      }

      io.to(room.code).emit('subtitle:offset_updated', { offsetSec: updatedOffset });
    });

    socket.on('chat:send', (payload: { text?: string }) => {
      const now = Date.now();
      if (now - (lastChatAt.get(socket.id) ?? 0) < 300) return;
      lastChatAt.set(socket.id, now);
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      if (room.chatLocked && room.hostId !== socket.id) {
        socket.emit('room:error', { message: '🔒 چت توسط میزبان بسته شده است.' });
        return;
      }
      const message = roomManager.addChatMessage(room, socket.id, payload?.text ?? '');
      if (message) {
        io.to(room.code).emit('chat:message', message);
      }
    });

    socket.on(
      'chat:voice',
      (payload?: { audioBase64?: string; audioMime?: string; durationSec?: number }) => {
        const now = Date.now();
        if (now - (lastChatAt.get(socket.id) ?? 0) < 1200) return;
        lastChatAt.set(socket.id, now);
        const room = roomManager.getRoomBySocket(socket.id);
        if (!room) return;
        const p = room.participants.get(socket.id);
        if (!p) return;
        if (p.isMutedByHost) {
          socket.emit('room:error', { message: '🔇 شما توسط میزبان میوت شده‌اید.' });
          return;
        }
        if (room.chatLocked && room.hostId !== socket.id) {
          socket.emit('room:error', { message: '🔒 چت توسط میزبان بسته شده است.' });
          return;
        }
        const b64 = (payload?.audioBase64 ?? '').trim();
        if (!b64 || b64.length > 900_000) {
          socket.emit('room:error', { message: 'حجم پیام صوتی بیش از حد مجاز است (حداکثر ۶۰ ثانیه).' });
          return;
        }
        const rawMime = (payload?.audioMime ?? 'audio/webm').trim().slice(0, 60);
        const safeMime = /^audio\/[a-zA-Z0-9.+_;=\s-]+$/.test(rawMime) ? rawMime : 'audio/webm';
        const msg = roomManager.addVoiceMessage(
          room,
          socket.id,
          b64,
          safeMime,
          Number(payload?.durationSec ?? 1),
        );
        if (msg) {
          io.to(room.code).emit('chat:message', msg);
        }
      },
    );

    socket.on('chat:typing', (payload: { isTyping?: boolean }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      const sender = room.participants.get(socket.id);
      if (!sender) return;
      socket.to(room.code).emit('chat:typing', {
        senderId: socket.id,
        senderName: sender.name,
        isTyping: Boolean(payload?.isTyping),
      });
    });

    socket.on('chat:reaction', (payload: { emoji?: string }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      const emoji = payload?.emoji ?? '';
      if (!ALLOWED_REACTIONS.has(emoji)) return;

      const now = Date.now();
      const prev = lastReactionAt.get(socket.id) ?? 0;
      if (now - prev < 350) return;
      lastReactionAt.set(socket.id, now);

      const sender = room.participants.get(socket.id);
      io.to(room.code).emit('chat:reaction', {
        id: `${socket.id}-${now}`,
        emoji,
        senderName: sender?.name ?? 'کاربر',
        sentAtMs: now,
      });
    });

    // --- Live Broadcast Signaling & HTTPS/WSS Port-443 Media Relay (VPN-free) ---
    socket.on('rtc:start_broadcast', (payload?: { title?: string }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      if (roomManager.startLiveBroadcast(room, socket.id, payload?.title ?? 'پخش زنده')) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('rtc:stop_broadcast', () => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      if (roomManager.stopLiveBroadcast(room, socket.id)) {
        io.to(room.code).emit('relay:stopped', { hostId: socket.id });
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    // Binary WebM chunk relay over Railway's WSS port 443 (works without VPN in Iran)
    socket.on(
      'relay:chunk',
      (payload?: { mimeType?: string; isInit?: boolean; chunk?: Buffer | ArrayBuffer }) => {
        const room = roomManager.getRoomBySocket(socket.id);
        if (!room || !room.liveBroadcast || room.liveBroadcast.hostId !== socket.id) return;
        if (!payload?.chunk) return;
        const relayBytes = Buffer.isBuffer(payload.chunk) ? payload.chunk.byteLength : (payload.chunk as ArrayBuffer).byteLength ?? 0;
        if (relayBytes <= 0 || relayBytes > MAX_RELAY_CHUNK_BYTES) return;
        socket.to(room.code).emit('relay:chunk', {
          hostId: socket.id,
          hostName: room.liveBroadcast.hostName,
          mimeType: payload.mimeType || 'video/webm;codecs=vp8,opus',
          isInit: Boolean(payload.isInit),
          chunk: payload.chunk,
        });
      },
    );

    socket.on('relay:join', () => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || !room.liveBroadcast) return;
      const hostId = room.liveBroadcast.hostId;
      if (hostId && hostId !== socket.id && room.participants.has(hostId)) {
        io.to(hostId).emit('relay:viewer_joined', { viewerId: socket.id });
      }
    });

    socket.on('rtc:viewer_join', (payload?: { hostId?: string }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || !room.liveBroadcast) return;
      const hostId = payload?.hostId || room.liveBroadcast.hostId;
      if (hostId && hostId !== socket.id && room.participants.has(hostId)) {
        io.to(hostId).emit('rtc:viewer_join', { viewerId: socket.id });
      }
    });

    socket.on('rtc:signal', (payload?: { to?: string; data?: unknown }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room || !payload?.to || !payload?.data) return;
      if (!room.participants.has(payload.to)) return;
      io.to(payload.to).emit('rtc:signal', {
        from: socket.id,
        data: payload.data,
      });
    });

    // --- Voice Chat over WSS Port 443 (100% VPN-free in Iran) ---
    socket.on('voice:join', () => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      const p = room.participants.get(socket.id);
      if (p?.isMutedByHost) {
        socket.emit('room:error', { message: '🔇 شما توسط میزبان میوت شده‌اید.' });
        return;
      }
      const vp = roomManager.joinVoice(room, socket.id);
      if (vp) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
        socket.to(room.code).emit('voice:peer_joined', { peerId: socket.id, name: vp.name });
      }
    });

    socket.on('voice:leave', () => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      if (roomManager.leaveVoice(room, socket.id)) {
        io.to(room.code).emit('voice:peer_left', { peerId: socket.id });
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on('voice:mute', (payload?: { muted?: boolean }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      if (roomManager.setVoiceMuted(room, socket.id, Boolean(payload?.muted))) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });

    socket.on(
      'voice:chunk',
      (payload?: { mimeType?: string; isInit?: boolean; chunk?: Buffer | ArrayBuffer }) => {
        const room = roomManager.getRoomBySocket(socket.id);
        if (!room || !room.voiceParticipants.has(socket.id)) return;
        const p = room.participants.get(socket.id);
        const vp = room.voiceParticipants.get(socket.id);
        if (!vp || vp.muted || p?.isMutedByHost || !payload?.chunk) return;
        const voiceBytes = Buffer.isBuffer(payload.chunk) ? payload.chunk.byteLength : (payload.chunk as ArrayBuffer).byteLength ?? 0;
        if (voiceBytes <= 0 || voiceBytes > MAX_VOICE_CHUNK_BYTES) return;
        socket.to(room.code).emit('voice:chunk', {
          senderId: socket.id,
          senderName: vp.name,
          mimeType: payload.mimeType || 'audio/webm;codecs=opus',
          isInit: Boolean(payload.isInit),
          chunk: payload.chunk,
        });
      },
    );


    // Cross-platform Push-to-Talk voice clip relay (Android / Windows / Web over WSS 443, zero echo)
    socket.on(
      'voice:ptt',
      (payload?: { audioBase64?: string; audioMime?: string; durationSec?: number }) => {
        const now = Date.now();
        if (now - (lastPttAt.get(socket.id) ?? 0) < 300) return;
        lastPttAt.set(socket.id, now);
        const room = roomManager.getRoomBySocket(socket.id);
        if (!room) return;
        const p = room.participants.get(socket.id);
        if (!p) return;
        if (p.isMutedByHost) {
          socket.emit('room:error', { message: '🔇 شما توسط میزبان میوت شده‌اید.' });
          return;
        }
        const b64 = (payload?.audioBase64 ?? '').trim();
        if (!b64 || b64.length > 360_000) {
          socket.emit('room:error', { message: 'حجم صدای ارسالی بیش از حد مجاز است (حداکثر ۱۵ ثانیه).' });
          return;
        }
        const rawMime = (payload?.audioMime ?? 'audio/mp4').trim().slice(0, 48);
        const safeMime = /^audio\/[a-zA-Z0-9.+_-]+/.test(rawMime) ? rawMime : 'audio/mp4';
        const durationSec = Math.max(1, Math.min(20, Math.round(Number(payload?.durationSec ?? 1))));
        socket.to(room.code).emit('voice:ptt', {
          id: `${socket.id}-${now}`,
          senderId: socket.id,
          senderName: p.name,
          audioBase64: b64,
          audioMime: safeMime,
          durationSec,
        });
      },
    );

    socket.on('disconnect', () => {
      lastReactionAt.delete(socket.id);
      lastChatAt.delete(socket.id);
      lastCreateAt.delete(socket.id);
      lastPttAt.delete(socket.id);
      const affectedPending = roomManager.removePendingBySocket(socket.id);
      for (const r of affectedPending) {
        io.to(r.hostId).emit('room:updated', roomManager.serializeRoom(r));
      }
      const { room } = roomManager.leaveRoom(socket.id);
      if (room) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });
  });
}
