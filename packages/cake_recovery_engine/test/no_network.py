"""Run the same import constraints against the compatibility adapter."""
from pathlib import Path
import runpy

runpy.run_path(str(Path(__file__).resolve().parents[2] / "threshold_recovery/test/no_network.py"))
