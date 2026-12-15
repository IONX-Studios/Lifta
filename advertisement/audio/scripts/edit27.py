# Beat-matched 27 s edit: track intro + jump (same bar phase) into the track's own ending.
import sys, numpy as np, librosa, soundfile as sf
src, out, total = sys.argv[1], sys.argv[2], 27.0
y, sr = librosa.load(src, sr=48000, mono=False)
mono = librosa.to_mono(y)
_, beats = librosa.beat.beat_track(y=librosa.resample(mono, orig_sr=48000, target_sr=22050), sr=22050)
bt0 = librosa.frames_to_time(beats, sr=22050)
k = np.arange(len(bt0)); period, off = np.polyfit(k, bt0, 1)   # steady grid fitted to detected beats
bt = off + period*np.arange(-int(off/period), int(len(mono)/48000/period)+1)
bt = bt[(bt>=0)]
rms = librosa.feature.rms(y=mono, hop_length=1024)[0]; rt = librosa.times_like(rms, sr=48000, hop_length=1024)
db = 20*np.log10(rms+1e-9)
end_t = rt[np.where(db > db.max()-35)[0][-1]] + 0.3        # musical end incl. decay
best=None
for tail in np.arange(4.0, 14.0, 0.25):
    j = np.argmin(abs(bt-(end_t-tail)))                       # tail starts on beat j
    for i in range(len(bt)):
        if (j-i) % 4: continue                                # same beat-in-bar
        L = bt[i] + (end_t-bt[j])
        err = abs(L-total) if L>=total else 99
        if bt[i] > 6 and (best is None or err < best[0]): best=(err,i,j)
err,i,j = best
a, b = int(bt[i]*48000), int(bt[j]*48000)
xf = int(0.03*48000)
head, tl = y[:, :a+xf].copy(), y[:, b-0:].copy()
fo, fi = np.linspace(1,0,xf), np.linspace(0,1,xf)
mix = np.concatenate([head[:, :-xf], head[:, -xf:]*fo + tl[:, :xf]*fi, tl[:, xf:]], axis=1)
n = int(total*48000)
if mix.shape[1] >= n:
    mix = mix[:, :n]; f = int(0.8*48000); mix[:, -f:] *= np.linspace(1,0,f)**2
else:
    mix = np.pad(mix, ((0,0),(0,n-mix.shape[1])))
sf.write(out, mix.T, 48000, subtype='PCM_24')
print(f"{src}: splice {bt[i]:.2f}s -> {bt[j]:.2f}s, natural length {bt[i]+end_t-bt[j]:.2f}s, end_t {end_t:.1f}")
