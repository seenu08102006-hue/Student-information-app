"""Domains, categories and the keyword tables that drive classification.

Deliberately rule based. A keyword model classifies an announcement in well
under a millisecond on a free tier server, where calling a language model for
every item would be the single largest cost in the system. The notification
path stays here; richer AI summaries can run later, off the hot path.
"""
from __future__ import annotations

# --- categories ------------------------------------------------------------

CATEGORIES: dict[str, str] = {
    "hackathon": "Hackathons",
    "quiz": "Quizzes",
    "contest": "Coding contests",
    "internship": "Internships",
    "scholarship": "Scholarships",
    "research": "Research papers",
    "workshop": "Workshops",
    "conference": "Conferences",
    "news": "Tech news",
}

CATEGORY_KEYWORDS: dict[str, tuple[str, ...]] = {
    "hackathon": (
        "hackathon", "hack ", "hacks", "datathon", "buildathon", "ideathon",
        "makeathon", "code sprint", "game jam", "devjam",
    ),
    "quiz": ("quiz", "aptitude test", "trivia", "mcq", "olympiad"),
    "contest": (
        "contest", "round #", "codeforces round", "programming competition",
        "coding challenge", "competitive programming", "div. 1", "div. 2",
        "starters", "cook-off", "long challenge", "leetcode",
    ),
    "internship": ("internship", "intern ", "trainee", "apprentice", "summer programme"),
    "scholarship": (
        "scholarship", "fellowship", "grant", "stipend", "bursary", "financial aid",
    ),
    "research": (
        "arxiv", "we propose", "we present", "this paper", "preprint",
        "state-of-the-art", "benchmark", "we introduce", "abstract:",
    ),
    "workshop": ("workshop", "bootcamp", "masterclass", "training programme", "tutorial"),
    "conference": ("conference", "symposium", "summit", "webinar", "seminar", "meetup"),
}

# --- domains ---------------------------------------------------------------

DOMAINS: dict[str, str] = {
    "ai": "Artificial Intelligence",
    "data_science": "Data Science",
    "cse": "Computer Science",
    "web": "Web Development",
    "mobile": "Mobile Development",
    "cybersecurity": "Cybersecurity",
    "cloud": "Cloud & DevOps",
    "blockchain": "Blockchain",
    "ece": "Electronics & Communication",
    "eee": "Electrical Engineering",
    "mechanical": "Mechanical Engineering",
    "civil": "Civil Engineering",
    "robotics": "Robotics & IoT",
    "aerospace": "Aerospace & Space",
    "biotech": "Biotechnology",
    "medical": "Medical & Healthcare",
    "commerce": "Commerce & Finance",
    "management": "Business & Management",
    "design": "Design & UI/UX",
    "law": "Law",
    "general": "General / Open to all",
}

DOMAIN_KEYWORDS: dict[str, tuple[str, ...]] = {
    "ai": (
        "artificial intelligence", " ai ", "ai/ml", "machine learning", "deep learning",
        "neural network", "llm", "large language model", "generative", "nlp",
        "natural language", "computer vision", "transformer", "reinforcement learning",
        "diffusion model", "gpt", "agentic",
    ),
    "data_science": (
        "data science", "data analytics", "big data", "data visualization",
        "statistics", "kaggle", "data mining", "predictive model", "dataset",
        "business intelligence", "power bi", "tableau",
    ),
    "cse": (
        "computer science", "software", "programming", "algorithm", "data structure",
        "open source", "coding", "developer", "compiler", "operating system",
        "distributed system", "database",
    ),
    "web": (
        "web development", "frontend", "front-end", "backend", "back-end", "full stack",
        "fullstack", "react", "angular", "vue", "node.js", "django", "javascript",
        "typescript", "html", "css", "web app",
    ),
    "mobile": (
        "android", "ios", "mobile app", "flutter", "react native", "kotlin", "swift",
        "mobile development", "app development",
    ),
    "cybersecurity": (
        "cybersecurity", "cyber security", "ctf", "capture the flag", "penetration test",
        "ethical hacking", "infosec", "vulnerability", "cryptography", "malware",
        "security research", "bug bounty",
    ),
    "cloud": (
        "cloud computing", "devops", "kubernetes", "docker", "aws", "azure",
        "google cloud", "serverless", "microservices", "ci/cd", "infrastructure",
        "site reliability",
    ),
    "blockchain": (
        "blockchain", "web3", "smart contract", "ethereum", "solidity",
        "cryptocurrency", "defi", "nft", "distributed ledger",
    ),
    "ece": (
        "electronics", "communication engineering", "vlsi", "embedded system",
        "signal processing", "semiconductor", "circuit design", "fpga",
        "antenna", "wireless communication", "chip design",
    ),
    "eee": (
        "electrical engineering", "power system", "power electronics", "smart grid",
        "renewable energy", "solar energy", "electric vehicle", "motor control",
        "energy storage",
    ),
    "mechanical": (
        "mechanical engineering", "thermodynamics", "cad ", "solidworks", "ansys",
        "manufacturing", "automobile", "automotive", "fluid mechanics", "3d printing",
        "additive manufacturing", "machine design",
    ),
    "civil": (
        # Note: plain "architecture" is deliberately absent. In computing text
        # it matches "transformer architecture" and drags AI papers in here.
        "civil engineering", "structural engineering", "construction",
        "building design", "surveying", "geotechnical", "urban planning",
        "smart city", "bridge design", "architectural design",
    ),
    "robotics": (
        "robotics", "iot", "internet of things", "drone", "uav", "automation",
        "mechatronics", "arduino", "raspberry pi", "sensor network", "autonomous vehicle",
    ),
    "aerospace": (
        # "space " alone is a trap: "latent space", "search space", "disk space".
        "aerospace", "outer space", "space mission", "space station",
        "spacecraft", "space agency", "satellite", "isro", "nasa", "rocket",
        "astronomy", "aeronautics", "orbital", "cubesat", "propulsion",
    ),
    "biotech": (
        "biotechnology", "bioinformatics", "genomics", "molecular biology",
        "biomedical", "life sciences", "biochemistry", "genetics", "crispr",
    ),
    "medical": (
        "medical", "healthcare", "clinical", "nursing", "pharmacy", "mbbs", "neet",
        "public health", "diagnosis", "patient care", "hospital", "epidemiology",
    ),
    "commerce": (
        "commerce", "finance", "accounting", "fintech", "banking", "investment",
        "stock market", "economics", "taxation", "audit", "chartered accountant",
    ),
    "management": (
        "management", "business plan", "entrepreneurship", "startup", "b-plan",
        "case study competition", "marketing", "human resource", "mba", "consulting",
        "product management",
    ),
    "design": (
        "ui/ux", "ux design", "user experience", "graphic design", "product design",
        "figma", "interaction design", "visual design", "animation", "game design",
    ),
    "law": (
        # "law " would match "law of thermodynamics" in a physics abstract.
        "legal", "moot court", "judiciary", "constitution",
        "intellectual property", "litigation", "jurisprudence", "law school",
        "law student", "llb",
    ),
}

# Every keyword above is matched as a substring against text that has been
# padded with spaces, so a token written with a leading or trailing space
# (" ai ", "cad ", "intern ") only matches on a word boundary. That is why
# "cad " does not fire on "cadence" and " ai " does not fire on "chair".
