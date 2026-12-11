"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { ROADMAP_BU_TARGET, ROADMAP_STAGES, ROADMAP_STEPS } from "@/lib/roadmap";

type Ticks = Record<string, true>;
const money = new Intl.NumberFormat("cs-CZ");

export default function RoadmapApp({ initialTicks, initialBu, firstName }: { initialTicks: Ticks; initialBu: number; firstName: string }) {
  const [ticks, setTicks] = useState<Ticks>(initialTicks);
  const [bu, setBu] = useState(initialBu);
  const [calc, setCalc] = useState(500);
  const [saveState, setSaveState] = useState<"saved" | "saving" | "error">("saved");
  const firstRender = useRef(true);

  useEffect(() => {
    if (firstRender.current) { firstRender.current = false; return; }
    setSaveState("saving");
    const timer = setTimeout(async () => {
      try {
        const response = await fetch("/api/roadmap", { method: "PUT", headers: { "content-type": "application/json" }, body: JSON.stringify({ ticks, bu }) });
        setSaveState(response.ok ? "saved" : "error");
      } catch { setSaveState("error"); }
    }, 500);
    return () => clearTimeout(timer);
  }, [ticks, bu]);

  const progress = useMemo(() => {
    const total = ROADMAP_STAGES.reduce((sum, stage) => sum + stage.items.length, 0) + ROADMAP_STEPS.length;
    const done = Object.keys(ticks).length;
    return { total, done: Math.min(done, total) };
  }, [ticks]);

  function toggle(id: string) {
    setTicks((current) => {
      const next = { ...current };
      if (next[id]) delete next[id]; else next[id] = true;
      return next;
    });
  }

  const firstOpen = ROADMAP_STAGES.findIndex((stage) => !stage.items.every((item) => ticks[item.id]));
  const stageViews = ROADMAP_STAGES.map((stage, index) => {
    const done = stage.items.filter((item) => ticks[item.id]).length;
    return { stage, done, full: done === stage.items.length, current: index === firstOpen };
  });
  const left = Math.max(0, ROADMAP_BU_TARGET - bu);

  return (
    <main className="roadmap-page">
      <header className="roadmap-top">
        <div>
          <p className="roadmap-eyebrow">Roadmapa</p>
          <h1>{firstName ? `${firstName}, tohle je tvoje cesta` : "Tvoje cesta"} od Trainee po Financial Consultanta</h1>
        </div>
        <div className="roadmap-overall" aria-live="polite">
          <div><span>Splněno kroků</span><strong>{progress.done} / {progress.total}</strong></div>
          <div className="roadmap-bar"><i style={{ width: `${(progress.done / progress.total) * 100}%` }} /></div>
          <small className={saveState === "error" ? "roadmap-error" : undefined}>{saveState === "saving" ? "Ukládám…" : saveState === "error" ? "Postup se nepodařilo uložit, zkus to znovu." : "Postup se ukládá k tvému účtu."}</small>
        </div>
      </header>

      <section className="roadmap-goal" aria-labelledby="roadmap-goal-title">
        <div>
          <h2 id="roadmap-goal-title">Cíl a odměna</h2>
          <div className="roadmap-chain">
            <div><b>5 analýz</b><span>týdně</span></div><i aria-hidden="true">→</i>
            <div><b>500 BU</b><span>výsledek</span></div><i aria-hidden="true">→</i>
            <div><b>25 000 Kč</b><span>Trainee</span></div>
            <div><b>40 000 Kč</b><span>Fin. Consultant</span></div>
          </div>
          <p className="roadmap-fine">Sazby 50 a 80 Kč za BU vycházejí z částek na osnově: 500 BU je 25 000 Kč u Trainee a 40 000 Kč u Fin. Consultanta.</p>
        </div>
        <div className="roadmap-calc">
          <label htmlFor="roadmap-calc-range">Kolik BU spočítat: <output htmlFor="roadmap-calc-range">{money.format(calc)}</output> BU</label>
          <input id="roadmap-calc-range" type="range" min={0} max={1000} step={10} value={calc} onChange={(event) => setCalc(Number(event.target.value))} />
          <div className="roadmap-pay"><div><span>Trainee, 50 Kč / BU</span><b>{money.format(calc * 50)} Kč</b></div><div><span>Fin. Consultant, 80 Kč / BU</span><b>{money.format(calc * 80)} Kč</b></div></div>
        </div>
      </section>

      <section aria-labelledby="roadmap-stages-title" className="roadmap-block">
        <div className="roadmap-head"><h2 id="roadmap-stages-title">Pět stupňů</h2><p>Odškrtávej, co máš hotové.</p></div>
        <ol className="roadmap-stages">
          {stageViews.map(({ stage, done, full, current }, index) => (
            <li key={stage.id} className={`roadmap-stage${full ? " is-done" : ""}${current ? " is-current" : ""}`}>
              <div className="roadmap-stage-top">
                <div><span>STUPEŇ {index + 1}</span><h3>{stage.name}</h3></div>
                {stage.ratePerBu ? <em title="Sazba za BU odvozená z částek na osnově">{stage.ratePerBu} Kč / BU</em> : null}
              </div>
              {stage.note ? <p className="roadmap-note"><small>rukou připsáno</small><span>{stage.note}</span></p> : null}
              <ul>
                {stage.items.map((item) => (
                  <li key={item.id} className={item.emphasis ? "is-emphasis" : undefined}>
                    <label><input type="checkbox" checked={Boolean(ticks[item.id])} onChange={() => toggle(item.id)} /><span>{item.label}</span></label>
                  </li>
                ))}
              </ul>
              <div className="roadmap-stage-foot">
                <span>{done} z {stage.items.length} hotovo{full ? <b className="roadmap-tag">Hotovo</b> : current ? <b className="roadmap-tag is-here">Právě tady</b> : null}</span>
                <div className="roadmap-bar"><i style={{ width: `${(done / stage.items.length) * 100}%` }} /></div>
              </div>
            </li>
          ))}
        </ol>
      </section>

      <section className="roadmap-time roadmap-block" aria-labelledby="roadmap-time-title">
        <h2 id="roadmap-time-title">Čas a výkon</h2>
        <ol className="roadmap-lane">
          {ROADMAP_STEPS.map((step) => (
            <li key={step.id} className={step.milestone ? "is-milestone" : undefined}>
              <label><input type="checkbox" checked={Boolean(ticks[step.id])} onChange={() => toggle(step.id)} /><span>{step.label}</span></label>
            </li>
          ))}
        </ol>
        <div className="roadmap-tracker">
          <label htmlFor="roadmap-bu">Moje BU</label>
          <div className="roadmap-bar is-mark" aria-hidden="true"><i style={{ width: `${Math.min(100, (bu / ROADMAP_BU_TARGET) * 100)}%` }} /></div>
          <div className="roadmap-tracker-input">
            <input id="roadmap-bu" type="number" inputMode="numeric" min={0} max={100000} value={bu} onChange={(event) => { const value = parseInt(event.target.value, 10); setBu(Number.isNaN(value) || value < 0 ? 0 : Math.min(100000, value)); }} />
            <output htmlFor="roadmap-bu">{bu >= ROADMAP_BU_TARGET ? "Hotovo, 400 BU splněno" : `Zbývá ${money.format(left)} BU`}</output>
          </div>
        </div>
      </section>
    </main>
  );
}
