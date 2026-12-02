import React, { useCallback, useEffect, useRef, useState } from "react";
import { LivingNotch } from "./components/LivingNotch";
import { HeroCinema } from "./components/HeroCinema";
import { NotchWorkbench, type TransferEntry } from "./components/NotchWorkbench";
import { ContinuityShowcase } from "./components/ContinuityShowcase";
import { SpecsAndFooter } from "./components/SpecsAndFooter";
import { playTick } from "./utils/soundFx";

export type SeedTheme = "tide" | "sunbeam" | "orbit";
export type ColorMode = "light" | "dark";

const INITIAL_TRANSFERS: TransferEntry[] = [
  { id: "deck", name: "Orbit deck.png", meta: "From Mac · Completed · 164 kB" },
  { id: "pdf", name: "Orbit study.pdf", meta: "To Mac · Completed · 55 kB" },
];

export const App: React.FC = () => {
  const filmRef = useRef<HTMLVideoElement | null>(null);
  const [filmPlaying, setFilmPlaying] = useState(false);
  const [filmLevels, setFilmLevels] = useState<number[]>([0.24, 0.34, 0.42, 0.3, 0.2]);
  const [activeSectionLabel, setActiveSectionLabel] = useState("Film");
  const [transfers, setTransfers] = useState<TransferEntry[]>(INITIAL_TRANSFERS);
  const [transferredCount, setTransferredCount] = useState(0);
  const [seed, setSeed] = useState<SeedTheme>("tide");
  const [mode, setMode] = useState<ColorMode>("light");

  // Sync Material You data-seed and data-mode directly onto <html>
  useEffect(() => {
    document.documentElement.dataset.seed = seed;
    document.documentElement.dataset.mode = mode;
  }, [seed, mode]);

  // Smooth reveal-on-scroll + living notch active-section label (zero scroll hijacking)
  useEffect(() => {
    const revealEls = Array.from(document.querySelectorAll(".reveal"));
    const revealObs = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (entry.isIntersecting) {
            entry.target.classList.add("visible");
          }
        }
      },
      { threshold: 0.1, rootMargin: "0px 0px -32px 0px" },
    );
    revealEls.forEach((el) => revealObs.observe(el));

    const sectionLabels: Array<[string, string]> = [
      ["film", "Film"],
      ["workbench", "Notch"],
      ["continuity", "Continuity"],
      ["specs", "Design"],
      ["build", "Open Source"],
    ];

    const secObs = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((e) => e.isIntersecting)
          .sort((a, b) => b.intersectionRatio - a.intersectionRatio)[0];
        if (visible?.target.id) {
          const match = sectionLabels.find(([id]) => id === visible.target.id);
          if (match) setActiveSectionLabel(match[1]);
        }
      },
      { threshold: [0.25, 0.55] },
    );
    for (const [id] of sectionLabels) {
      const el = document.getElementById(id);
      if (el) secObs.observe(el);
    }

    return () => {
      revealObs.disconnect();
      secObs.disconnect();
    };
  }, []);

  const handleToggleFilmPlay = useCallback(() => {
    const v = filmRef.current;
    if (!v) return;
    if (v.paused) {
      v.play().catch(() => {});
    } else {
      v.pause();
    }
  }, []);

  const handleJumpToFilm = useCallback(() => {
    document.getElementById("cinema-stage")?.scrollIntoView({ behavior: "smooth", block: "center" });
  }, []);

  const handleSimulateTransfer = useCallback(() => {
    setTransferredCount((n) => {
      const nextNum = n + 1;
      const item: TransferEntry = {
        id: `orbit-${Date.now()}`,
        name: "Orbit sketch.png",
        meta: `From Mac · Just now · 166 kB (#${nextNum})`,
        fresh: true,
      };
      setTransfers((prev) => [item, ...prev.slice(0, 3).map((x) => ({ ...x, fresh: false }))]);
      return nextNum;
    });
  }, []);

  return (
    <>
      <LivingNotch
        activeSectionLabel={activeSectionLabel}
        filmPlaying={filmPlaying}
        filmLevels={filmLevels}
        onToggleFilmPlay={handleToggleFilmPlay}
        onJumpToFilm={handleJumpToFilm}
        transferredCount={transferredCount}
        onSimulateDrop={handleSimulateTransfer}
      />

      {/* Material You Top Bar with Brand Pill & Dynamic Palette Seed Strip */}
      <header className="page-wrap">
        <div className="topbar-row">
          <a href="#film" className="brand-chip">
            <img src="./media/tide-icon.svg" alt="" />
            <span>PaperClip</span>
          </a>

          <div className="theme-controls" role="group" aria-label="Material You palette theme">
            <span className="seed-label">Material You</span>
            {(
              [
                ["tide", "Tide", "#1f5c49"],
                ["sunbeam", "Sunbeam", "#a85424"],
                ["orbit", "Orbit", "#265796"],
              ] as const
            ).map(([id, label, swatch]) => (
              <button
                key={id}
                type="button"
                className={`seed-pill ${seed === id ? "active" : ""}`}
                onClick={() => {
                  playTick();
                  setSeed(id);
                }}
              >
                <span className="seed-swatch" style={{ background: swatch }} />
                <span>{label}</span>
              </button>
            ))}

            <button
              type="button"
              className="mode-btn"
              onClick={() => {
                playTick();
                setMode((m) => (m === "light" ? "dark" : "light"));
              }}
              aria-label="Toggle Light and Dark Material theme"
            >
              {mode === "light" ? "Dark" : "Light"}
            </button>
          </div>
        </div>
      </header>

      <main>
        <HeroCinema
          filmRef={filmRef}
          playing={filmPlaying}
          onPlayingChange={setFilmPlaying}
          onLevelsUpdate={setFilmLevels}
        />

        <NotchWorkbench
          transfers={transfers}
          onTriggerSend={handleSimulateTransfer}
        />

        <ContinuityShowcase />

        <SpecsAndFooter />
      </main>
    </>
  );
};
