# StudentPulse server

Python (FastAPI) server that collects opportunities 24/7, classifies and
de-duplicates them, and serves a personal feed to the Android app.
See the main [README](../README.md) for setup, deployment and security.

## Folders

| Folder | What is in it |
| --- | --- |
| `app/main.py` | Starts the API and the background collector |
| `app/core/` | Settings (`config.py`), database (`db.py`), passwords and tokens (`security.py`) |
| `app/collectors/` | Data sources. Add a new website here, or add an RSS feed in `sources.json` with no code |
| `app/processing/` | Keyword lists (`taxonomy.py`), classify and rank (`classifier.py`), de-duplicate and store (`ingest.py`) |
| `app/services/` | The 24/7 loop (`scheduler.py`) and Firebase push (`push.py`) |
| `app/api/` | One file per group of URLs: accounts, feed, notifications, status |
| `tests/` | `test_api.py` (needs the server running), `test_push.py` (standalone) |
| `deploy/` | `studentpulse.service` to run 24/7 on a Linux server |
| `data/` | Created when the server starts: the database and its secret key. Never shared or committed |

## Common tasks

```powershell
powershell -ExecutionPolicy Bypass -File start_server.ps1   # start (creates .venv the first time)
.venv\Scripts\python.exe tests\test_api.py                  # with the server running
.venv\Scripts\python.exe tests\test_push.py
```

Interactive API docs: http://127.0.0.1:8000/docs while the server runs.
