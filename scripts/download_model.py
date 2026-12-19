"""Download NeoQuasar/Kronos-mini and Kronos-Tokenizer-2k into weights/ for offline use."""

from __future__ import annotations

import argparse
from pathlib import Path

from huggingface_hub import snapshot_download

PROJECT_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_WEIGHTS_DIR = PROJECT_ROOT / "weights"

DEFAULT_MODEL_ID = "NeoQuasar/Kronos-mini"
DEFAULT_TOKENIZER_ID = "NeoQuasar/Kronos-Tokenizer-2k"


def download_repo(repo_id: str, local_dir: Path) -> Path:
    """Download a Hugging Face repository snapshot to a local directory."""
    local_dir.mkdir(parents=True, exist_ok=True)
    print(f"[download_model] Downloading {repo_id} -> {local_dir}")
    snapshot_download(
        repo_id=repo_id,
        local_dir=str(local_dir),
        local_dir_use_symlinks=False,
    )
    print(f"[download_model] Done: {repo_id}")
    return local_dir


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Cache Kronos-mini and Kronos-Tokenizer-2k weights locally."
    )
    parser.add_argument(
        "--weights-dir",
        type=Path,
        default=DEFAULT_WEIGHTS_DIR,
        help="Target directory to store downloaded model weights (default: ./weights).",
    )
    parser.add_argument(
        "--model-id",
        type=str,
        default=DEFAULT_MODEL_ID,
        help=f"Hugging Face model repository ID (default: {DEFAULT_MODEL_ID}).",
    )
    parser.add_argument(
        "--tokenizer-id",
        type=str,
        default=DEFAULT_TOKENIZER_ID,
        help=f"Hugging Face tokenizer repository ID (default: {DEFAULT_TOKENIZER_ID}).",
    )
    args = parser.parse_args()

    model_dir = args.weights_dir / "Kronos-mini"
    tokenizer_dir = args.weights_dir / "Kronos-Tokenizer-2k"

    download_repo(args.tokenizer_id, tokenizer_dir)
    download_repo(args.model_id, model_dir)
    print(f"[download_model] All weights are cached offline under {args.weights_dir}")


if __name__ == "__main__":
    main()
