# -*- coding: utf-8 -*-
"""Wire protocol shared by the Python service and the Pascal client.

A call carries UTF-8 JSON text terminated by NUL (that is LingoFuse's
``write_string_bytes`` convention, which both sides implement). The shapes are
deliberately tiny so that a Pascal record can be filled without a schema
compiler:

Request (everything except ``data`` is optional)::

    {"v":1, "seq":7, "data": { ... }}

Response, success::

    {"ok":true,  "v":1, "api":"laya.predict",
     "data":{...}, "meta":{"elapsed_ms":123.4,"uid":"aabb...","ts":1765...}}

Response, failure::

    {"ok":false, "v":1, "api":"laya.predict",
     "error":{"code":"MODEL_LOAD_FAILED","message":"...","detail":"..."},
     "meta":{...}}

``meta.uid`` is the caller's 32-byte mesh UID in lower-case hex. The Pascal
client uses it for the ``--uid`` column of its status line; the service uses it
for the liveness list.
"""

from __future__ import annotations

import json
import time
from typing import Any, Dict, Optional, Tuple

PROTOCOL_VERSION = 1

# ---------------------------------------------------------------- error codes
E_BAD_REQUEST = "BAD_REQUEST"
E_UNKNOWN_API = "UNKNOWN_API"
E_MODEL_MISSING = "MODEL_MISSING"
E_MODEL_LOAD_FAILED = "MODEL_LOAD_FAILED"
E_INFERENCE_FAILED = "INFERENCE_FAILED"
E_NOT_READY = "NOT_READY"
E_BUSY = "BUSY"
E_INTERNAL = "INTERNAL"


class ProtocolError(Exception):
    """Raised by handlers to answer with a specific code instead of INTERNAL."""

    def __init__(self, code: str, message: str, detail: Optional[str] = None) -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self.detail = detail


def dumps(obj: Any) -> str:
    """Compact UTF-8 JSON that keeps non-ASCII readable in logs."""
    return json.dumps(obj, ensure_ascii=False, allow_nan=False, separators=(",", ":"))


def _meta(api: str, uid: str, started: float) -> Dict[str, Any]:
    return {
        "elapsed_ms": round((time.perf_counter() - started) * 1000.0, 3),
        "uid": uid or "",
        "ts": int(time.time()),
        "api": api,
    }


def ok(api: str, data: Any, uid: str = "", started: Optional[float] = None) -> Dict[str, Any]:
    """Build a success envelope."""
    return {
        "ok": True,
        "v": PROTOCOL_VERSION,
        "api": api,
        "data": data if data is not None else {},
        "meta": _meta(api, uid, started if started is not None else time.perf_counter()),
    }


def error(
    api: str,
    code: str,
    message: str,
    detail: Optional[str] = None,
    uid: str = "",
    started: Optional[float] = None,
) -> Dict[str, Any]:
    """Build a failure envelope. ``detail`` is for the operator, not the UI."""
    err = {"code": code, "message": message}
    if detail:
        # Keep the wire small; a traceback tail is enough to identify a fault.
        err["detail"] = detail[-1500:]
    return {
        "ok": False,
        "v": PROTOCOL_VERSION,
        "api": api,
        "error": err,
        "meta": _meta(api, uid, started if started is not None else time.perf_counter()),
    }


def parse_request(body: Any) -> Tuple[Dict[str, Any], Optional[int]]:
    """Return ``(params, seq)`` from whatever the caller sent.

    Accepts the enveloped form, a bare params object, or ``None`` (no payload).
    """
    if body is None:
        return {}, None
    if not isinstance(body, dict):
        raise ProtocolError(E_BAD_REQUEST, "request body must be a JSON object")
    seq = body.get("seq")
    if isinstance(seq, bool):  # bool is an int subclass; reject it explicitly
        seq = None
    if not isinstance(seq, int):
        seq = None
    if "data" in body:
        data = body.get("data")
        if data is None:
            return {}, seq
        if not isinstance(data, dict):
            raise ProtocolError(E_BAD_REQUEST, "'data' must be a JSON object")
        return data, seq
    # Bare params: drop protocol keys so a caller can send params directly.
    return {k: v for k, v in body.items() if k not in ("v", "seq")}, seq


def classify(exc: BaseException) -> Tuple[str, str, str]:
    """Map an exception to (code, message, detail) without leaking file paths."""
    name = type(exc).__name__
    text = str(exc) or name
    low = text.lower()
    if "safetensors" in low or "incompatible model" in low or "local model path" in low:
        return E_MODEL_MISSING, text, ""
    if "out of memory" in low or "cannot allocate" in low:
        return E_MODEL_LOAD_FAILED, "not enough memory to run the checkpoint", text
    if isinstance(exc, ProtocolError):
        return exc.code, exc.message, exc.detail or ""
    if name in ("ValueError", "TypeError", "KeyError"):
        return E_BAD_REQUEST, text, ""
    return E_INFERENCE_FAILED, text, ""
