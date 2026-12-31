import React, { useEffect, useRef, useState } from 'react';
import { checkHealth } from '../services/avaApi';
import {
  ArrowUp,
  Captions,
  Keyboard,
  Mic,
  MicOff,
  Pause,
  Play,
  X,
} from 'lucide-react';

export type AvaLiveMode = 'listening' | 'thinking' | 'speaking';

export interface AvaLiveOverlayProps {
  open: boolean;
  onClose: () => void;
  /** Optional hook for applying recognized voice/text commands to app state */
  onCommand?: (commandText: string) => { reply: string; action?: string };
}

const DEMO_COMMANDS = [
  'چراغ‌های پذیرایی رو روشن کن',
  'دمای پذیرایی رو بذار روی ۲۲ درجه',
  'سناریوی شب بخیر رو فعال کن',
];

/**
 * Full-screen Gemini Live-style AVA voice overlay.
 * Faithfully mirrors Stitch code.html (#ava-voice-sheet + 4-layer Aurora silk wave canvas).
 * Ready for real WebSocket + pcm-*-worklet.js integration in Step 6.
 */
export const AvaLiveOverlay: React.FC<AvaLiveOverlayProps> = ({
  open,
  onClose,
  onCommand,
}) => {
  const [mode, setMode] = useState<AvaLiveMode>('listening');
  const [micMuted, setMicMuted] = useState(false);
  const [paused, setPaused] = useState(false);
  const [captions, setCaptions] = useState(true);
  const [keyboardOpen, setKeyboardOpen] = useState(false);
  const [chatInput, setChatInput] = useState('');
  const [transcript, setTranscript] = useState('');
  const [actionBadge, setActionBadge] = useState('');
  const [captionKey, setCaptionKey] = useState(0);
  const [backendOnline, setBackendOnline] = useState<boolean | null>(null);

  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const inputRef = useRef<HTMLInputElement | null>(null);
  const demoIdxRef = useRef(0);
  const timersRef = useRef<number[]>([]);
  const animStateRef = useRef({
    mode: 'listening' as AvaLiveMode,
    idle: false,
    amp: 18,
    speed: 0.02,
    alpha: 0.9,
    t: 0,
  });

  const isIdle = paused || micMuted;

  useEffect(() => {
    animStateRef.current.mode = mode;
    animStateRef.current.idle = isIdle;
  }, [mode, isIdle]);

  const clearTimers = () => {
    timersRef.current.forEach((id) => window.clearTimeout(id));
    timersRef.current = [];
  };

  useEffect(() => {
    if (open) {
      clearTimers();
      setPaused(false);
      setMode('listening');
      setTranscript('');
      setActionBadge('');
      setCaptionKey((k) => k + 1);
      setBackendOnline(null);
      void checkHealth(1800).then((res) => setBackendOnline(res.online));
    } else {
      clearTimers();
    }
    return () => clearTimers();
  }, [open]);

  // 4-layer Aurora silk wave canvas animation (exact match to Stitch code.html)
  useEffect(() => {
    if (!open) return;
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    const layers = [
      {
        freq: 0.011,
        phase: 0.0,
        speedMul: 1.0,
        ampMul: 1.0,
        c1: 'rgba(255, 106, 0, 0.55)',
        c2: 'rgba(255, 106, 0, 0)',
      },
      {
        freq: 0.015,
        phase: 1.7,
        speedMul: -0.82,
        ampMul: 0.82,
        c1: 'rgba(255, 138, 0, 0.50)',
        c2: 'rgba(255, 138, 0, 0)',
      },
      {
        freq: 0.0085,
        phase: 3.1,
        speedMul: 1.25,
        ampMul: 0.72,
        c1: 'rgba(255, 179, 71, 0.42)',
        c2: 'rgba(255, 179, 71, 0)',
      },
      {
        freq: 0.02,
        phase: 4.5,
        speedMul: -1.1,
        ampMul: 0.48,
        c1: 'rgba(255, 214, 153, 0.28)',
        c2: 'rgba(255, 179, 71, 0)',
      },
    ];

    let rafId = 0;

    const resize = () => {
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const w = canvas.clientWidth || 390;
      const h = canvas.clientHeight || 340;
      if (canvas.width !== w * dpr || canvas.height !== h * dpr) {
        canvas.width = w * dpr;
        canvas.height = h * dpr;
      }
      return dpr;
    };

    const frame = () => {
      const dpr = resize();
      const W = canvas.width;
      const H = canvas.height;
      ctx.clearRect(0, 0, W, H);

      const st = animStateRef.current;
      const activeMode = st.idle ? 'idle' : st.mode;
      const targetAmp =
        activeMode === 'speaking'
          ? 46
          : activeMode === 'thinking'
            ? 30
            : activeMode === 'listening'
              ? 18
              : 5;
      const targetSpeed =
        activeMode === 'speaking'
          ? 0.044
          : activeMode === 'thinking'
            ? 0.052
            : activeMode === 'listening'
              ? 0.02
              : 0.007;
      const targetAlpha = activeMode === 'idle' ? 0.32 : 0.95;

      st.amp += (targetAmp - st.amp) * 0.08;
      st.speed += (targetSpeed - st.speed) * 0.08;
      st.alpha += (targetAlpha - st.alpha) * 0.08;
      st.t += st.speed;

      ctx.save();
      ctx.globalCompositeOperation = 'lighter';
      ctx.globalAlpha = st.alpha;

      const baseY = H * 0.72;
      layers.forEach((ly, idx) => {
        const grad = ctx.createLinearGradient(
          0,
          baseY - st.amp * dpr * 1.4,
          0,
          H
        );
        grad.addColorStop(0, ly.c1);
        grad.addColorStop(0.65, ly.c1.replace(/[\d.]+\)$/, '0.16)'));
        grad.addColorStop(1, ly.c2);

        ctx.beginPath();
        ctx.moveTo(0, H);
        const steps = 48;
        for (let i = 0; i <= steps; i++) {
          const x = (i / steps) * W;
          const normX = i / steps;
          const edgeFade = Math.sin(normX * Math.PI);
          const harmonic =
            activeMode === 'speaking'
              ? Math.sin((x * ly.freq) / dpr + st.t * ly.speedMul + ly.phase) *
                  0.7 +
                Math.sin(
                  (x * ly.freq * 1.9) / dpr - st.t * 1.4 + idx
                ) *
                  0.3
              : activeMode === 'thinking'
                ? Math.sin(
                    (normX - 0.5) * 10 + st.t * 1.6 * (idx % 2 === 0 ? 1 : -1)
                  ) * 0.85
                : Math.sin(
                    (x * ly.freq) / dpr + st.t * ly.speedMul + ly.phase
                  );
          const y =
            baseY - harmonic * st.amp * ly.ampMul * dpr * (0.45 + 0.55 * edgeFade);
          ctx.lineTo(x, y);
        }
        ctx.lineTo(W, H);
        ctx.closePath();
        ctx.fillStyle = grad;
        ctx.fill();
      });

      ctx.restore();
      rafId = window.requestAnimationFrame(frame);
    };

    rafId = window.requestAnimationFrame(frame);
    return () => window.cancelAnimationFrame(rafId);
  }, [open]);

  if (!open) return null;

  const runCommand = (cmd: string) => {
    const trimmed = cmd.trim();
    if (!trimmed) return;
    clearTimers();
    setPaused(false);
    setMode('thinking');
    setTranscript(`«${trimmed}»`);
    setActionBadge('');
    setCaptionKey((k) => k + 1);

    const t1 = window.setTimeout(() => {
      const result = onCommand
        ? onCommand(trimmed)
        : { reply: 'انجام شد! وضعیت خانه هوشمند شما به‌روزرسانی شد.' };
      setMode('speaking');
      setTranscript(result.reply);
      setActionBadge(result.action || '');
      setCaptionKey((k) => k + 1);
    }, 600);

    const t2 = window.setTimeout(() => {
      setMode('listening');
    }, 2900);

    timersRef.current.push(t1, t2);
  };

  const handleDemoTap = () => {
    if (isIdle) return;
    const cmd = DEMO_COMMANDS[demoIdxRef.current % DEMO_COMMANDS.length];
    demoIdxRef.current += 1;
    runCommand(cmd);
  };

  const handleToggleKeyboard = () => {
    setKeyboardOpen((prev) => {
      const next = !prev;
      if (next) {
        window.setTimeout(() => inputRef.current?.focus(), 60);
      }
      return next;
    });
  };

  const handleSubmitChat = (e: React.FormEvent) => {
    e.preventDefault();
    if (!chatInput.trim()) return;
    const value = chatInput;
    setChatInput('');
    runCommand(value);
  };

  const statusText = micMuted
    ? 'میکروفون بی‌صدا است'
    : paused
      ? 'مکث موقت'
      : mode === 'thinking'
        ? 'در حال پردازش...'
        : mode === 'speaking'
          ? 'آوا در حال پاسخ...'
          : 'در حال گوش دادن...';

  const auroraTransform = isIdle
    ? 'translateX(-50%) scale(0.95, 0.78)'
    : mode === 'speaking'
      ? 'translateX(-50%) scale(1.1, 1.15)'
      : mode === 'thinking'
        ? 'translateX(-50%) scale(1.02, 1.05)'
        : 'translateX(-50%) scale(1, 0.98)';

  const auroraOpacity = isIdle
    ? 0.28
    : mode === 'speaking'
      ? 1
      : mode === 'thinking'
        ? 0.9
        : 0.78;

  return (
    <div
      dir="rtl"
      role="dialog"
      aria-modal="true"
      aria-label="آوا لایو"
      className="fixed inset-0 z-[80] flex flex-col overflow-hidden bg-[#090A0D] select-none ava-page-enter"
    >
      {/* Bottom-Anchored Fluid Ambient Aurora Glow + Silk Wave Canvas */}
      <div
        className="ava-live-aurora-glow pointer-events-none absolute -bottom-24 left-1/2 h-[360px] w-[150%] rounded-[100%]"
        style={{
          background:
            'radial-gradient(ellipse at 50% 85%, rgba(255,106,0,0.42) 0%, rgba(255,138,0,0.26) 38%, rgba(255,179,71,0.12) 62%, rgba(9,10,13,0) 80%)',
          filter: 'blur(44px)',
          opacity: auroraOpacity,
          transform: auroraTransform,
        }}
      />
      <canvas
        ref={canvasRef}
        className="pointer-events-none absolute inset-x-0 bottom-0 z-0 h-[340px] w-full"
      />

      <div
        className="relative z-10 mx-auto flex h-full w-full max-w-md flex-1 flex-col px-6 pb-8"
        style={{
          paddingTop: 'max(20px, env(safe-area-inset-top))',
          paddingBottom: 'max(32px, env(safe-area-inset-bottom))',
        }}
      >
        {/* Ultra-Minimal Top Header */}
        <div className="relative flex h-11 shrink-0 items-center justify-center">
          {/* Top-Left: Subtle Captions (CC) Toggle */}
          <button
            type="button"
            onClick={() => setCaptions((v) => !v)}
            aria-label="زیرنویس"
            className="absolute left-0 flex h-10 w-10 items-center justify-center rounded-full border transition-all"
            style={{
              background: captions
                ? 'rgba(255,255,255,0.14)'
                : 'rgba(255,255,255,0.06)',
              borderColor: captions
                ? 'rgba(255,138,0,0.45)'
                : 'rgba(255,255,255,0.08)',
              backdropFilter: 'blur(12px)',
            }}
          >
            <Captions className="h-5 w-5 text-white/90" />
          </button>

          {/* Center: Tiny 3-Bar Sound Icon + آوا لایو */}
          <div className="inline-flex items-center gap-2 rounded-full border border-white/[0.06] bg-white/[0.04] px-3.5 py-1.5">
            <span dir="ltr" className="inline-flex h-3.5 items-center gap-[3px]">
              <span
                className={[
                  'ava-live-mini-bar h-2 w-[2.5px] rounded-full bg-[#FF8A00]',
                  isIdle ? 'paused' : '',
                ].join(' ')}
                style={{ animationDelay: '0s' }}
              />
              <span
                className={[
                  'ava-live-mini-bar h-3.5 w-[2.5px] rounded-full bg-[#FFB347]',
                  isIdle ? 'paused' : '',
                ].join(' ')}
                style={{ animationDelay: '0.22s' }}
              />
              <span
                className={[
                  'ava-live-mini-bar h-2.5 w-[2.5px] rounded-full bg-[#FF6A00]',
                  isIdle ? 'paused' : '',
                ].join(' ')}
                style={{ animationDelay: '0.44s' }}
              />
            </span>
            <span className="text-[14px] font-semibold tracking-tight text-white/90">
              آوا لایو
            </span>
          </div>

          {/* Top-Right: Unobtrusive Keyboard Switch */}
          <button
            type="button"
            onClick={handleToggleKeyboard}
            aria-label="تایپ فرمان"
            className="absolute right-0 flex h-9 w-9 items-center justify-center rounded-full text-white/50 transition-all hover:text-white"
            style={{ background: 'rgba(255,255,255,0.04)' }}
          >
            <Keyboard className="h-[18px] w-[18px]" />
          </button>
        </div>

        {/* Spacious Center Area: Borderless Floating Status & Live Transcript */}
        <button
          type="button"
          onClick={handleDemoTap}
          className="flex flex-1 flex-col items-center justify-center px-3 pb-12 text-center outline-none"
        >
          <p className="mb-2 text-[13px] font-medium text-white/55 transition-all">
            {statusText}
          </p>
          {backendOnline !== null && (
            <span
              className={[
                'mb-4 inline-flex items-center gap-1.5 rounded-full border px-2.5 py-0.5 text-[10.5px] font-semibold',
                backendOnline
                  ? 'border-emerald-500/35 bg-emerald-500/15 text-[#34D399]'
                  : 'border-white/10 bg-white/[0.05] text-white/55',
              ].join(' ')}
            >
              <span
                className={[
                  'h-1.5 w-1.5 rounded-full',
                  backendOnline ? 'bg-[#34D399]' : 'bg-white/40',
                ].join(' ')}
              />
              {backendOnline ? 'متصل به سرور آوا' : 'حالت آفلاین / نمایشی'}
            </span>
          )}
          <div
            className="flex min-h-[96px] flex-col items-center justify-center gap-3 transition-opacity duration-300"
            style={{ opacity: captions ? 1 : 0 }}
          >
            <p
              key={captionKey}
              className="ava-live-caption-enter max-w-[310px] text-[20px] font-medium leading-relaxed"
              style={{
                color: transcript ? '#FFFFFF' : 'rgba(255,255,255,0.38)',
              }}
            >
              {transcript || (isIdle ? '' : 'صحبت کنید یا برای تست لمس کنید...')}
            </p>
            <p
              className="text-[13px] font-semibold text-[#FFB347]/90 transition-opacity duration-300"
              style={{ opacity: actionBadge ? 1 : 0 }}
            >
              {actionBadge}
            </p>
          </div>
        </button>

        {/* Optional Hidden-by-Default Minimal Text Input */}
        {keyboardOpen && (
          <form
            onSubmit={handleSubmitChat}
            className="mb-5 flex shrink-0 items-center gap-2 rounded-full border border-white/[0.12] bg-white/[0.08] px-4 py-1.5 backdrop-blur-xl"
          >
            <input
              ref={inputRef}
              type="text"
              value={chatInput}
              onChange={(e) => setChatInput(e.target.value)}
              placeholder="فرمان خود را بنویسید..."
              className="h-9 flex-1 bg-transparent text-[13.5px] text-white placeholder-white/45 outline-none"
            />
            <button
              type="submit"
              aria-label="ارسال"
              className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-[#FF8A00] text-black active:scale-95"
            >
              <ArrowUp className="h-[18px] w-[18px]" />
            </button>
          </form>
        )}

        {/* Signature Gemini Live Bottom Control Dock */}
        <div className="flex shrink-0 items-center justify-center gap-5 pb-2">
          {/* 1) Mute / Mic Toggle */}
          <button
            type="button"
            onClick={() => setMicMuted((v) => !v)}
            aria-label="میکروفون"
            className="flex h-[60px] w-[60px] items-center justify-center rounded-full border transition-all duration-200 active:scale-95"
            style={
              micMuted
                ? {
                    background: '#FFFFFF',
                    color: '#090A0D',
                    borderColor: '#FFFFFF',
                  }
                : {
                    background: 'rgba(255,255,255,0.10)',
                    color: '#FFFFFF',
                    borderColor: 'rgba(255,255,255,0.12)',
                    backdropFilter: 'blur(16px)',
                  }
            }
          >
            {micMuted ? (
              <MicOff className="h-[26px] w-[26px]" />
            ) : (
              <Mic className="h-[26px] w-[26px]" />
            )}
          </button>

          {/* 2) Pause / Hold Live */}
          <button
            type="button"
            onClick={() => {
              setPaused((v) => {
                const next = !v;
                if (next) clearTimers();
                return next;
              });
            }}
            aria-label="مکث"
            className="flex h-[60px] w-[60px] items-center justify-center rounded-full border transition-all duration-200 active:scale-95"
            style={
              paused
                ? {
                    background: 'rgba(255,138,0,0.22)',
                    color: '#FF8A00',
                    borderColor: 'rgba(255,138,0,0.45)',
                  }
                : {
                    background: 'rgba(255,255,255,0.10)',
                    color: '#FFFFFF',
                    borderColor: 'rgba(255,255,255,0.12)',
                    backdropFilter: 'blur(16px)',
                  }
            }
          >
            {paused ? (
              <Play className="h-[26px] w-[26px]" />
            ) : (
              <Pause className="h-[26px] w-[26px]" />
            )}
          </button>

          {/* 3) End Live Session */}
          <button
            type="button"
            onClick={onClose}
            aria-label="پایان"
            className="flex h-[60px] w-[60px] items-center justify-center rounded-full bg-[#EF4444] text-white shadow-[0_8px_28px_rgba(239,68,68,0.42)] transition-all duration-200 hover:bg-[#DC2626] active:scale-95"
          >
            <X className="h-[26px] w-[26px]" />
          </button>
        </div>
      </div>
    </div>
  );
};
