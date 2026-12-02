import React from "react";

const SPEC_CARDS = [
  {
    title: "Wi-Fi + Bluetooth Handoff",
    body: "Bluetooth carries small instant controls—clipboard text, media keys, ringing your phone, and compressed photos. Wi-Fi handles ordinary file transfers at local speed.",
    path: "M5 12.55a11 11 0 0 1 14.08 0 M1.42 9a16 16 0 0 1 21.16 0 M8.53 16.11a6 6 0 0 1 6.95 0 M12 20h.01",
    highlight: false,
  },
  {
    title: "On-Device Audio Visualizer",
    body: "The optional system visualizer reduces playback levels to 5 bars entirely in memory. Nothing is recorded, stored, or transmitted.",
    path: "M4 10v4 M8 6v12 M12 4v16 M16 7v10 M20 10v4",
    highlight: true,
  },
  {
    title: "Two-Finger Notch Navigation",
    body: "Hover to reveal the notch, swipe down cleanly with two fingers to cycle pages, and swipe up to retract flush behind your MacBook bezel.",
    path: "M12 5v14 M5 12l7 7 7-7",
    highlight: false,
  },
  {
    title: "Call & Notification Mirroring",
    body: "Enable call controls and notification access on Android so the notch shows who’s calling and quick actions while call audio stays on your phone.",
    path: "M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72",
    highlight: false,
  },
  {
    title: "Pair via Local QR Code",
    body: "Put both devices on the same Wi-Fi, choose Pair a Phone in the notch, and scan from Android—or enter the local address directly.",
    path: "M3 3h7v7H3z M14 3h7v7h-7z M3 14h7v7H3z M14 14h3v3h-3z M19 19h2v2h-2z",
    highlight: true,
  },
  {
    title: "Camera & Ring Shortcuts",
    body: "Ping an Android phone across the room or snap a quick compressed photo directly into your Mac clipboard from the Main tile grid.",
    path: "M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3Z M12 13a3 3 0 1 0 0-.01",
    highlight: false,
  },
] as const;

export const SpecsAndFooter: React.FC = () => {
  return (
    <>
      <section id="specs">
        <div className="page-wrap">
          <div className="section-head reveal">
            <div className="m3-eyebrow">Architecture &amp; Privacy</div>
            <h2>Fast on both radios. Local by design.</h2>
            <p>
              Built natively in Swift for macOS and Kotlin with Material 3 Expressive &amp; Dynamic
              Color on Android—no cloud middleman.
            </p>
          </div>

          <div className="specs-grid reveal">
            {SPEC_CARDS.map((card) => (
              <div key={card.title} className={`spec-card ${card.highlight ? "tonal-accent" : ""}`}>
                <div className="spec-icon-pill">
                  <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                    <path d={card.path} />
                  </svg>
                </div>
                <h3>{card.title}</h3>
                <p>{card.body}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      <section id="build">
        <div className="page-wrap">
          <div className="install-card reveal">
            <div>
              <div className="m3-eyebrow" style={{ background: "var(--md-surface-lowest)", color: "var(--md-on-surface)" }}>
                Open Source
              </div>
              <h2
                style={{
                  margin: "12px 0",
                  fontSize: "clamp(28px, 3.6vw, 40px)",
                  fontWeight: 800,
                  letterSpacing: "-0.03em",
                  lineHeight: 1.08,
                }}
              >
                Runs on macOS 14+ &amp; Android 9+.
              </h2>
              <p style={{ margin: "0 0 24px", fontSize: 15.5, opacity: 0.88 }}>
                Clone the repository, build both native apps locally on macOS 15+ (Command Line
                Tools / Xcode, JDK 17+, Android SDK 35), and pair on your Wi-Fi in seconds.
              </p>
              <div style={{ display: "flex", gap: 10, flexWrap: "wrap" }}>
                <a
                  className="m3-btn m3-btn-filled"
                  href="https://github.com/Rtx09x/paperclip"
                  target="_blank"
                  rel="noopener noreferrer"
                >
                  Open Rtx09x/paperclip ↗
                </a>
                <a
                  className="m3-btn m3-btn-outlined"
                  href="https://buymeacoffee.com/rtx09x"
                  target="_blank"
                  rel="noopener noreferrer"
                >
                  Support Project ↗
                </a>
              </div>
            </div>

            <div className="code-box" aria-label="Local build commands">
              <div><span className="code-comment"># Clone &amp; build Mac app</span></div>
              <div>git clone https://github.com/Rtx09x/paperclip.git</div>
              <div>cd paperclip</div>
              <div>./scripts/build-mac.sh</div>
              <div>open dist/PaperClip.app</div>
              <div style={{ marginTop: 10 }}><span className="code-comment"># Build Android APK</span></div>
              <div>./android/gradlew -p android :app:assembleDebug</div>
            </div>
          </div>

          <footer className="site-footer">
            <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
              <img src="./media/tide-icon.svg" alt="" style={{ width: 22, height: 22, borderRadius: 6 }} />
              <span>PaperClip · Built for MacBook &amp; Android</span>
            </div>
            <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
              <a href="#film">Launch Film</a>
              <a href="#workbench">Try Notch</a>
              <a href="#continuity">Continuity</a>
              <a href="https://github.com/Rtx09x/paperclip" target="_blank" rel="noopener noreferrer">
                GitHub ↗
              </a>
              <a href="https://buymeacoffee.com/rtx09x" target="_blank" rel="noopener noreferrer">
                Support ↗
              </a>
            </div>
          </footer>
        </div>
      </section>
    </>
  );
};
