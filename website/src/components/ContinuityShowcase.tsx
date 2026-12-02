import React, { useState } from "react";
import { playSoftPop, playTick } from "../utils/soundFx";

export const ContinuityShowcase: React.FC = () => {
  const [pasted, setPasted] = useState(false);

  return (
    <section id="continuity">
      <div className="page-wrap">
        <div className="section-head reveal">
          <div className="m3-eyebrow">Real Screen Captures</div>
          <h2>From notch to Android, and straight back to your cursor.</h2>
          <p>
            Every loop below comes directly from our live macOS and Samsung screen captures—paired
            cleanly in native Material You cards.
          </p>
        </div>

        <div className="flow-grid reveal">
          {/* Card 1 */}
          <article className="flow-card">
            <div className="flow-media-stage">
              <video
                src="./media/notch-main-pull.mp4"
                autoPlay
                loop
                muted
                playsInline
                aria-label="Live audio visualizer and pull down to Main page"
              />
            </div>
            <div className="flow-copy">
              <div className="flow-tag">01 · Live Audio &amp; Pull — 5-band visualizer → Main</div>
              <h3>Music, Timer, and Calendar in one pull.</h3>
              <p>
                Hover over the notch to glance at what’s playing, then pull down with a two-finger
                trackpad gesture to jump cleanly between live playback, calendar events, and your
                horizontal timer dial.
              </p>
            </div>
          </article>

          {/* Card 2 */}
          <article className="flow-card">
            <div className="flow-media-stage">
              <video
                src="./media/notch-desktop-send.mp4"
                autoPlay
                loop
                muted
                playsInline
                aria-label="Dragging Orbit sketch.png into the MacBook notch"
              />
            </div>
            <div className="flow-copy">
              <div className="flow-tag">02 · Mac → Android — Drop onto notch</div>
              <h3>Drag any file off your desktop straight into the notch.</h3>
              <p>
                No AirDrop popup dialogs, no cable hunting. Drop files or URLs right onto the
                notched surface to send over Wi-Fi—and queue even when your phone is asleep.
              </p>
            </div>
          </article>

          {/* Card 3 */}
          <article className="flow-card">
            <div className="flow-media-stage">
              <video
                className="phone-portrait"
                src="./media/samsung-receive.mp4"
                autoPlay
                loop
                muted
                playsInline
                aria-label="Samsung Transfers list opening Orbit artwork"
              />
            </div>
            <div className="flow-copy">
              <div className="flow-tag">03 · Samsung Transfers — Orbit sketch.png · 166 kB</div>
              <h3>Full transfer history on Android.</h3>
              <p>
                Open PaperClip on Android to browse completed incoming and outgoing transfers—or
                launch straight into Gallery or share to another app.
              </p>
            </div>
          </article>

          {/* Card 4 */}
          <article className="flow-card">
            <div
              className="flow-media-stage"
              style={{ cursor: "pointer" }}
              onClick={() => {
                playSoftPop();
                setPasted((v) => !v);
              }}
              title="Click to toggle Cmd+V clipboard paste"
            >
              <img
                src={pasted ? "./media/doc-after.png" : "./media/doc-before.png"}
                alt={
                  pasted
                    ? "Orbit artwork pasted into Orbit notes.rtf"
                    : "TextEdit caret waiting for Cmd+V paste"
                }
                style={{
                  transition: "transform 0.35s var(--spring)",
                  transform: pasted ? "scale(1.015)" : "scale(1)",
                }}
              />
              <button
                type="button"
                className="m3-chip-btn primary"
                style={{
                  position: "absolute",
                  right: 16,
                  bottom: 14,
                  zIndex: 6,
                }}
                onClick={(e) => {
                  e.stopPropagation();
                  playTick();
                  setPasted((v) => !v);
                }}
              >
                {pasted ? "Reset ⌘ V" : "Trigger ⌘ V Paste"}
              </button>
            </div>
            <div className="flow-copy">
              <div className="flow-tag">04 · Android → Mac — Copy to Mac → ⌘ V</div>
              <h3>Share on Android. Press ⌘ V on Mac.</h3>
              <p>
                Choose <strong>Copy to Mac</strong> from Android’s share sheet (or hit{" "}
                <span className="kbd-pill">^ ⌘ V</span> to pull directly from unlocked Android
                13+) and paste straight at your cursor.
              </p>
            </div>
          </article>
        </div>
      </div>
    </section>
  );
};
