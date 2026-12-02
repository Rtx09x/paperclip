import React, { useEffect, useRef } from "react";
import { playTick } from "../utils/soundFx";

type TimerRulerCanvasProps = {
  minutes: number;
  onChangeMinutes: (next: number) => void;
  min?: number;
  max?: number;
};

/**
 * Interactive horizontal ruler ported directly from PaperClip's NotchTimerRuler.swift
 * (tickSpacing = 13px, labeled 1 & multiples of 5, Tide mint center indicator).
 */
export const TimerRulerCanvas: React.FC<TimerRulerCanvasProps> = ({
  minutes,
  onChangeMinutes,
  min = 1,
  max = 60,
}) => {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const posRef = useRef<number>(minutes);
  const draggingRef = useRef(false);
  const lastXRef = useRef(0);
  const tickSpacing = 13;

  useEffect(() => {
    if (!draggingRef.current) {
      posRef.current = minutes;
      draw();
    }
  });

  function draw() {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const dpr = window.devicePixelRatio || 1;
    const width = canvas.clientWidth || 280;
    const height = 38;
    if (canvas.width !== Math.round(width * dpr) || canvas.height !== Math.round(height * dpr)) {
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
    }
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    ctx.save();
    ctx.scale(dpr, dpr);
    ctx.clearRect(0, 0, width, height);

    const midpoint = width / 2;
    const center = posRef.current;
    const ticksEitherSide = Math.ceil(midpoint / tickSpacing) + 1;
    const low = Math.max(min, Math.floor(center) - ticksEitherSide);
    const high = Math.min(max, Math.ceil(center) + ticksEitherSide);

    for (let tick = low; tick <= high; tick++) {
      const x = midpoint + (tick - center) * tickSpacing;
      const labeled = tick === min || tick % 5 === 0;
      const tickH = labeled ? 13 : 7;
      const opacity = Math.min(1, Math.max(0, (midpoint - Math.abs(x - midpoint)) / 32));
      ctx.fillStyle = `rgba(255,255,255,${(opacity * (labeled ? 0.56 : 0.28)).toFixed(3)})`;
      ctx.beginPath();
      ctx.roundRect(x - 0.6, 17 - tickH, 1.2, tickH, 0.6);
      ctx.fill();

      if (labeled) {
        ctx.fillStyle = `rgba(195,212,208,${(opacity * 0.72).toFixed(3)})`;
        ctx.font = '500 9.5px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif';
        ctx.textAlign = "center";
        ctx.fillText(String(tick), x, 31);
      }
    }

    // PaperClip Tide Mint center needle
    ctx.fillStyle = "#72dfc5";
    ctx.beginPath();
    ctx.roundRect(midpoint - 1.1, 0, 2.2, 20, 1.1);
    ctx.fill();
    ctx.restore();
  }

  function applyDeltaPx(dx: number) {
    const next = Math.min(max, Math.max(min, posRef.current - dx / tickSpacing));
    posRef.current = next;
    draw();
    const rounded = Math.round(next);
    if (rounded !== minutes) {
      playTick();
      onChangeMinutes(rounded);
    }
  }

  return (
    <canvas
      ref={canvasRef}
      style={{
        width: "100%",
        height: 38,
        display: "block",
        cursor: "ew-resize",
        touchAction: "none",
      }}
      onPointerDown={(e) => {
        draggingRef.current = true;
        lastXRef.current = e.clientX;
        (e.currentTarget as HTMLCanvasElement).setPointerCapture(e.pointerId);
      }}
      onPointerMove={(e) => {
        if (!draggingRef.current) return;
        const dx = e.clientX - lastXRef.current;
        lastXRef.current = e.clientX;
        applyDeltaPx(dx);
      }}
      onPointerUp={(e) => {
        if (!draggingRef.current) return;
        draggingRef.current = false;
        posRef.current = minutes;
        draw();
        try {
          (e.currentTarget as HTMLCanvasElement).releasePointerCapture(e.pointerId);
        } catch {
          // ignore
        }
      }}
      onWheel={(e) => {
        // Horizontal trackpad scrub inside ruler (just like PaperClip macOS notch!)
        if (Math.abs(e.deltaX) > Math.abs(e.deltaY)) {
          e.preventDefault();
          applyDeltaPx(-e.deltaX * 0.45);
        }
      }}
    />
  );
};
