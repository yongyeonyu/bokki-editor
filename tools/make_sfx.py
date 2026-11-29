#!/usr/bin/env python3
"""Makes the app's built-in sound effects from formulas (no recorded or downloaded sound, so no licence to track).

    python3 tools/make_sfx.py            # writes App/Sources/Resources/SFX/sfx-*.m4a and sfx.json

Each effect is synthesized as 44.1 kHz mono, peak-normalized to -3 dBFS, and encoded to AAC with `afconvert`.
The random parts use a fixed seed: running it again gives the same sounds.
"""
import json, math, os, random, struct, subprocess, sys, tempfile, wave

RATE = 44100
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "App", "Sources", "Resources", "SFX")
TAU = 2 * math.pi


def env(t, attack, decay):
    """Quick linear rise, exponential fall."""
    return min(1.0, t / attack) * math.exp(-t / decay) if attack > 0 else math.exp(-t / decay)


def render(seconds, f):
    return [f(i / RATE) for i in range(int(seconds * RATE))]


def lowpass(x, cutoff):
    """One-pole low-pass; `cutoff` is a number or a function of time."""
    y, out = 0.0, []
    for i, v in enumerate(x):
        c = cutoff(i / RATE) if callable(cutoff) else cutoff
        a = 1 - math.exp(-TAU * c / RATE)
        y += a * (v - y)
        out.append(y)
    return out


def highpass(x, cutoff):
    low = lowpass(x, cutoff)
    return [v - l for v, l in zip(x, low)]


def noise(seconds, rng):
    return [rng.uniform(-1, 1) for _ in range(int(seconds * RATE))]


def sweep(seconds, f0, f1, shape):
    """A sine whose pitch goes from f0 to f1 (exponentially), times shape(t)."""
    phase, out = 0.0, []
    n = int(seconds * RATE)
    for i in range(n):
        t = i / RATE
        f = f0 * (f1 / f0) ** (t / seconds)
        phase += TAU * f / RATE
        out.append(math.sin(phase) * shape(t))
    return out


def mix(*parts):
    n = max(len(p) for p in parts)
    return [sum(p[i] for p in parts if i < len(p)) for i in range(n)]


def delay(x, seconds):
    return [0.0] * int(seconds * RATE) + x


def bell(freq, seconds, decay):
    return render(seconds, lambda t: (math.sin(TAU * freq * t) + 0.35 * math.sin(TAU * freq * 2.01 * t) * math.exp(-t / (decay * 0.4))
                                      + 0.15 * math.sin(TAU * freq * 3.02 * t) * math.exp(-t / (decay * 0.2))) * env(t, 0.002, decay))


def effects():
    rng = random.Random(20261129)
    ding = bell(1318.5, 1.0, 0.28)
    pop = sweep(0.11, 620, 170, lambda t: env(t, 0.002, 0.03))
    whoosh_noise = noise(0.55, rng)
    whoosh = highpass(lowpass(whoosh_noise, lambda t: 500 + 5200 * math.sin(math.pi * min(t / 0.55, 1)) ** 2), 250)
    whoosh = [v * math.sin(math.pi * min(i / len(whoosh), 1)) ** 1.5 for i, v in enumerate(whoosh)]
    click = mix(render(0.03, lambda t: math.sin(TAU * 2100 * t) * env(t, 0.0005, 0.004)),
                [v * 0.5 * math.exp(-i / RATE / 0.002) for i, v in enumerate(highpass(noise(0.03, rng), 3000))])
    chime = mix(bell(880.0, 1.2, 0.3), delay(bell(1108.7, 1.1, 0.3), 0.09), delay(bell(1318.5, 1.0, 0.35), 0.18))
    thud = mix(sweep(0.45, 130, 42, lambda t: env(t, 0.003, 0.11)),
               [v * 0.35 * math.exp(-i / RATE / 0.012) for i, v in enumerate(lowpass(noise(0.08, rng), 900))])
    beep = render(0.22, lambda t: (math.sin(TAU * 1000 * t) + 0.2 * math.sin(TAU * 3000 * t)) * min(1, t / 0.004) * min(1, (0.22 - t) / 0.01))

    def one_clap(length, decay):
        body = highpass(lowpass(noise(length, rng), 3800), 700)
        return [v * math.exp(-i / RATE / decay) for i, v in enumerate(body)]
    clap = mix(one_clap(0.05, 0.004), delay(one_clap(0.05, 0.004), 0.011), delay(one_clap(0.28, 0.045), 0.022))
    sparkle = mix(*[delay(bell(f, 0.5, 0.12), 0.055 * k) for k, f in enumerate([1568.0, 1975.5, 2349.3, 2637.0, 3136.0, 3951.1])])
    buzzer = render(0.38, lambda t: (1.0 if math.sin(TAU * 155 * t) > 0 else -1.0) * 0.6 * min(1, t / 0.005) * min(1, (0.38 - t) / 0.02))
    buzzer = lowpass(buzzer, 2200)
    return [
        ("ding", "Ding", "딩", ding), ("pop", "Pop", "뽁", pop), ("whoosh", "Whoosh", "휙", whoosh), ("click", "Click", "딸깍", click),
        ("chime", "Chime", "띠링", chime), ("thud", "Thud", "쿵", thud), ("beep", "Beep", "삑", beep), ("clap", "Clap", "짝", clap),
        ("sparkle", "Sparkle", "반짝", sparkle), ("buzzer", "Buzzer", "땡", buzzer),
    ]


def main():
    os.makedirs(OUT, exist_ok=True)
    listing = []
    with tempfile.TemporaryDirectory() as tmp:
        for ident, en, ko, samples in effects():
            peak = max(abs(v) for v in samples) or 1.0
            gain = 10 ** (-3 / 20) / peak
            tail = int(0.01 * RATE)                       # 10 ms fade at the end: no click when the sound stops
            n = len(samples)
            pcm = [max(-1.0, min(1.0, v * gain * min(1.0, (n - i) / tail))) for i, v in enumerate(samples)]
            pcm += [0.0] * max(0, int(0.4 * RATE) - n)    # at least 0.4 s: a shorter piece is too small to hold on the timeline
            n = len(pcm)
            wav = os.path.join(tmp, ident + ".wav")
            with wave.open(wav, "wb") as w:
                w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
                w.writeframes(b"".join(struct.pack("<h", int(v * 32767)) for v in pcm))
            name = f"sfx-{ident}.m4a"
            subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "128000", wav, os.path.join(OUT, name)], check=True)
            listing.append({"id": ident, "file": name, "en": en, "ko": ko, "seconds": round(n / RATE, 2)})
    with open(os.path.join(OUT, "sfx.json"), "w", encoding="utf-8") as f:
        json.dump({"version": 1, "effects": listing}, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(f"{len(listing)} effects in {os.path.normpath(OUT)}")


if __name__ == "__main__":
    sys.exit(main())
