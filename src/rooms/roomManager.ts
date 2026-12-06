import crypto from 'crypto';
import {
  ChatMessage,
  MediaSource,
  Participant,
  PendingJoinRequest,
  QueueItem,
  Room,
  RoomPoll,
  SerializedRoom,
  SubtitleState,
  VoiceParticipant,
} from '../types/room';

const ROOM_CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const ROOM_CODE_LENGTH = 6;
const MAX_CHAT_HISTORY = 50;
const MAX_RETAINED_VOICE_NOTES = 5;
const MAX_QUEUE_ITEMS = 30;
const MAX_ROOMS = Number(process.env.MAX_ROOMS || 150);
const DURATION_MISMATCH_THRESHOLD_SEC = 3.0;
/** Keep an empty room alive for 2 minutes so mobile hosts can switch apps to share the code. */
const EMPTY_ROOM_GRACE_MS = 120_000;

export class RoomManager {
  private readonly rooms = new Map<string, Room>();
  private readonly socketToRoom = new Map<string, string>();
  private readonly idleTtlMs: number;

  constructor(idleTtlMs = 7_200_000) {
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
    return crypto.randomBytes(3).toString('hex').toUpperCase();
  }

  public createRoom(socketId: string, rawName: string): Room | null {
    if (this.rooms.size >= MAX_ROOMS) {
      this.cleanupIdleRooms();
      if (this.rooms.size >= MAX_ROOMS) return null;
    }
    this.leaveRoom(socketId);

    const now = Date.now();
    const code = this.generateRoomCode();
    const hostName = this.sanitizeName(rawName, 'میزبان');

    const host: Participant = {
      id: socketId,
      name: hostName,
      isHost: true,
      isBuffering: false,
      isMutedByHost: false,
      durationMismatch: false,
      joinedAtMs: now,
    };

    const room: Room = {
      code,
      hostId: socketId,
      hostOnlyControl: false,
      requireApproval: false,
      chatLocked: false,
      media: { mode: 'none', title: '' },
      playback: {
        isPlaying: false,
        positionSec: 0,
        updatedAtMs: now,
        pausedForBuffer: false,
      },
      subtitle: null,
      participants: new Map([[socketId, host]]),
      pendingRequests: new Map(),
      voiceParticipants: new Map(),
      recentMessages: [],
      queue: [],
      poll: null,
      liveBroadcast: null,
      createdAtMs: now,
      lastActivityMs: now,
    };

    this.rooms.set(code, room);
    this.socketToRoom.set(socketId, code);
    return room;
  }

  public joinRoom(socketId: string, rawCode: string, rawName: string): Room | null {
    const code = rawCode.replace(/\s+/g, '').toUpperCase().slice(0, ROOM_CODE_LENGTH);
    const room = this.rooms.get(code);
    if (!room) {
      return null;
    }

    // If the room already exceeded its empty grace period, evict it now.
    if (room.emptySinceMs && Date.now() - room.emptySinceMs > EMPTY_ROOM_GRACE_MS) {
      this.rooms.delete(code);
      return null;
    }

    this.leaveRoom(socketId);

    const now = Date.now();
    const wasEmpty = room.participants.size === 0;
    const participant: Participant = {
      id: socketId,
      name: this.sanitizeName(rawName, wasEmpty ? 'میزبان' : `مهمان ${room.participants.size + 1}`),
      isHost: wasEmpty,
      isBuffering: false,
      isMutedByHost: false,
      durationMismatch: false,
      joinedAtMs: now,
    };

    if (wasEmpty) {
      room.hostId = socketId;
      room.emptySinceMs = undefined;
    }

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
    room.voiceParticipants.delete(socketId);
    if (room.liveBroadcast && room.liveBroadcast.hostId === socketId) {
      room.liveBroadcast = null;
    }
    room.lastActivityMs = Date.now();

    if (room.participants.size === 0) {
      // Keep room alive for grace period instead of deleting immediately.
      room.emptySinceMs = Date.now();
      room.playback.isPlaying = false;
      room.playback.pausedForBuffer = false;
      room.playback.bufferingUserName = undefined;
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

  public setChatLocked(room: Room, socketId: string, locked: boolean): boolean {
    if (room.hostId !== socketId) return false;
    room.chatLocked = locked;
    room.lastActivityMs = Date.now();
    return true;
  }

  public setUserMutedByHost(room: Room, hostSocketId: string, targetSocketId: string, muted: boolean): boolean {
    if (room.hostId !== hostSocketId || targetSocketId === hostSocketId) return false;
    const target = room.participants.get(targetSocketId);
    if (!target) return false;
    target.isMutedByHost = muted;
    const vp = room.voiceParticipants.get(targetSocketId);
    if (vp && muted) {
      vp.muted = true;
    }
    room.lastActivityMs = Date.now();
    return true;
  }

  public addVoiceMessage(
    room: Room,
    socketId: string,
    audioBase64: string,
    audioMime: string,
    durationSec: number,
  ): ChatMessage | null {
    const participant = room.participants.get(socketId);
    if (!participant) return null;
    if (participant.isMutedByHost) return null;
    if (room.chatLocked && room.hostId !== socketId) return null;
    const message: ChatMessage = {
      id: crypto.randomUUID(),
      senderId: socketId,
      senderName: participant.name,
      text: '🎤 پیام صوتی',
      sentAtMs: Date.now(),
      audioBase64,
      audioMime: (audioMime || 'audio/webm').slice(0, 60),
      durationSec: Math.max(1, Math.min(60, Math.round(durationSec || 1))),
    };
    room.recentMessages.push(message);
    if (room.recentMessages.length > MAX_CHAT_HISTORY) {
      room.recentMessages.shift();
    }
    // Keep audioBase64 only on the latest N voice notes to protect server RAM.
    let keptVoice = 0;
    for (let i = room.recentMessages.length - 1; i >= 0; i--) {
      const m = room.recentMessages[i];
      if (m.audioBase64) {
        keptVoice++;
        if (keptVoice > MAX_RETAINED_VOICE_NOTES) {
          delete m.audioBase64;
        }
      }
    }
    room.lastActivityMs = Date.now();
    return message;
  }

  public setRequireApproval(room: Room, socketId: string, requireApproval: boolean): boolean {
    if (room.hostId !== socketId) return false;
    room.requireApproval = requireApproval;
    room.lastActivityMs = Date.now();
    return true;
  }

  public requestJoin(
    socketId: string,
    rawCode: string,
    rawName: string,
  ):
    | { status: 'not_found' }
    | { status: 'pending'; room: Room; request: PendingJoinRequest }
    | { status: 'joined'; room: Room } {
    const code = rawCode.replace(/\s+/g, '').toUpperCase().slice(0, ROOM_CODE_LENGTH);
    const room = this.rooms.get(code);
    if (!room) return { status: 'not_found' };
    if (room.emptySinceMs && Date.now() - room.emptySinceMs > EMPTY_ROOM_GRACE_MS) {
      this.rooms.delete(code);
      return { status: 'not_found' };
    }

    if (room.requireApproval && room.participants.size > 0 && room.hostId !== socketId) {
      this.removePendingBySocket(socketId);
      const req: PendingJoinRequest = {
        id: socketId,
        name: this.sanitizeName(rawName, `مهمان ${room.participants.size + 1}`),
        requestedAtMs: Date.now(),
      };
      room.pendingRequests.set(socketId, req);
      room.lastActivityMs = Date.now();
      return { status: 'pending', room, request: req };
    }

    const joined = this.joinRoom(socketId, code, rawName);
    if (!joined) return { status: 'not_found' };
    return { status: 'joined', room: joined };
  }

  public approveJoin(
    room: Room,
    hostSocketId: string,
    targetSocketId: string,
  ): { ok: boolean; participant?: Participant } {
    if (room.hostId !== hostSocketId) return { ok: false };
    const req = room.pendingRequests.get(targetSocketId);
    if (!req) return { ok: false };
    room.pendingRequests.delete(targetSocketId);

    this.leaveRoom(targetSocketId);
    const now = Date.now();
    const participant: Participant = {
      id: targetSocketId,
      name: req.name,
      isHost: false,
      isBuffering: false,
      isMutedByHost: false,
      durationMismatch: false,
      joinedAtMs: now,
    };
    room.participants.set(targetSocketId, participant);
    room.lastActivityMs = now;
    this.socketToRoom.set(targetSocketId, room.code);
    return { ok: true, participant };
  }

  public rejectJoin(room: Room, hostSocketId: string, targetSocketId: string): boolean {
    if (room.hostId !== hostSocketId) return false;
    return room.pendingRequests.delete(targetSocketId);
  }

  public removePendingBySocket(socketId: string): Room[] {
    const affected: Room[] = [];
    for (const room of this.rooms.values()) {
      if (room.pendingRequests.delete(socketId)) {
        affected.push(room);
      }
    }
    return affected;
  }

  public kickParticipant(room: Room, hostSocketId: string, targetSocketId: string): boolean {
    if (room.hostId !== hostSocketId || targetSocketId === hostSocketId) return false;
    if (!room.participants.has(targetSocketId)) return false;
    room.participants.delete(targetSocketId);
    this.socketToRoom.delete(targetSocketId);
    if (room.liveBroadcast && room.liveBroadcast.hostId === targetSocketId) {
      room.liveBroadcast = null;
    }
    this.recomputeBufferPause(room);
    room.lastActivityMs = Date.now();
    return true;
  }

  public closeRoomByHost(
    socketId: string,
  ): { roomCode: string; participantIds: string[]; pendingIds: string[] } | null {
    const code = this.socketToRoom.get(socketId);
    if (!code) return null;
    const room = this.rooms.get(code);
    if (!room || room.hostId !== socketId) return null;

    const participantIds = Array.from(room.participants.keys());
    const pendingIds = Array.from(room.pendingRequests.keys());
    for (const pid of participantIds) {
      this.socketToRoom.delete(pid);
    }
    this.rooms.delete(code);
    return { roomCode: code, participantIds, pendingIds };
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
    for (const p of room.participants.values()) {
      p.isBuffering = false;
      p.durationMismatch = false;
      p.localDurationSec = undefined;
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
    if (participant.isHost && room.media.mode === 'local') {
      room.media.durationSec = durationSec;
    }

    const referenceDuration = room.media.durationSec;
    if (typeof referenceDuration === 'number' && referenceDuration > 0) {
      for (const p of room.participants.values()) {
        if (typeof p.localDurationSec === 'number') {
          p.durationMismatch =
            Math.abs(p.localDurationSec - referenceDuration) > DURATION_MISMATCH_THRESHOLD_SEC;
        }
      }
    }
    room.lastActivityMs = Date.now();
    return true;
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
      isPlaying: room.playback.pausedForBuffer ? false : isPlaying,
      positionSec: Math.max(0, positionSec),
      updatedAtMs: now,
      pausedForBuffer: room.playback.pausedForBuffer,
      bufferingUserName: room.playback.bufferingUserName,
    };
    room.lastActivityMs = now;
    return true;
  }

  public setParticipantBuffering(
    room: Room,
    socketId: string,
    isBuffering: boolean,
  ): { changed: boolean } {
    const participant = room.participants.get(socketId);
    if (!participant || participant.isBuffering === isBuffering) {
      return { changed: false };
    }

    participant.isBuffering = isBuffering;
    room.lastActivityMs = Date.now();
    this.recomputeBufferPause(room);
    return { changed: true };
  }

  private recomputeBufferPause(room: Room): void {
    const now = Date.now();
    const bufferingUsers = Array.from(room.participants.values()).filter((p) => p.isBuffering);

    if (bufferingUsers.length > 0) {
      if (room.playback.isPlaying) {
        const elapsed = Math.max(0, (now - room.playback.updatedAtMs) / 1000);
        room.playback.positionSec += elapsed;
      }
      room.playback.isPlaying = false;
      room.playback.pausedForBuffer = true;
      room.playback.bufferingUserName = bufferingUsers[0].name;
      room.playback.updatedAtMs = now;
    } else if (room.playback.pausedForBuffer) {
      room.playback.pausedForBuffer = false;
      room.playback.bufferingUserName = undefined;
      room.playback.isPlaying = true;
      room.playback.updatedAtMs = now;
    }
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
      fileName: fileName.trim().slice(0, 120) || 'subtitle.srt',
      content,
      offsetSec: 0,
      updatedAtMs: now,
    };
    room.subtitle = subtitle;
    room.lastActivityMs = now;
    return subtitle;
  }

  public setSubtitleOffset(room: Room, socketId: string, offsetSec: number): number | null {
    if (!this.canControl(room, socketId)) return null;
    if (!room.subtitle || !Number.isFinite(offsetSec)) return null;

    const clamped = Math.max(-30, Math.min(30, Math.round(offsetSec * 10) / 10));
    room.subtitle.offsetSec = clamped;
    room.subtitle.updatedAtMs = Date.now();
    room.lastActivityMs = Date.now();
    return clamped;
  }

  public addChatMessage(room: Room, socketId: string, rawText: string): ChatMessage | null {
    const participant = room.participants.get(socketId);
    const text = rawText.trim().slice(0, 500);
    if (!participant || !text) return null;

    const message: ChatMessage = {
      id: crypto.randomUUID(),
      senderId: socketId,
      senderName: participant.name,
      text,
      sentAtMs: Date.now(),
    };
    room.recentMessages.push(message);
    if (room.recentMessages.length > MAX_CHAT_HISTORY) {
      room.recentMessages.shift();
    }
    room.lastActivityMs = Date.now();
    return message;
  }

  // --- Up-Next Playlist Queue ---

  public addToQueue(
    room: Room,
    socketId: string,
    rawUrl: string,
    rawTitle: string,
  ): QueueItem | null {
    if (!this.canControl(room, socketId)) return null;
    const url = rawUrl.trim();
    if (!/^https?:\/\/.+/i.test(url)) return null;
    if (room.queue.length >= MAX_QUEUE_ITEMS) return null;

    const participant = room.participants.get(socketId);
    const item: QueueItem = {
      id: crypto.randomUUID(),
      title: rawTitle.trim().slice(0, 140) || 'لینک مستقیم',
      url,
      addedBy: participant?.name ?? 'کاربر',
      addedAtMs: Date.now(),
    };
    room.queue.push(item);
    room.lastActivityMs = Date.now();
    return item;
  }

  public removeFromQueue(room: Room, socketId: string, itemId: string): boolean {
    if (!this.canControl(room, socketId)) return false;
    const before = room.queue.length;
    room.queue = room.queue.filter((q) => q.id !== itemId);
    if (room.queue.length !== before) {
      room.lastActivityMs = Date.now();
      return true;
    }
    return false;
  }

  public playNextFromQueue(room: Room, socketId: string): QueueItem | null {
    if (!this.canControl(room, socketId)) return null;
    const next = room.queue.shift();
    if (!next) return null;

    this.setMediaSource(room, socketId, {
      mode: 'url',
      title: next.title,
      url: next.url,
    });
    return next;
  }

  // --- Live Movie Poll / Voting ---

  public createPoll(
    room: Room,
    socketId: string,
    rawQuestion: string,
    rawOptions: string[],
  ): RoomPoll | null {
    const participant = room.participants.get(socketId);
    if (!participant) return null;

    const question = rawQuestion.trim().slice(0, 140);
    const cleanedOptions = rawOptions
      .map((o) => o.trim().slice(0, 80))
      .filter((o) => o.length > 0)
      .slice(0, 5);

    if (!question || cleanedOptions.length < 2) return null;

    const poll: RoomPoll = {
      id: crypto.randomUUID(),
      question,
      createdBy: participant.name,
      options: cleanedOptions.map((text, idx) => ({
        id: `opt_${idx}_${Date.now()}`,
        text,
        voterIds: [],
      })),
      isOpen: true,
      createdAtMs: Date.now(),
    };

    room.poll = poll;
    room.lastActivityMs = Date.now();
    return poll;
  }

  public votePoll(room: Room, socketId: string, optionId: string): boolean {
    const poll = room.poll;
    if (!poll || !poll.isOpen) return false;
    if (!room.participants.has(socketId)) return false;

    const target = poll.options.find((o) => o.id === optionId);
    if (!target) return false;

    // Remove previous vote by this user from all options (single choice toggle).
    for (const opt of poll.options) {
      opt.voterIds = opt.voterIds.filter((id) => id !== socketId);
    }
    target.voterIds.push(socketId);
    room.lastActivityMs = Date.now();
    return true;
  }

  public closePoll(room: Room, socketId: string): boolean {
    if (!room.poll) return false;
    if (!this.canControl(room, socketId)) return false;
    room.poll.isOpen = false;
    room.lastActivityMs = Date.now();
    return true;
  }

  public startLiveBroadcast(room: Room, socketId: string, title: string): boolean {
    const sender = room.participants.get(socketId);
    if (!sender) return false;
    room.liveBroadcast = {
      hostId: socketId,
      hostName: sender.name,
      title: (title || 'پخش زنده P2P').trim().slice(0, 120),
      startedAtMs: Date.now(),
    };
    room.lastActivityMs = Date.now();
    return true;
  }

  public stopLiveBroadcast(room: Room, socketId: string): boolean {
    if (!room.liveBroadcast) return false;
    if (room.liveBroadcast.hostId !== socketId && room.hostId !== socketId) return false;
    room.liveBroadcast = null;
    room.lastActivityMs = Date.now();
    return true;
  }

  public joinVoice(room: Room, socketId: string): VoiceParticipant | null {
    const participant = room.participants.get(socketId);
    if (!participant) return null;
    const existing = room.voiceParticipants.get(socketId);
    if (existing) return existing;
    const vp: VoiceParticipant = {
      id: socketId,
      name: participant.name,
      muted: false,
      joinedAtMs: Date.now(),
    };
    room.voiceParticipants.set(socketId, vp);
    room.lastActivityMs = Date.now();
    return vp;
  }

  public leaveVoice(room: Room, socketId: string): boolean {
    const deleted = room.voiceParticipants.delete(socketId);
    if (deleted) room.lastActivityMs = Date.now();
    return deleted;
  }

  public setVoiceMuted(room: Room, socketId: string, muted: boolean): boolean {
    const vp = room.voiceParticipants.get(socketId);
    if (!vp) return false;
    vp.muted = muted;
    room.lastActivityMs = Date.now();
    return true;
  }

  public serializeRoom(room: Room): SerializedRoom {
    return {
      code: room.code,
      hostId: room.hostId,
      hostOnlyControl: room.hostOnlyControl,
      requireApproval: room.requireApproval,
      chatLocked: room.chatLocked,
      media: room.media,
      playback: room.playback,
      subtitle: room.subtitle,
      participants: Array.from(room.participants.values()),
      pendingRequests: Array.from(room.pendingRequests.values()),
      voiceParticipants: Array.from(room.voiceParticipants.values()),
      recentMessages: room.recentMessages,
      queue: room.queue,
      poll: room.poll,
      liveBroadcast: room.liveBroadcast,
      serverTimeMs: Date.now(),
    };
  }

  public cleanupIdleRooms(): number {
    const now = Date.now();
    let removed = 0;
    for (const [code, room] of this.rooms.entries()) {
      const expiredEmpty =
        room.emptySinceMs !== undefined && now - room.emptySinceMs > EMPTY_ROOM_GRACE_MS;
      const expiredIdle = now - room.lastActivityMs > this.idleTtlMs;
      if (expiredEmpty || expiredIdle) {
        for (const socketId of room.participants.keys()) {
          this.socketToRoom.delete(socketId);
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

  private sanitizeName(raw: string, fallback: string): string {
    const cleaned = raw.trim().slice(0, 28);
    return cleaned.length > 0 ? cleaned : fallback;
  }
}
