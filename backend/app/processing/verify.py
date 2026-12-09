"""Source verification.

An announcement is "verified" when its link is HTTPS and points into the site
of the source that reported it: a Devpost listing linking to *.devpost.com, an
arXiv entry linking to arxiv.org. An item whose link leads somewhere else is
still kept (organisers do host pages elsewhere) but is not marked verified,
and the reason is recorded so the owner can review it in the admin portal.

This checks provenance, not truth: it cannot tell whether an organiser's own
announcement is accurate. That limit is stated in the app.
"""
from __future__ import annotations

from urllib.parse import urlparse

# Suffixes under which a registrable domain has three labels (iitm.ac.in).
_TWO_LEVEL_SUFFIXES = {
    "ac.in", "co.in", "edu.in", "gov.in", "org.in", "net.in", "res.in", "nic.in",
    "ac.uk", "co.uk", "gov.uk", "org.uk", "edu.au", "com.au", "co.jp", "ac.jp",
}


def registrable_domain(host: str) -> str:
    """news.mit.edu -> mit.edu, www.iitm.ac.in -> iitm.ac.in"""
    labels = [p for p in host.lower().strip(".").split(".") if p]
    if len(labels) <= 2:
        return ".".join(labels)
    if ".".join(labels[-2:]) in _TWO_LEVEL_SUFFIXES:
        return ".".join(labels[-3:])
    return ".".join(labels[-2:])


def host_matches(host: str, trusted: str) -> bool:
    host, trusted = host.lower(), trusted.lower()
    return host == trusted or host.endswith("." + trusted)


def verify(url: str, trusted_hosts: tuple[str, ...]) -> tuple[bool, str]:
    """Returns (verified, human-readable reason)."""
    try:
        parsed = urlparse(url)
    except ValueError:
        return False, "Link could not be read"
    host = parsed.hostname or ""
    if not host:
        return False, "Link has no website address"
    if parsed.scheme != "https":
        return False, f"Link is not secure (http) on {host}"
    if not trusted_hosts:
        return False, "Source has no known website to check against"
    for trusted in trusted_hosts:
        if host_matches(host, trusted):
            return True, f"Link is on {trusted}, the source's own site"
    return False, f"Link points to {host}, outside the source's site"
