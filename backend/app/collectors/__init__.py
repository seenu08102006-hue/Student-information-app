"""Collector package. Importing it registers every built-in source."""
from .base import Collector, RawItem, REGISTRY, make_client, register  # noqa: F401
from . import sources  # noqa: F401  (import for the registration side effect)

__all__ = ["Collector", "RawItem", "REGISTRY", "make_client", "register", "sources"]
