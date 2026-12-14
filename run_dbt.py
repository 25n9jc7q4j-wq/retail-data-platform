"""Run dbt with the settings from .env loaded.

dbt reads the warehouse login from environment variables (see
dbt_project/profiles.yml). This wrapper loads .env first so it works the
same on Windows, Mac and Linux.

Examples
    python run_dbt.py debug
    python run_dbt.py seed
    python run_dbt.py run
    python run_dbt.py test
    python run_dbt.py build              # seed + run + test in one go
    python run_dbt.py docs generate
    python run_dbt.py docs serve
"""
import os
import shutil
import subprocess
import sys
from pathlib import Path

from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent
load_dotenv(ROOT / ".env")

dbt = shutil.which("dbt")
if dbt is None:
    sys.exit("dbt not found. Activate your virtual environment and run: pip install -r requirements.txt")

project = ROOT / "dbt_project"
cmd = [dbt, *sys.argv[1:], "--project-dir", str(project), "--profiles-dir", str(project)]
sys.exit(subprocess.call(cmd, env=os.environ.copy()))
