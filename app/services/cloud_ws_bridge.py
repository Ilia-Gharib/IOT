import asyncio
import contextlib
import io
import json
import logging
import math
import secrets
import tempfile
import wave
from array import array
from collections import deque
from pathlib import Path
from typing import Any, Deque, Optional

from fastapi import WebSocket, WebSocketDisconnect

try:
    from app.ai_provider import STTServiceError
    from app.auth import AuthUser, detect_explicit_floors, format_floor_forbidden_detail
    from app.ha_client import (
        HA_OFFLINE_PERSIAN_MESSAGE,
        HAServiceError,
        execute_home_assistant_service,
        get_floor_entities_summary,
    )
    from app.services.llm_service import generate_intent_cloud
    from app.services import stt_service as _stt_service_mod
    from app.services.stt_service import transcribe_audio_cloud
    from app.services.tts_service import synthesize_speech_bytes
    from app.settings import Settings, get_settings
except ImportError:
    from ai_provider import STTServiceError  # type: ignore
    from auth import AuthUser, detect_explicit_floors, format_floor_forbidden_detail  # type: ignore
    from ha_client import (  # type: ignore
        HA_OFFLINE_PERSIAN_MESSAGE,
        HAServiceError,
        execute_home_assistant_service,
        get_floor_entities_summary,
    )
    from services.llm_service import generate_intent_cloud  # type: ignore
    from services import stt_service as _stt_service_mod  # type: ignore
    from services.stt_service import transcribe_audio_cloud  # type: ignore
    from services.tts_service import synthesize_speech_bytes  # type: ignore
    from settings import Settings, get_settings  # type: ignore

logger = logging.getLogger("SmartBuildingVoiceGateway.CloudWS")


def _pcm16_to_wav_bytes(pcm_bytes: bytes, sample_rate: int = 16000) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm_bytes)
    return buf.getvalue()


def _pcm16_rms(pcm_bytes: bytes) -> float:
    aligned = len(pcm_bytes) - (len(pcm_bytes) % 2)
    if aligned <= 0:
        return 0.0
    samples = array("h")
    samples.frombytes(pcm_bytes[:aligned])
    if not samples:
        return 0.0
    sum_sq = sum(s * s for s in samples)
    return math.sqrt(sum_sq / len(samples))


class CloudVoiceWebSocketBridge:
    """
    Handles /ws/live in APP_MODE=cloud_test when LLM_PROVIDER=groq (or non-gemini):
    - Automatic server-side VAD detects end-of-utterance (~850ms silence) so users get replies
      without needing to manually close the mic.
    - Routes audio/text through Groq Whisper STT -> Groq LLM (openai/gpt-oss-120b) ->
      Home Assistant -> ElevenLabs pcm_24000 TTS.
    - Cleanly emits VOICE_UNAVAILABLE JSON error if cloud APIs/VPN are unreachable.
    """

    def __init__(self, websocket: WebSocket, auth_user: AuthUser, settings: Optional[Settings] = None) -> None:
        self.websocket = websocket
        self.auth_user = auth_user
        self.settings = settings or get_settings()
        self.session_id = secrets.token_hex(12)
        self._pcm_buffer = bytearray()
        self._recent_pcm = bytearray()
        self._pre_roll: Deque[bytes] = deque(maxlen=12)  # ~384ms @ 32ms/chunk
        self._in_speech = False
        self._speech_ms = 0.0
        self._silence_ms = 0.0
        self._active_ms = 0.0
        self._since_strong_speech_ms = 0.0
        self._consecutive_voiced = 0
        self._noise_floor_rms = 50.0
        self._peak_rms = 0.0
        self._closed = False
        self._processing_turn = False
        self._turn_task: Optional[asyncio.Task] = None

    def _reset_vad_state(self) -> None:
        self._in_speech = False
        self._speech_ms = 0.0
        self._silence_ms = 0.0
        self._active_ms = 0.0
        self._since_strong_speech_ms = 0.0
        self._consecutive_voiced = 0
        self._peak_rms = 0.0
        self._pcm_buffer.clear()
        self._recent_pcm.clear()
        self._pre_roll.clear()

    async def _speak_and_complete_turn(self, reply_text: str, *, provider: str = "groq") -> None:
        await self.websocket.send_json(
            {
                "type": "output_transcription",
                "text": reply_text,
                "finished": True,
            }
        )
        try:
            pcm_bytes = await synthesize_speech_bytes(
                reply_text,
                settings=self.settings,
                output_format="pcm_24000",
            )
            if pcm_bytes:
                aligned_len = len(pcm_bytes) - (len(pcm_bytes) % 2)
                chunk_size = 3840
                for offset in range(0, aligned_len, chunk_size):
                    await self.websocket.send_bytes(pcm_bytes[offset : offset + chunk_size])
        except Exception as tts_exc:
            logger.warning(f"[CloudWS] ElevenLabs TTS warning: {tts_exc}")
        await self.websocket.send_json({"type": "turn_complete", "provider": provider})

    async def _send_error(self, *, error_code: str, error_stage: str, message: str) -> None:
        with contextlib.suppress(Exception):
            await self.websocket.send_json(
                {
                    "type": "error",
                    "error_code": error_code,
                    "error_stage": error_stage,
                    "message": message,
                    "detail": message,
                }
            )

    async def _process_turn_text(self, user_text: str) -> None:
        clean = (user_text or "").strip()
        if not clean:
            return
        user_floor = self.auth_user.floor if isinstance(self.auth_user.floor, int) else self.auth_user.default_floor
        allowed_set = set(self.auth_user.allowed_floors)

        # Strict pre-LLM floor isolation guard
        explicit_floors = detect_explicit_floors(clean)
        disallowed_floors = explicit_floors - allowed_set
        if disallowed_floors:
            forbidden_msg = format_floor_forbidden_detail(disallowed_floors, self.auth_user.allowed_floors)
            await self._send_error(
                error_code="FLOOR_FORBIDDEN",
                error_stage="auth",
                message=forbidden_msg,
            )
            await self._speak_and_complete_turn(forbidden_msg, provider="auth_guard")
            return

        floor_entities: Optional[list[dict[str, Any]]] = None
        ha_error_msg: Optional[str] = None
        try:
            floor_entities = await asyncio.to_thread(
                get_floor_entities_summary,
                user_floor,
                raise_on_error=True,
                use_cache=True,
            )
        except HAServiceError as ha_exc:
            floor_entities = []
            ha_error_msg = ha_exc.detail

        try:
            decision = await generate_intent_cloud(
                clean,
                default_floor=user_floor,
                floor_entities=floor_entities,
                ha_error=ha_error_msg,
                settings=self.settings,
            )
            intent = decision.get("intent", "chat")
            provider_used = str(decision.get("provider_used") or "groq")

            if intent == "iot_action":
                cmd = decision["command_data"]
                if cmd.floor not in allowed_set:
                    forbidden_msg = format_floor_forbidden_detail({cmd.floor}, self.auth_user.allowed_floors)
                    await self._send_error(
                        error_code="FLOOR_FORBIDDEN",
                        error_stage="auth",
                        message=forbidden_msg,
                    )
                    await self._speak_and_complete_turn(forbidden_msg, provider=provider_used)
                    return

                await self.websocket.send_json(
                    {
                        "type": "tool_call",
                        "name": f"{cmd.domain}.{cmd.service}",
                        "args": {
                            "floor": cmd.floor,
                            "domain": cmd.domain,
                            "service": cmd.service,
                            "entity_id": cmd.entity_id,
                            "service_data": cmd.service_data,
                        },
                    }
                )
                try:
                    ha_res = await asyncio.to_thread(
                        execute_home_assistant_service,
                        cmd,
                        allowed_set,
                    )
                    await self.websocket.send_json(
                        {
                            "type": "tool_result",
                            "result": {
                                "ok": True,
                                "floor": cmd.floor,
                                "domain": cmd.domain,
                                "service": cmd.service,
                                "entity_id": cmd.entity_id,
                                "ha_result": ha_res,
                            },
                        }
                    )
                    reply_text = str(decision.get("initial_reply") or "انجام شد.").strip()
                except HAServiceError as ha_exec_err:
                    await self.websocket.send_json(
                        {
                            "type": "tool_result",
                            "result": {
                                "ok": False,
                                "status_code": ha_exec_err.status_code,
                                "error_code": ha_exec_err.error_code,
                                "floor": cmd.floor,
                                "domain": cmd.domain,
                                "service": cmd.service,
                                "entity_id": cmd.entity_id,
                                "detail": ha_exec_err.detail,
                            },
                        }
                    )
                    reply_text = ha_exec_err.detail or HA_OFFLINE_PERSIAN_MESSAGE
                except Exception as ha_other_err:
                    err_text = f"خطا در اجرای فرمان روی طبقه {cmd.floor}: {ha_other_err}"
                    await self.websocket.send_json(
                        {
                            "type": "tool_result",
                            "result": {
                                "ok": False,
                                "status_code": 502,
                                "error_code": "HA_EXECUTION_ERROR",
                                "floor": cmd.floor,
                                "domain": cmd.domain,
                                "service": cmd.service,
                                "entity_id": cmd.entity_id,
                                "detail": err_text,
                            },
                        }
                    )
                    reply_text = HA_OFFLINE_PERSIAN_MESSAGE
            else:
                reply_text = str(decision.get("reply") or decision.get("initial_reply") or "سلام!").strip()

            await self._speak_and_complete_turn(reply_text, provider=provider_used)
        except Exception as exc:
            logger.error(f"[CloudWS] Turn error ({self.session_id}): {exc}")
            msg = str(exc)
            is_net = any(k in msg.lower() for k in ("network", "connect", "timeout", "شبکه", "دوباره"))
            await self._send_error(
                error_code="VOICE_UNAVAILABLE" if is_net else "CLOUD_LLM_ERROR",
                error_stage="server_to_google",
                message=f"صدا در دسترس نیست: {msg} (دکمه‌ها و کنترل محلی فعال هستند.)" if is_net else msg,
            )

    def _schedule_flush(self, *, force_recent: bool = False) -> None:
        if self._processing_turn:
            return
        if self._turn_task is not None and not self._turn_task.done():
            return

        self._in_speech = False
        self._speech_ms = 0.0
        self._silence_ms = 0.0
        self._active_ms = 0.0
        self._since_strong_speech_ms = 0.0
        self._consecutive_voiced = 0
        peak_rms = self._peak_rms
        self._peak_rms = 0.0

        pcm_data = bytes(self._pcm_buffer)
        self._pcm_buffer.clear()

        if len(pcm_data) < 4800 and force_recent and len(self._recent_pcm) >= 4800:
            recent_data = bytes(self._recent_pcm)
            recent_rms = _pcm16_rms(recent_data)
            if recent_rms >= 35.0:
                pcm_data = recent_data
                peak_rms = max(peak_rms, recent_rms)
        self._recent_pcm.clear()
        self._pre_roll.clear()

        if len(pcm_data) < 4800:  # <150ms @ 16kHz 16-bit
            return

        self._processing_turn = True
        self._turn_task = asyncio.create_task(self._flush_pcm_and_respond(pcm_data, peak_rms))

    async def _flush_pcm_and_respond(self, pcm_data: bytes, peak_rms: float) -> None:
        tmp_path: Optional[Path] = None
        try:
            duration_ms = round(len(pcm_data) / 32.0)
            logger.info(
                f"[CloudWS] Flushing audio turn ({self.session_id}): "
                f"bytes={len(pcm_data)} duration_ms={duration_ms} peak_rms={peak_rms:.1f} "
                f"noise_floor={self._noise_floor_rms:.1f}"
            )
            wav_bytes = _pcm16_to_wav_bytes(pcm_data, sample_rate=16000)
            try:
                if transcribe_audio_cloud is _stt_service_mod.transcribe_audio_cloud:
                    transcript = await transcribe_audio_cloud(
                        None,
                        settings=self.settings,
                        audio_bytes=wav_bytes,
                        filename="voice.wav",
                    )
                else:
                    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tf:
                        tf.write(wav_bytes)
                        tmp_path = Path(tf.name)
                    transcript = await transcribe_audio_cloud(tmp_path, settings=self.settings)
            except STTServiceError as stt_exc:
                logger.error(f"[CloudWS] STT error ({self.session_id}): {stt_exc.detail}")
                await self._send_error(
                    error_code="VOICE_UNAVAILABLE",
                    error_stage="server_to_google",
                    message=f"صدا در دسترس نیست: {stt_exc.detail} (دکمه‌ها و کنترل محلی فعال هستند.)",
                )
                return
            except Exception as exc:
                logger.error(f"[CloudWS] Unexpected STT error ({self.session_id}): {exc}")
                await self._send_error(
                    error_code="VOICE_UNAVAILABLE",
                    error_stage="server_to_google",
                    message=f"صدا در دسترس نیست: خطای سرویس تبدیل گفتار ({exc})",
                )
                return

            if not transcript:
                logger.info(f"[CloudWS] Empty STT transcript ({self.session_id}); ignoring silent/noise turn.")
                return
            await self.websocket.send_json(
                {
                    "type": "input_transcription",
                    "text": transcript,
                    "finished": True,
                }
            )
            await self._process_turn_text(transcript)
        finally:
            if tmp_path is not None:
                with contextlib.suppress(OSError):
                    tmp_path.unlink(missing_ok=True)
            self._processing_turn = False
            self._reset_vad_state()

    async def _handle_pcm_chunk(self, raw_bytes: bytes) -> None:
        if self._processing_turn:
            return
        chunk_ms = len(raw_bytes) / 32.0  # 32 bytes per ms @ 16kHz 16-bit mono
        rms = _pcm16_rms(raw_bytes)

        # Keep rolling 6-second fallback buffer for explicit audio_stream_end
        self._recent_pcm.extend(raw_bytes)
        max_recent = 16000 * 2 * 6
        if len(self._recent_pcm) > max_recent:
            del self._recent_pcm[: len(self._recent_pcm) - max_recent]

        start_threshold = max(95.0, min(280.0, self._noise_floor_rms * 2.3))
        hold_threshold = max(
            70.0,
            min(260.0, max(self._noise_floor_rms * 1.65, self._peak_rms * 0.18)),
        )

        if not self._in_speech:
            clamped = min(rms, max(120.0, self._noise_floor_rms * 1.5))
            self._noise_floor_rms = (self._noise_floor_rms * 0.94) + (clamped * 0.06)

            self._pre_roll.append(raw_bytes)
            if rms >= start_threshold:
                self._in_speech = True
                self._speech_ms = chunk_ms
                self._silence_ms = 0.0
                self._active_ms = chunk_ms
                self._since_strong_speech_ms = 0.0
                self._consecutive_voiced = 1
                self._peak_rms = rms
                for pre in self._pre_roll:
                    self._pcm_buffer.extend(pre)
                self._pre_roll.clear()
                self._pcm_buffer.extend(raw_bytes)
                logger.info(
                    f"[CloudWS] Speech start ({self.session_id}): rms={rms:.1f} "
                    f"thresh={start_threshold:.1f} noise={self._noise_floor_rms:.1f}"
                )
            return

        self._pcm_buffer.extend(raw_bytes)
        self._active_ms += chunk_ms
        if rms > self._peak_rms:
            self._peak_rms = rms

        if rms >= start_threshold:
            self._since_strong_speech_ms = 0.0
        else:
            self._since_strong_speech_ms += chunk_ms
            if rms < self._peak_rms * 0.35:
                self._noise_floor_rms = (self._noise_floor_rms * 0.97) + (min(rms, 220.0) * 0.03)

        if rms >= hold_threshold:
            self._speech_ms += chunk_ms
            self._consecutive_voiced += 1
            if self._consecutive_voiced >= 2 or rms >= start_threshold:
                self._silence_ms = 0.0
            else:
                self._silence_ms = max(0.0, self._silence_ms - chunk_ms * 0.5)
        else:
            self._consecutive_voiced = 0
            self._silence_ms += chunk_ms

        # Auto-flush promptly on end-of-utterance (~680ms silence), steady-noise tail (>1.4s without strong speech after 3.5s), or max 10s turn
        steady_noise_tail = self._active_ms >= 3500.0 and self._since_strong_speech_ms >= 1400.0
        if (
            (self._silence_ms >= 680.0 and self._speech_ms >= 200.0)
            or steady_noise_tail
            or len(self._pcm_buffer) >= 16000 * 2 * 10
        ):
            self._schedule_flush(force_recent=False)

    async def run(self) -> None:
        subprotocol = getattr(getattr(self.websocket, "state", None), "ws_subprotocol", None)
        await self.websocket.accept(subprotocol=subprotocol)
        await self.websocket.send_json(
            {
                "type": "status",
                "status": "session_ready",
                "session_id": self.session_id,
                "model": self.settings.GROQ_LLM_MODEL,
                "voice": self.settings.ELEVENLABS_VOICE_ID,
                "provider": self.settings.LLM_PROVIDER,
                "input_sample_rate": 16000,
                "output_sample_rate": 24000,
                "floor": self.auth_user.default_floor,
                "allowed_floors": list(self.auth_user.allowed_floors),
            }
        )
        await self.websocket.send_json(
            {
                "type": "status",
                "status": "connected",
                "session_id": self.session_id,
                "model": self.settings.GROQ_LLM_MODEL,
                "voice": self.settings.ELEVENLABS_VOICE_ID,
                "provider": self.settings.LLM_PROVIDER,
            }
        )

        try:
            while not self._closed:
                msg = await self.websocket.receive()
                if msg.get("type") == "websocket.disconnect":
                    break
                raw_bytes = msg.get("bytes")
                if raw_bytes:
                    await self._handle_pcm_chunk(raw_bytes)
                    continue
                raw_text = msg.get("text")
                if not raw_text:
                    continue
                try:
                    payload = json.loads(raw_text)
                except Exception:
                    continue
                mtype = str(payload.get("type") or "").lower()
                if mtype == "ping":
                    await self.websocket.send_json({"type": "pong", "ts": payload.get("ts")})
                elif mtype == "text":
                    clean_text = str(payload.get("text") or "")
                    if not self._processing_turn:
                        self._processing_turn = True

                        async def _run_text_turn(txt: str = clean_text) -> None:
                            try:
                                await self._process_turn_text(txt)
                            finally:
                                self._processing_turn = False

                        self._turn_task = asyncio.create_task(_run_text_turn())
                elif mtype == "audio_stream_end":
                    self._schedule_flush(force_recent=True)
        except WebSocketDisconnect:
            pass
        finally:
            self._closed = True
            if self._turn_task is not None and not self._turn_task.done():
                self._turn_task.cancel()
            with contextlib.suppress(Exception):
                await self.websocket.close()
