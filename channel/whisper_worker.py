"""Local speech recognition for RayBan Claude. One JSON request per line on stdin, one JSON answer per line on stdout.
Audio never leaves this PC and is never written to disk. Started by lib/hear.ts with `python -I`."""
import base64, json, os, sys

os.environ["HF_HUB_OFFLINE"] = "1"  # only models that are already here – never download anything
out = sys.stdout
sys.stdout = sys.stderr  # libraries must not disturb the protocol
sys.stdin.reconfigure(encoding="utf-8")
out.reconfigure(encoding="utf-8")


def add_cuda_dlls():
    """CUDA libraries that pip packages (torch, nvidia-*) bring along."""
    base = os.path.join(sys.prefix, "Lib", "site-packages")
    for sub in ("torch/lib", "nvidia/cublas/bin", "nvidia/cudnn/bin", "ctranslate2"):
        path = os.path.join(base, *sub.split("/"))
        if os.path.isdir(path):
            os.add_dll_directory(path)
            os.environ["PATH"] = path + os.pathsep + os.environ["PATH"]


def send(data):
    out.write(json.dumps(data, ensure_ascii=False) + "\n")
    out.flush()


if os.name == "nt":
    add_cuda_dlls()
import numpy as np
from faster_whisper import WhisperModel


def load():
    for name, device, kind in (("large-v3", "cuda", "int8_float16"), ("medium", "cuda", "int8_float16"), ("medium", "cpu", "int8")):
        try:
            model = WhisperModel(name, device=device, compute_type=kind)
            list(model.transcribe(np.zeros(16000, dtype=np.float32), language="ru")[0])  # fails here if CUDA is unusable
            return model, f"{name}/{device}"
        except Exception as error:
            print(f"{name}/{device}: {error}", file=sys.stderr)
    raise SystemExit("no model")


model, label = load()
send({"ready": label})
for line in sys.stdin:
    request = json.loads(line)
    try:
        audio = np.frombuffer(base64.b64decode(request["pcm"]), dtype=np.int16).astype(np.float32) / 32768
        segments, info = model.transcribe(audio, language=request.get("lang") or None, beam_size=1, vad_filter=True,
                                          condition_on_previous_text=False)
        text = " ".join(s.text.strip() for s in segments if s.no_speech_prob < 0.6 and s.avg_logprob > -1.1)
        send({"id": request["id"], "text": text, "lang": info.language, "sure": round(info.language_probability, 2)})
    except Exception as error:
        send({"id": request["id"], "error": str(error)})
