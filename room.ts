export type MediaMode = 'none' | 'local' | 'url';

export interface MediaSource {
  mode: MediaMode;
  title: string;
  url?: string;
  durationSec?: number;
}

export interface PlaybackState {
  isPlaying: boolean;
  /** Playback position in seconds as of `updatedAtMs`. */
  positionSec: number;
  /** Server timestamp (ms since epoch) when `positionSec` was recorded. */
  updatedAtMs: number;
  /** True when playback was automatically paused because a participant is buffering. */
  pausedForBuffer: boolean;
  /** Display name of the participant currently causing a buffer wait, if any. */
  bufferingUserName?: string;
}

export interface SubtitleState {
  fileName: string;
  /** Clean UTF-8 SRT text repaired by the host's Persian subtitle engine. */
  content: string;
  /** Synchronized delay offset in seconds (can be negative or positive). */
  offsetSec: number;
  updatedAtMs: number;
}

export interface Participant {
  id: string;
  name: string;
  isHost: boolean;
  isBuffering: boolean;
  isMutedByHost: boolean;
  localDurationSec?: number;
  durationMismatch: boolean;
  joinedAtMs: number;
}

export interface ChatMessage {
  id: string;
  senderId: string;
  senderName: string;
  text: string;
  sentAtMs: number;
  audioBase64?: string;
  audioMime?: string;
  durationSec?: number;
}

export interface QueueItem {
  id: string;
  title: string;
  url: string;
  addedBy: string;
  addedAtMs: number;
}

export interface PollOption {
  id: string;
  text: string;
  voterIds: string[];
}

export interface RoomPoll {
  id: string;
  question: string;
  createdBy: string;
  options: PollOption[];
  isOpen: boolean;
  createdAtMs: number;
}

export interface LiveBroadcastState {
  hostId: string;
  hostName: string;
  title: string;
  startedAtMs: number;
}

export interface PendingJoinRequest {
  id: string;
  name: string;
  requestedAtMs: number;
}

export interface VoiceParticipant {
  id: string;
  name: string;
  muted: boolean;
  joinedAtMs: number;
}

export interface Room {
  code: string;
  hostId: string;
  hostOnlyControl: boolean;
  requireApproval: boolean;
  chatLocked: boolean;
  media: MediaSource;
  playback: PlaybackState;
  subtitle: SubtitleState | null;
  participants: Map<string, Participant>;
  pendingRequests: Map<string, PendingJoinRequest>;
  voiceParticipants: Map<string, VoiceParticipant>;
  recentMessages: ChatMessage[];
  queue: QueueItem[];
  poll: RoomPoll | null;
  liveBroadcast: LiveBroadcastState | null;
  createdAtMs: number;
  lastActivityMs: number;
  /** Set when the last participant leaves; room stays alive during grace period. */
  emptySinceMs?: number;
}

export interface SerializedRoom {
  code: string;
  hostId: string;
  hostOnlyControl: boolean;
  requireApproval: boolean;
  chatLocked: boolean;
  media: MediaSource;
  playback: PlaybackState;
  subtitle: SubtitleState | null;
  participants: Participant[];
  pendingRequests: PendingJoinRequest[];
  voiceParticipants: VoiceParticipant[];
  recentMessages: ChatMessage[];
  queue: QueueItem[];
  poll: RoomPoll | null;
  liveBroadcast: LiveBroadcastState | null;
  serverTimeMs: number;
}
