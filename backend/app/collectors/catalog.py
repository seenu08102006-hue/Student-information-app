"""Candidate sources that are NOT connected, with the reason.

Each was checked on 2026-12-22. They are written to public.sp_sources as
disabled rows so the app can say "awaiting permission" instead of guessing,
and so an administrator sees the full picture. Nothing here is ever fetched:
a source becomes live only by writing a collector for it in sources.py once
its terms or credentials allow.
"""
from __future__ import annotations

CANDIDATES: list[dict] = [
    # Hackathons
    {"id": "devfolio", "name": "Devfolio", "website_url": "https://devfolio.co/hackathons",
     "categories": ["hackathon"], "source_type": "page", "permission_status": "awaiting_permission",
     "permission_note": "Website only; no documented public API or feed found."},
    {"id": "mlh", "name": "Major League Hacking", "website_url": "https://mlh.io",
     "categories": ["hackathon"], "source_type": "page", "permission_status": "awaiting_permission",
     "permission_note": "Event list is a web page; no documented API or feed found."},
    {"id": "unstop", "name": "Unstop", "website_url": "https://unstop.com",
     "categories": ["hackathon", "quiz", "internship"], "source_type": "page",
     "permission_status": "awaiting_permission",
     "permission_note": "No documented public API; needs a partnership or written permission."},
    {"id": "smart_india_hackathon", "name": "Smart India Hackathon", "website_url": "https://sih.gov.in",
     "categories": ["hackathon"], "source_type": "page", "permission_status": "awaiting_permission",
     "permission_note": "Announcements are web pages; no feed found."},
    # Coding contests
    {"id": "codechef", "name": "CodeChef", "website_url": "https://www.codechef.com/contests",
     "categories": ["contest"], "source_type": "page", "permission_status": "awaiting_permission",
     "permission_note": "Only an undocumented internal endpoint answers; permission needed."},
    {"id": "leetcode", "name": "LeetCode", "website_url": "https://leetcode.com/contest/",
     "categories": ["contest"], "source_type": "page", "permission_status": "awaiting_permission",
     "permission_note": "No documented public API."},
    {"id": "atcoder", "name": "AtCoder", "website_url": "https://atcoder.jp/contests/",
     "categories": ["contest"], "source_type": "page", "permission_status": "awaiting_permission",
     "permission_note": "Contest list is a web page; no documented API."},
    {"id": "kaggle", "name": "Kaggle competitions", "website_url": "https://www.kaggle.com/competitions",
     "categories": ["contest"], "source_type": "api", "permission_status": "awaiting_credentials",
     "permission_note": "Official API requires an account API key (answered 401 without one)."},
    # Quizzes
    {"id": "mygov_quiz", "name": "MyGov Quiz", "website_url": "https://quiz.mygov.in",
     "categories": ["quiz"], "source_type": "page", "permission_status": "unsupported",
     "permission_note": "No feed; quiz terms say access is only through the MyGov platform."},
    {"id": "pib_press_releases", "name": "PIB press releases", "website_url": "https://pib.gov.in",
     "categories": ["scholarship", "internship", "quiz", "hackathon"], "source_type": "rss",
     "permission_status": "unavailable",
     "permission_note": "The RSS address serves Hindi releases only, whichever language is requested."},
    {"id": "topcoder", "name": "Topcoder challenges", "website_url": "https://www.topcoder.com",
     "categories": ["contest"], "source_type": "api", "permission_status": "unavailable",
     "permission_note": "The public challenges API address answered 404 when tested."},
    # Internships
    {"id": "aicte_internship", "name": "AICTE Internship Portal", "website_url": "https://internship.aicte-india.org",
     "categories": ["internship"], "source_type": "page", "permission_status": "awaiting_permission",
     "permission_note": "Web portal only; no feed or API found."},
    # Scholarships
    {"id": "national_scholarship_portal", "name": "National Scholarship Portal",
     "website_url": "https://scholarships.gov.in", "categories": ["scholarship"], "source_type": "page",
     "permission_status": "awaiting_permission", "permission_note": "Web portal only; no feed or API found."},
    {"id": "ugc_schemes", "name": "UGC scholarships and fellowships", "website_url": "https://www.ugc.gov.in",
     "categories": ["scholarship"], "source_type": "page", "permission_status": "awaiting_permission",
     "permission_note": "Not yet checked for a feed."},
    # Workshops
    {"id": "gdg_events", "name": "Google Developer Groups events", "website_url": "https://gdg.community.dev",
     "categories": ["workshop"], "source_type": "api", "permission_status": "awaiting_permission",
     "permission_note": "An events endpoint answers but is undocumented; permission needed."},
    {"id": "ieee_vtools", "name": "IEEE vTools events", "website_url": "https://events.vtools.ieee.org",
     "categories": ["workshop", "conference"], "source_type": "rss", "permission_status": "unavailable",
     "permission_note": "No feed at the tested address (404)."},
    # Conferences
    {"id": "wikicfp", "name": "WikiCFP calls for papers", "website_url": "https://www.wikicfp.com",
     "categories": ["conference"], "source_type": "rss", "permission_status": "unavailable",
     "permission_note": "Did not respond (connection timeout) when tested."},
    {"id": "acm_conferences", "name": "ACM conferences", "website_url": "https://www.acm.org/conferences",
     "categories": ["conference"], "source_type": "page", "permission_status": "awaiting_permission",
     "permission_note": "Not yet checked for a feed."},
]
