import React, { useState } from "react";
import { TimerRulerCanvas } from "./TimerRulerCanvas";
import { playSoftPop, playTick } from "../utils/soundFx";

export type TransferEntry = {
  id: string;
  name: string;
  meta: string;
  fresh?: boolean;
};

type NotchWorkbenchProps = {
  transfers: TransferEntry[];
  onTriggerSend: () => void;
};

export const NotchWorkbench: React.FC<NotchWorkbenchProps> = ({
  transfers,
  onTriggerSend,
}) => {
  const [notchPage, setNotchPage] = useState<"main" | "timer" | "send">("timer");
  const [minutes, setMinutes] = useState(10);
  const [pullY, setPullY] = useState(0);
  const [dragOverNotch, setDragOverNotch] = useState(false);
  const [sentBadge, setSentBadge] = useState(false);

  // Faithful NotchDesign.pull(for distance): 32 * d / (d + 55)
  function harmonicPull(distance: number) {
    return (32 * distance) / (distance + 55);
  }

  function completeTransfer() {
    playSoftPop();
    setNotchPage("send");
    setSentBadge(true);
    onTriggerSend();
    window.setTimeout(() => setSentBadge(false), 2600);
  }

  return (
    <section id="workbench">
      <div className="page-wrap">
        <div className="section-head reveal">
          <div className="m3-eyebrow">Interactive Notch Stage</div>
          <h2>Touch the notch itself.</h2>
          <p>
            Scrub the horizontal timer dial ruler, test the harmonic pull-down curve, or drag{" "}
            <span className="kbd-pill">Orbit sketch.png</span> directly into the notch and watch it
            land in Material You on Android.
          </p>
        </div>

        <div className="workbench-grid reveal">
          {/* Left: Interactive Mac Desktop & Hardware Notch */}
          <div className="m3-card mac-sandbox">
            <img src="./media/desktop.png" alt="Mac Desktop Stage" className="mac-sandbox-bg" />

            <div
              className={`mac-sandbox-notch ${dragOverNotch ? "drag-over" : ""}`}
              style={{
                transform: `translateX(-50%) translateY(${pullY.toFixed(1)}px) ${dragOverNotch ? "scale(1.025)" : "scale(1)"}`,
              }}
              onDragOver={(e) => {
                e.preventDefault();
                setDragOverNotch(true);
              }}
              onDragLeave={() => setDragOverNotch(false)}
              onDrop={(e) => {
                e.preventDefault();
                setDragOverNotch(false);
                completeTransfer();
              }}
              onWheel={(e) => {
                if (e.deltaY > 12) {
                  setPullY(harmonicPull(Math.min(70, e.deltaY)));
                  window.setTimeout(() => setPullY(0), 280);
                }
              }}
            >
              <div
                style={{
                  display: "flex",
                  alignItems: "center",
                  justifyContent: "space-between",
                  marginBottom: 10,
                  paddingBottom: 8,
                  borderBottom: "1px solid rgba(255,255,255,0.08)",
                }}
              >
                <div style={{ display: "flex", gap: 4 }}>
                  {(
                    [
                      ["timer", "Timer Dial"],
                      ["main", "Quick Tiles"],
                      ["send", "Send Files"],
                    ] as const
                  ).map(([id, label]) => (
                    <button
                      key={id}
                      type="button"
                      className={`notch-tab-btn ${notchPage === id ? "active" : ""}`}
                      onClick={() => {
                        playTick();
                        setNotchPage(id);
                      }}
                    >
                      {label}
                    </button>
                  ))}
                </div>
                <span style={{ fontSize: 11, color: "rgba(255,255,255,0.6)" }}>84%</span>
              </div>

              {notchPage === "timer" && (
                <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
                  <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
                    <button
                      type="button"
                      className="notch-btn"
                      onClick={() => {
                        playTick();
                        setMinutes((m) => Math.max(1, m - 1));
                      }}
                    >
                      −
                    </button>
                    <div
                      style={{
                        fontSize: 34,
                        fontWeight: 700,
                        letterSpacing: "-0.025em",
                        fontVariantNumeric: "tabular-nums",
                      }}
                    >
                      {minutes}:00
                    </div>
                    <button
                      type="button"
                      className="notch-btn"
                      onClick={() => {
                        playTick();
                        setMinutes((m) => Math.min(60, m + 1));
                      }}
                    >
                      +
                    </button>
                  </div>
                  <TimerRulerCanvas minutes={minutes} onChangeMinutes={setMinutes} />
                  <div style={{ display: "flex", justifyContent: "space-between", fontSize: 11, color: "rgba(218,230,226,0.68)" }}>
                    <span>Drag or horizontal-scroll ruler</span>
                    <button
                      type="button"
                      style={{
                        border: 0,
                        background: "transparent",
                        color: "#a8f0d3",
                        cursor: "pointer",
                        fontSize: 11,
                        fontWeight: 600,
                        padding: 0,
                      }}
                      onClick={() => {
                        playSoftPop();
                        setMinutes((m) => (m === 5 ? 10 : 5));
                      }}
                    >
                      Toggle 5:00 ↔ 10:00
                    </button>
                  </div>
                </div>
              )}

              {notchPage === "main" && (
                <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
                  <div className="notch-main-grid">
                    {(
                      [
                        ["Timer", () => setNotchPage("timer"), "M12 9v4l2.5 1.5 M12 5a8 8 0 1 0 0 16 8 8 0 0 0 0-16Z"],
                        ["Keep Awake", () => playSoftPop(), "M17 8h1a4 4 0 1 1 0 8h-1 M3 8h14v9a4 4 0 0 1-4 4H7a4 4 0 0 1-4-4Z"],
                        ["Ring phone", () => playSoftPop(), "M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9 M13.73 21a2 2 0 0 1-3.46 0"],
                        ["Take photo", () => playSoftPop(), "M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3Z"],
                      ] as Array<[string, () => void, string]>
                    ).map(([name, fn, pathD]) => (
                      <button
                        key={name}
                        type="button"
                        className="notch-tile"
                        onClick={fn}
                      >
                        <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                          <path d={pathD} />
                        </svg>
                        <span>{name}</span>
                      </button>
                    ))}
                  </div>
                  <button
                    type="button"
                    className="notch-btn"
                    style={{ width: "100%" }}
                    onClick={() => {
                      playTick();
                      setPullY(harmonicPull(42));
                      window.setTimeout(() => setPullY(0), 340);
                    }}
                  >
                    Test Pull-Down Curve (NotchDesign.pull)
                  </button>
                </div>
              )}

              {notchPage === "send" && (
                <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", padding: "12px 4px" }}>
                  <div style={{ display: "flex", alignItems: "center", gap: 12 }}>
                    <img
                      src="./media/orbit.png"
                      alt="Orbit sketch"
                      style={{ width: 40, height: 40, borderRadius: 9 }}
                    />
                    <div>
                      <div style={{ fontSize: 13.5, fontWeight: 700 }}>Orbit sketch.png</div>
                      <div style={{ fontSize: 11.5, color: sentBadge ? "#a8f0d3" : "rgba(218,230,227,0.68)" }}>
                        {sentBadge ? "Sent to phone · 166 kB · Done" : "Drop file onto notch · Ready"}
                      </div>
                    </div>
                  </div>
                  <button type="button" className="notch-btn tonal" onClick={completeTransfer}>
                    Send Now
                  </button>
                </div>
              )}
            </div>

            {/* Draggable Desktop File Icon */}
            <div
              className="desktop-file-item"
              draggable
              onDragStart={(e) => {
                e.dataTransfer.setData("text/plain", "Orbit sketch.png");
                setNotchPage("send");
              }}
              onClick={completeTransfer}
              title="Drag into the Mac notch above (or click to send)"
            >
              <img src="./media/orbit.png" alt="Orbit sketch.png" className="desktop-file-thumb" />
              <span className="desktop-file-label">Orbit sketch.png</span>
              <span style={{ fontSize: 10.5, color: "var(--md-on-surface-variant)" }}>
                Drag to notch or click
              </span>
            </div>

            <div className="workbench-pill">
              <strong>MacBook Notch</strong>
              <span>Interactive Dial &amp; Drag Target</span>
            </div>
          </div>

          {/* Right: Android Material You Companion Card */}
          <div className="m3-card phone-m3-card">
            <div>
              <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
                <span className="m3-eyebrow" style={{ marginBottom: 0 }}>
                  Android · Dynamic Color
                </span>
                <span style={{ fontSize: 12, fontWeight: 700, color: "var(--md-on-surface-variant)" }}>
                  Transfers
                </span>
              </div>

              <h3 style={{ margin: "14px 0 6px", fontSize: 21, fontWeight: 800, letterSpacing: "-0.02em" }}>
                Arrives on Wi-Fi. Ready offline.
              </h3>
              <p style={{ margin: 0, fontSize: 14, color: "var(--md-on-surface-variant)" }}>
                Drop files from Finder into the Mac notch. Transfers queue gracefully and land
                in your phone’s <strong>Transfers</strong> feed.
              </p>

              <div className="phone-transfers-list">
                {transfers.map((item) => (
                  <div key={item.id} className={`transfer-row ${item.fresh ? "fresh" : ""}`}>
                    <img
                      src="./media/orbit.png"
                      alt=""
                      style={{ width: 36, height: 36, borderRadius: 10, objectFit: "cover" }}
                    />
                    <div style={{ flex: 1, minWidth: 0 }}>
                      <div style={{ fontSize: 13.5, fontWeight: 700, whiteSpace: "nowrap", overflow: "hidden", textOverflow: "ellipsis" }}>
                        {item.name}
                      </div>
                      <div style={{ fontSize: 11.5, opacity: 0.78 }}>
                        {item.meta}
                      </div>
                    </div>
                    <span style={{ fontSize: 14, fontWeight: 700 }}>›</span>
                  </div>
                ))}
              </div>
            </div>

            <button
              type="button"
              className="m3-btn m3-btn-tonal"
              style={{ width: "100%", justifyContent: "space-between" }}
              onClick={completeTransfer}
            >
              <span>Simulate Mac → Android Send</span>
              <span>166 kB ↗</span>
            </button>
          </div>
        </div>
      </div>
    </section>
  );
};
