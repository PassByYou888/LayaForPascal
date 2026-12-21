"""ModelScope-backed checkpoint resolution for the Laya Python runtime.

The upstream ``laya`` package defaults to ``convaiinnovations/laya`` on
HuggingFace.  This distribution ships the same checkpoints in the author's
ModelScope account (``PassByYou888/laya*``) and makes that mirror the default
source.  Downloads are pure standard library, resumable and byte-for-byte
compatible with the local ``models`` directory layout used by ``laya.py``.

Set ``LAYA_MODEL_SOURCE=hf`` to restore the original HuggingFace path, or set
``LAYA_MODELS`` to override the local checkpoint root.
"""
from __future__ import annotations

import json
import os
import shutil
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Dict, Iterable, List, Optional, Sequence, Tuple

DEFAULT_MODEL = "PassByYou888/laya"

MODELSCOPE_REPOS = {
    "laya": "PassByYou888/laya",
    "laya-multilingual": "PassByYou888/laya-multilingual",
    "laya-typed-decisions": "PassByYou888/laya-typed-decisions",
}
DIR_NAMES = {repo: name for name, repo in MODELSCOPE_REPOS.items()}

# Files the torch loader and tokenizer read.  READMEs, images and eval plots
# in the ModelScope repository are intentionally skipped.
MODEL_FILES = (
    "model.safetensors",
    "rl_agent_config.json",
    "config.json",
    "configuration.json",
    "encoder/config.json",
    "tokenizer/tokenizer.json",
    "tokenizer/tokenizer_config.json",
)
# ONNXAgent only needs the config/tokenizer side; the graph lives locally.
CONFIG_FILES = tuple(name for name in MODEL_FILES if name != "model.safetensors")

ENDPOINT = "https://www.modelscope.cn/api/v1/models/{repo}/repo?Revision={rev}&FilePath={path}"
LISTING = "https://www.modelscope.cn/api/v1/models/{repo}/repo/files?Revision={rev}&Recursive=true"
USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) laya-modelscope/1.0"
CHUNK = 1 << 20

CHECKPOINT_ALIASES = {
    "english": "laya",
    "laya": "laya",
    "multilingual": "laya-multilingual",
    "laya-multilingual": "laya-multilingual",
    "typed-decisions": "laya-typed-decisions",
    "typed_decisions": "laya-typed-decisions",
    "laya-typed-decisions": "laya-typed-decisions",
}


def _truthy(value: object) -> bool:
    return str(value).strip().lower() not in ("", "0", "false", "no", "off")


def modelscope_enabled() -> bool:
    """True unless the caller explicitly opts back into HuggingFace."""
    raw = os.environ.get("LAYA_MODEL_SOURCE", os.environ.get("LAYA_DOWNLOAD_SOURCE", "modelscope"))
    return raw.strip().lower() not in ("hf", "huggingface", "upstream")


def _verbose_default() -> bool:
    return not _truthy(os.environ.get("LAYA_DOWNLOAD_QUIET", ""))


def _log(msg: str, verbose: bool = True) -> None:
    if verbose:
        try:
            print(msg, file=sys.stderr, flush=True)
        except Exception:  # noqa: BLE001 - detached consoles must not break loading
            pass


def _normalise_repo_id(model_id: object) -> Optional[str]:
    if not isinstance(model_id, str):
        return None
    key = model_id.strip().rstrip("/")
    low = key.lower()
    for prefix in ("https://www.modelscope.cn/models/", "https://modelscope.cn/models/", "modelscope:"):
        if low.startswith(prefix.lower()):
            key = key[len(prefix):].strip("/")
            low = key.lower()
            break
    for repo in MODELSCOPE_REPOS.values():
        if low == repo.lower():
            return repo
    return None


def resolve_modelscope_spec(model_id: object, subfolder: Optional[str] = None) -> Optional[Tuple[str, str, Optional[str]]]:
    """Return ``(repo, local_dir_name, effective_subfolder)`` for a mirror id.

    Returns ``None`` for local paths, legacy HuggingFace ids and unrelated
    repositories so callers can keep the original ``huggingface_hub`` path.
    """
    repo = _normalise_repo_id(model_id)
    if repo is None:
        return None
    sub = subfolder.strip("/") if isinstance(subfolder, str) else subfolder
    if repo == MODELSCOPE_REPOS["laya"] and sub in ("multilingual", "typed-decisions"):
        mapped = "laya-" + sub
        return MODELSCOPE_REPOS[mapped], mapped, None
    if sub:
        return repo, DIR_NAMES[repo], sub
    return repo, DIR_NAMES[repo], None


def _read_json(path: str) -> dict:
    try:
        with open(path, "r", encoding="utf-8-sig") as fh:
            data = json.load(fh)
        return data if isinstance(data, dict) else {}
    except Exception:  # noqa: BLE001
        return {}


def _project_root() -> Optional[str]:
    here = os.path.dirname(os.path.abspath(__file__))
    current = here
    for _ in range(6):
        if os.path.isfile(os.path.join(current, "laya_src.json")) or os.path.isfile(os.path.join(current, "laya.py")):
            return current
        parent = os.path.dirname(current)
        if parent == current:
            break
        current = parent
    return None


def _has_checkpoint_data(root: str) -> bool:
    for local_name in DIR_NAMES.values():
        if os.path.isfile(os.path.join(root, local_name, "model.safetensors")):
            return True
    return False


def default_models_root() -> str:
    """Local checkpoint root.

    Order: ``LAYA_MODELS``, then the launcher's configured ``models_root``,
    then a shared ``models/`` directory next to a ``python/`` source tree.
    The shared fallback keeps a Gitee checkout's two backends on one copy of
    the weights (the root ``download_models.py`` writes there).
    """
    env = os.environ.get("LAYA_MODELS")
    if env:
        return os.path.abspath(env)
    root = _project_root()
    if root:
        cfg = _read_json(os.path.join(root, "laya_src.json"))
        rel = cfg.get("models_root")
        if isinstance(rel, str) and rel:
            candidate = os.path.abspath(rel if os.path.isabs(rel) else os.path.join(root, rel))
        else:
            candidate = os.path.join(root, "models")
        if _has_checkpoint_data(candidate):
            return candidate
        if os.path.basename(root).lower() == "python":
            shared = os.path.abspath(os.path.join(os.path.dirname(root), "models"))
            if _has_checkpoint_data(shared):
                return shared
        return candidate
    return os.path.join(os.path.expanduser("~"), ".cache", "laya", "models")


def _headers(token: Optional[str] = None) -> Dict[str, str]:
    out = {"User-Agent": USER_AGENT}
    tok = token or os.environ.get("MODELSCOPE_API_TOKEN") or ""
    if tok.strip():
        out["Authorization"] = "Bearer " + tok.strip()
    return out


def _open(url: str, token: Optional[str] = None, timeout: int = 60):
    req = urllib.request.Request(url)
    for key, value in _headers(token).items():
        req.add_header(key, value)
    return urllib.request.urlopen(req, timeout=timeout)


def remote_sizes(repo: str, revision: str, token: Optional[str] = None) -> Dict[str, int]:
    """List files and byte sizes in a ModelScope repo at ``revision``."""
    url = LISTING.format(repo=urllib.parse.quote(repo, safe="/"), rev=urllib.parse.quote(revision, safe=""))
    try:
        with _open(url, token=token) as resp:
            data = json.loads(resp.read().decode("utf-8"))
    except Exception as exc:  # noqa: BLE001
        _log("  [warn] cannot list %s (%s); sizes will be unknown" % (repo, exc), True)
        return {}
    out: Dict[str, int] = {}
    for item in (data.get("Data") or {}).get("Files") or []:
        if item.get("Type") == "tree":
            continue
        out[item.get("Path")] = int(item.get("Size") or 0)
    return out


def _all_present(dest_dir: str, files: Sequence[str]) -> bool:
    for rel in files:
        path = os.path.join(dest_dir, rel.replace("/", os.sep))
        if not os.path.isfile(path) or os.path.getsize(path) <= 0:
            return False
    return True


def _fetch_file(repo: str, revision: str, rel_path: str, dest_file: str,
                expect_size: int, verbose: bool, token: Optional[str] = None) -> bool:
    """Download one file with HTTP Range resume; True when complete."""
    if os.path.isfile(dest_file) and (not expect_size or os.path.getsize(dest_file) == expect_size):
        return True

    os.makedirs(os.path.dirname(dest_file), exist_ok=True)
    part = dest_file + ".part"
    have = os.path.getsize(part) if os.path.isfile(part) else 0
    if expect_size and have > expect_size:
        os.remove(part)
        have = 0

    url = ENDPOINT.format(
        repo=urllib.parse.quote(repo, safe="/"),
        rev=urllib.parse.quote(revision, safe=""),
        path=urllib.parse.quote(rel_path, safe="/"),
    )
    _log("    [get] %s%s" % (rel_path, " (resume from %d bytes)" % have if have else ""), verbose)

    for attempt in range(1, 4):
        have = os.path.getsize(part) if os.path.isfile(part) else 0
        if expect_size and have > expect_size:
            os.remove(part)
            have = 0
        req = urllib.request.Request(url)
        for key, value in _headers(token).items():
            req.add_header(key, value)
        req.add_header("Range", "bytes=%d-" % have)
        written = have
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                status = getattr(resp, "status", 200)
                mode = "ab" if have and status == 206 else "wb"
                if mode == "wb":
                    written = 0
                with open(part, mode) as out:
                    while True:
                        chunk = resp.read(CHUNK)
                        if not chunk:
                            break
                        out.write(chunk)
                        written += len(chunk)
        except urllib.error.HTTPError as exc:
            _log("    [error] HTTP %s for %s (attempt %d)" % (exc.code, rel_path, attempt), verbose)
            if exc.code in (403, 404, 416):
                return False
        except Exception as exc:  # noqa: BLE001 - network layer, message is enough
            _log("    [error] %s: %s (attempt %d)" % (type(exc).__name__, exc, attempt), verbose)

        size = os.path.getsize(part) if os.path.isfile(part) else 0
        if expect_size and size == expect_size:
            shutil.move(part, dest_file)
            _log("    [ok] %s (%d bytes)" % (rel_path, size), verbose)
            return True
        if not expect_size and size > 0 and os.path.isfile(part):
            shutil.move(part, dest_file)
            _log("    [ok] %s (%d bytes)" % (rel_path, size), verbose)
            return True
        if attempt < 3:
            _log("    [retry] %s at %d / %d bytes" % (rel_path, size, expect_size), verbose)
            time.sleep(1.0 * attempt)

    _log("    [error] giving up on %s (partial kept as .part)" % rel_path, verbose)
    return False


def ensure_checkpoint(repo: str, dest_root: Optional[str] = None, revision: str = "master",
                      files: Optional[Sequence[str]] = None, verbose: bool = True,
                      token: Optional[str] = None) -> str:
    """Ensure one ModelScope repo is materialised below ``dest_root``.

    If every required file already exists the function returns immediately
    without touching the network, which keeps offline starts fast.
    """
    local_name = DIR_NAMES.get(repo) or repo.rstrip("/").split("/")[-1]
    root = os.path.abspath(dest_root or default_models_root())
    target_dir = os.path.join(root, local_name)
    wanted = tuple(files or MODEL_FILES)

    if _all_present(target_dir, wanted):
        _log("    [skip] %s already present at %s" % (repo, target_dir), verbose)
        return target_dir

    _log("[modelscope] %s -> %s" % (repo, target_dir), verbose)
    sizes = remote_sizes(repo, revision, token=token)
    failed: List[str] = []
    for rel in wanted:
        if sizes and rel not in sizes:
            _log("    [warn] %s missing in %s, skipped" % (rel, repo), verbose)
            continue
        dest = os.path.join(target_dir, rel.replace("/", os.sep))
        expect = int(sizes.get(rel) or 0)
        if not _fetch_file(repo, revision, rel, dest, expect, verbose, token=token):
            failed.append(rel)

    if failed:
        raise RuntimeError("ModelScope download incomplete for %s: %s" % (repo, ", ".join(failed)))
    if not _all_present(target_dir, wanted):
        missing = [rel for rel in wanted if not os.path.isfile(os.path.join(target_dir, rel.replace("/", os.sep)))]
        raise RuntimeError("ModelScope download incomplete for %s: %s" % (repo, ", ".join(missing)))

    rev_file = os.path.join(target_dir, "REVISION")
    try:
        with open(rev_file, "w", encoding="ascii", newline="\n") as fh:
            fh.write("modelscope:%s\n" % revision)
    except Exception:  # noqa: BLE001 - marker is informational only
        pass
    return target_dir


def ensure_models(dest_root: Optional[str] = None, names: Optional[Iterable[str]] = None,
                  revision: Optional[str] = None, files: Optional[Sequence[str]] = None,
                  verbose: bool = True, token: Optional[str] = None) -> Dict[str, str]:
    """Download all three (or selected) checkpoints from ModelScope."""
    rev = (revision or os.environ.get("LAYA_MODELSCOPE_REVISION") or "master").strip()
    selected = list(names) if names else list(MODELSCOPE_REPOS)
    out: Dict[str, str] = {}
    for name in selected:
        key = CHECKPOINT_ALIASES.get(str(name).strip().lower(), str(name).strip())
        if key not in MODELSCOPE_REPOS:
            raise ValueError("unknown Laya checkpoint %r" % (name,))
        repo = MODELSCOPE_REPOS[key]
        out[key] = ensure_checkpoint(repo, dest_root=dest_root, revision=rev, files=files,
                                     verbose=verbose, token=token)
    return out


def _resolve_modelscope_revision(repo: str, revision: Optional[str]) -> str:
    value = (revision or os.environ.get("LAYA_REVISION", "")).strip()
    if not value:
        return os.environ.get("LAYA_MODELSCOPE_REVISION", "master").strip() or "master"
    if value == "reviewed":
        from .revisions import PINNED_REVISIONS
        return PINNED_REVISIONS.get(repo, "master")
    return value


def resolve_checkpoint(model_id_or_path: str, subfolder: Optional[str] = None,
                       revision: Optional[str] = None, files: Optional[Sequence[str]] = None,
                       token: Optional[str] = None, verbose: Optional[bool] = None) -> Optional[Tuple[str, Optional[str], str]]:
    """Resolve a ModelScope mirror id to ``(local_dir, subfolder, revision)``.

    Returns ``None`` when the id is not a ModelScope mirror or when
    ``LAYA_MODEL_SOURCE=hf`` asks for the legacy HuggingFace resolver.
    """
    if not modelscope_enabled():
        return None
    spec = resolve_modelscope_spec(model_id_or_path, subfolder=subfolder)
    if spec is None:
        return None
    repo, _local_name, effective_sub = spec
    rev = _resolve_modelscope_revision(repo, revision)
    verbose = _verbose_default() if verbose is None else bool(verbose)
    dest = ensure_checkpoint(repo, dest_root=default_models_root(), revision=rev,
                             files=files, verbose=verbose, token=token)
    return dest, effective_sub, "modelscope:" + rev