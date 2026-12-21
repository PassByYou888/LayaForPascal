# -*- coding: utf-8 -*-
"""layaservice - the Python half of the X:\\laya bridge.

The package turns laya's in-process decision engine into a LingoFuse service
that a Delphi or Lazarus program can call with plain JSON. See ``LAYA_PROTOCOL.md``
in the library root for the wire contract and ``pascal/Laya.Client.pas`` for the
matching client.

Typical use::

    from layaservice import Engine, LayaService
    service = LayaService(endpoint="ipc:laya_service")
    service.start()          # returns at once; LingoFuse runs its own threads

``LayaService`` is resolved lazily: importing it pulls in the LingoFuse DLL,
which a caller that only wants ``--health`` does not need.
"""

from .engine import Engine  # noqa: F401

__version__ = "1.0.0"
__all__ = ["Engine", "LayaService", "__version__"]


def __getattr__(name):
    """Resolve LayaService on first use (keeps the LF DLL out of --health)."""
    if name == "LayaService":
        from .lfbridge import LayaService

        return LayaService
    raise AttributeError("module %r has no attribute %r" % (__name__, name))
