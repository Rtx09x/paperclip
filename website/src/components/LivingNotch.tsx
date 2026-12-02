import React, { useEffect, useState } from "react";
import { TimerRulerCanvas } from "./TimerRulerCanvas";
import { playSoftPop, playTick } from "../utils/soundFx";

export type NotchTab = "main" | "music" | "timer" | "drop";

type LivingNotchProps = {
  activeSectionLabel: string;
  filmPlaying: boolean;
  filmLevels: number[];
  onToggleFilmPlay: () => void;
  onJumpToFilm: () => void;
  transferredCount: number;
  onSimulateDrop: () => void;
};

export const LivingNotch: React.FC<LivingNotchProps> = ({
  activeSectionLabel,
  filmPlaying,
  filmLevels,
  onToggleFilmPlay,
  onJumpToFilm,
  transferredCount,
  onSimulateDrop,
}) => {
  const [expanded, setExpanded] = useState(false);
  const [tab, setTab] = useState<NotchTab>("main");
  const [keepAwake, setKeepAwake] = useState(false);
  const [ringing, setRinging] = useState(false);
  const [photoFlash, setPhotoFlash] = useState(false);
  const [minutes, setMinutes] = useState(5);
  const [remainingSec, setRemainingSec] = useState(5 * 60);
  const [timerRunning, setTimerRunning] = useState(false);
  const [dropActive, setDropActive] = useState(false);

  useEffect(() => {
    if (!timerRunning) return;
    const id = window.setInterval(() => {
      setRemainingSec((prev) => {
        if (prev <= 1) {
          setTimerRunning(false);
          playSoftPop();
          return 0;
        }
        return prev - 1;
      });
    }, 1000);
    return () => window.clearInterval(id);
  }, [timerRunning]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape" && expanded) setExpanded(false);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [expanded]);

  function selectMinutes(next: number) {
    setMinutes(next);
    if (!timerRunning) setRemainingSec(next * 60);
  }

  function formatTimer(sec: number) {
    const m = Math.floor(sec / 60);
    const s = sec % 60;
    return `${m}:${String(s).padStart(2, "0")}`;
  }

  function handleRing() {
    playSoftPop();
    setRinging((v) => !v);
  }

  function handlePhoto() {
    playSoftPop();
    setPhotoFlash(true);
    window.setTimeout(() => setPhotoFlash(false), 1400);
  }

  return (
    <div className="notch-dock" aria-label="PaperClip Living Notch">
      <div
        className={`notch-shell ${expanded ? "expanded" : "closed"}`}
        onDragOver={(e) => {
          e.preventDefault();
          if (!expanded) setExpanded(true);
          setTab("drop");
          setDropActive(true);
        }}
        onDragLeave={() => setDropActive(false)}
        onDrop={(e) => {
          e.preventDefault();
          setDropActive(false);
          playSoftPop();
          onSimulateDrop();
        }}
      >
        <div
          className="notch-compact-bar"
          onClick={() => {
            playTick();
            setExpanded((v) => !v);
          }}
          title="Click to open PaperClip Notch"
        >
          <div className="notch-ear-left">
            <img src="./media/tide-icon.svg" alt="" className="notch-ear-icon" />
            <span>PaperClip</span>
          </div>

          <div className="notch-ear-right">
            <span className="notch-section-badge">
              {ringing ? "Ringing" : timerRunning ? formatTimer(remainingSec) : activeSectionLabel}
            </span>
            <div className="eq-bars" aria-hidden="true">
              {filmLevels.map((lvl, idx) => (
                <span
                  key={idx}
                  className="eq-bar"
                  style={{
                    height: `${3 + Math.round(lvl * 12)}px`,
                    opacity: filmPlaying ? 0.98 : 0.55,
                  }}
                />
              ))}
            </div>
          </div>
        </div>

        {expanded && (
          <div className="notch-body">
            <div className="notch-header-strip">
              <div className="notch-tabs" role="tablist">
                {(
                  [
                    ["main", "Main"],
                    ["music", "Music"],
                    ["timer", "Timer"],
                    ["drop", "Transfers"],
                  ] as const
                ).map(([id, label]) => (
                  <button
                    key={id}
                    type="button"
                    role="tab"
                    aria-selected={tab === id}
                    className={`notch-tab-btn ${tab === id ? "active" : ""}`}
                    onClick={() => {
                      playTick();
                      setTab(id);
                    }}
                  >
                    {label}
                  </button>
                ))}
              </div>
              <button
                type="button"
                className="notch-close-pill"
                onClick={() => {
                  playTick();
                  setExpanded(false);
                }}
              >
                Close
              </button>
            </div>

            {tab === "main" && (
              <>
                <div className="notch-status-line">
                  <span>
                    <span className="status-dot" />
                    {photoFlash
                      ? "Compressed photo copied to Mac clipboard"
                      : ringing
                        ? "Ringing paired Android over Bluetooth…"
                        : keepAwake
                          ? "Keep Awake active — idle sleep prevented"
                          : "Samsung · Wi-Fi + Bluetooth ready"}
                  </span>
                  <span style={{ fontVariantNumeric: "tabular-nums" }}>84%</span>
                </div>

                <div className="notch-main-grid">
                  <button
                    type="button"
                    className={`notch-tile ${timerRunning ? "active" : ""}`}
                    onClick={() => {
                      playTick();
                      setTab("timer");
                    }}
                  >
                    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <circle cx="12" cy="13" r="8" />
                      <path d="M12 9v4l2.5 1.5" />
                      <path d="M9.5 2h5" />
                    </svg>
                    <span>{timerRunning ? formatTimer(remainingSec) : "Timer"}</span>
                  </button>

                  <button
                    type="button"
                    className={`notch-tile ${keepAwake ? "active" : ""}`}
                    onClick={() => {
                      playSoftPop();
                      setKeepAwake((v) => !v);
                    }}
                  >
                    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <path d="M17 8h1a4 4 0 1 1 0 8h-1" />
                      <path d="M3 8h14v9a4 4 0 0 1-4 4H7a4 4 0 0 1-4-4Z" />
                    </svg>
                    <span>{keepAwake ? "Awake On" : "Keep Awake"}</span>
                  </button>

                  <button
                    type="button"
                    className={`notch-tile ${ringing ? "active" : ""}`}
                    onClick={handleRing}
                  >
                    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      {ringing ? (
                        <rect x="6" y="6" width="12" height="12" rx="2" fill="currentColor" />
                      ) : (
                        <>
                          <path d="M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9" />
                          <path d="M13.73 21a2 2 0 0 1-3.46 0" />
                        </>
                      )}
                    </svg>
                    <span>{ringing ? "Stop ring" : "Ring phone"}</span>
                  </button>

                  <button
                    type="button"
                    className={`notch-tile ${photoFlash ? "active" : ""}`}
                    onClick={handlePhoto}
                  >
                    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <path d="M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3Z" />
                      <circle cx="12" cy="13" r="3" />
                    </svg>
                    <span>Take photo</span>
                  </button>
                </div>
              </>
            )}

            {tab === "music" && (
              <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
                <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
                  <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
                    <img
                      src="./media/orbit.png"
                      alt="Orbit artwork"
                      style={{ width: 42, height: 42, borderRadius: 10, objectFit: "cover" }}
                    />
                    <div>
                      <div style={{ fontSize: 13.5, fontWeight: 700 }}>Fou</div>
                      <div style={{ fontSize: 11.5, color: "rgba(222,232,228,0.68)" }}>
                        L’Impératrice · 108 BPM
                      </div>
                    </div>
                  </div>
                  <div className="eq-bars" style={{ height: 22 }}>
                    {filmLevels.map((lvl, idx) => (
                      <span
                        key={idx}
                        className="eq-bar"
                        style={{
                          height: `${4 + Math.round(lvl * 16)}px`,
                          background: "#8bd4b8",
                        }}
                      />
                    ))}
                  </div>
                </div>

                <button
                  type="button"
                  className="notch-btn tonal"
                  style={{ width: "100%" }}
                  onClick={() => {
                    playTick();
                    onToggleFilmPlay();
                    onJumpToFilm();
                  }}
                >
                  {filmPlaying ? "Pause Launch Film" : "Play Launch Film"}
                </button>
              </div>
            )}

            {tab === "timer" && (
              <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
                <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
                  <button
                    type="button"
                    className="notch-btn"
                    onClick={() => {
                      playTick();
                      selectMinutes(Math.max(1, minutes - 1));
                    }}
                  >
                    −
                  </button>
                  <div style={{ fontSize: 28, fontWeight: 700, fontVariantNumeric: "tabular-nums", letterSpacing: "-0.02em" }}>
                    {formatTimer(timerRunning ? remainingSec : minutes * 60)}
                  </div>
                  <button
                    type="button"
                    className="notch-btn"
                    onClick={() => {
                      playTick();
                      selectMinutes(Math.min(60, minutes + 1));
                    }}
                  >
                    +
                  </button>
                </div>

                <TimerRulerCanvas minutes={minutes} onChangeMinutes={selectMinutes} />

                <div style={{ display: "flex", gap: 8 }}>
                  <button
                    type="button"
                    className="notch-btn tonal"
                    style={{ flex: 1 }}
                    onClick={() => {
                      playSoftPop();
                      if (!timerRunning) {
                        setRemainingSec((prev) => (prev === 0 ? minutes * 60 : prev));
                      }
                      setTimerRunning((v) => !v);
                    }}
                  >
                    {timerRunning ? "Pause" : "Start"}
                  </button>
                  <button
                    type="button"
                    className="notch-btn"
                    onClick={() => {
                      playTick();
                      setTimerRunning(false);
                      setRemainingSec(minutes * 60);
                    }}
                  >
                    Reset
                  </button>
                </div>
              </div>
            )}

            {tab === "drop" && (
              <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
                <div
                  style={{
                    borderRadius: 18,
                    border: dropActive
                      ? "1.5px dashed #a8f0d3"
                      : "1px dashed rgba(255, 255, 255, 0.22)",
                    background: dropActive ? "rgba(168, 240, 211, 0.14)" : "rgba(255, 255, 255, 0.05)",
                    padding: "12px 14px",
                    display: "flex",
                    alignItems: "center",
                    justifyContent: "space-between",
                    gap: 12,
                  }}
                >
                  <div>
                    <div style={{ fontSize: 12.5, fontWeight: 700 }}>Send files to phone</div>
                    <div style={{ fontSize: 11, color: "rgba(218, 228, 224, 0.68)" }}>
                      {transferredCount > 0
                        ? `Orbit sketch.png queued (${transferredCount} sent)`
                        : "Drag a file here or click Send"}
                    </div>
                  </div>
                  <button
                    type="button"
                    className="notch-btn tonal"
                    onClick={() => {
                      playSoftPop();
                      onSimulateDrop();
                    }}
                  >
                    Send Orbit
                  </button>
                </div>
              </div>
            )}

            <div className="notch-quick-links">
              <a href="#film" onClick={() => setExpanded(false)}>Film</a>
              <a href="#workbench" onClick={() => setExpanded(false)}>Try Notch</a>
              <a href="#continuity" onClick={() => setExpanded(false)}>Continuity</a>
              <a href="#build" onClick={() => setExpanded(false)}>Build</a>
              <a href="https://github.com/Rtx09x/paperclip" target="_blank" rel="noopener noreferrer">
                GitHub ↗
              </a>
            </div>
          </div>
        )}
      </div>
    </div>
  );
};
