import asyncio
import base64
import contextlib
import json
import logging
import os
import secrets
from dataclasses import dataclass
from typing import Any, Dict, List, Optional, Set

from fastapi import WebSocket, WebSocketDisconnect
from google import genai
from google.genai import errors as genai_errors
from google.genai import types

try:
    from app.auth import AuthUser, sanitize_for_log, save_voice_transcript
    from app.ha_client import get_floor_entities_summary
    from app.services.ha_tools import ToolHandler, build_ha_live_tools, execute_ha_tool_call
except ImportError:
    from auth import AuthUser, sanitize_for_log, save_voice_transcript
    from ha_client import get_floor_entities_summary
    from services.ha_tools import ToolHandler, build_ha_live_tools, execute_ha_tool_call

logger = logging.getLogger("SmartBuildingVoiceGateway.GeminiLive")

INPUT_PCM_MIME_TYPE = "audio/pcm;rate=16000"
OUTPUT_PCM_SAMPLE_RATE = 24000
MAX_WS_RECONNECT_ATTEMPTS = 2


@dataclass(frozen=True)
class GeminiLiveConfig:
    api_key: str
    model: str
    voice_name: str
    api_version: str
    media_resolution: str
    context_trigger_tokens: int
    context_target_tokens: int


def _parse_positive_int(raw: Optional[str], default: int) -> int:
    if raw is None or not raw.strip():
        return default
    try:
        val = int(raw.strip())
        return val if val > 0 else default
    except ValueError:
        return default


def load_gemini_live_config() -> GeminiLiveConfig:
    return GeminiLiveConfig(
        api_key=os.getenv("GEMINI_API_KEY", "").strip(),
        model=os.getenv("GEMINI_LIVE_MODEL", "models/gemini-3.8-live").strip() or "models/gemini-3.8-live",
        voice_name=os.getenv("GEMINI_VOICE_NAME", "Zephyr").strip() or "Zephyr",
        api_version=os.getenv("GEMINI_API_VERSION", "v1beta").strip() or "v1beta",
        media_resolution=(
            os.getenv("GEMINI_MEDIA_RESOLUTION", "MEDIA_RESOLUTION_LOW").strip()
            or "MEDIA_RESOLUTION_LOW"
        ),
        context_trigger_tokens=_parse_positive_int(os.getenv("GEMINI_CONTEXT_TRIGGER_TOKENS"), 104857),
        context_target_tokens=_parse_positive_int(os.getenv("GEMINI_CONTEXT_TARGET_TOKENS"), 52428),
    )


def resolve_outbound_proxy() -> Optional[str]:
    """Resolves outbound HTTP/HTTPS proxy for Google/Gemini from env or Windows Registry."""
    env_proxy = (os.getenv("HTTPS_PROXY") or os.getenv("HTTP_PROXY") or "").strip()
    candidate = env_proxy
    if not candidate and os.name == "nt":
        try:
            import winreg

            with winreg.OpenKey(
                winreg.HKEY_CURRENT_USER,
                r"Software\Microsoft\Windows\CurrentVersion\Internet Settings",
            ) as key:
                enabled, _ = winreg.QueryValueEx(key, "ProxyEnable")
                server, _ = winreg.QueryValueEx(key, "ProxyServer")
                if int(enabled) == 1 and isinstance(server, str) and server.strip():
                    candidate = server.strip()
        except Exception:
            pass

    if not candidate:
        return None
    if "://" not in candidate:
        candidate = f"http://{candidate}"

    # Verify local loopback proxy port is actually listening before applying
    try:
        from urllib.parse import urlparse
        import socket

        parsed = urlparse(candidate)
        if parsed.hostname in ("127.0.0.1", "localhost") and parsed.port:
            with socket.create_connection((parsed.hostname, parsed.port), timeout=0.3):
                pass
    except OSError:
        return None

    return candidate


def create_gemini_client(cfg: Optional[GeminiLiveConfig] = None) -> genai.Client:
    active_cfg = cfg or load_gemini_live_config()
    if not active_cfg.api_key:
        raise RuntimeError("GEMINI_API_KEY is not configured.")
    proxy_url = resolve_outbound_proxy()
    if proxy_url:
        os.environ.setdefault("HTTPS_PROXY", proxy_url)
        os.environ.setdefault("NO_PROXY", "localhost,127.0.0.1,::1,192.168.0.0/16,10.0.0.0/8")
    return genai.Client(
        api_key=active_cfg.api_key,
        http_options={"api_version": active_cfg.api_version},
    )


def build_ava_system_instruction(
    auth_user: AuthUser,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
) -> str:
    allowed_str = "، ".join(str(f) for f in auth_user.allowed_floors)
    role_fa = "مدیر ساختمان (دسترسی کامل به تمام طبقات مجاز)" if auth_user.role == "admin" else f"ساکن طبقه {auth_user.default_floor}"

    device_lines: List[str] = []
    for item in (floor_entities or [])[:25]:
        eid = item.get("entity_id", "")
        fname = item.get("friendly_name") or eid
        state = item.get("state_display") or item.get("state") or "unknown"
        if eid:
            device_lines.append(f"- {fname} ({eid}): وضعیت فعلی {state}")

    devices_block = (
        "\n".join(device_lines)
        if device_lines
        else "(برای مشاهده فهرست لحظه‌ای تجهیزات از ابزار list_floor_devices استفاده کن.)"
    )

    return (
        "تو «آوا» (Ava) هستی؛ دستیار صوتی هوشمند، سریع، مودب و صمیمی یک ساختمان هوشمند ۵ طبقه.\n"
        f"کاربر فعلی: {auth_user.full_name or auth_user.username} ({role_fa}).\n"
        f"محدوده دسترسی مجاز کاربر: فقط طبقات [{allowed_str}] (طبقه پیش‌فرض: {auth_user.default_floor}).\n\n"
        "### قوانین رفتاری و گفتاری:\n"
        "1. همیشه به زبان فارسی طبیعی، کوتاه، محاوره‌ای و محترمانه صحبت کن؛ از جملات کلیشه‌ای و طولانی پرهیز کن.\n"
        "2. برای کنترل هر تجهیز (چراغ، کلید، کولر/دما، پرده، سناریو) یا خواندن وضعیت دستگاه‌ها، "
        "حتماً از ابزارهای Home Assistant متصل‌شده استفاده کن و هرگز وضعیت تجهیز را حدس نزن یا entity_id خیالی نساز.\n"
        "3. پایبندی اکید به محدوده دسترسی: هرگز دستور کنترلی یا استعلام برای طبقه‌ای خارج از طبقات مجاز کاربر اجرا نکن. "
        "اگر کاربر درخواست کنترل طبقه‌ای غیرمجاز داد، مودبانه اعلام کن دسترسی او محدود به طبقه خودش است.\n"
        "4. پس از دریافت نتیجه ابزار، نتیجه واقعی را کوتاه و شفاف به فارسی گزارش بده.\n\n"
        f"### خلاصه تجهیزات فعلی طبقه پیش‌فرض ({auth_user.default_floor}):\n"
        f"{devices_block}"
    )


def build_live_connect_config(
    cfg: GeminiLiveConfig,
    auth_user: AuthUser,
    *,
    floor_entities: Optional[List[Dict[str, Any]]] = None,
    extra_tools: Optional[List[types.Tool]] = None,
    resumption_handle: Optional[str] = None,
) -> types.LiveConnectConfig:
    tools = build_ha_live_tools()
    if extra_tools:
        tools.extend(extra_tools)

    return types.LiveConnectConfig(
        response_modalities=[types.Modality.AUDIO],
        speech_config=types.SpeechConfig(
            voice_config=types.VoiceConfig(
                prebuilt_voice_config=types.PrebuiltVoiceConfig(
                    voice_name=cfg.voice_name,
                )
            )
        ),
        media_resolution=cfg.media_resolution,  # type: ignore[arg-type]
        context_window_compression=types.ContextWindowCompressionConfig(
            trigger_tokens=cfg.context_trigger_tokens,
            sliding_window=types.SlidingWindow(
                target_tokens=cfg.context_target_tokens,
            ),
        ),
        input_audio_transcription=types.AudioTranscriptionConfig(),
        output_audio_transcription=types.AudioTranscriptionConfig(),
        system_instruction=types.Content(
            parts=[types.Part(text=build_ava_system_instruction(auth_user, floor_entities))]
        ),
        tools=tools,
        session_resumption=types.SessionResumptionConfig(
            handle=resumption_handle,
        ),
    )


def _drain_queue(q: asyncio.Queue[Any]) -> int:
    dropped = 0
    while True:
        try:
            q.get_nowait()
            q.task_done()
            dropped += 1
        except asyncio.QueueEmpty:
            break
    return dropped


class GeminiLiveWebSocketBridge:
    """Bridges bidirectional client WebSocket (PCM 16kHz in / 24kHz out + JSON) with Gemini Live."""

    def __init__(
        self,
        websocket: WebSocket,
        auth_user: AuthUser,
        *,
        cfg: Optional[GeminiLiveConfig] = None,
        custom_tool_handlers: Optional[Dict[str, ToolHandler]] = None,
    ) -> None:
        self.websocket = websocket
        self.auth_user = auth_user
        self.cfg = cfg or load_gemini_live_config()
        self.custom_tool_handlers = custom_tool_handlers
        self.session_id = secrets.token_hex(12)

        self._audio_out_queue: asyncio.Queue[bytes] = asyncio.Queue()
        self._event_out_queue: asyncio.Queue[Dict[str, Any]] = asyncio.Queue()
        self._cancelled_tool_ids: Set[str] = set()
        self._active_tool_tasks: Set[asyncio.Task[Any]] = set()
        self._resumption_handle: Optional[str] = None

        self._input_transcript_parts: List[str] = []
        self._output_transcript_parts: List[str] = []
        self._closed = False

    async def _send_event(self, payload: Dict[str, Any]) -> None:
        if not self._closed:
            await self._event_out_queue.put(payload)

    async def _queue_audio(self, pcm_bytes: bytes) -> None:
        if pcm_bytes and not self._closed:
            await self._audio_out_queue.put(pcm_bytes)

    def _clear_audio_queue(self) -> int:
        return _drain_queue(self._audio_out_queue)

    async def _persist_transcript(
        self,
        role: str,
        text: str,
        metadata: Optional[Dict[str, Any]] = None,
    ) -> None:
        clean = (text or "").strip()
        if not clean:
            return
        try:
            await asyncio.to_thread(
                save_voice_transcript,
                session_id=self.session_id,
                username=self.auth_user.username,
                floor_number=self.auth_user.default_floor,
                role=role,
                text=clean,
                metadata=metadata,
            )
        except Exception as exc:
            logger.warning(f"Failed to persist transcript in SQLite: {exc}")

    async def _flush_turn_transcripts(self) -> None:
        if self._input_transcript_parts:
            full_in = " ".join(self._input_transcript_parts).strip()
            self._input_transcript_parts.clear()
            await self._persist_transcript("user", full_in, {"source": "audio_transcription"})

        if self._output_transcript_parts:
            full_out = " ".join(self._output_transcript_parts).strip()
            self._output_transcript_parts.clear()
            await self._persist_transcript("assistant", full_out, {"source": "audio_transcription"})

    async def _ws_writer_loop(self) -> None:
        """Prioritizes control/interrupt JSON frames before draining PCM audio frames."""
        while not self._closed:
            try:
                while not self._event_out_queue.empty():
                    ev = self._event_out_queue.get_nowait()
                    await self.websocket.send_json(ev)
                    self._event_out_queue.task_done()

                if not self._audio_out_queue.empty():
                    chunk = self._audio_out_queue.get_nowait()
                    await self.websocket.send_bytes(chunk)
                    self._audio_out_queue.task_done()
                    continue

                await asyncio.sleep(0.005)
            except (WebSocketDisconnect, RuntimeError):
                self._closed = True
                break
            except asyncio.CancelledError:
                break
            except Exception as exc:
                logger.warning(f"WebSocket writer error ({self.session_id}): {exc}")
                self._closed = True
                break

    async def _execute_and_respond_tool(
        self,
        session: Any,
        call: types.FunctionCall,
    ) -> None:
        call_id = str(call.id or "")
        call_name = str(call.name or "")
        call_args = dict(call.args or {}) if isinstance(call.args, dict) else {}

        await self._send_event(
            {
                "type": "tool_call",
                "id": call_id,
                "name": call_name,
                "args": call_args,
            }
        )

        result = await execute_ha_tool_call(
            call_name,
            call_args,
            self.auth_user,
            custom_handlers=self.custom_tool_handlers,
        )

        if call_id and call_id in self._cancelled_tool_ids:
            self._cancelled_tool_ids.discard(call_id)
            logger.info(f"Skipping tool response for cancelled call_id={call_id} ({call_name})")
            return

        await self._persist_transcript(
            "tool",
            f"{call_name} -> {'OK' if result.get('ok') else result.get('error_code', 'ERROR')}",
            {"call_id": call_id, "name": call_name, "args": call_args, "result": result},
        )
        await self._send_event(
            {
                "type": "tool_result",
                "id": call_id,
                "name": call_name,
                "result": result,
            }
        )

        try:
            await session.send_tool_response(
                function_responses=[
                    types.FunctionResponse(
                        id=call.id,
                        name=call_name,
                        response=result,
                    )
                ]
            )
        except Exception as exc:
            logger.warning(f"Failed sending tool_response for '{call_name}': {exc}")

    async def _client_to_gemini_loop(self, session: Any) -> None:
        while not self._closed:
            message = await self.websocket.receive()
            msg_type = message.get("type")
            if msg_type == "websocket.disconnect":
                self._closed = True
                break

            raw_bytes = message.get("bytes")
            if raw_bytes is not None:
                if raw_bytes:
                    await session.send_realtime_input(
                        audio=types.Blob(data=raw_bytes, mime_type=INPUT_PCM_MIME_TYPE)
                    )
                continue

            raw_text = message.get("text")
            if raw_text is None:
                continue

            try:
                payload = json.loads(raw_text)
                if not isinstance(payload, dict):
                    payload = {"type": "text", "text": str(payload)}
            except json.JSONDecodeError:
                payload = {"type": "text", "text": raw_text}

            kind = str(payload.get("type") or "").strip().lower()
            if kind == "ping":
                await self._send_event({"type": "pong"})
                continue

            if kind in ("audio_end", "audio_stream_end"):
                await session.send_realtime_input(audio_stream_end=True)
                continue

            if kind == "audio":
                b64_data = str(payload.get("data") or "").strip()
                mime = str(payload.get("mime_type") or INPUT_PCM_MIME_TYPE).strip() or INPUT_PCM_MIME_TYPE
                if b64_data:
                    pcm_bytes = base64.b64decode(b64_data)
                    await session.send_realtime_input(
                        audio=types.Blob(data=pcm_bytes, mime_type=mime)
                    )
                continue

            text_val = str(payload.get("text") or "").strip()
            if text_val:
                end_of_turn = bool(payload.get("end_of_turn", True))
                await self._persist_transcript("user", text_val, {"source": "text_input"})
                await session.send_client_content(
                    turns=types.Content(
                        role="user",
                        parts=[types.Part(text=text_val)],
                    ),
                    turn_complete=end_of_turn,
                )

    async def _gemini_to_client_loop(self, session: Any) -> str:
        """Receives Gemini Live events across multiple turns; returns 'reconnect' on go_away or 'ended'."""
        while not self._closed:
            received_any = False
            async for response in session.receive():
                received_any = True
                if self._closed:
                    break

                if response.session_resumption_update and response.session_resumption_update.new_handle:
                    self._resumption_handle = response.session_resumption_update.new_handle

                if response.go_away is not None:
                    logger.info(f"Received Gemini GoAway ({self.session_id}); preparing graceful reconnect.")
                    await self._send_event({"type": "status", "status": "reconnecting", "reason": "go_away"})
                    return "reconnect"

                if response.tool_call_cancellation and response.tool_call_cancellation.ids:
                    for cid in response.tool_call_cancellation.ids:
                        self._cancelled_tool_ids.add(str(cid))

                if response.tool_call and response.tool_call.function_calls:
                    for call in response.tool_call.function_calls:
                        task = asyncio.create_task(self._execute_and_respond_tool(session, call))
                        self._active_tool_tasks.add(task)
                        task.add_done_callback(self._active_tool_tasks.discard)

                content = response.server_content
                if content is None:
                    continue

                # Interruption / Barge-in must clear pending audio immediately before queueing new parts
                if content.interrupted is True:
                    dropped = self._clear_audio_queue()
                    logger.info(
                        f"Barge-in interruption detected ({self.session_id}); dropped {dropped} audio chunks."
                    )
                    await self._flush_turn_transcripts()
                    await self._send_event({"type": "interrupt", "reason": "barge_in", "dropped_chunks": dropped})

                if content.model_turn and content.model_turn.parts:
                    for part in content.model_turn.parts:
                        if part.inline_data and part.inline_data.data:
                            await self._queue_audio(bytes(part.inline_data.data))
                        elif part.text:
                            await self._send_event({"type": "model_text", "text": part.text})

                if content.input_transcription and content.input_transcription.text:
                    in_text = content.input_transcription.text
                    self._input_transcript_parts.append(in_text)
                    await self._send_event(
                        {
                            "type": "input_transcription",
                            "text": in_text,
                            "finished": bool(content.input_transcription.finished),
                        }
                    )
                    if content.input_transcription.finished:
                        full_in = " ".join(self._input_transcript_parts).strip()
                        self._input_transcript_parts.clear()
                        await self._persist_transcript("user", full_in, {"source": "audio_transcription"})

                if content.output_transcription and content.output_transcription.text:
                    out_text = content.output_transcription.text
                    self._output_transcript_parts.append(out_text)
                    await self._send_event(
                        {
                            "type": "output_transcription",
                            "text": out_text,
                            "finished": bool(content.output_transcription.finished),
                        }
                    )
                    if content.output_transcription.finished:
                        full_out = " ".join(self._output_transcript_parts).strip()
                        self._output_transcript_parts.clear()
                        await self._persist_transcript("assistant", full_out, {"source": "audio_transcription"})

                if content.turn_complete is True:
                    await self._flush_turn_transcripts()
                    await self._send_event({"type": "turn_complete"})

            if not received_any:
                break

        return "ended"

    async def run(self) -> None:
        await self.websocket.accept()

        if not self.cfg.api_key:
            await self.websocket.send_json(
                {
                    "type": "error",
                    "error_code": "GEMINI_API_KEY_MISSING",
                    "detail": "کلید GEMINI_API_KEY در تنظیمات سرور ثبت نشده است.",
                }
            )
            await self.websocket.close(code=1011)
            return

        try:
            floor_entities = await asyncio.to_thread(
                get_floor_entities_summary, self.auth_user.default_floor
            )
        except Exception:
            floor_entities = []

        client = create_gemini_client(self.cfg)
        writer_task = asyncio.create_task(self._ws_writer_loop())

        attempt = 0
        try:
            while not self._closed:
                live_cfg = build_live_connect_config(
                    self.cfg,
                    self.auth_user,
                    floor_entities=floor_entities,
                    resumption_handle=self._resumption_handle,
                )
                try:
                    async with client.aio.live.connect(
                        model=self.cfg.model,
                        config=live_cfg,
                    ) as session:
                        attempt = 0
                        await self._send_event(
                            {
                                "type": "status",
                                "status": "connected",
                                "session_id": self.session_id,
                                "model": self.cfg.model,
                                "voice": self.cfg.voice_name,
                                "input_sample_rate": 16000,
                                "output_sample_rate": OUTPUT_PCM_SAMPLE_RATE,
                                "floor": self.auth_user.default_floor,
                                "allowed_floors": list(self.auth_user.allowed_floors),
                            }
                        )

                        in_task = asyncio.create_task(self._client_to_gemini_loop(session))
                        out_task = asyncio.create_task(self._gemini_to_client_loop(session))

                        done, pending = await asyncio.wait(
                            {in_task, out_task},
                            return_when=asyncio.FIRST_COMPLETED,
                        )
                        for p in pending:
                            p.cancel()
                            with contextlib.suppress(asyncio.CancelledError):
                                await p

                        for d in done:
                            exc = d.exception()
                            if exc is not None:
                                raise exc

                        if out_task in done and out_task.result() == "reconnect" and not self._closed:
                            continue
                        break

                except WebSocketDisconnect:
                    self._closed = True
                    break
                except (genai_errors.APIError, ConnectionError, TimeoutError, OSError) as net_exc:
                    if self._closed:
                        break
                    attempt += 1
                    logger.warning(
                        f"Gemini Live session error ({self.session_id}, attempt {attempt}): "
                        f"{sanitize_for_log(net_exc)}"
                    )
                    if attempt > MAX_WS_RECONNECT_ATTEMPTS:
                        await self._send_event(
                            {
                                "type": "error",
                                "error_code": "GEMINI_LIVE_DISCONNECTED",
                                "detail": "ارتباط با سرویس Gemini Live قطع شد و تلاش مجدد ناموفق بود.",
                            }
                        )
                        break
                    await self._send_event(
                        {
                            "type": "status",
                            "status": "reconnecting",
                            "attempt": attempt,
                        }
                    )
                    await asyncio.sleep(min(2.0 * attempt, 4.0))
                except asyncio.CancelledError:
                    self._closed = True
                    break
                except Exception as exc:
                    logger.exception(f"Unexpected Gemini Live bridge error ({self.session_id}): {exc}")
                    await self._send_event(
                        {
                            "type": "error",
                            "error_code": "GEMINI_LIVE_INTERNAL_ERROR",
                            "detail": "خطای غیرمنتظره در نشست صوتی زنده رخ داد.",
                        }
                    )
                    break
        finally:
            self._closed = True
            await self._flush_turn_transcripts()
            for task in list(self._active_tool_tasks):
                task.cancel()
            writer_task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await writer_task
            with contextlib.suppress(Exception):
                await self.websocket.close()
