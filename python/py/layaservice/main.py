# -*- coding: utf-8 -*-
"""Command line entry point: ``python -m layaservice``.

The 32-bit-free parts of the lifecycle are here: argument parsing, the log
file, the pid file, and the two diagnostic modes (``--health`` and
``--selftest``) that make the service testable without a Pascal client.

Examples (no absolute path required when run from the library root)::

    python -m layaservice                     # bind ipc:laya_service and wait
    python -m layaservice --endpoint 127.0.0.1:9900
    python -m layaservice --health            # print engine health as JSON
    python -m layaservice --selftest          # run one real prediction in-process
"""

from __future__ import annotations

import argparse
import io
import json
import os
import signal
import sys
import time

from . import config, proto
from .engine import Engine


class Tee:
    """Write to the console and the log file with one call."""

    def __init__(self, path: str) -> None:
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        self._fh = open(path, "a", encoding="utf-8", buffering=1)
        self._lock = __import__("threading").Lock()

    def write(self, msg: str) -> None:
        line = "%s %s" % (time.strftime("%Y-%m-%d %H:%M:%S"), msg)
        with self._lock:
            try:
                print(msg, flush=True)
            except Exception:  # noqa: BLE001 - a detached console must not raise
                pass
            try:
                self._fh.write(line + "\n")
            except Exception:  # noqa: BLE001
                pass

    def close(self) -> None:
        try:
            self._fh.close()
        except Exception:  # noqa: BLE001
            pass


class _SafeStream:
    """stdout/stderr wrapper that never raises.

    A demo starts the service through a hidden shell, so stdout/stderr are
    anonymous pipes owned by that launcher. When the launcher exits the pipe
    closes and every later ``print`` raises ``OSError(22)``. Shutdown code in
    lingofuse prints informational lines, so an unprotected stream would abort
    the exit path and leave a zombie process behind. Swallow the errors.
    """

    def __init__(self, inner):
        self._inner = inner

    def write(self, data):
        try:
            self._inner.write(data)
        except Exception:  # noqa: BLE001
            pass
        return len(data)

    def writelines(self, lines):
        for line in lines:
            self.write(line)

    def flush(self):
        try:
            self._inner.flush()
        except Exception:  # noqa: BLE001
            pass

    def isatty(self):
        try:
            return bool(self._inner.isatty())
        except Exception:  # noqa: BLE001
            return False

    def fileno(self):
        try:
            return self._inner.fileno()
        except Exception:  # noqa: BLE001
            return -1

    @property
    def encoding(self):
        return getattr(self._inner, "encoding", "utf-8")


def _install_safe_streams() -> None:
    if not isinstance(sys.stdout, _SafeStream):
        sys.stdout = _SafeStream(sys.stdout)
    if not isinstance(sys.stderr, _SafeStream):
        sys.stderr = _SafeStream(sys.stderr)


def _write_pid(path: str) -> None:
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="ascii") as fh:
        fh.write(str(os.getpid()))


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="layaservice", description="laya decision engine over LingoFuse")
    ap.add_argument("--endpoint", default=os.environ.get("LAYA_ENDPOINT", config.DEFAULT_ENDPOINT))
    ap.add_argument("--models", default=None, help="checkpoint root (default: <laya>/models)")
    ap.add_argument("--device", default=None, help="cpu | cuda | cuda:0 ... (default: laya's choice)")
    ap.add_argument("--max-loaded", type=int, default=1, help="checkpoints kept resident")
    ap.add_argument("--default-model", default="english")
    ap.add_argument("--preload", action="store_true", help="load the default checkpoint at startup")
    ap.add_argument("--idle-exit", action="store_true",
                    help="opt in: leave %0.0fs after the last caller disappears" % config.WATCHDOG_GRACE_S)
    ap.add_argument("--no-idle-exit", action="store_true",
                    help="stay resident forever (default; kept for existing scripts)")
    ap.add_argument("--log", default=None, help="log file (default: <laya>/logs/laya_service.log)")
    ap.add_argument("--pid-file", default=None)
    ap.add_argument("--health", action="store_true", help="print health JSON and exit")
    ap.add_argument("--selftest", action="store_true", help="run one prediction in-process and exit")
    ap.add_argument("--verbose", action="store_true", help="log every call and every liveness poll")
    args = ap.parse_args(argv)

    engine = Engine(
        models_root=args.models,
        device=args.device,
        max_loaded=args.max_loaded,
        preload=args.preload,
        default_model=args.default_model,
    )

    if args.health:
        print(json.dumps(engine.health(), indent=2, ensure_ascii=False))
        return 0

    if args.selftest:
        return _selftest(engine)

    # Protect the console streams before anything else prints: the launcher may
    # disappear at any moment and a broken pipe must never abort the shutdown.
    _install_safe_streams()

    log_file = config.log_path(args.log)
    tee = Tee(log_file)
    tee.write("[laya.service] starting, endpoint=%s models=%s" % (args.endpoint, engine.models_root))
    pid_file = args.pid_file or os.path.splitext(log_file)[0] + ".pid"
    _write_pid(pid_file)
    tee.write("[laya.service] pid %d, log %s" % (os.getpid(), log_file))

    # Import the LF layer only when we actually serve: the DLL load is noisy and
    # pointless in --health / --selftest mode.
    from .lfbridge import LayaService

    service = LayaService(
        endpoint=args.endpoint,
        engine=engine,
        logger=tee.write,
        idle_exit=bool(args.idle_exit and not args.no_idle_exit),
        verbose=args.verbose,
    )

    def _bye(signum, _frame):
        tee.write("[laya.service] signal %d, stopping" % signum)
        service.stop()

    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            signal.signal(sig, _bye)
        except Exception:  # noqa: BLE001 - not every platform delivers both
            pass

    try:
        service.start()
        if args.preload:
            try:
                tee.write("[laya.service] preload: %s" % json.dumps(engine.warmup({})))
            except Exception as exc:  # noqa: BLE001
                tee.write("[laya.service] preload failed: %s" % exc)
        while True:
            time.sleep(1.0)
    except KeyboardInterrupt:
        tee.write("[laya.service] interrupted")
    except Exception as exc:  # noqa: BLE001
        tee.write("[laya.service] fatal: %s" % exc)
        import traceback

        tee.write(traceback.format_exc())
        return 2
    finally:
        tee.close()
    return 0


def _selftest(engine: Engine) -> int:
    """One real round-trip through the engine, no LingoFuse involved."""
    questions = {
        "department": {
            "type": "choice",
            "instructions": "Which department should handle this?",
            "criteria": {
                "billing": "invoices, payments, refunds",
                "technical": "bugs, outages, system errors",
                "other": "everything else",
            },
        },
        "urgency": {"type": "score", "instructions": "How urgent is this?", "criteria": ["not urgent", "soon", "blocking"]},
        "churn_risk": {"type": "noul", "instructions": "Does the user threaten to cancel or leave?"},
    }
    state = "We were billed twice for March. Refund the duplicate today or we cancel our plan."
    print("[selftest] health:", json.dumps(engine.health(), ensure_ascii=False)[:400])
    started = time.time()
    try:
        result = engine.predict({"state": state, "questions": questions})
    except proto.ProtocolError as exc:
        print("[selftest] rejected: %s %s" % (exc.code, exc.message))
        return 1
    except Exception as exc:  # noqa: BLE001
        print("[selftest] failed: %s" % exc)
        return 1
    print("[selftest] predict in %.0f ms" % ((time.time() - started) * 1000))
    print(json.dumps(result, indent=2, ensure_ascii=False)[:2000])
    return 0


if __name__ == "__main__":
    sys.exit(main())
