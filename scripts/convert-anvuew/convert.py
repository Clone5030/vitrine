import sys, os, zipfile, hashlib, time
import numpy as np, torch, yaml, coremltools as ct
sys.path.insert(0, os.environ.get("MSST", "msst"))
from models.bs_roformer import bs_roformer as B
from einops import rearrange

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
gated = not any("to_gates" in k for k in res.missing_keys)
if not gated:
    print("checkpoint has no gates: attention runs ungated")
    def fwd(self, x):
        x = self.norm(x)
        q, k, v = rearrange(self.to_qkv(x), 'b n (qkv h d) -> qkv b h n d', qkv=3, h=self.heads)
        if self.rotary_embed is not None:
            q = self.rotary_embed.rotate_queries_or_keys(q)
            k = self.rotary_embed.rotate_queries_or_keys(k)
        out = self.attend(q, k, v)
        out = rearrange(out, 'b h n d -> b n (h d)')
        return self.to_out(out)
    B.Attention.forward = fwd
    assert not [k for k in res.missing_keys if "to_gates" not in k], "other keys are missing"
else:
    assert not res.missing_keys, "keys are missing"
model.eval()

class Wrap(torch.nn.Module):
    # spec [1,4,1025,T]: left re, left im, right re, right im; out is the masked stem, same layout
    def __init__(self, m):
        super().__init__(); self.m = m
    def forward(self, spec):
        m = self.m
        b, _, F, T = spec.shape
        l = torch.stack([spec[:, 0], spec[:, 1]], dim=-1)   # b f t c
        r = torch.stack([spec[:, 2], spec[:, 3]], dim=-1)
        st = torch.stack([l, r], dim=2).reshape(b, F * 2, T, 2)   # (f s)
        x = rearrange(st, 'b f t c -> b t (f c)')
        x = m.band_split(x)
        for blk in m.layers:
            tt, ft = blk
            x = rearrange(x, 'b t f d -> b f t d')
            x, ps = B.pack([x], '* t d'); x = tt(x); x, = B.unpack(x, ps, '* t d')
            x = rearrange(x, 'b f t d -> b t f d')
            x, ps = B.pack([x], '* f d'); x = ft(x); x, = B.unpack(x, ps, '* f d')
        x = m.final_norm(x)
        mask = m.mask_estimators[0](x)
        mask = rearrange(mask, 'b t (f c) -> b f t c', c=2)
        a, bb = st[..., 0], st[..., 1]
        mr, mi = mask[..., 0], mask[..., 1]
        re = a * mr - bb * mi
        im = a * mi + bb * mr
        out = torch.stack([re, im], dim=-1).reshape(b, F, 2, T, 2)   # b f s t c
        out = out.permute(0, 2, 4, 1, 3).reshape(b, 4, F, T)         # b (s c) f t
        keep = torch.ones(1, 1, F, 1, dtype=out.dtype)
        keep[:, :, 0] = 0.0                                          # the model's zero_dc
        return out * keep

wrap = Wrap(model).eval()
T = 256
rng = np.random.default_rng(0)
audio = torch.from_numpy((rng.standard_normal((2, 512 * T)) * 0.05).astype(np.float32))
t = torch.arange(audio.shape[1]) / 44100.0
audio = audio + 0.2 * torch.sin(2 * np.pi * 440 * t) + 0.1 * torch.sin(2 * np.pi * 1320 * t)
win = torch.hann_window(2048)
S = torch.stft(audio, 2048, 512, 2048, window=win, return_complex=True)[:, :, :T]   # s f t
spec = torch.stack([S[0].real, S[0].imag, S[1].real, S[1].imag])[None].float()
with torch.no_grad():
    ref = wrap(spec)
    # the original forward on the same audio, for the whole mask path
    full = model(audio[None, :, :512 * (T - 1)])
print("stem energy ratio", float(ref.pow(2).sum() / spec.pow(2).sum()), "full out rms", float(full.pow(2).mean().sqrt()))
traced = torch.jit.trace(wrap, spec, strict=False)
ml = ct.convert(traced, inputs=[ct.TensorType(name="spec", shape=(1, 4, 1025, T))],
                outputs=[ct.TensorType(name="vocals")], convert_to="mlprogram",
                compute_precision=ct.precision.FLOAT16, minimum_deployment_target=ct.target.iOS16)
ml.save("anvuew.mlpackage")
m2 = ct.models.MLModel("anvuew.mlpackage", compute_units=ct.ComputeUnit.CPU_ONLY)
t0 = time.time()
out = m2.predict({"spec": spec.numpy()})["vocals"]
print("predict s", time.time() - t0)
d = np.abs(out - ref.numpy())
print("max abs diff", d.max(), "ref max", np.abs(ref.numpy()).max(), "rel l2", np.linalg.norm(out - ref.numpy()) / (np.linalg.norm(ref.numpy()) + 1e-9))
spec_in = m2.get_spec()
print("inputs", [(i.name) for i in spec_in.description.input], "outputs", [(o.name) for o in spec_in.description.output])
with zipfile.ZipFile("anvuew.mlpackage.zip", "w", zipfile.ZIP_DEFLATED) as z:
    for root, _, files in os.walk("anvuew.mlpackage"):
        for f in files:
            p = os.path.join(root, f); z.write(p, os.path.relpath(p, "anvuew.mlpackage"))
print("zip sha256", hashlib.sha256(open("anvuew.mlpackage.zip", "rb").read()).hexdigest(), os.path.getsize("anvuew.mlpackage.zip"))
