# /// script
# requires-python = ">=3.11,<3.13"
# dependencies = ["torch==2.7.1", "coremltools==9.0", "numpy<2.3"]
# ///
"""Karaoke's Instruments model: SCNet's vocals, drums and bass exported for Core ML with two-second windows.

    uv run harness/sing/export_stems.py <out dir>

downloads the published checkpoint and the network's code (both pinned by SHA-256), writes
<out dir>/separator-stems.mlpackage and compiles it to <out dir>/separator-stems.mlmodelc. The contract is
SGSingSeparator.m's: `spectrum` [1, 4098, 88, 2] in, the layout (2 * bin + channel, frame, re/im), and `stems_spectrum`
[1, 3 * 4098, 88, 2] out, vocals then drums then bass; the app takes the rest of the song as what is left. The app does
the STFT (n_fft 4096, hop 1024, no window, scaled by 1/64) and scales each window to a standard deviation of 1.

Changes from the published network, none of which change its maths:
- the real Fourier transforms over the 88 frames between its LSTMs are matrix products, which Core ML has;
- every GroupNorm scales by the largest value first, so float16 neither overflows nor vanishes in its squares;
- the transposed convolutions of the middle and high bands, whose steps do not overlap, are 1x1 convolutions and a
  reshape: the Neural Engine (M5 Pro, macOS 27, 2026-12-22) answered the middle band's with next to nothing.
"""
import hashlib
import importlib
import math
import os
import subprocess
import sys
import tempfile
import urllib.request

import coremltools as ct
import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

CODE = "https://raw.githubusercontent.com/ZFTurbo/Music-Source-Separation-Training/84b1eac0887756b4f1a9d7a1ff49105939749ed2/models/scnet/"
FILES = {
    "scnet.py": (CODE + "scnet.py", "a024c6a6b3e5eda6da29f052076772c277183dc273f144b4feca1c565030e1ed"),
    "separation.py": (CODE + "separation.py", "4fdda9982003b795c3b5d964f998ca0bc416d7c232b813706a6088b16a1a1639"),
    "scnet.ckpt": ("https://github.com/ZFTurbo/Music-Source-Separation-Training/releases/download/v.1.0.6/scnet_checkpoint_musdb18.ckpt",
                   "1bc0d1abb20bfdf966dcd07637bafd03e4bc13653d09ef18bc9b3e342eafe2aa"),
}
BINS, FRAMES, FFT, HOP, SECONDS = 2049, 88, 4096, 1024, 88200
PADDED = (FRAMES - 1) * HOP
STEMS = [3, 0, 1]   # vocals, drums, bass of the network's drums, bass, other, vocals


class SafeGroupNorm(nn.Module):
    """GroupNorm(1, C), its statistics taken in float16's range."""

    def __init__(self, norm: nn.GroupNorm):
        super().__init__()
        self.weight, self.bias, self.root_eps = norm.weight, norm.bias, math.sqrt(norm.eps)

    def forward(self, x):
        axes = tuple(range(1, x.dim()))
        shape = (1, -1) + (1,) * (x.dim() - 2)
        m = x.abs().amax(dim=axes, keepdim=True).clamp(min=self.root_eps)
        # The largest value at 16: its square and the sums stay under float16's 65504, and after a Fourier transform, where
        # the largest is some 170 times the rest, the rest's squares stay above its smallest.
        y = x / m * 16
        y = y - self.mean(y)
        y = y * torch.rsqrt(self.mean(y.pow(2)) + (self.root_eps / m * 16).pow(2))
        return y * self.weight.view(shape) + self.bias.view(shape)

    @staticmethod
    def mean(x):
        for axis in range(x.dim() - 1, 0, -1):
            x = x.mean(dim=axis, keepdim=True)
        return x


class Unfold(nn.Module):
    """A ConvTranspose2d whose steps along frequency do not overlap, as a 1x1 convolution and a reshape."""

    def __init__(self, conv: nn.ConvTranspose2d):
        super().__init__()
        self.step, self.out = conv.stride[0], conv.out_channels
        self.conv = nn.Conv2d(conv.in_channels, self.out * self.step, 1)
        self.conv.weight.data = conv.weight.data.permute(1, 2, 0, 3).reshape(self.out * self.step, conv.in_channels, 1, 1)
        self.conv.bias.data = conv.bias.data.repeat_interleave(self.step)

    def forward(self, x):
        bins, frames = int(x.shape[2]), int(x.shape[3])
        return self.conv(x).reshape(1, self.out, self.step, bins, frames).permute(0, 1, 3, 2, 4).reshape(1, self.out, bins * self.step, frames)


def rewrite(module):
    for name, child in module.named_children():
        if isinstance(child, nn.GroupNorm):
            setattr(module, name, SafeGroupNorm(child))
        elif isinstance(child, nn.ConvTranspose2d) and child.kernel_size == child.stride:
            setattr(module, name, Unfold(child))
        else:
            rewrite(child)


def basis(n):
    a = 2 * math.pi * torch.arange(n // 2 + 1)[:, None].double() * torch.arange(n)[None].double() / n
    return a.cos() / math.sqrt(n), -a.sin() / math.sqrt(n)


class Forward(nn.Module):
    def __init__(self, n):
        super().__init__()
        c, s = basis(n)
        self.register_buffer("c", c.T.float().contiguous())
        self.register_buffer("s", s.T.float().contiguous())

    def forward(self, x):
        return torch.cat([x @ self.c, x @ self.s], 1)


class Inverse(nn.Module):
    def __init__(self, n):
        super().__init__()
        c, s = basis(n)
        twice = torch.full((n // 2 + 1, 1), 2.0, dtype=torch.float64)
        twice[0] = twice[-1] = 1
        self.register_buffer("c", (twice * c).float())
        self.register_buffer("s", (twice * s).float())

    def forward(self, x):
        half = x.shape[1] // 2
        return x[:, :half] @ self.c + x[:, half:] @ self.s


class Separator(nn.Module):
    def __init__(self, net):
        super().__init__()
        self.encoder, self.decoder, self.layers = net.encoder, net.decoder, net.separation_net.dp_modules
        self.transforms = nn.ModuleList([Inverse(FRAMES) if i % 2 else Forward(FRAMES) for i in range(len(self.layers))])

    def forward(self, spectrum):
        x = spectrum.reshape(1, BINS, 2, FRAMES, 2).permute(0, 2, 4, 1, 3).reshape(1, 4, BINS, FRAMES)
        skips = []
        for encoder in self.encoder:
            x, skip, lengths, originals = encoder(x)
            skips.append((skip, [int(v) for v in lengths], [int(v) for v in originals]))
        for layer, transform in zip(self.layers, self.transforms):
            x = transform(layer(x))
        for fusion, up in self.decoder:
            skip, lengths, originals = skips.pop()
            x = up(fusion(x, skip), lengths, originals)
        x = torch.cat([x[:, 4 * s:4 * s + 4] for s in STEMS], 0)   # [3, channel re/im, bin, frame]
        return x.reshape(3, 2, 2, BINS, FRAMES).permute(0, 3, 1, 4, 2).reshape(1, 3 * 2 * BINS, FRAMES, 2)


def spectrum_of(audio):
    """The app's: one window of [2, SECONDS] already scaled to a standard deviation of 1."""
    s = torch.stft(F.pad(audio, (0, PADDED - SECONDS)), FFT, HOP, window=torch.ones(FFT), center=True, return_complex=True) / 64
    return torch.view_as_real(s).permute(1, 0, 2, 3).reshape(1, 2 * BINS, FRAMES, 2).contiguous()


def audio_of(stems):
    """[3, 2, SECONDS] back out of the network's answer."""
    s = torch.view_as_complex(stems.reshape(3, BINS, 2, FRAMES, 2).permute(0, 2, 1, 3, 4).reshape(6, BINS, FRAMES, 2).contiguous())
    return torch.istft(s * 64, FFT, HOP, window=torch.ones(FFT), center=True).reshape(3, 2, -1)[..., :SECONDS]


def network(cache):
    folder = os.path.join(cache, "scnet_network")
    os.makedirs(folder, exist_ok=True)
    open(os.path.join(folder, "__init__.py"), "a").close()
    for name, (url, digest) in FILES.items():
        path = os.path.join(folder, name)
        if not os.path.exists(path):
            urllib.request.urlretrieve(url, path)
        got = hashlib.sha256(open(path, "rb").read()).hexdigest()
        if got != digest:
            sys.exit(f"{name} is not the file pinned here: {got}")
    sys.path.insert(0, cache)
    net = importlib.import_module("scnet_network.scnet").SCNet()
    state = torch.load(os.path.join(folder, "scnet.ckpt"), map_location="cpu", weights_only=True)
    net.load_state_dict(state.get("state", state.get("state_dict", state)))
    return net.eval()


def test_window():
    t = torch.arange(SECONDS) / 44100
    rng = torch.Generator().manual_seed(1)
    chords = sum(0.15 * torch.sin(2 * math.pi * f * t) for f in (110, 220, 277.2, 329.6))
    beat = torch.exp(-30 * (t % 0.5)) * torch.randn(SECONDS, generator=rng) * 0.5
    x = torch.stack([chords + beat, chords + 0.8 * beat])
    return x / x.mean(0).std()


def snr(reference, test):
    return 10 * math.log10(float(reference.pow(2).sum()) / max(float((reference - test).pow(2).sum()), 1e-30))


def main():
    out = os.path.abspath(sys.argv[1])
    os.makedirs(out, exist_ok=True)
    with tempfile.TemporaryDirectory() as cache:
        net = network(os.environ.get("SCNET_CACHE", cache))
    window = test_window()
    spectrum = spectrum_of(window)
    with torch.no_grad():
        expected = net(window[None])[0][STEMS]
        rewrite(net)
        separator = Separator(net).eval()
        rewritten = separator(spectrum)
        print(f"rewrite vs published (float32): {snr(expected, audio_of(rewritten)):.1f} dB")
        traced = torch.jit.trace(separator, spectrum)
    package = ct.convert(
        traced,
        inputs=[ct.TensorType(name="spectrum", shape=spectrum.shape, dtype=np.float32)],
        outputs=[ct.TensorType(name="stems_spectrum", dtype=np.float16)],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.iOS18,
        skip_model_load=True,
    )
    package.short_description = "Karaoke's Instruments model: SCNet's vocals, drums and bass (Weinan Tong et al., MIT), exported by Vitrine"
    path = os.path.join(out, "separator-stems.mlpackage")
    package.save(path)
    subprocess.run(["xcrun", "coremlcompiler", "compile", path, out], check=True)
    cpu = ct.models.CompiledMLModel(os.path.join(out, "separator-stems.mlmodelc"), ct.ComputeUnit.CPU_ONLY)
    got = torch.from_numpy(cpu.predict({"spectrum": spectrum.numpy()})["stems_spectrum"].astype(np.float32))
    print(f"Core ML float16 on the CPU vs published (float32): {snr(expected, audio_of(got)):.1f} dB")


if __name__ == "__main__":
    main()
