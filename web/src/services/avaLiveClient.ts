/**
 * WebSocket client for `/ws/live` (Gemini Live / Cloud WS bridge in `app/main.py`).
 * Decouples real-time bidirectional voice/text transport from the React UI.
 */

import { getStoredToken } from './avaApi';

export type LiveSocketStatus = 'disconnected' | 'connecting' | 'connected' | 'error';

export interface LiveSocketCallbacks {
  onStatusChange?: (status: LiveSocketStatus) => void;
  onTranscript?: (text: string, role: 'user' | 'assistant') => void;
  onAction?: (message: string) => void;
  onError?: (reason: string) => void;
}

export class AvaLiveSocketClient {
  private ws: WebSocket | null = null;
  private callbacks: LiveSocketCallbacks;

  constructor(callbacks: LiveSocketCallbacks = {}) {
    this.callbacks = callbacks;
  }

  public connect(resumeSessionId?: string): void {
    this.disconnect();
    const token = getStoredToken();
    const proto = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
    const params = new URLSearchParams();
    if (token) params.set('token', token);
    if (resumeSessionId) params.set('resume_session', resumeSessionId);
    const query = params.toString() ? `?${params.toString()}` : '';
    const url = `${proto}//${window.location.host}/ws/live${query}`;

    this.callbacks.onStatusChange?.('connecting');

    try {
      const socket = new WebSocket(url);
      this.ws = socket;

      socket.onopen = () => {
        this.callbacks.onStatusChange?.('connected');
      };

      socket.onmessage = (event) => {
        if (typeof event.data !== 'string') return;
        try {
          const msg = JSON.parse(event.data) as {
            type?: string;
            text?: string;
            transcript?: string;
            message?: string;
            role?: 'user' | 'assistant';
          };
          if (msg.type === 'transcript' || msg.text || msg.transcript) {
            this.callbacks.onTranscript?.(
              msg.text ?? msg.transcript ?? '',
              msg.role ?? 'assistant'
            );
          } else if (msg.type === 'tool_result' && msg.message) {
            this.callbacks.onAction?.(msg.message);
          }
        } catch {
          // Ignore non-JSON control frames
        }
      };

      socket.onerror = () => {
        this.callbacks.onStatusChange?.('error');
        this.callbacks.onError?.('اتصال زنده به سرور آوا در دسترس نیست.');
      };

      socket.onclose = () => {
        this.callbacks.onStatusChange?.('disconnected');
        this.ws = null;
      };
    } catch {
      this.callbacks.onStatusChange?.('error');
      this.callbacks.onError?.('خطا در ایجاد نشست WebSocket.');
    }
  }

  public sendText(text: string): boolean {
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN) return false;
    this.ws.send(JSON.stringify({ type: 'text', text }));
    return true;
  }

  public sendPcmChunk(chunk: ArrayBuffer): boolean {
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN) return false;
    this.ws.send(chunk);
    return true;
  }

  public disconnect(): void {
    if (this.ws) {
      try {
        this.ws.close();
      } catch {
        // Ignore
      }
      this.ws = null;
    }
    this.callbacks.onStatusChange?.('disconnected');
  }
}
