"use client";

import { useEffect, useRef, useState } from "react";
import { ROADMAP_BU_TARGET, ROADMAP_STAGES, ROADMAP_STEPS } from "@/lib/roadmap";

type Ticks = Record<string, true>;
export type Newcomer = {
  id: string;
  name: string;
  email: string | null;
  ticks: Ticks;
  bu: number;
  claimed_user_id: string | null;
  owner_id: string;
  created_at: string;
};
const money = new Intl.NumberFormat("cs-CZ");

async function send(method: string, body: unknown) {
  const response = await fetch("/api/newcomers", { method, headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
  const result = (await response.json().catch(() => ({}))) as { error?: string; newcomer?: Newcomer };
  return { ok: response.ok, error: result.error, newcomer: result.newcomer };
}

export default function RoadmapApp({ initialNewcomers, currentUserId, canCreate, loadError, owners }: { initialNewcomers: Newcomer[]; currentUserId: string; canCreate: boolean; loadError: boolean; owners: { id: string; name: string }[] }) {
  const [newcomers, setNewcomers] = useState<Newcomer[]>(initialNewcomers);
  const [selectedId, setSelectedId] = useState<string | null>(initialNewcomers[0]?.id ?? null);
  const [draftName, setDraftName] = useState("");
  const [ownerId, setOwnerId] = useState(currentUserId);
  const [draftEmail, setDraftEmail] = useState("");
  const [error, setError] = useState(loadError ? "Roadmapu se nepodařilo načíst." : "");
  const [adding, setAdding] = useState(false);
  const [saveState, setSaveState] = useState<"saved" | "saving" | "error">("saved");
  const [calc, setCalc] = useState(500);
  const [emailDraft, setEmailDraft] = useState<string | null>(null);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const dirty = useRef<{ id: string; ticks: Ticks; bu: number } | null>(null);
  const selected = newcomers.find((item) => item.id === selectedId) ?? null;

  useEffect(() => {
    const timer = setTimeout(async () => {
      const pending = dirty.current;
      if (!pending) return;
      dirty.current = null;
      const result = await send("PATCH", pending).catch(() => ({ ok: false } as { ok: boolean }));
      setSaveState(result.ok ? "saved" : "error");
    }, 500);
    return () => clearTimeout(timer);
  }, [newcomers]);

  function change(id: string, patch: Partial<Pick<Newcomer, "ticks" | "bu">>) {
    setNewcomers((list) => list.map((item) => {
      if (item.id !== id) return item;
      const next = { ...item, ...patch };
      dirty.current = { id, ticks: next.ticks, bu: next.bu };
      return next;
    }));
    setSaveState("saving");
  }
  function toggle(itemId: string) {
    if (!selected) return;
    const ticks = { ...selected.ticks };
    if (ticks[itemId]) delete ticks[itemId]; else ticks[itemId] = true;
    change(selected.id, { ticks });
  }

  async function add() {
    if (!draftName.trim()) return setError("Doplň jméno nováčka.");
    setAdding(true); setError("");
    const result = await send("POST", { name: draftName, email: draftEmail, ownerId });
    setAdding(false);
    if (!result.ok || !result.newcomer) return setError(result.error || "Nováčka se nepodařilo přidat.");
    setNewcomers((list) => [result.newcomer as Newcomer, ...list]);
    setSelectedId(result.newcomer.id); setDraftName(""); setDraftEmail("");
  }
  async function saveEmail() {
    if (!selected || emailDraft === null) return;
    setError("");
    const result = await send("PATCH", { id: selected.id, email: emailDraft.trim() });
    if (!result.ok || !result.newcomer) return setError(result.error || "E-mail se nepodařilo uložit.");
    const saved = result.newcomer;
    setNewcomers((list) => list.map((item) => (item.id === saved.id ? { ...item, email: saved.email, claimed_user_id: saved.claimed_user_id } : item)));
    setEmailDraft(null);
  }
  async function remove() {
    if (!selected) return;
    const result = await send("DELETE", { id: selected.id });
    setConfirmDelete(false);
    if (!result.ok) return setError(result.error || "Nováčka nejde smazat.");
    const rest = newcomers.filter((item) => item.id !== selected.id);
    setNewcomers(rest); setSelectedId(rest[0]?.id ?? null);
  }

  const ticks: Ticks = selected?.ticks ?? {};
  const bu = selected?.bu ?? 0;
  const total = ROADMAP_STAGES.reduce((sum, stage) => sum + stage.items.length, 0) + ROADMAP_STEPS.length;
  const done = Math.min(Object.keys(ticks).length, total);
  const firstOpen = ROADMAP_STAGES.findIndex((stage) => !stage.items.every((item) => ticks[item.id]));
  const left = Math.max(0, ROADMAP_BU_TARGET - bu);

  return (
    <main className="roadmap-page">
      <section className="roadmap-people" aria-labelledby="roadmap-people-title">
        <div className="roadmap-head"><h2 id="roadmap-people-title">Nováčci</h2><p>Založ člověka, ještě nemusí mít účet. E-mail doplníš později a po ověření účtu z pozvánky se připojí jeho stávající postup.</p></div>
        {canCreate && <form className="roadmap-add" onSubmit={(event) => { event.preventDefault(); void add(); }}>
          <input value={draftName} onChange={(event) => setDraftName(event.target.value)} placeholder="Jméno a příjmení" aria-label="Jméno nováčka" maxLength={80} autoComplete="off" />
          <input type="email" value={draftEmail} onChange={(event) => setDraftEmail(event.target.value)} placeholder="E-mail (nepovinný)" aria-label="E-mail nováčka" autoComplete="off" />
          {owners.length > 1 && <label>Nadřízený <select value={ownerId} onChange={(event) => setOwnerId(event.target.value)}>{owners.map((owner) => <option key={owner.id} value={owner.id}>{owner.name}</option>)}</select></label>}
          <button type="submit" disabled={adding}>{adding ? "Přidávám…" : "Přidat nováčka"}</button>
        </form>}
        {error ? <p className="roadmap-error" role="alert">{error}</p> : null}
        {newcomers.length > 0 ? (
          <ul className="roadmap-chips">
            {newcomers.map((item) => {
              const count = Object.keys(item.ticks).length;
              return (
                <li key={item.id}>
                  <button type="button" aria-pressed={item.id === selectedId} className={item.id === selectedId ? "is-active" : undefined} onClick={() => { setSelectedId(item.id); setEmailDraft(null); setConfirmDelete(false); }}>
                    <strong>{item.name}</strong>
                    <span>{count} / {total}{item.claimed_user_id ? " · má účet" : ""}{item.claimed_user_id === currentUserId ? " · moje roadmapa" : ""}</span>
                  </button>
                </li>
              );
            })}
          </ul>
        ) : <p className="roadmap-fine">{canCreate ? "Zatím tu není žádná roadmapa." : "Roadmapa zatím není připojená k tvému účtu."}</p>}
      </section>

      {selected ? (
        <>
          <header className="roadmap-top">
            <div>
              <p className="roadmap-eyebrow">Roadmapa nováčka</p>
              <h1>{selected.name}: cesta od Trainee po Financial Consultanta</h1>
              {selected.claimed_user_id !== currentUserId && <div className="roadmap-email">
                {emailDraft === null ? (
                  <>
                    <span>{selected.email ? selected.email : "E-mail zatím není doplněný"}{selected.claimed_user_id ? " · účet je napojený" : selected.email ? " · čeká na registraci" : ""}</span>
                    <button type="button" onClick={() => setEmailDraft(selected.email ?? "")}>{selected.email ? "Změnit e-mail" : "Doplnit e-mail"}</button>
                    {confirmDelete
                      ? <span>Opravdu smazat? <button type="button" className="is-danger" onClick={() => void remove()}>Ano, smazat</button> <button type="button" onClick={() => setConfirmDelete(false)}>Ne</button></span>
                      : <button type="button" onClick={() => setConfirmDelete(true)}>Smazat nováčka</button>}
                  </>
                ) : (
                  <form onSubmit={(event) => { event.preventDefault(); void saveEmail(); }}>
                    <input type="email" value={emailDraft} onChange={(event) => setEmailDraft(event.target.value)} aria-label="E-mail nováčka" placeholder="jmeno@firma.cz" autoFocus />
                    <button type="submit">Uložit</button> <button type="button" onClick={() => setEmailDraft(null)}>Zrušit</button>
                  </form>
                )}
              </div>}
            </div>
            <div className="roadmap-overall" aria-live="polite">
              <div><span>Splněno kroků</span><strong>{done} / {total}</strong></div>
              <div className="roadmap-bar"><i style={{ width: `${(done / total) * 100}%` }} /></div>
              <small className={saveState === "error" ? "roadmap-error" : undefined}>{saveState === "saving" ? "Ukládám…" : saveState === "error" ? "Postup se nepodařilo uložit, zkus to znovu." : "Postup se ukládá."}</small>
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
            <div className="roadmap-head"><h2 id="roadmap-stages-title">Pět stupňů</h2><p>Odškrtávej, co má nováček hotové.</p></div>
            <ol className="roadmap-stages">
              {ROADMAP_STAGES.map((stage, index) => {
                const stageDone = stage.items.filter((item) => ticks[item.id]).length;
                const full = stageDone === stage.items.length;
                const current = index === firstOpen;
                return (
                  <li key={stage.id} className={`roadmap-stage${full ? " is-done" : ""}${current ? " is-current" : ""}`}>
                    <div className="roadmap-stage-top">
                      <div><span>STUPEŇ {index + 1}</span><h3>{stage.name}</h3></div>
                      {stage.ratePerBu ? <em title="Sazba za BU odvozená z částek na osnově">{stage.ratePerBu} Kč / BU</em> : null}
                    </div>
                    <ul>
                      {stage.items.map((item) => (
                        <li key={item.id} className={item.emphasis ? "is-emphasis" : undefined}>
                          <label><input type="checkbox" checked={Boolean(ticks[item.id])} onChange={() => toggle(item.id)} /><span>{item.label}</span></label>
                        </li>
                      ))}
                    </ul>
                    <div className="roadmap-stage-foot">
                      <span>{stageDone} z {stage.items.length} hotovo{full ? <b className="roadmap-tag">Hotovo</b> : current ? <b className="roadmap-tag is-here">Právě tady</b> : null}</span>
                      <div className="roadmap-bar"><i style={{ width: `${(stageDone / stage.items.length) * 100}%` }} /></div>
                    </div>
                  </li>
                );
              })}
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
              <label htmlFor="roadmap-bu">BU nováčka</label>
              <div className="roadmap-bar is-mark" aria-hidden="true"><i style={{ width: `${Math.min(100, (bu / ROADMAP_BU_TARGET) * 100)}%` }} /></div>
              <div className="roadmap-tracker-input">
                <input id="roadmap-bu" type="number" inputMode="numeric" min={0} max={100000} value={bu} onChange={(event) => { const value = parseInt(event.target.value, 10); change(selected.id, { bu: Number.isNaN(value) || value < 0 ? 0 : Math.min(100000, value) }); }} />
                <output htmlFor="roadmap-bu">{bu >= ROADMAP_BU_TARGET ? "Hotovo, 400 BU splněno" : `Zbývá ${money.format(left)} BU`}</output>
              </div>
            </div>
          </section>
        </>
      ) : null}
    </main>
  );
}
