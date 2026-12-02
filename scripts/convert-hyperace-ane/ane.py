# (Window: WIN seconds, 4 by default; the app reads it from the model's input shape.)
# HyperACE v2 vocals rewritten for the Neural Engine, same contract as convert.py (`spectrum` [1, 2050, 201, 2] in,
# `vocals_spectrum` same shape out). The Kim export's recipe: every tensor is (1, channels, rows, columns), every
# Linear a 1x1 convolution, attention one head at a time, each norm divides by the row's largest value first (fp16).
# Rotary pairs are un-interleaved by permuting the q/k weight rows (q.k is unchanged), so the rotation is a slice swap.
# The conv head (SegmModel) keeps its modules; only its pixel shuffle (a 5-D view) becomes a grouped transposed conv.
import sys, os, shutil, subprocess, hashlib, time, json, math, collections
import numpy as np, torch, yaml, coremltools as ct
import torch.nn as nn
import torch.nn.functional as F
sys.path.insert(0, os.environ.get("MSST", "msst"))
from models.bs_roformer import bs_roformer_hyperace as B
from einops import rearrange

WIN = float(os.environ.get("WIN", "4"))   # seconds of sound per window; the app reads the length off the model's input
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


def snr(a, b):
    return 10 * math.log10(float(a.pow(2).sum()) / max(float((a - b).pow(2).sum()), 1e-30))


# ---------------------------------------------------------------- the published path, float32 (reference)
def reference(spectrum):
    m = model
    T = spectrum.shape[2]
    x = spectrum.permute(0, 2, 1, 3).reshape(1, T, 4 * BINS)
    x = m.band_split(x)
    for tt, ft in m.layers:
        x = rearrange(x, "b t f d -> b f t d")
        x, ps = B.pack([x], "* t d"); x = tt(x); x, = B.unpack(x, ps, "* t d")
        x = rearrange(x, "b f t d -> b t f d")
        x, ps = B.pack([x], "* f d"); x = ft(x); x, = B.unpack(x, ps, "* f d")
    x = m.final_norm(x)
    mask = m.mask_estimators[0](x).reshape(1, T, 2 * BINS, 2).permute(0, 2, 1, 3)
    sr, si, mr, mi = spectrum[..., 0], spectrum[..., 1], mask[..., 0], mask[..., 1]
    return torch.stack([sr * mr - si * mi, sr * mi + si * mr], dim=-1)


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
    """One Transformer (attention + feed forward, depth 1) of the time (axis 'T') or frequency (axis 'F') kind."""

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


def patch_head(segm, eps):
    for m in segm.modules():
        if isinstance(m, nn.InstanceNorm2d):
            m.eps = eps
        if type(m).__name__ == "FreqPixelShuffle":
            out_c = m.out_conv.blocks[0].shortcut.out_channels
            w = torch.zeros(out_c * m.scale, 1, 1, m.scale)
            for c in range(out_c):
                for s in range(m.scale):
                    w[c * m.scale + s, 0, 0, s] = 1.0
            if not hasattr(m, "ps_w"):
                m.register_buffer("ps_w", w)
            m.ps_groups = out_c

            def fwd(self, x):
                x = self.conv(x)
                x = F.conv_transpose2d(x, self.ps_w, stride=(1, self.scale), groups=self.ps_groups)
                return self.out_conv(x)
            m.forward = fwd.__get__(m)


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
        cf_ = rotary_tables(m.layers[0][1].layers[0][0].rotary_embed, len(self.sizes))
        self.blocks = nn.ModuleList()
        for tt, ft in m.layers:
            self.blocks.append(Block(tt, "T", TT, *ct_))
            self.blocks.append(Block(ft, "F", len(self.sizes), *cf_))
        self.register_buffer("fg", m.final_norm.gamma.detach().reshape(1, -1, 1, 1).clone())
        est = m.mask_estimators[0]
        self.m1 = nn.ModuleList([PW(mlp[0][0]) for mlp in est.to_freqs])
        self.m2 = nn.ModuleList([PW(mlp[0][2]) for mlp in est.to_freqs])
        self.segm = est.segm

    def forward(self, spectrum):
        mask = self.mask(spectrum)
        sr, si, mr, mi = spectrum[..., 0], spectrum[..., 1], mask[..., 0], mask[..., 1]
        return torch.stack([sr * mr - si * mi, sr * mi + si * mr], dim=-1)

    def mask(self, spectrum):
        T = self.T
        xs = spectrum.permute(0, 1, 3, 2).reshape(1, 4 * BINS, 1, T)   # (2 * bin + channel, re/im) as channels
        parts, off = [], 0
        for i, n in enumerate(self.sizes):
            s = xs[:, off:off + n]
            off += n
            m = s.abs().amax(dim=1, keepdim=True).clamp_min(1e-6)
            y = s / m
            y = y / y.pow(2).sum(dim=1, keepdim=True).sqrt().clamp_min(1e-6) * (n ** 0.5) * getattr(self, f"bg{i}")
            parts.append(self.bs_conv[i](y))
        h = torch.cat(parts, dim=2)                                    # (1, 256, 62, T)
        for blk in self.blocks:
            h = blk(h)
        h = safe_norm(h, self.fg, DIM ** 0.5)
        a = []
        for i in range(len(self.sizes)):
            z = self.m2[i](torch.tanh(self.m1[i](h[:, :, i:i + 1])))
            u, g = z.chunk(2, dim=1)
            a.append(u * g.sigmoid())
        a = torch.cat(a, dim=1)                                        # (1, 4100, 1, T)
        dt = next(self.segm.parameters()).dtype
        y = self.segm(h.permute(0, 1, 3, 2).to(dt)).to(h.dtype)       # (1, 4, T, 1025)
        y = y.permute(0, 3, 1, 2).reshape(1, 4 * BINS, 1, T)
        return (a + y).reshape(1, 2 * BINS, 2, T).permute(0, 1, 3, 2)  # (1, 2050, T, 2)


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
        return torch.stack([sr * mr - si * mi, sr * mi + si * mr], dim=-1)


def spectrum_of_hop(audio, hop):
    s = torch.stft(audio, 2048, hop, 2048, window=torch.hann_window(2048), center=True, return_complex=True)
    return torch.view_as_real(s).permute(1, 0, 2, 3).reshape(1, 2 * BINS, s.shape[-1], 2).contiguous()


def spectrum_of(audio):
    s = torch.stft(audio, 2048, 441, 2048, window=torch.hann_window(2048), center=True, return_complex=True)
    return torch.view_as_real(s).permute(1, 0, 2, 3).reshape(1, 2 * BINS, T, 2).contiguous()


rng = np.random.default_rng(0)
n = NSAMP
t = torch.arange(n) / 44100.0
chords = sum(0.15 * torch.sin(2 * math.pi * f * t) for f in (110, 220, 277.2, 329.6))
voice = 0.3 * torch.sin(2 * math.pi * 440 * t + 3 * torch.sin(2 * math.pi * 5 * t)) * (torch.sin(2 * math.pi * 0.7 * t) > 0)
audio = torch.stack([chords + voice, chords + 0.8 * voice]) + torch.from_numpy((rng.standard_normal((2, n)) * 0.02).astype(np.float32))
spec = spectrum_of(audio.float())

with torch.no_grad():
    t0 = time.time()
    ref = reference(spec)
    print("reference float32 s", time.time() - t0)
    ane = Ane(model).eval()
    out = ane(spec)
    print("rewrite vs published, float32, original eps: %.1f dB" % snr(ref, out))
    patch_head(ane.segm, 1e-8)
    exact = snr(ref, ane(spec))
    print("rewrite vs published, float32, pixel shuffle as transposed conv: %.1f dB" % exact)
    patch_head(ane.segm, 1e-5)
    out = ane(spec)
    print("rewrite vs published, float32, instance-norm eps 1e-5: %.1f dB" % snr(ref, out))
assert exact > 60, "the rewrite does not match the published model"
core = Ane(model, T2).eval()
final = Hop(core).eval()
with torch.no_grad():
    sp512 = spectrum_of_hop(audio.float(), 512)
    _ = final(spec)
    print("PROBE resampled 441->512 spectrogram vs a true hop-512 one (synthetic): %.1f dB" % snr(sp512, final.x512))

# ---------------------------------------------------------------- a real clip, and where float16 loses precision
import copy
real = None
try:
    import librosa
    y_, _ = librosa.load(librosa.example("choice"), sr=44100, mono=False, offset=20.0, duration=8.0)
    y_ = np.atleast_2d(y_)
    y_ = np.concatenate([y_, y_], axis=0)[:2] if y_.shape[0] == 1 else y_[:2]
    wav8 = torch.from_numpy(np.ascontiguousarray(y_)).float()
    try:
        sp_, _ = librosa.load(librosa.example("libri1"), sr=44100, mono=True)
        sp_ = np.resize(sp_, wav8.shape[1]).astype(np.float32)
        sp_ = sp_ / (np.abs(sp_).max() + 1e-9) * 0.5
        voice8 = torch.from_numpy(np.stack([sp_, sp_])).float()
        wav8 = wav8 + voice8
        print("PROBE mix = choice (instrumental) + speech; speech rms %.4f, music rms %.4f" % (float(voice8.pow(2).mean().sqrt()), float(torch.from_numpy(np.ascontiguousarray(y_)).pow(2).mean().sqrt())))
    except Exception as e:
        voice8 = None
        print("PROBE speech load failed", repr(e)[:200])
    real = spectrum_of(wav8[:, 22050:22050 + n])
    print("real clip loaded", tuple(y_.shape), "rms %.4f" % float(np.sqrt((y_ ** 2).mean())))
except Exception as e:
    print("real clip failed", repr(e))
probe = real if real is not None else spec
with torch.no_grad():
    ref_p = reference(probe)
    out32 = ane(probe)
    print("PROBE rewrite fp32 vs published on the probe clip: %.1f dB" % snr(ref_p, out32))
    stats = []
    hooks = []
    for name, m in ane.segm.named_modules():
        if isinstance(m, nn.InstanceNorm2d):
            def hk(mod, inp, outp, name=name):
                v = inp[0].float().var(dim=(2, 3))
                stats.append((name, float(v.min()), float((v < 1e-4).float().mean()), float((v < 1e-6).float().mean()), float(inp[0].abs().max())))
            hooks.append(m.register_forward_hook(hk))
    ane(probe)
    for h_ in hooks:
        h_.remove()
    print("PROBE instance norms", len(stats), "with var<1e-4: %.3f of channels, var<1e-6: %.3f" % (sum(x[2] for x in stats) / len(stats), sum(x[3] for x in stats) / len(stats)))
    for x in sorted(stats, key=lambda r: -r[3])[:6]:
        print("PROBE worst IN %s minvar %.2e frac<1e-4 %.2f frac<1e-6 %.2f maxabs %.1f" % x)

    mags = []
    hk2 = []
    for name, m in ane.named_modules():
        if len(list(m.children())) == 0:
            def hk3(mod, inp, outp, name=name):
                if torch.is_tensor(outp):
                    mags.append((name, float(outp.abs().max()), float(outp.float().pow(2).mean().sqrt())))
            hk2.append(m.register_forward_hook(hk3))
    ane(probe)
    for h_ in hk2:
        h_.remove()
    for r in sorted(mags, key=lambda r: -r[1])[:8]:
        print("PROBE biggest activation %s max %.1f rms %.3f" % r)
    print("PROBE activations over 60000: %d of %d" % (sum(1 for r in mags if r[1] > 60000), len(mags)))

    if real is not None:
        def spec_h(w, hop):
            st = torch.stft(w, 2048, hop, 2048, window=torch.hann_window(2048), center=True, return_complex=True)
            return torch.view_as_real(st).permute(1, 0, 2, 3).reshape(1, 2 * BINS, st.shape[-1], 2).contiguous()
        def wave_h(sp, hop, length):
            Tn = sp.shape[2]
            c = torch.view_as_complex(sp.reshape(BINS, 2, Tn, 2).permute(1, 0, 2, 3).contiguous())
            return torch.istft(c, 2048, hop, 2048, window=torch.hann_window(2048), center=True, length=length)
        L2 = n
        seg = wav8[:, 22050:22050 + L2]
        A = wave_h(reference(spec_h(seg, 441)), 441, L2)             # the app's contract: hop 441, 2 s
        B2 = wave_h(reference(spec_h(seg, 512)), 512, L2)            # the model's own hop 512, 2 s
        B8 = wave_h(reference(spec_h(wav8, 512)), 512, wav8.shape[1])[:, 22050:22050 + L2]   # hop 512, 8 s of context
        A8 = wave_h(reference(spec_h(wav8, 441)), 441, wav8.shape[1])[:, 22050:22050 + L2]   # hop 441, 8 s of context
        try:
            mv = model(seg[None]).reshape(2, -1)[:, :L2]
            print("PROBE the model's own forward on the same 2 s vs my hop-512 path: %.1f dB (a mismatch here means my STFT layout differs)" % snr(mv, B2))
        except Exception as e:
            print("PROBE own forward failed", repr(e)[:200])
        print("PROBE vocal rms: contract(441,2s) %.4f  native(512,2s) %.4f  native(512,8s) %.4f  hop441 8s %.4f  input %.4f" % tuple(float(x.pow(2).mean().sqrt()) for x in (A, B2, B8, A8, seg)))
        if voice8 is not None:
            tv = voice8[:, 22050:22050 + L2]
            print("PROBE vocal SNR vs the true speech: contract(441,2s) %.1f dB, native(512,2s) %.1f dB, native(512,8s) %.1f dB, hop441 8s %.1f dB" % (snr(tv, A), snr(tv, B2), snr(tv, B8), snr(tv, A8)))
            print("PROBE music-in-vocal-stem rms (lower is better): contract %.4f native2s %.4f native8s %.4f" % tuple(float((x - tv).pow(2).mean().sqrt()) for x in (A, B2, B8)))
        with torch.no_grad():
            Fn = wave_h(final(spec_h(seg, 441)), 441, L2)
            print("PROBE resampled spectrogram vs true hop-512 (real mix): %.1f dB" % snr(spec_h(seg, 512), (final(spec_h(seg, 441)), final.x512)[1]))
            if voice8 is not None:
                print("PROBE NEW hop-resampled model, fp32: vocal SNR vs true speech %.1f dB (old contract %.1f, native hop %.1f); music rms in vocal stem %.4f" % (snr(tv, Fn), snr(tv, A), snr(tv, B2), float((Fn - tv).pow(2).mean().sqrt())))
        print("PROBE vs native 8 s (the MVSEP-like answer): contract(441, 2s) %.1f dB, native hop 2 s %.1f dB, hop 441 with 8 s %.1f dB" % (snr(B8, A), snr(B8, B2), snr(B8, A8)))
        print("PROBE instrumental (input minus vocals) vs native 8 s: contract %.1f dB, native hop 2 s %.1f dB" % (snr(seg - B8, seg - A), snr(seg - B8, seg - B2)))
    try:
        SR = 44100
        yl, _ = librosa.load(librosa.example("choice"), sr=SR, mono=False, offset=10.0, duration=18.0)
        yl = np.atleast_2d(yl)[:2]
        if yl.shape[0] == 1:
            yl = np.concatenate([yl, yl], axis=0)
        sl, _ = librosa.load(librosa.example("libri1"), sr=SR, mono=True)
        sl = np.resize(sl, yl.shape[1]).astype(np.float32)
        sl = sl / (np.abs(sl).max() + 1e-9) * 0.5
        # make the speech gappy like a song: on for 3 s, off for 1 s
        gate = (((np.arange(len(sl)) // SR) % 4) != 3).astype(np.float32)
        sl = sl * gate
        mixL = torch.from_numpy(np.ascontiguousarray(yl)).float() + torch.from_numpy(np.stack([sl, sl])).float()
        truth = torch.from_numpy(np.stack([sl, sl])).float()
        NL = mixL.shape[1]
        def run_win(a, b):
            seg_ = mixL[:, a:b]
            return wave_h(reference(spec_h(seg_, 512)), 512, b - a)
        def scheme(W, H, mode):
            out = torch.zeros(2, NL)
            wsum = torch.zeros(1, NL)
            prev_end = 0
            s0 = 0
            while s0 + W * SR <= NL:
                v = run_win(s0, s0 + W * SR)
                n_ = W * SR
                if mode == "linear":
                    a = torch.ones(n_)
                    ov = prev_end - s0
                    if ov > 0:
                        a[:ov] = torch.arange(ov).float() / ov
                    out[:, s0:s0 + n_] = out[:, s0:s0 + n_] * (1 - a) + v * a
                    wsum[:, s0:s0 + n_] = 1
                else:
                    w = torch.sin(math.pi * (torch.arange(n_).float() + 0.5) / n_) ** 2 + 1e-4
                    out[:, s0:s0 + n_] += v * w
                    wsum[:, s0:s0 + n_] += w
                prev_end = s0 + n_
                s0 += int(H * SR)
            return out / wsum.clamp_min(1e-9)
        lo, hi = 4 * SR, NL - 4 * SR
        def score(o):
            t_, o_ = truth[:, lo:hi], o[:, lo:hi]
            blocks = (hi - lo) // (SR // 2)
            g = [10 * math.log10((o_[:, i * SR // 2:(i + 1) * SR // 2].pow(2).sum() + 1e-9) / (t_[:, i * SR // 2:(i + 1) * SR // 2].pow(2).sum() + 1e-9)) for i in range(blocks) if float(t_[:, i * SR // 2:(i + 1) * SR // 2].pow(2).sum()) > 1e-2]
            return snr(t_, o_), float(np.std(g)) if g else -1.0, float((o_ - t_).pow(2).mean().sqrt())
        for name_, W, H, mode in (("current: 2 s window, 1.5 s step, linear 0.5 s fade", 2, 1.5, "linear"), ("2 s window, 1 s step, middle-weighted", 2, 1, "sin2"), ("4 s window, 2 s step, middle-weighted", 4, 2, "sin2"), ("6 s window, 3 s step, middle-weighted", 6, 3, "sin2"), ("6 s window, 2 s step, middle-weighted", 6, 2, "sin2")):
            t0_ = time.time()
            sc = scheme(W, H, mode)
            r_ = score(sc)
            print("PROBE SCHEME %s: vocal SNR %.1f dB, level ripple (std of dB per 0.5 s) %.2f, error rms %.4f, cpu s %.0f" % (name_, r_[0], r_[1], r_[2], time.time() - t0_))
    except Exception as e:
        import traceback
        traceback.print_exc()
        print("PROBE SCHEME failed", repr(e)[:300])
    for label, build in (("all half", lambda c: c.half()),
                         ("trunk half, head fp32", lambda c: (c.half(), c.segm.float())),
                         ("trunk fp32, head half", lambda c: c.segm.half())):
        try:
            c = copy.deepcopy(ane)
            build(c)
            xin = probe.half() if label != "trunk fp32, head half" else probe
            o = c(xin).float()
            print("PROBE emulated float16, %s: %.1f dB vs fp32 rewrite, finite %s" % (label, snr(out32, o), bool(torch.isfinite(o).all())))
        except Exception as e:
            print("PROBE emulation failed", label, repr(e)[:200])

traced = torch.jit.trace(final, spec, strict=False)
t0 = time.time()
ml = ct.convert(traced, inputs=[ct.TensorType(name="spectrum", shape=(1, 2 * BINS, T, 2), dtype=np.float32)],
                outputs=[ct.TensorType(name="vocals_spectrum", dtype=np.float16)], convert_to="mlprogram",
                compute_precision=ct.precision.FLOAT16, minimum_deployment_target=ct.target.iOS18)
print("convert s", time.time() - t0)
ml.short_description = "BS-Roformer HyperACE v2 vocals (unwa), Neural Engine layout, exported by Vitrine for Sing's test branch"
shutil.rmtree("separator-light.mlpackage", ignore_errors=True)
ml.save("separator-light.mlpackage")
subprocess.run(["xcrun", "coremlcompiler", "compile", "separator-light.mlpackage", "."], check=True)

m2 = ct.models.MLModel("separator-light.mlpackage", compute_units=ct.ComputeUnit.CPU_ONLY)
m2.predict({"spectrum": spec.numpy()})
t0 = time.time()
got = torch.from_numpy(m2.predict({"spectrum": spec.numpy()})["vocals_spectrum"].astype(np.float32))
print("CPU predict s", time.time() - t0)
print("Core ML float16 vs PyTorch float32 (published): %.1f dB, finite %s" % (snr(ref, got), bool(torch.isfinite(got).all())))
if real is not None:
    got2 = torch.from_numpy(m2.predict({"spectrum": real.numpy()})["vocals_spectrum"].astype(np.float32))
    if voice8 is not None:
        gw = wave_h(got2, 441, L2)
        tv = voice8[:, 22050:22050 + L2]
        print("PROBE Core ML fp16 vocal SNR vs true speech %.1f dB (fp32 contract %.1f dB)" % (snr(tv, gw), snr(tv, Fn)))
    print("PROBE (old reference, hop 441 published path; not comparable any more) Core ML float16 vs published on the real clip: %.1f dB; vocal energy share fp32 %.3f, Core ML %.3f" % (snr(ref_p, got2), float(ref_p.pow(2).sum() / real.pow(2).sum()), float(got2.pow(2).sum() / real.pow(2).sum())))

# ---------------------------------------------------------------- where each operation would run
try:
    from coremltools.models.compute_plan import MLComputePlan
    plan = MLComputePlan.load_from_path(path="separator-light.mlmodelc", compute_units=ct.ComputeUnit.ALL)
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
    print("PLAN devices", [type(d).__name__ for d in ct.models.MLModel.get_all_compute_devices()] if hasattr(ct.models.MLModel, "get_all_compute_devices") else "n/a")
except Exception as e:
    import traceback
    traceback.print_exc()
    print("PLAN failed", repr(e))

files = []
base = "separator-light.mlmodelc"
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
