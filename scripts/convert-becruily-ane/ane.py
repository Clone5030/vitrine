# (Window: WIN seconds, 2 by default; the app reads it from the model's input shape.)
# becruily's Mel-Band RoFormer karaoke rewritten for the Neural Engine, the convert-hyperace-ane recipe:
# spectrum [1, 2050, T, 2] in ((f s) channels = 2*bin+channel, re/im last, hop 441 = the app's contract),
# stems_spectrum [1, 4100, T, 2] out (stem 0 "Vocals" = the lead in the first 2050 channels,
# stem 1 "Instrumental" = the karaoke backing in the next). Every Linear a 1x1 convolution, attention one
# head at a time, each norm divides by the row's largest value first (fp16). Rotary pairs un-interleaved by
# permuting the q/k weight rows. Mel-band differences from the HyperACE script: bands OVERLAP, so each band
# is still a contiguous slice but the masks scatter-add back (the 1/num_bands_per_freq average and the
# zero-dc rule are folded into the last mask Linear's rows), the mask MLPs are three Linears deep with a
# GLU, and every Transformer ends in its own output RMSNorm (norm_output=True).
import sys, os, copy, shutil, subprocess, hashlib, time, json, math, collections
import numpy as np, torch, yaml, coremltools as ct
import torch.nn as nn
import torch.nn.functional as F
sys.path.insert(0, os.environ.get("MSST", "msst"))
from models.bs_roformer import mel_band_roformer as M
from einops import rearrange

WIN = float(os.environ.get("WIN", "2"))   # seconds of sound per window; the app reads the length off the model's input
NSAMP = int(round(WIN * 44100))
T, BINS, HEADS, DH, DIM = NSAMP // 441 + 1, 1025, 8, 64, 384
cfg = yaml.load(open("cfg.yaml"), Loader=yaml.FullLoader)
mk = dict(cfg["model"])
for k in ("multi_stft_resolution_loss_weight", "multi_stft_resolutions_window_sizes", "multi_stft_hop_size", "multi_stft_normalized"):
    mk.pop(k, None)
mk["flash_attn"] = False
mk["use_torch_checkpoint"] = False
model = M.MelBandRoformer(**mk)
sd = torch.load("model.ckpt", map_location="cpu")
sd = sd.get("state_dict", sd) if isinstance(sd, dict) else sd
res = model.load_state_dict(sd, strict=False)
assert not res.missing_keys and not res.unexpected_keys, "the checkpoint does not match the code"
model.eval()

STEMS = len(model.mask_estimators)                       # 2: 0 Vocals (lead), 1 Instrumental (backing)
NB = len(model.band_split.dim_inputs)                    # 60 mel bands
SIZES = list(model.band_split.dim_inputs)                # per-band (f s c) widths
FREQS = [n // 4 for n in SIZES]                          # per-band frequency counts
assert sum(FREQS) > BINS, "mel bands must overlap"
# bands OVERLAP, so each band's slice of the 4100-wide (f s c) vector starts at its own first frequency,
# read off the model's gather indices (verified contiguous), not at a cumulative offset
FI = model.freq_indices.tolist()
BOFFS, soff = [], 0
for i, nf in enumerate(FREQS):
    count2 = 2 * nf
    start_fs = FI[soff]
    assert FI[soff:soff + count2] == list(range(start_fs, start_fs + count2)), f"band {i} is not a contiguous slice"
    assert start_fs % 2 == 0
    BOFFS.append(start_fs * 2)                           # (f s c) units: the (f s) index times 2 for re/im
    soff += count2
assert soff == len(FI)
assert all(BOFFS[i] + SIZES[i] <= 4 * BINS for i in range(NB))
DEN = model.num_bands_per_freq.float()                   # (1025,) how many bands cover each frequency


def snr(a, b):
    return 10 * math.log10(float(a.pow(2).sum()) / max(float((a - b).pow(2).sum()), 1e-30))


def per_freq_scale():
    """(4100,) folded into the last mask Linear: 1/denom per (f s c), and 0 for the dc bin's two channels."""
    s = torch.zeros(4100)
    for fs in range(2050):
        f = fs // 2
        v = 1.0 / float(DEN[f].clamp_min(1e-8))
        if f == 0:
            v = 0.0
        s[fs * 2] = v
        s[fs * 2 + 1] = v
    return s


SCALE = per_freq_scale()


# ---------------------------------------------------------------- the published path, float32 (reference)
def reference(spectrum):
    m = model
    x = spectrum.permute(0, 2, 1, 3).reshape(1, T, 4 * BINS)   # (1, T, (f s c))
    parts = [m.band_split.to_features[i](x[:, :, BOFFS[i]:BOFFS[i] + SIZES[i]]) for i in range(NB)]
    h = torch.stack(parts, dim=-2)                             # (1, T, 60, 384)
    for tt, ft in m.layers:
        h = rearrange(h, "b t f d -> b f t d")
        h, ps = M.pack([h], "* t d"); h = tt(h); h, = M.unpack(h, ps, "* t d")
        h = rearrange(h, "b f t d -> b t f d")
        h, ps = M.pack([h], "* f d"); h = ft(h); h, = M.unpack(h, ps, "* f d")
    out = []
    for stem in range(STEMS):
        acc = torch.zeros(1, T, 4 * BINS)
        est = m.mask_estimators[stem]
        for i in range(NB):
            z = est.to_freqs[i](h[:, :, i])                    # (1, T, dim_in) after its GLU
            acc[:, :, BOFFS[i]:BOFFS[i] + SIZES[i]] += z
        acc = acc * SCALE
        acc = acc.reshape(1, T, 2 * BINS, 2).permute(0, 2, 1, 3)  # (1, 2050, T, 2) complex mask
        sr, si, mr, mi = spectrum[..., 0], spectrum[..., 1], acc[..., 0], acc[..., 1]
        out.append(torch.stack([sr * mr - si * mi, sr * mi + si * mr], dim=-1))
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
    Mel-band Transformers end in their own output RMSNorm (norm_output=True), the last safe_norm."""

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
        self.register_buffer("g3", tr.norm.gamma.detach().reshape(1, -1, 1, 1).clone())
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
        x = x + self.ff2(F.gelu(self.ff1(safe_norm(x, self.g2, DIM ** 0.5))))
        return safe_norm(x, self.g3, DIM ** 0.5)


class Ane(nn.Module):
    def __init__(self, m):
        super().__init__()
        bs = m.band_split
        self.bs_conv = nn.ModuleList([PW(net[1]) for net in bs.to_features])
        for i, net in enumerate(bs.to_features):
            self.register_buffer(f"bg{i}", net[0].gamma.detach().reshape(1, -1, 1, 1).clone())
        ct_ = rotary_tables(m.layers[0][0].layers[0][0].rotary_embed, T)
        cf_ = rotary_tables(m.layers[0][1].layers[0][0].rotary_embed, NB)
        self.blocks = nn.ModuleList()
        for tt, ft in m.layers:
            self.blocks.append(Block(tt, "T", T, *ct_))
            self.blocks.append(Block(ft, "F", NB, *cf_))
        for stem in range(STEMS):
            est = m.mask_estimators[stem]
            for i in range(NB):
                seq = est.to_freqs[i][0]                 # Linear, Tanh, Linear, Tanh, Linear
                setattr(self, f"m{stem}_{i}_1", PW(seq[0]))
                setattr(self, f"m{stem}_{i}_2", PW(seq[2]))
                rows = torch.arange(2 * SIZES[i])
                scale = torch.ones(2 * SIZES[i])
                for j in range(SIZES[i]):                # the GLU's u half carries 1/denom (and the dc zero)
                    scale[j] = SCALE[BOFFS[i] + j]
                setattr(self, f"m{stem}_{i}_3", PW(seq[4], rows, scale))
        self.register_buffer("zeros", torch.zeros(1, 4 * BINS, 1, T))

    def forward(self, spectrum):
        xs = spectrum.permute(0, 1, 3, 2).reshape(1, 4 * BINS, 1, T)   # (f s c) as channels
        parts = []
        for i, n in enumerate(SIZES):
            s = xs[:, BOFFS[i]:BOFFS[i] + n]
            m_ = s.abs().amax(dim=1, keepdim=True).clamp_min(1e-6)
            y = s / m_
            y = y / y.pow(2).sum(dim=1, keepdim=True).sqrt().clamp_min(1e-6) * (n ** 0.5) * getattr(self, f"bg{i}")
            parts.append(self.bs_conv[i](y))
        h = torch.cat(parts, dim=2)                                    # (1, 384, 60, T)
        for blk in self.blocks:
            h = blk(h)
        out = []
        for stem in range(STEMS):
            acc = self.zeros.clone()
            for i in range(NB):
                z = getattr(self, f"m{stem}_{i}_1")(h[:, :, i:i + 1])
                z = getattr(self, f"m{stem}_{i}_2")(torch.tanh(z))
                z = getattr(self, f"m{stem}_{i}_3")(torch.tanh(z))     # (1, 2*dim_in, 1, T)
                u, g = z.chunk(2, dim=1)
                acc[:, BOFFS[i]:BOFFS[i] + SIZES[i]] += u * g.sigmoid()
            acc = acc.reshape(1, 2 * BINS, 2, T).permute(0, 1, 3, 2)   # (1, 2050, T, 2) complex mask
            sr, si, mr, mi = spectrum[..., 0], spectrum[..., 1], acc[..., 0], acc[..., 1]
            out.append(torch.stack([sr * mr - si * mi, sr * mi + si * mr], dim=-1))
        return torch.cat(out, dim=1)                                   # (1, 4100, T, 2)


def spectrum_of(audio):
    s = torch.stft(audio, 2048, 441, 2048, window=torch.hann_window(2048), center=True, return_complex=True)
    return torch.view_as_real(s).permute(1, 0, 2, 3).reshape(1, 2 * BINS, T, 2).contiguous()


rng = np.random.default_rng(0)
n = NSAMP
t = torch.arange(n) / 44100.0
chords = sum(0.15 * torch.sin(2 * math.pi * f * t) for f in (110, 220, 277.2, 329.6))
lead = 0.3 * torch.sin(2 * math.pi * 440 * t + 3 * torch.sin(2 * math.pi * 5 * t)) * (torch.sin(2 * math.pi * 0.7 * t) > 0)
back = 0.2 * torch.sin(2 * math.pi * 554 * t + 2 * torch.sin(2 * math.pi * 3 * t)) * (torch.sin(2 * math.pi * 0.9 * t + 1.0) > 0)
audio = torch.stack([chords + lead + back, chords + 0.8 * lead + 0.9 * back]) + torch.from_numpy((rng.standard_normal((2, n)) * 0.02).astype(np.float32))
spec = spectrum_of(audio.float())

with torch.no_grad():
    t0 = time.time()
    ref = reference(spec)
    print("reference float32 s", time.time() - t0)
    ane = Ane(model).eval()
    out = ane(spec)
    exact = snr(ref, out)
    print("rewrite vs published, float32: %.1f dB" % exact)
    # ---- stage-wise diagnostics: find where the rewrite drifts from the library math
    x_in = spec.permute(0, 2, 1, 3).reshape(1, T, 4 * BINS)
    parts_r = [model.band_split.to_features[i](x_in[:, :, BOFFS[i]:BOFFS[i] + SIZES[i]]) for i in range(NB)]
    h_ref = torch.stack(parts_r, dim=-2)                     # (1, T, 60, 384)
    xs = spec.permute(0, 1, 3, 2).reshape(1, 4 * BINS, 1, T)
    parts_a = []
    for i, n_ in enumerate(SIZES):
        s = xs[:, BOFFS[i]:BOFFS[i] + n_]
        m_ = s.abs().amax(dim=1, keepdim=True).clamp_min(1e-6)
        y = s / m_
        y = y / y.pow(2).sum(dim=1, keepdim=True).sqrt().clamp_min(1e-6) * (n_ ** 0.5) * getattr(ane, f"bg{i}")
        parts_a.append(ane.bs_conv[i](y))
    h_ane = torch.cat(parts_a, dim=2)                        # (1, 384, 60, T)
    print("DBG bandsplit snr %.1f dB" % snr(h_ref.permute(0, 3, 2, 1), h_ane))
    href = h_ref
    for bi, (tt, ft) in enumerate(model.layers):
        href = rearrange(href, "b t f d -> b f t d")
        href, ps = M.pack([href], "* t d"); href = tt(href); href, = M.unpack(href, ps, "* t d")
        href = rearrange(href, "b f t d -> b t f d")
        href, ps = M.pack([href], "* f d"); href = ft(href); href, = M.unpack(href, ps, "* f d")
        h_ane = ane.blocks[2 * bi](h_ane)
        h_ane = ane.blocks[2 * bi + 1](h_ane)
        print("DBG block %d snr %.1f dB" % (bi, snr(href.permute(0, 3, 2, 1), h_ane)))
    for stem in range(STEMS):
        est = model.mask_estimators[stem]
        acc_r = torch.zeros(1, T, 4 * BINS)
        for i in range(NB):
            z = est.to_freqs[i](href[:, :, i])
            acc_r[:, :, BOFFS[i]:BOFFS[i] + SIZES[i]] += z
        acc_r = acc_r * SCALE
        acc_a = ane.zeros.clone()
        for i in range(NB):
            z = getattr(ane, f"m{stem}_{i}_1")(h_ane[:, :, i:i + 1])
            z = getattr(ane, f"m{stem}_{i}_2")(torch.tanh(z))
            z = getattr(ane, f"m{stem}_{i}_3")(torch.tanh(z))
            u, g = z.chunk(2, dim=1)
            acc_a[:, BOFFS[i]:BOFFS[i] + SIZES[i]] += u * g.sigmoid()
        print("DBG stem %d mask snr %.1f dB" % (stem, snr(acc_r.permute(0, 2, 1).unsqueeze(2), acc_a)))
    lead_r = float(ref[:, :2 * BINS].pow(2).mean().sqrt())
    back_r = float(ref[:, 2 * BINS:].pow(2).mean().sqrt())
    print("PROBE stem rms: lead %.4f backing %.4f (both should be well above 0)" % (lead_r, back_r))
assert exact > 60, "the rewrite does not match the published model"

with torch.no_grad():
    ane16 = copy.deepcopy(ane).half()
    o16 = ane16(spec.half()).float()
    print("PROBE emulated float16 vs float32 rewrite: %.1f dB, finite %s" % (snr(out, o16), bool(torch.isfinite(o16).all())))

traced = torch.jit.trace(ane, spec, strict=False)
t0 = time.time()
ml = ct.convert(traced, inputs=[ct.TensorType(name="spectrum", shape=(1, 2 * BINS, T, 2), dtype=np.float32)],
                outputs=[ct.TensorType(name="stems_spectrum", dtype=np.float16)], convert_to="mlprogram",
                compute_precision=ct.precision.FLOAT16, minimum_deployment_target=ct.target.iOS18)
print("convert s", time.time() - t0)
ml.short_description = "Mel-Band RoFormer karaoke (becruily), Neural Engine layout, exported by Vitrine for Sing's lead/backing stage"
shutil.rmtree("karaoke-becruily.mlpackage", ignore_errors=True)
ml.save("karaoke-becruily.mlpackage")
m2 = ct.models.MLModel("karaoke-becruily.mlpackage", compute_units=ct.ComputeUnit.CPU_ONLY)
for _attempt in range(2):
    shutil.rmtree("karaoke-becruily.mlmodelc", ignore_errors=True)
    subprocess.run(["xcrun", "coremlcompiler", "compile", "karaoke-becruily.mlpackage", "."], check=True)
    if os.path.exists("karaoke-becruily.mlmodelc/Manifest.json"):
        break
    print("COMPILE attempt %d: no Manifest.json; bundle: %s" % (_attempt, sorted(os.listdir("karaoke-becruily.mlmodelc")) if os.path.isdir("karaoke-becruily.mlmodelc") else "MISSING"), flush=True)
assert os.path.exists("karaoke-becruily.mlmodelc/Manifest.json"), "coremlcompiler produced no Manifest.json after 2 attempts"
m2.predict({"spectrum": spec.numpy()})
t0 = time.time()
got = torch.from_numpy(m2.predict({"spectrum": spec.numpy()})["stems_spectrum"].astype(np.float32))
print("CPU predict s", time.time() - t0)
print("Core ML float16 vs PyTorch float32 (published): %.1f dB, finite %s" % (snr(ref, got), bool(torch.isfinite(got).all())))

# ---------------------------------------------------------------- where each operation would run
try:
    from coremltools.models.compute_plan import MLComputePlan
    plan = MLComputePlan.load_from_path(path="karaoke-becruily.mlmodelc", compute_units=ct.ComputeUnit.ALL)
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
        print("PLAN %-28s %-14s count %5d weight %.3f" % (name, dev, c, w / max(total, 1e-12)))
    for name, (c, w) in sorted(off_ane.items(), key=lambda kv: -kv[1][1]):
        print("PLAN-NOT-ON-ANE %-28s count %5d weight %.3f e.g. %s" % (name, c, w / max(total, 1e-12), names[name]))
except Exception as e:
    import traceback
    traceback.print_exc()
    print("PLAN failed", repr(e))

files = []
base = "karaoke-becruily.mlmodelc"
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

# trigger run 4
