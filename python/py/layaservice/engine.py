# -*- coding: utf-8 -*-
"""The laya engine wrapper: one Router, one lock, plain JSON in and out.

The service never exposes laya's Python objects across the wire. Every API
takes a dict and returns a dict that came out of ``Router`` (already JSON
shaped: ``model`` / ``answers`` / ``usage`` / ``routing``), so the Pascal side
only needs a JSON parser and no model knowledge at all.

Three deliberate choices:

1. **One lock.** ``Router`` keeps a mutable LRU of resident checkpoints, and a
   single wx thread pool can call it from several LingoFuse worker threads. One
   lock around inference is cheaper than reasoning about laya's internals and
   is what a desktop client wants anyway (one question at a time).
2. **Lazy import.** ``torch`` costs about a second and 400 MB of address space.
   Importing at construction makes ``--health`` instant on a cold machine.
3. **ModelScope first-run models.** ``Router`` receives explicit local
   directories, so a missing checkpoint never falls through to HuggingFace.
   On first start (when the checkpoint directories are incomplete) the engine
   fills them from the ModelScope mirror ``PassByYou888/laya*`` via
   ``laya.model_source``; once the files exist every later start is offline.
   Set ``LAYA_AUTO_FETCH=0`` to disable the automatic download.
"""

from __future__ import annotations

import json
import os
import platform
import sys
import threading
import time
from typing import Any, Dict, List, Optional

from . import config, proto


def _jsonable(obj: Any) -> Any:
    """Recursively convert numpy scalars / tuples so json.dumps never fails."""
    if obj is None or isinstance(obj, (bool, int, str)):
        return obj
    if isinstance(obj, float):
        return obj
    if isinstance(obj, dict):
        return {str(k): _jsonable(v) for k, v in obj.items()}
    if isinstance(obj, (list, tuple, set)):
        return [_jsonable(v) for v in obj]
    # numpy scalar / array and anything else number-like.
    for attr in ("item", "tolist"):
        if hasattr(obj, attr):
            try:
                return _jsonable(getattr(obj, attr)())
            except Exception:  # noqa: BLE001
                pass
    return str(obj)


class Engine:
    """Owns the laya Router and answers the service's API calls."""

    def __init__(
        self,
        models_root: Optional[str] = None,
        device: Optional[str] = None,
        max_loaded: int = 1,
        preload: bool = False,
        default_model: str = "english",
    ) -> None:
        self.models_root = config.models_root(models_root)
        self.device = device
        self.max_loaded = max(1, int(max_loaded))
        self.preload = bool(preload)
        self.default_model = default_model
        self._lock = threading.Lock()
        self._router = None
        self._laya = None
        self._started_at = time.time()
        self._load_error: Optional[str] = None
        self._predict_count = 0
        self._last_error: Optional[str] = None

    # ------------------------------------------------------------- discovery
    def checkpoints(self) -> Dict[str, str]:
        """Checkpoint name -> directory, for the ones actually on disk."""
        return config.checkpoint_dirs(self.models_root)

    def _import_laya(self):
        if self._laya is None:
            config.ensure_laya_importable()
            import laya  # noqa: WPS433 - resolved through config.ensure_laya_importable

            self._laya = laya
        return self._laya

    def _ensure_models(self) -> None:
        """Fill missing or partial checkpoints from the ModelScope mirror."""
        dirs = self.checkpoints()
        if len(dirs) >= len(config.CHECKPOINT_DIRS) or not config.auto_fetch_enabled():
            return
        incomplete = []
        for name, sub in config.CHECKPOINT_DIRS.items():
            base = os.path.join(self.models_root, sub)
            ok = True
            for rel in config.REQUIRED_MODEL_FILES:
                fp = os.path.join(base, rel.replace("/", os.sep))
                if not os.path.isfile(fp) or os.path.getsize(fp) <= 0:
                    ok = False
                    break
            if not ok:
                incomplete.append(name)
        if not incomplete:
            return
        print("[laya.service] missing/incomplete checkpoints %s; fetching from ModelScope..."
              % ", ".join(incomplete), flush=True)
        config.ensure_laya_importable()
        from laya.model_source import ensure_models  # noqa: WPS433

        ensure_models(dest_root=self.models_root, names=incomplete, verbose=True)

    def _build_router(self):
        laya = self._import_laya()
        self._ensure_models()
        dirs = self.checkpoints()
        if not dirs:
            self._load_error = "no checkpoint under %s" % self.models_root
            raise proto.ProtocolError(
                proto.E_MODEL_MISSING,
                "no laya checkpoint found",
                "expected %s" % ", ".join(sorted(config.CHECKPOINT_DIRS.values())),
            )
        default = self.default_model if self.default_model in dirs else sorted(dirs)[0]
        router = laya.Router(
            models=dirs,
            device=self.device,
            max_loaded=self.max_loaded,
            preload=False,
            vega=False,           # encoders only: no 0.8B reader download at runtime
            default=default,
            auto_task_detection=True,
        )
        self._load_error = None
        return router

    def router(self):
        """The lazily built Router. Raises ProtocolError when no model is present."""
        if self._router is None:
            try:
                self._router = self._build_router()
            except proto.ProtocolError:
                raise
            except Exception as exc:  # noqa: BLE001
                self._load_error = str(exc)
                raise proto.ProtocolError(proto.E_MODEL_LOAD_FAILED, "cannot build the laya router", str(exc))
        return self._router

    # ----------------------------------------------------------------- state
    def health(self) -> Dict[str, Any]:
        """Cheap status. Never imports torch and never loads a checkpoint."""
        dirs = self.checkpoints()
        loaded: List[str] = []
        if self._router is not None:
            try:
                loaded = list(self._router.loaded or [])
            except Exception:  # noqa: BLE001
                loaded = []
        info: Dict[str, Any] = {
            "service": config.SERVICE_APP_NAME,
            "models_root": self.models_root,
            "checkpoints": sorted(dirs),
            "checkpoint_dirs": dirs,
            "loaded": loaded,
            "default_model": self.default_model,
            "auto_fetch": config.auto_fetch_enabled(),
            "device_requested": self.device or "auto",
            "uptime_s": round(time.time() - self._started_at, 1),
            "predict_count": self._predict_count,
            "router_ready": self._router is not None,
            "last_error": self._last_error or self._load_error,
            "python": sys.version.split()[0],
            "platform": platform.platform(),
        }
        try:
            laya = self._import_laya()
            info["laya_version"] = getattr(laya, "__version__", "unknown")
            info["laya_path"] = os.path.dirname(os.path.abspath(laya.__file__))
        except Exception as exc:  # noqa: BLE001
            info["laya_version"] = "unavailable"
            info["laya_error"] = str(exc)
        try:
            import torch  # noqa: WPS433

            info["torch_version"] = torch.__version__
            info["cuda_available"] = bool(torch.cuda.is_available())
            if torch.cuda.is_available():
                info["cuda_device"] = torch.cuda.get_device_name(0)
            info["cpu_threads"] = int(torch.get_num_threads())
        except Exception as exc:  # noqa: BLE001
            info["torch_version"] = "unavailable"
            info["torch_error"] = str(exc)
        return info

    def catalog(self) -> Dict[str, Any]:
        """What a UI needs to build a request without hard-coding laya's vocabulary."""
        presets: Dict[str, Any] = {}
        try:
            laya = self._import_laya()
            from laya import presets as laya_presets  # noqa: WPS433

            for name, builder in (
                ("triage", laya_presets.triage_questions),
                ("email", laya_presets.email_questions),
                ("guard", laya_presets.guard_questions),
                ("moderation", laya_presets.moderation_questions),
                ("router", laya_presets.router_questions),
            ):
                try:
                    presets[name] = builder()
                except Exception as exc:  # noqa: BLE001
                    presets[name] = {"__error__": str(exc)}
            version = getattr(laya, "__version__", "unknown")
        except Exception as exc:  # noqa: BLE001
            version = "unavailable"
            presets["__error__"] = str(exc)
        return {
            "laya_version": version,
            "checkpoints": sorted(self.checkpoints()),
            "question_types": ["choice", "score", "noul"],
            "presets": presets,
            "limits": {
                "state_chars": 200000,
                "questions": 32,
                "batch_states": 64,
                "options_per_choice": 32,
            },
            "protocol": proto.PROTOCOL_VERSION,
        }

    # ------------------------------------------------------------ inference
    def _require(self, params: Dict[str, Any], key: str) -> Any:
        if key not in params:
            raise proto.ProtocolError(proto.E_BAD_REQUEST, "missing '%s'" % key)
        return params[key]

    def _validate(self, params: Dict[str, Any]) -> Dict[str, Any]:
        """Common shape checks, so a typo fails before a model is touched."""
        state = self._require(params, "state")
        if not isinstance(state, (str, dict, list)):
            raise proto.ProtocolError(proto.E_BAD_REQUEST, "'state' must be a string, object or array")
        questions = self._require(params, "questions")
        if not isinstance(questions, dict) or not questions:
            raise proto.ProtocolError(proto.E_BAD_REQUEST, "'questions' must be a non-empty object")
        if len(questions) > 64:
            raise proto.ProtocolError(proto.E_BAD_REQUEST, "too many questions (max 64)")
        for qid, spec in questions.items():
            if not isinstance(spec, dict) or "type" not in spec:
                raise proto.ProtocolError(proto.E_BAD_REQUEST, "question '%s' needs a 'type'" % qid)
            qtype = str(spec["type"]).lower()
            if qtype not in ("choice", "score", "noul"):
                raise proto.ProtocolError(proto.E_BAD_REQUEST, "question '%s' has unknown type '%s'" % (qid, qtype))
            if qtype == "choice" and not isinstance(spec.get("criteria"), dict):
                raise proto.ProtocolError(proto.E_BAD_REQUEST, "choice '%s' needs a criteria object" % qid)
        return {"state": state, "questions": questions}

    def predict(self, params: Dict[str, Any]) -> Dict[str, Any]:
        core = self._validate(params)
        kwargs: Dict[str, Any] = {}
        for key in ("model", "task", "lang"):
            if params.get(key):
                kwargs[key] = params[key]
        for key in ("max_len", "head_max_len", "min_confidence"):
            if params.get(key) is not None:
                kwargs[key] = params[key]
        router = self.router()
        with self._lock:
            try:
                result = router.predict(core["state"], core["questions"], **kwargs)
            except Exception as exc:
                self._last_error = str(exc)
                raise
            self._predict_count += 1
        return _jsonable(result)

    def route(self, params: Dict[str, Any]) -> Dict[str, Any]:
        state = self._require(params, "state")
        questions = params.get("questions") or {}
        if questions and not isinstance(questions, dict):
            raise proto.ProtocolError(proto.E_BAD_REQUEST, "'questions' must be an object")
        kwargs: Dict[str, Any] = {"explain": bool(params.get("explain", False))}
        for key in ("model", "task", "lang"):
            if params.get(key):
                kwargs[key] = params[key]
        router = self.router()
        with self._lock:
            decision = router.route(state, questions or None, **kwargs)
        return _jsonable(decision)

    def batch(self, params: Dict[str, Any]) -> Dict[str, Any]:
        states = self._require(params, "states")
        questions = self._require(params, "questions")
        if not isinstance(states, list) or not states:
            raise proto.ProtocolError(proto.E_BAD_REQUEST, "'states' must be a non-empty array")
        if not isinstance(questions, dict) or not questions:
            raise proto.ProtocolError(proto.E_BAD_REQUEST, "'questions' must be a non-empty object")
        for index, state in enumerate(states):
            if not isinstance(state, dict) or not state:
                raise proto.ProtocolError(
                    proto.E_BAD_REQUEST,
                    "'states[%d]' must be a field object such as {\"message\": \"...\"}" % index,
                )

        # Router.predict_batch takes ONE request dict per state and a separate
        # batch_size keyword: the request carries its own state, question schema
        # and per-request overrides. Forwarding (states, questions) positionally
        # therefore lands the question dict in the batch_size slot, so the
        # requests are assembled here instead.
        common: Dict[str, Any] = {}
        for key in ("model", "task", "lang"):
            if params.get(key):
                common[key] = params[key]
        requests = [dict(common, state=state, questions=questions) for state in states]
        batch_size = params.get("batch_size")

        router = self.router()
        with self._lock:
            try:
                result = router.predict_batch(requests, batch_size=batch_size)
            except Exception as exc:
                self._last_error = str(exc)
                raise
            self._predict_count += len(states)
        return _jsonable(result)

    def warmup(self, params: Dict[str, Any]) -> Dict[str, Any]:
        """Load a checkpoint now instead of on the first question."""
        model = params.get("model") or self.default_model
        router = self.router()
        with self._lock:
            agent = router.load(model)
        device = getattr(agent, "device", None)
        return {"model": model, "loaded": True, "device": str(device) if device else "unknown"}


def summarize_result(result: Dict[str, Any]) -> str:
    """One-line human summary, handy in the service log."""
    try:
        answers = result.get("answers") or {}
        parts = []
        for qid, ans in answers.items():
            if not isinstance(ans, dict):
                continue
            value = ans.get("choice", ans.get("score", ans.get("noul")))
            conf = ans.get("answer_confidence", ans.get("confidence"))
            parts.append("%s=%s(%.2f)" % (qid, value, float(conf)) if isinstance(conf, (int, float)) else "%s=%s" % (qid, value))
        return ", ".join(parts)
    except Exception:  # noqa: BLE001
        return json.dumps(result)[:120]
