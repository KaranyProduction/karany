"""Exports Whisper models to sherpa-onnx ONNX files with cross-attention
outputs, which sherpa-onnx needs for token timestamps.

    .venv-export/bin/python export_whisper.py base               # OpenAI base
    .venv-export/bin/python export_whisper.py vietlyrics-small   # VietLyrics

vietlyrics-small is kelvinbksoh/whisper-small-vietnamese-lyrics-transcription
(Apache-2.0), Whisper small fine-tuned on ~570 h of Vietnamese songs. Its
Hugging Face weights are renamed to OpenAI's layout, then exported with the
alignment heads of OpenAI's small, which it was fine-tuned from.

Uses sherpa-onnx's scripts/whisper/export-onnx-with-attention.py, fetched
into export/ on first run. Writes models/<name>-attn/.
"""
import importlib.util, os, pathlib, subprocess, sys

import torch
import whisper
from safetensors.torch import load_file

ROOT = pathlib.Path(__file__).parent
SCRIPTS = ROOT / "export"
SHERPA = "https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/master/scripts/whisper"


def fetch_scripts():
    SCRIPTS.mkdir(exist_ok=True)
    # export_onnx.py is a symlink to export-onnx.py in the sherpa-onnx repo.
    for name, source in [("export-onnx-with-attention.py", "export-onnx-with-attention.py"),
                         ("export_onnx.py", "export-onnx.py")]:
        target = SCRIPTS / name
        if not target.exists() or target.stat().st_size < 100:
            subprocess.run(["curl", "-sfL", "-o", str(target), f"{SHERPA}/{source}"], check=True)


def hf_to_openai(hf):
    """Renames Hugging Face Whisper weights to OpenAI whisper's names."""
    out = {}
    parts = {"self_attn.": "attn.", "encoder_attn.": "cross_attn.",
             "self_attn_layer_norm.": "attn_ln.", "encoder_attn_layer_norm.": "cross_attn_ln.",
             "final_layer_norm.": "mlp_ln.", "fc1.": "mlp.0.", "fc2.": "mlp.2.",
             "q_proj.": "query.", "k_proj.": "key.", "v_proj.": "value.", "out_proj.": "out."}
    for key, value in hf.items():
        if key == "proj_out.weight":
            continue  # tied to the token embedding
        name = key.removeprefix("model.")
        name = name.replace("encoder.embed_positions.weight", "encoder.positional_embedding")
        name = name.replace("decoder.embed_positions.weight", "decoder.positional_embedding")
        name = name.replace("decoder.embed_tokens.", "decoder.token_embedding.")
        name = name.replace("encoder.layer_norm.", "encoder.ln_post.")
        name = name.replace("decoder.layer_norm.", "decoder.ln.")
        name = name.replace(".layers.", ".blocks.")
        for old, new in parts.items():
            name = name.replace(old, new)
        out[name] = value.float()
    return out


def load(name):
    if name != "vietlyrics-small":
        return whisper.load_model(name, device="cpu")
    model = whisper.load_model("small", device="cpu")  # architecture and heads
    weights = hf_to_openai(load_file(str(ROOT / "models/vietlyrics-small/model.safetensors")))
    missing, unexpected = model.load_state_dict(weights, strict=False)
    if unexpected or [m for m in missing if "alignment_heads" not in m]:
        raise SystemExit(f"weights do not match: missing={missing} unexpected={unexpected}")
    return model


def main():
    name = sys.argv[1]
    base = "small" if name == "vietlyrics-small" else name
    fetch_scripts()
    out = ROOT / "models" / f"{name}-attn"
    out.mkdir(parents=True, exist_ok=True)
    sys.path.insert(0, str(SCRIPTS))
    spec = importlib.util.spec_from_file_location(
        "export_attn", SCRIPTS / "export-onnx-with-attention.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    model = load(name)
    module.load_model = lambda _: model
    os.chdir(out)
    sys.argv = ["export", "--model", base]
    torch.set_num_threads(4)
    from whisper.model import disable_sdpa
    with disable_sdpa():
        module.main()
    for f in out.glob(f"{base}-*"):
        if not f.name.endswith(".int8.onnx") and not f.name.endswith("tokens.txt"):
            f.unlink()  # keep only what sherpa-onnx loads on a phone
    print(sorted(p.name for p in out.iterdir()))


if __name__ == "__main__":
    main()
