# unwa's BS-Roformer HyperACE v2 (vocals) as a Core ML drop-in for Sing's voice model contract:
# `spectrum` [1, 2050, 201, 2] (2 * bin + channel, frame, re/im; two seconds, n_fft 2048, hop 441) in,
# `vocals_spectrum` of the same shape out (the masked spectrum), as harness/sing/export_light.py does.
import sys, os, shutil, subprocess, hashlib, time, json, math
import numpy as np, torch, yaml, coremltools as ct
import torch.nn.functional as F
sys.path.insert(0, os.environ.get("MSST", "msst"))
from models.bs_roformer import bs_roformer_hyperace as B
from einops import rearrange

T, BINS = 201, 1025
cfg = yaml.load(open("cfg.yaml"), Loader=yaml.FullLoader)
mk = dict(cfg["model"])
for k in ("multi_stft_resolution_loss_weight", "multi_stft_resolutions_window_sizes", "multi_stft_hop_size", "multi_stft_normalized"):
    mk.pop(k, None)
mk["flash_attn"] = False
mk["use_torch_checkpoint"] = False
model = B.BSRoformer(**mk)
sd = torch.load("model.ckpt", map_location="cpu")
sd = sd.get("state_dict", sd) if isinstance(sd, dict) else sd
res = model.load_state_dict(sd, strict=False)
print("missing:", res.missing_keys[:10], len(res.missing_keys))
print("unexpected:", res.unexpected_keys[:10], len(res.unexpected_keys))
assert not res.missing_keys and not res.unexpected_keys, "the checkpoint does not match the code"
model.eval()
print("parameters:", sum(p.numel() for p in model.parameters()))


class Sep(torch.nn.Module):
    def __init__(self, m):
        super().__init__()
        self.m = m

    def forward(self, spectrum, safe):
        m = self.m
        if safe:
            B.RMSNorm.forward = safe_forward
        else:
            B.RMSNorm.forward = original_forward
        x = spectrum.permute(0, 2, 1, 3).reshape(1, T, 4 * BINS)
        x = m.band_split(x)
        for tt, ft in m.layers:
            x = rearrange(x, "b t f d -> b f t d")
            x, ps = B.pack([x], "* t d"); x = tt(x); x, = B.unpack(x, ps, "* t d")
            x = rearrange(x, "b f t d -> b t f d")
            x, ps = B.pack([x], "* f d"); x = ft(x); x, = B.unpack(x, ps, "* f d")
        x = m.final_norm(x)
        mask = m.mask_estimators[0](x)
        mask = mask.reshape(1, T, 2 * BINS, 2).permute(0, 2, 1, 3)
        sr, si, mr, mi = spectrum[..., 0], spectrum[..., 1], mask[..., 0], mask[..., 1]
        return torch.stack([sr * mr - si * mi, sr * mi + si * mr], dim=-1)


original_forward = B.RMSNorm.forward


def safe_forward(self, x):
    # F.normalize on the raw spectrum (|X| up to ~1000) overflows in half precision: divide by the row's largest value
    # first (the norm is scale free).
    m = x.abs().amax(dim=-1, keepdim=True).clamp(min=1e-6)
    return F.normalize(x / m, dim=-1) * self.scale * self.gamma


class Fixed(torch.nn.Module):
    def __init__(self, m, safe):
        super().__init__()
        self.s, self.safe = Sep(m), safe

    def forward(self, spectrum):
        return self.s(spectrum, self.safe)


def spectrum_of(audio):
    s = torch.stft(audio, 2048, 441, 2048, window=torch.hann_window(2048), center=True, return_complex=True)
    return torch.view_as_real(s).permute(1, 0, 2, 3).reshape(1, 2 * BINS, T, 2).contiguous()


rng = np.random.default_rng(0)
n = 88200
t = torch.arange(n) / 44100.0
chords = sum(0.15 * torch.sin(2 * math.pi * f * t) for f in (110, 220, 277.2, 329.6))
voice = 0.3 * torch.sin(2 * math.pi * 440 * t + 3 * torch.sin(2 * math.pi * 5 * t)) * (torch.sin(2 * math.pi * 0.7 * t) > 0)
audio = torch.stack([chords + voice, chords + 0.8 * voice]) + torch.from_numpy((rng.standard_normal((2, n)) * 0.02).astype(np.float32))
spec = spectrum_of(audio.float())
print("spectrum shape", tuple(spec.shape), "max abs", float(spec.abs().max()))

def snr(a, b):
    return 10 * math.log10(float(a.pow(2).sum()) / max(float((a - b).pow(2).sum()), 1e-30))

with torch.no_grad():
    ref = Fixed(model, False)(spec)
    safe = Fixed(model, True)(spec)
print("safe norm vs original (float32): %.1f dB" % snr(ref, safe), "output energy ratio", float(ref.pow(2).sum() / spec.pow(2).sum()))
assert torch.isfinite(ref).all()

wrap = Fixed(model, True).eval()
traced = torch.jit.trace(wrap, spec, strict=False)
ml = ct.convert(traced, inputs=[ct.TensorType(name="spectrum", shape=(1, 2 * BINS, T, 2), dtype=np.float32)],
                outputs=[ct.TensorType(name="vocals_spectrum", dtype=np.float16)], convert_to="mlprogram",
                compute_precision=ct.precision.FLOAT16, minimum_deployment_target=ct.target.iOS18)
ml.short_description = "BS-Roformer HyperACE v2 vocals (unwa), exported by Vitrine for Sing's test branch"
shutil.rmtree("separator-light.mlpackage", ignore_errors=True)
ml.save("separator-light.mlpackage")
subprocess.run(["xcrun", "coremlcompiler", "compile", "separator-light.mlpackage", "."], check=True)

for units in (ct.ComputeUnit.CPU_ONLY,):
    m2 = ct.models.MLModel("separator-light.mlpackage", compute_units=units)
    m2.predict({"spectrum": spec.numpy()})
    t0 = time.time()
    out = m2.predict({"spectrum": spec.numpy()})["vocals_spectrum"].astype(np.float32)
    print(str(units), "predict s", time.time() - t0)
    got = torch.from_numpy(out)
    print("Core ML float16 vs PyTorch float32: %.1f dB, finite %s" % (snr(ref, got), bool(torch.isfinite(got).all())))

files = []
base = "separator-light.mlmodelc"
for root, _, names in os.walk(base):
    for f in names:
        p = os.path.join(root, f)
        rel = os.path.relpath(p, base)
        files.append((rel, os.path.getsize(p), hashlib.sha256(open(p, "rb").read()).hexdigest()))
files.sort()
os.makedirs("assets", exist_ok=True)
for rel, size, sha in files:
    print("FILE", rel, size, sha)
    shutil.copy(os.path.join(base, rel), os.path.join("assets", rel.replace("/", "__")))
json.dump(files, open("assets/files.json", "w"))
