# (Window: WIN seconds, 2 by default; the app reads it from the model's input shape.)
# anvuew's BS-RoFormer karaoke rewritten for the Neural Engine, the convert-hyperace-ane recipe:
# spectrum [1, 2050, T, 2] in ((f s) channels = 2*bin+channel, re/im last, hop 441 = the app's contract,
# resampled to the model's native hop 512 inside the model), stems_spectrum [1, 4100, T, 2] out
# (stem 0 = the lead vocals mask times the mix, stem 1 = mix minus lead = the karaoke backing).
# Every Linear a 1x1 convolution, attention one head at a time, each norm divides by the row's
# largest value first (fp16). Rotary pairs un-interleaved by permuting the q/k weight rows.
# Differences from the becruily mel-band script: BS bands do NOT overlap (contiguous tiling, no
# 1/num_bands_per_freq average), transformers have no per-block output norm (one final_norm after
# all blocks), the mask MLPs are two Linears deep with a GLU, and the model emits ONE stem (Vocals =
# lead) so the backing is the complex residual. Only the dc-zero rule is folded into the last mask
# Linear's rows, like HyperACE.
import sys, os, copy, shutil, subprocess, hashlib, time, json, math, collections
import numpy as np, torch, yaml, coremltools as ct
import torch.nn as nn
import torch.nn.functional as F
sys.path.insert(0, os.environ.get("MSST", "msst"))
from models.bs_roformer import bs_roformer as B
from einops import rearrange

WIN = float(os.environ.get("WIN", "2"))   # seconds of sound per window; the app reads the length off the model's input
NSAMP = int(round(WIN * 44100))
T, BINS, HEADS, DH, DIM = NSAMP // 441 + 1, 1025, 8, 64, 256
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
assert not res.missing_keys and not res.unexpected_keys, "the checkpoint does not match the code"
model.eval()

STEMS = len(model.mask_estimators)                       # 1: "Vocals" = the lead; the backing is the residual
NB = len(model.band_split.dim_inputs)                    # 62 BS bands, non-overlapping
SIZES = list(model.band_split.dim_inputs)                # per-band (f s c) widths
BOFFS, soff = [], 0
for n in SIZES:
    BOFFS.append(soff)
    soff += n
assert soff == 4 * BINS, "BS bands tile the spectrum exactly"
assert model.zero_dc, "this export folds the dc zero into the mask"


def snr(a, b):
    return 10 * math.log10(float(a.pow(2).sum()) / max(float((a - b).pow(2).sum()), 1e-30))


def dc_scale():
    """(4100,) folded into the last mask Linear: 1 everywhere, 0 for the dc bin's two channels."""
    s = torch.ones(4100)
    s[0:4] = 0.0
    return s


SCALE = dc_scale()


# ---------------------------------------------------------------- the published path, float32 (reference)
def reference(spectrum):
    m = model
    x = spectrum.permute(0, 2, 1, 3).reshape(1, T, 4 * BINS)   # (1, T, (f s c))
    h = m.band_split(x)                                        # (1, T, 62, 256)
    for tt, ft in m.layers:
        h = rearrange(h, "b t f d -> b f t d")
        h, ps = B.pack([h], "* t d"); h = tt(h); h, = B.unpack(h, ps, "* t d")
        h = rearrange(h, "b f t d -> b t f d")
        h, ps = B.pack([h], "* f d"); h = ft(h); h, = B.unpack(h, ps, "* f d")
    h = m.final_norm(h)
    out = []
    for stem in range(STEMS):
        z = m.mask_estimators[stem](h)                         # (1, T, 4100), MLP + GLU per band
        acc = (z * SCALE).reshape(1, T, 2 * BINS, 2).permute(0, 2, 1, 3)  # (1, 2050, T, 2) complex mask
        sr, si, mr, mi = spectrum[..., 0], spectrum[..., 1], acc[..., 0], acc[..., 1]
        out.append(torch.stack([sr * mr - si * mi, sr * mi + si * mr], dim=-1))
    out.append(spectrum - out[0])                              # stem 1: karaoke backing = mix - lead
    return torch.cat(out, dim=1)                               # (1, 4100, T, 2)


# ---------------------------------------------------------------- the rewrite
class PW(nn.Module):
    """A Linear as a 1x1 convolution on (1, in, rows, columns); `rows` reorders/scales the output channels."""

    def __init__(self, lin, rows=None, scale=None):
        super().__init__()
        w = lin.weight.detach().clone()
        b = lin.bias.detach().clone() if lin.bias is not None else None
        if rows is not None:
            w = w[rows]
            b = b[rows] if b is not None else None
        if scale is not None:
            w = w * scale[:, None]
            b = b * scale if b is not None else None
        self.conv = nn.Conv2d(w.shape[1], w.shape[0], 1, bias=b is not None)
        self.conv.weight.data = w[:, :, None, None].contiguous()
        if b is not None:
            self.conv.bias.data = b.contiguous()

    def forward(self, x):
        return self.conv(x)


def safe_norm(x, gamma, scale):
    """RMSNorm over the channels (dim 1): x / max|x| first, so the squares cannot overflow in float16."""
    m = x.abs().amax(dim=1, keepdim=True).clamp_min(1e-6)
    y = x / m
    n = y.pow(2).sum(dim=1, keepdim=True).sqrt().clamp_min(1e-6)
    return y / n * (scale * gamma)


def rotary_tables(rot, n):
    """cos, sin per position and rotary pair, read off the library's own rotation of a vector of ones."""
    o = rot.rotate_queries_or_keys(torch.ones(1, 1, n, DH))[0, 0]
    even, odd = o[:, 0::2], o[:, 1::2]
    cos, sin = (even + odd) / 2, (odd - even) / 2
    return torch.cat([cos, cos], dim=-1), torch.cat([sin, sin], dim=-1)   # (n, 64) in the un-interleaved order


PERM = torch.cat([torch.arange(0, DH, 2), torch.arange(1, DH, 2)])


class Block(nn.Module):
    """One Transformer (attention + feed forward, depth 1) of the time (axis 'T') or frequency (axis 'F') kind.
    BS-RoFormer transformers end in a plain residual (norm_output=False); the one final_norm lives in Ane."""

    def __init__(self, tr, axis, n, cos, sin):
        super().__init__()
        attn, ff = tr.layers[0]
        self.axis = axis
        rows = torch.arange(3 * HEADS * DH)
        scale = torch.ones(3 * HEADS * DH)
        for h in range(HEADS):
            for part in (0, 1):                       # q and k: un-interleave the rotary pairs
                rows[part * HEADS * DH + h * DH: part * HEADS * DH + (h + 1) * DH] = part * HEADS * DH + h * DH + PERM
        scale[:HEADS * DH] = DH ** -0.5               # q carries the attention scale
        self.qkv = PW(attn.to_qkv, rows, scale)
        self.gate = PW(attn.to_gates)
        self.out = PW(attn.to_out[0])
        self.ff1, self.ff2 = PW(ff.net[1]), PW(ff.net[4])
        self.register_buffer("g1", attn.norm.gamma.detach().reshape(1, -1, 1, 1).clone())
        self.register_buffer("g2", ff.net[0].gamma.detach().reshape(1, -1, 1, 1).clone())
        shape = (1, DH, 1, n) if axis == "T" else (1, DH, n, 1)
        self.register_buffer("cos", cos.t().reshape(shape).contiguous())
        self.register_buffer("sin", sin.t().reshape(shape).contiguous())

    def rotate(self, q):
        half = torch.cat([-q[:, DH // 2:], q[:, :DH // 2]], dim=1)
        return q * self.cos + half * self.sin

    def forward(self, x):
        xn = safe_norm(x, self.g1, DIM ** 0.5)
        qkv = self.qkv(xn)
        gates = self.gate(xn).sigmoid()
        outs = []
        for h in range(HEADS):
            q = self.rotate(qkv[:, h * DH:(h + 1) * DH])
            k = self.rotate(qkv[:, (HEADS + h) * DH:(HEADS + h + 1) * DH])
            v = qkv[:, (2 * HEADS + h) * DH:(2 * HEADS + h + 1) * DH]
            if self.axis == "T":      # tokens are the columns, one sequence per row (band)
                s = torch.matmul(q.permute(0, 2, 3, 1), k.permute(0, 2, 1, 3))      # (1, F, T, T)
                o = torch.matmul(s.softmax(dim=-1), v.permute(0, 2, 3, 1)).permute(0, 3, 1, 2)
            else:                     # tokens are the rows, one sequence per column (frame)
                s = torch.matmul(q.permute(0, 3, 2, 1), k.permute(0, 3, 1, 2))      # (1, T, F, F)
                o = torch.matmul(s.softmax(dim=-1), v.permute(0, 3, 2, 1)).permute(0, 3, 2, 1)
            outs.append(o * gates[:, h:h + 1])
        x = x + self.out(torch.cat(outs, dim=1))
        return x + self.ff2(F.gelu(self.ff1(safe_norm(x, self.g2, DIM ** 0.5))))


class Ane(nn.Module):
    def __init__(self, m, TT=T):
        super().__init__()
        self.T = TT
        bs = m.band_split
        self.sizes = list(bs.dim_inputs)
        self.bs_conv = nn.ModuleList([PW(net[1]) for net in bs.to_features])
        for i, net in enumerate(bs.to_features):
            self.register_buffer(f"bg{i}", net[0].gamma.detach().reshape(1, -1, 1, 1).clone())
        ct_ = rotary_tables(m.layers[0][0].layers[0][0].rotary_embed, TT)
        cf_ = rotary_tables(m.layers[0][1].layers[0][0].rotary_embed, NB)
        self.blocks = nn.ModuleList()
        for tt, ft in m.layers:
            self.blocks.append(Block(tt, "T", TT, *ct_))
            self.blocks.append(Block(ft, "F", NB, *cf_))
        self.register_buffer("fg", m.final_norm.gamma.detach().reshape(1, -1, 1, 1).clone())
        est = m.mask_estimators[0]
        self.m1 = nn.ModuleList([PW(mlp[0][0]) for mlp in est.to_freqs])
        m2s = []
        for i, mlp in enumerate(est.to_freqs):
            scale = torch.ones(2 * SIZES[i])
            for j in range(SIZES[i]):                # the GLU's u half carries the dc zero
                scale[j] = SCALE[BOFFS[i] + j]
            m2s.append(PW(mlp[0][2], None, scale))
        self.m2 = nn.ModuleList(m2s)

    def mask(self, spectrum):
        T = self.T
        xs = spectrum.permute(0, 1, 3, 2).reshape(1, 4 * BINS, 1, T)   # (f s c) as channels
        parts, off = [], 0
        for i, n in enumerate(self.sizes):
            s = xs[:, off:off + n]
            off += n
            m_ = s.abs().amax(dim=1, keepdim=True).clamp_min(1e-6)
            y = s / m_
            y = y / y.pow(2).sum(dim=1, keepdim=True).sqrt().clamp_min(1e-6) * (n ** 0.5) * getattr(self, f"bg{i}")
            parts.append(self.bs_conv[i](y))
        h = torch.cat(parts, dim=2)                                    # (1, 256, 62, T)
        for blk in self.blocks:
            h = blk(h)
        h = safe_norm(h, self.fg, DIM ** 0.5)
        a = []
        for i in range(NB):
            z = self.m2[i](torch.tanh(self.m1[i](h[:, :, i:i + 1])))
            u, g = z.chunk(2, dim=1)
            a.append(u * g.sigmoid())
        a = torch.cat(a, dim=1)                                        # (1, 4100, 1, T)
        return a.reshape(1, 2 * BINS, 2, T).permute(0, 1, 3, 2)        # (1, 2050, T, 2)

    def forward(self, spectrum):
        mask = self.mask(spectrum)
        sr, si, mr, mi = spectrum[..., 0], spectrum[..., 1], mask[..., 0], mask[..., 1]
        lead = torch.stack([sr * mr - si * mi, sr * mi + si * mr], dim=-1)
        return torch.cat([lead, spectrum - lead], dim=1)               # (1, 4100, T, 2)


# ---------------------------------------------------------------- hop 441 -> hop 512 and back, inside the model
T2 = NSAMP // 512 + 1            # frames of the window at the model's own hop of 512 (173 for two seconds)


def cubic_matrix(pos, n_in):
    """(len(pos), n_in) Catmull-Rom interpolation weights for fractional input positions."""
    W = torch.zeros(len(pos), n_in)
    for r, p in enumerate(pos.tolist()):
        i = int(math.floor(p))
        f = p - i
        w = [(-0.5 * f ** 3 + f ** 2 - 0.5 * f), (1.5 * f ** 3 - 2.5 * f ** 2 + 1), (-1.5 * f ** 3 + 2 * f ** 2 + 0.5 * f), (0.5 * f ** 3 - 0.5 * f ** 2)]
        for d, wd in zip(range(-1, 3), w):
            W[r, min(max(i + d, 0), n_in - 1)] += wd
    return W


class Hop(nn.Module):
    def __init__(self, core):
        super().__init__()
        self.core = core
        omega = 2 * math.pi * torch.arange(BINS).float() / 2048
        def per_channel(a):                                    # (bins, frames) -> (1, 2050, frames) for 2*bin+channel
            return a.repeat_interleave(2, dim=0)[None].contiguous()
        m441 = torch.arange(T).float() * 441
        m512 = torch.arange(T2).float() * 512
        ph1 = omega[:, None] * m441[None]
        ph2 = omega[:, None] * m512[None]
        self.register_buffer("c1", per_channel(torch.cos(ph1)))
        self.register_buffer("s1", per_channel(torch.sin(ph1)))
        self.register_buffer("c2", per_channel(torch.cos(ph2)))
        self.register_buffer("s2", per_channel(torch.sin(ph2)))
        down = cubic_matrix(m512 / 441, T)                      # (173, 201)
        up = cubic_matrix((torch.arange(T).float() * 441 / 512).clamp(max=T2 - 1), T2)   # (201, 173)
        self.register_buffer("down", down.reshape(T2, T, 1, 1).contiguous())
        self.register_buffer("up", up.reshape(T, T2, 1, 1).contiguous())

    def forward(self, spectrum):
        xr, xi = spectrum[..., 0], spectrum[..., 1]
        yr = xr * self.c1 + xi * self.s1                       # remove the carrier exp(j w t)
        yi = xi * self.c1 - xr * self.s1
        y = torch.stack([yr, yi], dim=-1).permute(0, 2, 1, 3)  # (1, 201, 2050, 2)
        z = F.conv2d(y, self.down).permute(0, 2, 1, 3)         # (1, 2050, 173, 2)
        zr, zi = z[..., 0], z[..., 1]
        x2 = torch.stack([zr * self.c2 - zi * self.s2, zr * self.s2 + zi * self.c2], dim=-1)
        self.x512 = x2
        m = self.core.mask(x2).permute(0, 2, 1, 3)             # (1, 173, 2050, 2)
        m = F.conv2d(m, self.up).permute(0, 2, 1, 3)           # (1, 2050, 201, 2)
        sr, si, mr, mi = xr, xi, m[..., 0], m[..., 1]
        lead = torch.stack([sr * mr - si * mi, sr * mi + si * mr], dim=-1)
        return torch.cat([lead, spectrum - lead], dim=1)       # (1, 4100, T, 2)


def spectrum_of_hop(audio, hop):
    s = torch.stft(audio, 2048, hop, 2048, window=torch.hann_window(2048), center=True, return_complex=True)
    return torch.view_as_real(s).permute(1, 0, 2, 3).reshape(1, 2 * BINS, s.shape[-1], 2).contiguous()


def spectrum_of(audio):
    return spectrum_of_hop(audio, 441)


rng = np.random.default_rng(0)
n = NSAMP
t = torch.arange(n) / 44100.0
chords = sum(0.15 * torch.sin(2 * math.pi * f * t) for f in (110, 220, 277.2, 329.6))
lead_w = 0.3 * torch.sin(2 * math.pi * 440 * t + 3 * torch.sin(2 * math.pi * 5 * t)) * (torch.sin(2 * math.pi * 0.7 * t) > 0)
back_w = 0.2 * torch.sin(2 * math.pi * 554 * t + 2 * torch.sin(2 * math.pi * 3 * t)) * (torch.sin(2 * math.pi * 0.9 * t + 1.0) > 0)
audio = torch.stack([chords + lead_w + back_w, chords + 0.8 * lead_w + 0.9 * back_w]) + torch.from_numpy((rng.standard_normal((2, n)) * 0.02).astype(np.float32))
spec = spectrum_of(audio.float())

with torch.no_grad():
    t0 = time.time()
    ref = reference(spec)
    print("reference float32 s", time.time() - t0)
    ane = Ane(model).eval()
    out = ane(spec)
    exact = snr(ref, out)
    print("rewrite vs published, float32: %.1f dB" % exact)
    lead_r = float(ref[:, :2 * BINS].pow(2).mean().sqrt())
    back_r = float(ref[:, 2 * BINS:].pow(2).mean().sqrt())
    print("PROBE stem rms: lead %.4f backing %.4f (both should be well above 0)" % (lead_r, back_r))
assert exact > 60, "the rewrite does not match the published model"

core = Ane(model, T2).eval()
final = Hop(core).eval()
with torch.no_grad():
    sp512 = spectrum_of_hop(audio.float(), 512)
    final16 = copy.deepcopy(final).half()
    o16 = final16(spec.half()).float()
    print("PROBE resampled 441->512 spectrogram vs a true hop-512 one (synthetic): %.1f dB" % snr(sp512, final16.x512))
    print("PROBE emulated float16 vs float32 rewrite: %.1f dB, finite %s" % (snr(out[:, :2 * BINS], o16[:, :2 * BINS]), bool(torch.isfinite(o16).all())))

traced = torch.jit.trace(final, spec, strict=False)
t0 = time.time()
ml = ct.convert(traced, inputs=[ct.TensorType(name="spectrum", shape=(1, 2 * BINS, T, 2), dtype=np.float32)],
                outputs=[ct.TensorType(name="stems_spectrum", dtype=np.float16)], convert_to="mlprogram",
                compute_precision=ct.precision.FLOAT16, minimum_deployment_target=ct.target.iOS18)
print("convert s", time.time() - t0)
ml.short_description = "BS-RoFormer karaoke (anvuew), Neural Engine layout, exported by Vitrine for Sing's lead/backing stage"
shutil.rmtree("karaoke-anvuew.mlpackage", ignore_errors=True)
ml.save("karaoke-anvuew.mlpackage")
# Predict from the .mlpackage (the convert-hyperace-ane recipe loads the package, not the
# compiled bundle): validates the saved model and gives the accuracy number even if the
# coremlcompiler step below flakes.
m2 = ct.models.MLModel("karaoke-anvuew.mlpackage", compute_units=ct.ComputeUnit.CPU_ONLY)
m2.predict({"spectrum": spec.numpy()})

# coremlcompiler exited 0 on run 47053767689 but left a bundle with coremldata.bin and no
# Manifest.json. Retry once with a clean bundle; fail loudly if it still has no manifest.
for _attempt in range(2):
    shutil.rmtree("karaoke-anvuew.mlmodelc", ignore_errors=True)
    subprocess.run(["xcrun", "coremlcompiler", "compile", "karaoke-anvuew.mlpackage", "."], check=True)
    if os.path.exists("karaoke-anvuew.mlmodelc/Manifest.json"):
        break
    print("COMPILE attempt %d: no Manifest.json; bundle contents: %s"
          % (_attempt, sorted(os.listdir("karaoke-anvuew.mlmodelc")) if os.path.isdir("karaoke-anvuew.mlmodelc") else "MISSING"), flush=True)
assert os.path.exists("karaoke-anvuew.mlmodelc/Manifest.json"), "coremlcompiler produced no Manifest.json after 2 attempts"
t0 = time.time()
got = torch.from_numpy(m2.predict({"spectrum": spec.numpy()})["stems_spectrum"].astype(np.float32))
print("CPU predict s", time.time() - t0)
print("Core ML float16 vs PyTorch float32 (published): %.1f dB, finite %s" % (snr(ref, got), bool(torch.isfinite(got).all())))

# ---------------------------------------------------------------- where each operation would run
try:
    from coremltools.models.compute_plan import MLComputePlan
    plan = MLComputePlan.load_from_path(path="karaoke-anvuew.mlmodelc", compute_units=ct.ComputeUnit.ALL)
    ops = plan.model_structure.program.functions["main"].block.operations
    kinds = collections.defaultdict(lambda: [0, 0.0])
    off_ane = collections.defaultdict(lambda: [0, 0.0])
    total = 0.0
    names = {}
    for op in ops:
        usage = plan.get_compute_device_usage_for_mlprogram_operation(op)
        cost = plan.get_estimated_cost_for_mlprogram_operation(op)
        w = cost.weight if cost is not None else 0.0
        if usage is None:
            continue
        dev = type(usage.preferred_compute_device).__name__.replace("ComputeDevice", "").replace("ML", "")
        sup = [type(d).__name__.replace("ComputeDevice", "").replace("ML", "") for d in usage.supported_compute_devices]
        total += w
        kinds[(op.operator_name, dev)][0] += 1
        kinds[(op.operator_name, dev)][1] += w
        if "NeuralEngine" not in sup:
            off_ane[op.operator_name][0] += 1
            off_ane[op.operator_name][1] += w
            names.setdefault(op.operator_name, op.outputs[0].name if op.outputs else "")
    print("PLAN ops", len(ops), "total weight", total)
    for (name, dev), (c, w) in sorted(kinds.items(), key=lambda kv: -kv[1][1])[:25]:
        print("PLAN %-28s %-14s count %5d weight %.3f" % (name, c, w / max(total, 1e-12)))
    for name, (c, w) in sorted(off_ane.items(), key=lambda kv: -kv[1][1]):
        print("PLAN-NOT-ON-ANE %-28s count %5d weight %.3f e.g. %s" % (name, c, w / max(total, 1e-12), names[name]))
except Exception as e:
    import traceback
    traceback.print_exc()
    print("PLAN failed", repr(e))

files = []
base = "karaoke-anvuew.mlmodelc"
for root, _, names_ in os.walk(base):
    for f in names_:
        p = os.path.join(root, f)
        files.append((os.path.relpath(p, base), os.path.getsize(p), hashlib.sha256(open(p, "rb").read()).hexdigest()))
files.sort()
os.makedirs("assets", exist_ok=True)
for rel, size, sha in files:
    print("FILE", rel, size, sha)
    shutil.copy(os.path.join(base, rel), os.path.join("assets", rel.replace("/", "__")))
json.dump(files, open("assets/files.json", "w"))
# trigger
