import { Server, Socket } from 'socket.io';
import { RoomManager } from '../rooms/roomManager';
import { MediaMode } from '../types/room';

const ALLOWED_REACTIONS = new Set(['😂', '😮', '😢', '🔥', '❤️', '👏']);

interface HandlerOptions {
  maxSubtitleBytes: number;
}

export function registerSocketHandlers(
  io: Server,
  roomManager: RoomManager,
  options: HandlerOptions,
): void {
  const lastReactionAt = new Map<string, number>();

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
        const room = roomManager.createRoom(socket.id, payload?.name ?? '');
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
        const code = (payload?.code ?? '').trim().toUpperCase();
        if (!code) {
          if (typeof ack === 'function') {
            ack({ ok: false, error: 'کد اتاق وارد نشده است.' });
          }
          return;
        }

        const room = roomManager.joinRoom(socket.id, code, payload?.name ?? '');
        if (!room) {
          if (typeof ack === 'function') {
            ack({ ok: false, error: 'اتاقی با این کد پیدا نشد.' });
          }
          return;
        }

        socket.join(room.code);
        const serialized = roomManager.serializeRoom(room);
        if (typeof ack === 'function') {
          ack({ ok: true, room: serialized });
        }
        socket.to(room.code).emit('room:updated', serialized);
      },
    );

    socket.on('room:leave', () => {
      const { room, roomCode } = roomManager.leaveRoom(socket.id);
      if (roomCode) {
        socket.leave(roomCode);
      }
      if (room) {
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
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      const message = roomManager.addChatMessage(room, socket.id, payload?.text ?? '');
      if (message) {
        io.to(room.code).emit('chat:message', message);
      }
    });

    socket.on('chat:reaction', (payload: { emoji?: string }) => {
      const room = roomManager.getRoomBySocket(socket.id);
      if (!room) return;
      const emoji = payload?.emoji ?? '';
      if (!ALLOWED_REACTIONS.has(emoji)) return;

      const now = Date.now();
      const prev = lastReactionAt.get(socket.id) ?? 0;
      if (now - prev < 400) return; // Simple anti-spam throttle
      lastReactionAt.set(socket.id, now);

      const sender = room.participants.get(socket.id);
      io.to(room.code).emit('chat:reaction', {
        id: `${socket.id}-${now}`,
        emoji,
        senderName: sender?.name ?? 'کاربر',
        sentAtMs: now,
      });
    });

    socket.on('disconnect', () => {
      lastReactionAt.delete(socket.id);
      const { room } = roomManager.leaveRoom(socket.id);
      if (room) {
        io.to(room.code).emit('room:updated', roomManager.serializeRoom(room));
      }
    });
  });
}
