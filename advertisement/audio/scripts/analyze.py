import sys, numpy as np, librosa
for f in sys.argv[1:]:
    y, sr = librosa.load(f, sr=22050, mono=True)
    tempo, beats = librosa.beat.beat_track(y=y, sr=sr)
    S = np.abs(librosa.stft(y))**2
    fr = librosa.fft_frequencies(sr=sr)
    hi = S[fr>3000].sum()/S.sum()
    cent = librosa.feature.spectral_centroid(y=y, sr=sr).mean()
    rms = librosa.feature.rms(y=y)[0]; t = librosa.times_like(rms, sr=sr)
    # energy per 4s block, dB
    blocks = [20*np.log10(rms[(t>=a)&(t<a+4)].mean()+1e-9) for a in range(0,int(t[-1]),4)]
    print(f"{f}: tempo={float(np.atleast_1d(tempo)[0]):.0f} hi>3k={hi*100:.1f}% centroid={cent:.0f}Hz")
    print("   energy/4s:", " ".join(f"{b:.0f}" for b in blocks))
