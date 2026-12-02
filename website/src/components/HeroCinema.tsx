import React, { useRef, useState } from "react";
import { playTick } from "../utils/soundFx";

type HeroCinemaProps = {
  filmRef: React.RefObject<HTMLVideoElement | null>;
  playing: boolean;
  onPlayingChange: (playing: boolean) => void;
  onLevelsUpdate: (levels: number[]) => void;
};

export const HeroCinema: React.FC<HeroCinemaProps> = ({
  filmRef,
  playing,
  onPlayingChange,
  onLevelsUpdate,
}) => {
  const [muted, setMuted] = useState(false);
  const [currentTime, setCurrentTime] = useState(0);
  const [duration, setDuration] = useState(42);
  const analyserRef = useRef<AnalyserNode | null>(null);
  const dataArrayRef = useRef<Uint8Array<ArrayBuffer> | null>(null);

  React.useEffect(() => {
    let raf = 0;
    const step = (ts: number) => {
      const video = filmRef.current;
      if (playing && video && !video.paused) {
        if (analyserRef.current && dataArrayRef.current) {
          analyserRef.current.getByteFrequencyData(dataArrayRef.current);
          const bins = dataArrayRef.current;
          const bands = [2, 6, 12, 22, 36].map((idx) =>
            Math.min(1, Math.max(0.16, (bins[idx] ?? 0) / 210)),
          );
          onLevelsUpdate(bands);
        } else {
          const beat = (ts / 1000) * (108 / 60) * Math.PI * 2;
          onLevelsUpdate([
            0.38 + 0.38 * Math.abs(Math.sin(beat * 0.5)),
            0.52 + 0.42 * Math.abs(Math.sin(beat * 0.5 + 0.7)),
            0.46 + 0.48 * Math.abs(Math.cos(beat)),
            0.34 + 0.36 * Math.abs(Math.sin(beat + 1.2)),
            0.28 + 0.30 * Math.abs(Math.cos(beat * 0.5 + 1.8)),
          ]);
        }
      } else {
        const slow = ts / 1000;
        onLevelsUpdate([
          0.20 + 0.08 * Math.sin(slow * 1.4),
          0.26 + 0.10 * Math.sin(slow * 1.4 + 0.8),
          0.32 + 0.10 * Math.sin(slow * 1.4 + 1.6),
          0.24 + 0.08 * Math.sin(slow * 1.4 + 2.4),
          0.18 + 0.06 * Math.sin(slow * 1.4 + 3.2),
        ]);
      }
      raf = requestAnimationFrame(step);
    };
    raf = requestAnimationFrame(step);
    return () => cancelAnimationFrame(raf);
  }, [playing, filmRef, onLevelsUpdate]);

  function bindAnalyserIfPossible() {
    const video = filmRef.current;
    if (!video || analyserRef.current) return;
    try {
      const AudioCtx =
        window.AudioContext ||
        (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
      if (!AudioCtx) return;
      const ctx = new AudioCtx();
      const source = ctx.createMediaElementSource(video);
      const analyser = ctx.createAnalyser();
      analyser.fftSize = 128;
      source.connect(analyser);
      analyser.connect(ctx.destination);
      analyserRef.current = analyser;
      dataArrayRef.current = new Uint8Array(new ArrayBuffer(analyser.frequencyBinCount));
    } catch {
      // Safe fallback to beat-locked pulse
    }
  }

  function togglePlay() {
    const v = filmRef.current;
    if (!v) return;
    playTick();
    bindAnalyserIfPossible();
    if (v.paused) {
      v.play().catch(() => {});
    } else {
      v.pause();
    }
  }

  function formatSec(sec: number) {
    const m = Math.floor(sec / 60);
    const s = Math.floor(sec % 60);
    return `${m}:${String(s).padStart(2, "0")}`;
  }

  const pct = duration > 0 ? Math.min(100, (currentTime / duration) * 100) : 0;

  return (
    <section id="film" style={{ paddingTop: 18 }}>
      <div className="page-wrap">
        <div className="hero-split">
          <div className="hero-copy-card">
            <div className="m3-eyebrow">macOS 14+ · Android 9+</div>
            <h1>Your MacBook notch, paired with Android.</h1>
            <p className="lead">
              A home for music, calendar, and your timer in your Mac notch. Pair an Android phone
              over Wi-Fi and Bluetooth to pass files, links, and clipboard images between screens.
            </p>

            <div className="cta-row">
              <a
                className="m3-btn m3-btn-filled"
                href="https://github.com/Rtx09x/paperclip"
                target="_blank"
                rel="noopener noreferrer"
              >
                <span>Get on GitHub ↗</span>
              </a>
              <button
                type="button"
                className="m3-btn m3-btn-tonal"
                onClick={() => {
                  const v = filmRef.current;
                  if (v) {
                    bindAnalyserIfPossible();
                    if (v.paused) v.play().catch(() => {});
                    else v.pause();
                  }
                }}
              >
                <span>{playing ? "Pause Film" : `Watch Film · ${formatSec(duration)}`}</span>
              </button>
              <a className="m3-btn m3-btn-outlined" href="#workbench">
                Try Notch
              </a>
            </div>
          </div>

          <div id="cinema-stage" className="cinema-card">
            <div className="cinema-video-shell">
              <video
                ref={filmRef}
                className="cinema-video"
                src="./media/PaperClip.mp4"
                playsInline
                poster="./media/launch-poster.jpg"
                preload="metadata"
                muted={muted}
                onClick={togglePlay}
                onPlay={() => onPlayingChange(true)}
                onPause={() => onPlayingChange(false)}
                onEnded={() => onPlayingChange(false)}
                onLoadedMetadata={(e) => setDuration(e.currentTarget.duration || 42)}
                onTimeUpdate={(e) => setCurrentTime(e.currentTarget.currentTime)}
              />
            </div>

            <div className="cinema-controls">
              <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                <button type="button" className="m3-chip-btn primary" onClick={togglePlay}>
                  {playing ? "Pause" : currentTime > 0.2 ? "Resume" : "Play"}
                </button>
                <button
                  type="button"
                  className="m3-chip-btn"
                  onClick={() => {
                    playTick();
                    const v = filmRef.current;
                    if (!v) return;
                    v.currentTime = 0;
                    bindAnalyserIfPossible();
                    v.play().catch(() => {});
                  }}
                >
                  Restart
                </button>
                <button
                  type="button"
                  className="m3-chip-btn tonal"
                  onClick={() => {
                    playTick();
                    setMuted((m) => !m);
                  }}
                >
                  {muted ? "Unmute" : "Sound"}
                </button>
              </div>

              <div
                className="cinema-scrubber"
                onClick={(e) => {
                  const v = filmRef.current;
                  if (!v || !duration) return;
                  const rect = e.currentTarget.getBoundingClientRect();
                  const ratio = Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width));
                  v.currentTime = ratio * duration;
                  setCurrentTime(v.currentTime);
                }}
                title="Seek video"
              >
                <div className="cinema-scrubber-fill" style={{ width: `${pct}%` }} />
              </div>

              <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
                <span className="hud-time">
                  {formatSec(currentTime)} / {formatSec(duration)}
                </span>
                <button
                  type="button"
                  className="m3-chip-btn"
                  onClick={() => {
                    const v = filmRef.current;
                    if (v?.requestFullscreen) v.requestFullscreen().catch(() => {});
                  }}
                >
                  Full
                </button>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
};
