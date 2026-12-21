# -*- coding: utf-8 -*-
"""Configuration for the laya service bridge.

Everything that can vary per machine lives here and is resolved in one place:

* where the laya Python sources are (``LAYA_SRC`` env var, then
  ``<laya>/laya_src.json``, then an already installed ``laya`` package),
* where the encoder checkpoints are (``<laya>/models`` by default),
* which LingoFuse endpoint the service binds (``ipc:laya_service`` by default),
* the idle-shutdown policy the Pascal side relies on.

No absolute path is hard-coded: the repository root is derived from this file's
location, and the only unavoidable machine-specific value - the laya checkout -
is read from a small JSON file that ships next to this library.
"""

from __future__ import annotations

import json
import os
import sys
from typing import Optional

# ----------------------------------------------------------------------
# Fixed identity of the bridge on the LingoFuse mesh.
# ----------------------------------------------------------------------
SERVICE_APP_NAME = "laya_service"
DEFAULT_ENDPOINT = "ipc:laya_service"

# API names exposed by the service. The Pascal client mirrors this list in
# Laya.Client.pas; keep both in step.
API_HEALTH = "laya.health"
API_CATALOG = "laya.catalog"
API_PREDICT = "laya.predict"
API_ROUTE = "laya.route"
API_BATCH = "laya.batch"
API_ECHO = "laya.echo"
API_PING = "laya.ping"
API_BYE = "laya.bye"
API_SHUTDOWN = "laya.shutdown"

# ----------------------------------------------------------------------
# Idle policy (this is the contract the demo programs are written against).
#   * the watchdog is armed by the first call, never before,
#   * every call records the caller UID and refreshes its timestamp,
#   * a caller disappears from the list when it says goodbye (laya.bye) or
#     when it has been silent for CALLER_TTL_S,
#   * when the list is empty the service waits WATCHDOG_GRACE_S and exits, but
#     only when idle exit was explicitly requested (--idle-exit / IDLE_EXIT).
#     The default is to stay resident: a desktop service that disappears after
#     a quiet minute makes every later attach pay a full cold model load.
#
# Why not LF_Check_UID alone: measured on this mesh, a bare LingoFuse client
# (no App bound) is never reported alive by LF_Check_UID even while it is
# calling once a second, so uid presence cannot be the only signal. The demo
# programs therefore heartbeat every CALLER_HEARTBEAT_S while they run and send
# laya.bye when they close; the TTL covers a crash or a killed process.
# ----------------------------------------------------------------------
WATCHDOG_INTERVAL_S = 1.0
WATCHDOG_GRACE_S = 5.0
#: Default idle-shutdown switch. False keeps the service alive after the last
#: caller leaves; --idle-exit on the command line turns the old policy back on.
IDLE_EXIT_DEFAULT = False

# The TTL is generous on purpose. A demo that blocks inside one predict cannot
# heartbeat: the LF connection is synchronous, and a second connection from the
# same process is forbidden (LF_PrepareDone tears the main thread down). The
# first multilingual predict on a cold process measured 31.6 s here, which the
# old 20 s TTL silently killed mid-answer - the caller was dropped, the answer
# was computed into the void, and the UI hung until its own timeout. 90 s
# covers the worst cold case with room to spare; a crashed caller still gets
# released, just later. Override with LAYA_CALLER_TTL for other trade-offs.
CALLER_TTL_S = float(os.environ.get("LAYA_CALLER_TTL", "90"))
CALLER_HEARTBEAT_S = 4.0  # documented for the Pascal client, enforced there


def repo_root() -> str:
    """Root of the X:\\laya support library (this file is py/layaservice/config.py)."""
    return os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def _read_json(path: str) -> dict:
    try:
        with open(path, "r", encoding="utf-8-sig") as fh:
            return json.load(fh) or {}
    except Exception:  # noqa: BLE001 - a missing or broken config is not fatal
        return {}


def laya_source() -> Optional[str]:
    """Directory that holds the ``laya`` package, or None when it is installed.

    Order: ``LAYA_SRC`` environment variable, then ``laya_src`` from
    ``laya_src.json`` (a relative value is resolved against this library's
    root), then the checkout that ships inside this library - ``<root>\\laya``
    which must contain the importable ``laya/`` package. Only when none of them
    exists does ``import laya`` have to resolve on its own.

    Shipping the checkout is what makes the tree self-contained: copy X:\\laya
    anywhere, run ``py laya.py``, and the copy in that folder is the one that
    runs.
    """
    env = os.environ.get("LAYA_SRC")
    if env and os.path.isdir(env):
        return env
    cfg = _read_json(os.path.join(repo_root(), "laya_src.json"))
    src = cfg.get("laya_src")
    if isinstance(src, str) and src:
        if not os.path.isabs(src):
            src = os.path.join(repo_root(), src)
        if os.path.isdir(src):
            return src
    bundled = os.path.join(repo_root(), "laya")
    if os.path.isfile(os.path.join(bundled, "laya", "__init__.py")):
        return bundled
    return None


def ensure_laya_importable() -> str:
    """Make ``import laya`` work and return the resolved package location."""
    src = laya_source()
    if src and src not in sys.path:
        sys.path.insert(0, src)
    import laya  # noqa: WPS433 - imported here so sys.path is already patched

    return os.path.dirname(os.path.abspath(laya.__file__))


def lingofuse_source() -> Optional[str]:
    """Directory holding the ``lingofuse`` package, when a bundled checkout wins.

    The binding in site-packages is usually older than the one the Pascal side
    is built against (``expose(with_input=...)`` is one such addition, and the
    1.0.0 wheel also lacks ``TP2P_UID`` in ``_lf_native``). This library ships
    a known-good copy under ``vendor\\`` and ``lingofuse_src`` defaults to that
    relative path, so a bag-of-files copy of ``laya`` keeps working on any
    machine without a single absolute path. ``LF_SRC`` still overrides, and an
    absolute value in the json is still honoured.

    Without a usable vendor copy the service falls back to site-packages and
    runs degraded (no caller tracking) instead of refusing to start.
    """
    env = os.environ.get("LF_SRC")
    if env and os.path.isdir(env):
        return os.path.abspath(env)
    cfg = _read_json(os.path.join(repo_root(), "laya_src.json"))
    src = cfg.get("lingofuse_src")
    if isinstance(src, str) and src:
        # Relative values resolve against the library root, exactly like
        # models_root, so moving or copying the tree does not need an edit.
        path = src if os.path.isabs(src) else os.path.join(repo_root(), src)
        if os.path.isdir(path):
            return os.path.abspath(path)
    return None


def ensure_lingofuse_importable() -> str:
    """Put the LF checkout ahead of site-packages and report where it came from."""
    src = lingofuse_source()
    if src:
        while src in sys.path:
            sys.path.remove(src)
        sys.path.insert(0, src)
    import lingofuse  # noqa: WPS433

    return os.path.dirname(os.path.abspath(lingofuse.__file__))


# Checkpoint name -> sub-directory under models_root. The keys are laya's own
# registry names, so ``model="english"`` in a request keeps working.
CHECKPOINT_DIRS = {
    "english": "laya",
    "multilingual": "laya-multilingual",
    "typed-decisions": "laya-typed-decisions",
}

# Keep in sync with laya.model_source.MODEL_FILES. A checkpoint is only usable
# when every file below is present and non-empty; checking model.safetensors
# alone hid partial copies (for example a missing config.json).
REQUIRED_MODEL_FILES = (
    "model.safetensors",
    "rl_agent_config.json",
    "config.json",
    "configuration.json",
    "encoder/config.json",
    "tokenizer/tokenizer.json",
    "tokenizer/tokenizer_config.json",
)


def _has_checkpoint_data(root: str) -> bool:
    for sub in CHECKPOINT_DIRS.values():
        if os.path.isfile(os.path.join(root, sub, "model.safetensors")):
            return True
    return False


def models_root(explicit: Optional[str] = None) -> str:
    """Directory that holds one sub-directory per checkpoint."""
    if explicit:
        return os.path.abspath(explicit)
    env = os.environ.get("LAYA_MODELS")
    if env:
        return os.path.abspath(env)
    root = repo_root()
    cfg = _read_json(os.path.join(root, "laya_src.json"))
    rel = cfg.get("models_root")
    if isinstance(rel, str) and rel:
        candidate = os.path.abspath(rel if os.path.isabs(rel) else os.path.join(root, rel))
    else:
        candidate = os.path.join(root, "models")
    if not _has_checkpoint_data(candidate) and os.path.basename(root).lower() == "python":
        shared = os.path.abspath(os.path.join(os.path.dirname(root), "models"))
        if _has_checkpoint_data(shared):
            return shared
    return candidate


def checkpoint_dirs(root: str) -> dict:
    """Map checkpoint name -> local directory, keeping only complete checkpoints."""
    out = {}
    for name, sub in CHECKPOINT_DIRS.items():
        path = os.path.join(root, sub)
        complete = True
        for rel in REQUIRED_MODEL_FILES:
            fp = os.path.join(path, rel.replace("/", os.sep))
            if not os.path.isfile(fp) or os.path.getsize(fp) <= 0:
                complete = False
                break
        if complete:
            out[name] = path
    return out


def auto_fetch_enabled() -> bool:
    """Whether the first start fills missing checkpoints from ModelScope.

    Defaults to True so a fresh copy of the tree can start by downloading
    ``PassByYou888/laya*`` instead of failing with MODEL_MISSING. Set
    ``LAYA_AUTO_FETCH=0`` (or ``auto_fetch: false`` in ``laya_src.json``) for
    strictly offline deployments.
    """
    env = os.environ.get("LAYA_AUTO_FETCH")
    if env is None:
        cfg = _read_json(os.path.join(repo_root(), "laya_src.json"))
        value = cfg.get("auto_fetch", True)
    else:
        value = env
    return str(value).strip().lower() not in ("", "0", "false", "no", "off")


def log_path(explicit: Optional[str] = None) -> str:
    """Where the service writes its own log file."""
    if explicit:
        return os.path.abspath(explicit)
    cfg = _read_json(os.path.join(repo_root(), "laya_src.json"))
    rel = cfg.get("log_path") or os.path.join("logs", SERVICE_APP_NAME + ".log")
    return os.path.abspath(rel if os.path.isabs(rel) else os.path.join(repo_root(), rel))
