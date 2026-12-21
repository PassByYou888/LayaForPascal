# -*- coding: utf-8 -*-
"""LingoFuse transport for the laya service.

The service registers as an LF app (``laya_service`` by default) and exposes
one Call API per engine entry point. Two behaviours live here and nowhere else.

**Caller bookkeeping.** Every call carries the sender's 32-byte mesh UID as
side data. The first time a UID calls it is appended to the caller list, and
every further call refreshes its timestamp. A caller leaves the list when it
says goodbye (``laya.bye``) or when it has been silent for
``config.CALLER_TTL_S`` seconds - the second case covers a crash or a killed
process. The empty list no longer stops the service: it stays resident until it
is told otherwise (``laya.shutdown`` or a signal), because a demo that closes
and reopens between runs should not pay a cold model load each time. The old
behaviour is still available through ``--idle-exit``.

``LF_Check_UID`` is probed for every recorded caller on each watchdog tick and
its verdict is logged, but it is deliberately *not* the gate: measured on this
mesh a bare LingoFuse client (no App bound) reads as absent even while it calls
once a second, so treating that as "dead" would shut the service down under a
live UI. The timestamp is the signal; the probe is the diagnostic.

**Framing.** Call payloads are UTF-8 JSON terminated by NUL - the convention of
``lingofuse.lf_io.write_string_bytes``, which the Pascal client mirrors with
``LF_WriteStringBytes`` / ``LF_ReadStringBytes``.
"""

from __future__ import annotations

import inspect
import os
import threading
import time
import traceback
from typing import Any, Callable, Dict, List, Optional

from . import config, proto
from .engine import Engine

# ----------------------------------------------------------------------
# Diagnostics-only liveness probe (LF_Check_UID), guarded: an older binding
# without the symbol must not stop the service from starting.
# ----------------------------------------------------------------------
try:  # pragma: no cover - exercised only on a real mesh
    config.ensure_lingofuse_importable()
    from lingofuse import _lf_native as _native

    _UID_TYPE = _native.TP2P_UID
    _CHECK_UID = _native.LF_Check_UID

    def uid_alive(uid32: bytes) -> bool:
        """True when the local mesh cache still lists this 32-byte UID."""
        if len(uid32) != 32:
            return False
        try:
            return bool(_CHECK_UID(_UID_TYPE(*uid32)))
        except Exception:  # noqa: BLE001 - a probe must never raise
            return False

    LIVENESS_AVAILABLE = True
    _LIVENESS_ERROR = ""
except Exception as _exc:  # noqa: BLE001
    LIVENESS_AVAILABLE = False
    _LIVENESS_ERROR = str(_exc)

    def uid_alive(uid32: bytes) -> bool:  # type: ignore[misc]
        return False


def _accepts_with_input(expose: Callable[..., Any]) -> bool:
    """True when this lingofuse revision knows the ``with_input`` flag.

    Older packages declare ``expose(api_name, notify=False, description="")``
    and raise TypeError on the flag, which used to abort service start-up.
    """
    try:
        return "with_input" in inspect.signature(expose).parameters
    except (TypeError, ValueError):  # C-accelerated or opaque callable
        return False


class Caller:
    """One remote app that has called us at least once."""

    __slots__ = ("uid", "first_seen", "last_seen", "p2p_name", "calls", "alive_hint")

    def __init__(self, uid: bytes, p2p_name: str, now: float) -> None:
        self.uid = uid
        self.p2p_name = p2p_name
        self.first_seen = now
        self.last_seen = now
        self.calls = 1
        self.alive_hint = True

    @property
    def hex(self) -> str:
        return self.uid.hex()


class CallerRegistry:
    """The uid list the watchdog walks."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._callers: Dict[bytes, Caller] = {}
        self.total_calls = 0
        self.last_call_at = 0.0

    def touch(self, uid: bytes, p2p_name: str = "") -> Caller:
        now = time.time()
        with self._lock:
            self.total_calls += 1
            self.last_call_at = now
            caller = self._callers.get(uid)
            if caller is None:
                caller = Caller(uid, p2p_name, now)
                self._callers[uid] = caller
            else:
                caller.last_seen = now
                caller.calls += 1
                if p2p_name:
                    caller.p2p_name = p2p_name
            return caller

    def bye(self, uid: bytes) -> bool:
        """Remove a caller that announced its exit."""
        with self._lock:
            return self._callers.pop(uid, None) is not None

    def prune(self, ttl: float, now: Optional[float] = None) -> List[Caller]:
        """Drop callers silent for longer than ``ttl``; return the dropped ones."""
        now = now if now is not None else time.time()
        dropped: List[Caller] = []
        with self._lock:
            for uid in list(self._callers.keys()):
                caller = self._callers[uid]
                if now - caller.last_seen > ttl:
                    caller.alive_hint = uid_alive(caller.uid)
                    dropped.append(caller)
                    del self._callers[uid]
        return dropped

    def count(self) -> int:
        with self._lock:
            return len(self._callers)

    def snapshot(self) -> List[Caller]:
        with self._lock:
            return list(self._callers.values())

    def status(self) -> List[Dict[str, Any]]:
        now = time.time()
        return [
            {
                "uid": c.hex,
                "p2p_name": c.p2p_name,
                "calls": c.calls,
                "idle_s": round(now - c.last_seen, 1),
                "check_uid": c.alive_hint,
            }
            for c in self.snapshot()
        ]


class LayaService:
    """Registers the LF APIs, serves them, and owns the idle-shutdown policy."""

    def __init__(
        self,
        endpoint: str = config.DEFAULT_ENDPOINT,
        engine: Optional[Engine] = None,
        logger: Optional[Callable[[str], None]] = None,
        idle_exit: bool = False,
        verbose: bool = False,
    ) -> None:
        self.endpoint = endpoint
        self.engine = engine or Engine()
        self.log = logger or (lambda msg: print(msg, flush=True))
        self.idle_exit = idle_exit
        self.verbose = verbose
        self.registry = CallerRegistry()
        self._server = None
        self._watchdog: Optional[threading.Thread] = None
        self._stop_event = threading.Event()
        self._armed = False
        self._grace_deadline: Optional[float] = None
        self._forced = False
        self._current_uid: Optional[bytes] = None

    # ------------------------------------------------------------- handlers
    def _invoke(self, api: str, handler: Callable[[Dict[str, Any]], Any], data: Any, inp) -> Dict[str, Any]:
        """Run one handler and always return an envelope."""
        started = time.perf_counter()
        uid_hex = ""
        try:
            if inp is not None:
                uid = inp.get_p2p_uid() or b""
                if len(uid) == 32:
                    uid_hex = uid.hex()
                    self._current_uid = uid
                    self.registry.touch(uid, inp.get_p2p_name() or "")
                    self._armed = True
                    self._grace_deadline = None  # a call during grace cancels it
                    self._forced = False
            params, _seq = proto.parse_request(data)
            result = handler(params)
            if self.verbose or api not in (config.API_HEALTH, config.API_PING):
                self.log("[%s] uid=%s ok in %.0f ms" % (api, uid_hex[:8] or "-", (time.perf_counter() - started) * 1000.0))
            return proto.ok(api, result, uid_hex, started)
        except proto.ProtocolError as exc:
            self.log("[%s] %s: %s" % (api, exc.code, exc.message))
            return proto.error(api, exc.code, exc.message, exc.detail, uid_hex, started)
        except Exception as exc:  # noqa: BLE001 - never let a model error kill the loop
            code, message, detail = proto.classify(exc)
            self.log("[%s] %s: %s" % (api, code, message))
            if code == proto.E_INFERENCE_FAILED:
                self.log(traceback.format_exc())
            return proto.error(api, code, message, detail, uid_hex, started)

    def _handle_health(self, _params: Dict[str, Any]) -> Dict[str, Any]:
        info = self.engine.health()
        info["clients"] = self.registry.status()
        info["total_calls"] = self.registry.total_calls
        info["liveness_probe"] = LIVENESS_AVAILABLE
        info["idle_exit"] = self.idle_exit
        info["endpoint"] = self.endpoint
        info["policy"] = {
            "caller_ttl_s": config.CALLER_TTL_S,
            "grace_s": config.WATCHDOG_GRACE_S,
            "heartbeat_s": config.CALLER_HEARTBEAT_S,
        }
        return info

    def _handle_ping(self, params: Dict[str, Any]) -> Dict[str, Any]:
        """Heartbeat: refresh this caller's timestamp, answer with the uptime."""
        return {
            "pong": True,
            "uptime_s": round(time.time() - self.engine._started_at, 1),
            "clients": self.registry.count(),
            "note": params.get("note") or "",
        }

    def _handle_bye(self, params: Dict[str, Any]) -> Dict[str, Any]:
        """Goodbye: drop this caller now instead of waiting for its TTL."""
        uid = self._current_uid
        removed = bool(uid) and self.registry.bye(uid)
        self.log("[laya.service] bye from uid=%s (%s), %d caller(s) left"
                 % ((uid or b"").hex()[:8] or "-", params.get("reason") or "-", self.registry.count()))
        return {"bye": True, "removed": removed, "callers_left": self.registry.count()}

    def _handle_shutdown(self, params: Dict[str, Any]) -> Dict[str, Any]:
        """Operator override: exit after the normal grace period, callers or not."""
        self._forced = True
        self._armed = True
        self._grace_deadline = None
        self.log("[laya.service] shutdown requested (%s), grace %.0fs"
                 % (params.get("reason") or "manual", config.WATCHDOG_GRACE_S))
        return {"accepted": True, "grace_s": config.WATCHDOG_GRACE_S}

    def _bind(self, server) -> None:
        """expose() every API. Kept in one place so the API list stays readable."""
        routes = (
            (config.API_HEALTH, self._handle_health),
            (config.API_CATALOG, lambda p: self.engine.catalog()),
            (config.API_PREDICT, self.engine.predict),
            (config.API_ROUTE, self.engine.route),
            (config.API_BATCH, self.engine.batch),
            (config.API_ECHO, lambda p: {"echo": p}),
            (config.API_PING, self._handle_ping),
            (config.API_BYE, self._handle_bye),
            (config.API_SHUTDOWN, self._handle_shutdown),
        )
        # with_input (the side-data channel that carries the caller's UID) was
        # added to lingofuse in a later revision. A laya copy shipped next to an
        # older lingofuse used to die at start-up with
        #   TypeError: Server.expose() got an unexpected keyword argument 'with_input'
        # so probe the signature and fall back to the plain one-argument form.
        # Every API keeps working; only caller identity - and with it the
        # idle-exit policy - is lost, which the log says out loud.
        side_input = _accepts_with_input(server.expose)
        if not side_input:
            self.log("[laya.service] lingofuse expose() has no with_input: "
                     "running without caller tracking, service will stay resident")
        for api, handler in routes:
            # A closure per api keeps the name bound correctly inside the loop.
            if side_input:
                server.expose(api, with_input=True)(
                    (lambda h, a: (lambda data=None, *, _inp=None: self._invoke(a, h, data, _inp)))(handler, api)
                )
            else:
                server.expose(api)(
                    (lambda h, a: (lambda data=None: self._invoke(a, h, data, None)))(handler, api)
                )
            self.log("[laya.service] exposed %s" % api)

    # ---------------------------------------------------------------- run
    def start(self) -> None:
        lf_dir = config.ensure_lingofuse_importable()
        # Name the binding in the log: on a copied tree the difference between
        # the bundled vendor copy and a stale site-packages install is exactly
        # what decides whether caller tracking works.
        self.log("[laya.service] lingofuse %s" % lf_dir)
        from lingofuse import Server  # noqa: WPS433 - imported late: LF pulls a DLL

        self._server = Server(config.SERVICE_APP_NAME, "laya decision engine bridge", debug=False)
        self._bind(self._server)
        self._server.start(self.endpoint)
        self.log("[laya.service] listening on %s (app=%s)" % (self.endpoint, config.SERVICE_APP_NAME))

        if self.idle_exit and not LIVENESS_AVAILABLE:
            self.log("[laya.service] LF_Check_UID unavailable (%s); using timestamps only" % _LIVENESS_ERROR)
        self._watchdog = threading.Thread(target=self._watch_loop, name="laya-watchdog", daemon=True)
        self._watchdog.start()

    def _watch_loop(self) -> None:
        """Once per second: age out silent callers, then honour the grace timer."""
        while not self._stop_event.is_set():
            try:
                if self.idle_exit and self._armed:
                    dropped = self.registry.prune(config.CALLER_TTL_S)
                    for caller in dropped:
                        self.log(
                            "[laya.service] caller %s silent for %.0fs, dropped (check_uid=%s)"
                            % (caller.hex[:8], time.time() - caller.last_seen, caller.alive_hint)
                        )
                    remaining = self.registry.count()
                    if self.verbose:
                        self.log("[laya.service] callers=%d grace=%s" % (remaining, bool(self._grace_deadline)))
                    if self._forced or remaining == 0:
                        if self._grace_deadline is None:
                            self._grace_deadline = time.time() + config.WATCHDOG_GRACE_S
                            self.log("[laya.service] no caller left, exiting in %.0fs" % config.WATCHDOG_GRACE_S)
                    elif self._grace_deadline is not None:
                        self.log("[laya.service] caller came back, shutdown cancelled")
                        self._grace_deadline = None

                if self._grace_deadline is not None and time.time() >= self._grace_deadline:
                    self.log("[laya.service] idle shutdown now")
                    self.stop()
                    return
            except Exception:  # noqa: BLE001 - the watchdog must never die silently
                self.log("[laya.service] watchdog error: %s" % traceback.format_exc(limit=2))
            self._stop_event.wait(config.WATCHDOG_INTERVAL_S)

    def stop(self) -> None:
        self._stop_event.set()
        if self._server is not None:
            try:
                self._server.stop(full_cleanup=True)
            except Exception:  # noqa: BLE001
                self.log(traceback.format_exc(limit=2))
            self._server = None
        # Hard exit: LF keeps non-daemon reader threads, so leaving through
        # sys.exit would hang after the network loop was already stopped.
        os._exit(0)

    def stats(self) -> Dict[str, Any]:
        return {
            "armed": self._armed,
            "grace_deadline": self._grace_deadline,
            "callers": self.registry.status(),
            "total_calls": self.registry.total_calls,
        }
