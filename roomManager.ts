import crypto from 'crypto';
import {
  ChatMessage,
  MediaSource,
  Participant,
  Room,
  SerializedRoom,
  SubtitleState,
} from '../types/room';

const ROOM_CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const ROOM_CODE_LENGTH = 6;
const MAX_CHAT_HISTORY = 50;
const DURATION_MISMATCH_THRESHOLD_SEC = 3.0;

export class RoomManager {
  private readonly rooms = new Map<string, Room>();
  private readonly socketToRoom = new Map<string, string>();
  private readonly idleTtlMs: number;

  constructor(idleTtlMs = 7200000) {
    this.idleTtlMs = idleTtlMs;
  }

  public generateRoomCode(): string {
    for (let attempt = 0; attempt < 20; attempt++) {
      let code = '';
      const bytes = crypto.randomBytes(ROOM_CODE_LENGTH);
      for (let i = 0; i < ROOM_CODE_LENGTH; i++) {
        code += ROOM_CODE_ALPHABET[bytes[i] % ROOM_CODE_ALPHABET.length];
      }
      if (!this.rooms.has(code)) {
        return code;
      }
    }
    return crypto.randomBytes(4).toString('hex').toUpperCase();
  }

  public createRoom(socketId: string, rawName: string): Room {
    this.leaveRoom(socketId);

    const now = Date.now();
    const code = this.generateRoomCode();
    const hostName = this.sanitizeName(rawName, 'میزبان');

    const host: Participant = {
      id: socketId,
      name: hostName,
      isHost: true,
      isBuffering: false,
      durationMismatch: false,
      joinedAtMs: now,
    };

    const room: Room = {
      code,
      hostId: socketId,
      hostOnlyControl: false,
      media: { mode: 'none', title: '' },
      playback: {
        isPlaying: false,
        positionSec: 0,
        updatedAtMs: now,
        pausedForBuffer: false,
      },
      subtitle: null,
      participants: new Map([[socketId, host]]),
      recentMessages: [],
      createdAtMs: now,
      lastActivityMs: now,
    };

    this.rooms.set(code, room);
    this.socketToRoom.set(socketId, code);
    return room;
  }

  public joinRoom(socketId: string, rawCode: string, rawName: string): Room | null {
    const code = rawCode.trim().toUpperCase();
    const room = this.rooms.get(code);
    if (!room) {
      return null;
    }

    this.leaveRoom(socketId);

    const now = Date.now();
    const participant: Participant = {
      id: socketId,
      name: this.sanitizeName(rawName, `مهمان ${room.participants.size + 1}`),
      isHost: false,
      isBuffering: false,
      durationMismatch: false,
      joinedAtMs: now,
    };

    room.participants.set(socketId, participant);
    room.lastActivityMs = now;
    this.socketToRoom.set(socketId, code);
    return room;
  }

  public leaveRoom(socketId: string): { room: Room | null; roomCode: string | null } {
    const code = this.socketToRoom.get(socketId);
    if (!code) {
      return { room: null, roomCode: null };
    }

    this.socketToRoom.delete(socketId);
    const room = this.rooms.get(code);
    if (!room) {
      return { room: null, roomCode: code };
    }

    room.participants.delete(socketId);
    room.lastActivityMs = Date.now();

    if (room.participants.size === 0) {
      this.rooms.delete(code);
      return { room: null, roomCode: code };
    }

    // Transfer host role to the earliest remaining participant if the host left.
    if (room.hostId === socketId) {
      const nextHost = Array.from(room.participants.values()).sort(
        (a, b) => a.joinedAtMs - b.joinedAtMs,
      )[0];
      if (nextHost) {
        nextHost.isHost = true;
        room.hostId = nextHost.id;
      }
    }

    // If the leaving user was the one causing a buffer pause, re-evaluate buffer state.
    this.recomputeBufferPause(room);

    return { room, roomCode: code };
  }

  public getRoomBySocket(socketId: string): Room | null {
    const code = this.socketToRoom.get(socketId);
    if (!code) return null;
    return this.rooms.get(code) ?? null;
  }

  public canControl(room: Room, socketId: string): boolean {
    if (!room.hostOnlyControl) return true;
    return room.hostId === socketId;
  }

  public setHostOnlyControl(room: Room, socketId: string, hostOnly: boolean): boolean {
    if (room.hostId !== socketId) return false;
    room.hostOnlyControl = hostOnly;
    room.lastActivityMs = Date.now();
    return true;
  }

  public getEffectivePosition(room: Room, nowMs = Date.now()): number {
    if (!room.playback.isPlaying) {
      return room.playback.positionSec;
    }
    const elapsedSec = Math.max(0, (nowMs - room.playback.updatedAtMs) / 1000);
    return room.playback.positionSec + elapsedSec;
  }

  public updatePlayback(
    room: Room,
    socketId: string,
    isPlaying: boolean,
    positionSec: number,
  ): boolean {
    if (!this.canControl(room, socketId)) return false;
    const now = Date.now();
    room.playback = {
      isPlaying,
      positionSec: Math.max(0, positionSec),
      updatedAtMs: now,
      pausedForBuffer: false,
      bufferingUserName: undefined,
    };
    room.lastActivityMs = now;
    return true;
  }

  public setParticipantBuffering(
    room: Room,
    socketId: string,
    isBuffering: boolean,
  ): { changed: boolean; autoPaused: boolean; autoResumed: boolean } {
    const participant = room.participants.get(socketId);
    if (!participant || participant.isBuffering === isBuffering) {
      return { changed: false, autoPaused: false, autoResumed: false };
    }

    participant.isBuffering = isBuffering;
    room.lastActivityMs = Date.now();

    const result = this.recomputeBufferPause(room);
    return { changed: true, ...result };
  }

  private recomputeBufferPause(room: Room): { autoPaused: boolean; autoResumed: boolean } {
    const now = Date.now();
    const bufferingUsers = Array.from(room.participants.values()).filter((p) => p.isBuffering);

    if (bufferingUsers.length > 0 && room.playback.isPlaying) {
      const currentPos = this.getEffectivePosition(room, now);
      room.playback = {
        isPlaying: false,
        positionSec: currentPos,
        updatedAtMs: now,
        pausedForBuffer: true,
        bufferingUserName: bufferingUsers[0].name,
      };
      return { autoPaused: true, autoResumed: false };
    }

    if (bufferingUsers.length === 0 && room.playback.pausedForBuffer) {
      room.playback = {
        isPlaying: true,
        positionSec: room.playback.positionSec,
        updatedAtMs: now,
        pausedForBuffer: false,
        bufferingUserName: undefined,
      };
      return { autoPaused: false, autoResumed: true };
    }

    if (bufferingUsers.length > 0 && room.playback.pausedForBuffer) {
      room.playback.bufferingUserName = bufferingUsers[0].name;
    }

    return { autoPaused: false, autoResumed: false };
  }

  public setMediaSource(room: Room, socketId: string, media: MediaSource): boolean {
    if (!this.canControl(room, socketId)) return false;
    const now = Date.now();
    room.media = media;
    room.playback = {
      isPlaying: false,
      positionSec: 0,
      updatedAtMs: now,
      pausedForBuffer: false,
    };

    for (const participant of room.participants.values()) {
      participant.isBuffering = false;
      if (participant.id === socketId && media.durationSec) {
        participant.localDurationSec = media.durationSec;
        participant.durationMismatch = false;
      } else {
        participant.durationMismatch = this.isDurationMismatched(
          media.durationSec,
          participant.localDurationSec,
        );
      }
    }

    room.lastActivityMs = now;
    return true;
  }

  public reportLocalDuration(room: Room, socketId: string, durationSec: number): boolean {
    const participant = room.participants.get(socketId);
    if (!participant || !Number.isFinite(durationSec) || durationSec <= 0) {
      return false;
    }

    participant.localDurationSec = durationSec;
    if (room.hostId === socketId && room.media.mode === 'local') {
      room.media.durationSec = durationSec;
      for (const p of room.participants.values()) {
        p.durationMismatch = this.isDurationMismatched(durationSec, p.localDurationSec);
      }
    } else {
      participant.durationMismatch = this.isDurationMismatched(
        room.media.durationSec,
        durationSec,
      );
    }

    room.lastActivityMs = Date.now();
    return true;
  }

  private isDurationMismatched(hostDurationSec?: number, localDurationSec?: number): boolean {
    if (!hostDurationSec || !localDurationSec) return false;
    return Math.abs(hostDurationSec - localDurationSec) > DURATION_MISMATCH_THRESHOLD_SEC;
  }

  public setSubtitle(
    room: Room,
    socketId: string,
    fileName: string,
    content: string,
  ): SubtitleState | null {
    if (!this.canControl(room, socketId)) return null;
    const now = Date.now();
    const subtitle: SubtitleState = {
      fileName: fileName.slice(0, 160),
      content,
      offsetSec: 0,
      updatedAtMs: now,
    };
    room.subtitle = subtitle;
    room.lastActivityMs = now;
    return subtitle;
  }

  public setSubtitleOffset(room: Room, socketId: string, offsetSec: number): number | null {
    if (!this.canControl(room, socketId) || !room.subtitle) return null;
    const clamped = Math.max(-60, Math.min(60, Math.round(offsetSec * 10) / 10));
    room.subtitle.offsetSec = clamped;
    room.subtitle.updatedAtMs = Date.now();
    room.lastActivityMs = room.subtitle.updatedAtMs;
    return clamped;
  }

  public addChatMessage(room: Room, socketId: string, rawText: string): ChatMessage | null {
    const participant = room.participants.get(socketId);
    const text = rawText.trim().slice(0, 400);
    if (!participant || !text) return null;

    const message: ChatMessage = {
      id: crypto.randomUUID(),
      senderId: participant.id,
      senderName: participant.name,
      text,
      sentAtMs: Date.now(),
    };

    room.recentMessages.push(message);
    if (room.recentMessages.length > MAX_CHAT_HISTORY) {
      room.recentMessages.shift();
    }
    room.lastActivityMs = message.sentAtMs;
    return message;
  }

  public serializeRoom(room: Room): SerializedRoom {
    const now = Date.now();
    return {
      code: room.code,
      hostId: room.hostId,
      hostOnlyControl: room.hostOnlyControl,
      media: room.media,
      playback: {
        ...room.playback,
        positionSec: this.getEffectivePosition(room, now),
        updatedAtMs: now,
      },
      subtitle: room.subtitle,
      participants: Array.from(room.participants.values()),
      recentMessages: room.recentMessages,
      serverTimeMs: now,
    };
  }

  public pruneIdleRooms(): number {
    const cutoff = Date.now() - this.idleTtlMs;
    let removed = 0;
    for (const [code, room] of this.rooms.entries()) {
      if (room.lastActivityMs < cutoff) {
        for (const participantId of room.participants.keys()) {
          this.socketToRoom.delete(participantId);
        }
        this.rooms.delete(code);
        removed++;
      }
    }
    return removed;
  }

  public getRoomCount(): number {
    return this.rooms.size;
  }

  private sanitizeName(rawName: string, fallback: string): string {
    const cleaned = (rawName || '').trim().slice(0, 28);
    return cleaned.length > 0 ? cleaned : fallback;
  }
}
