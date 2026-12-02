"use client";
import { useMemo, useState } from "react";
import { categoryKey, categoryMaxLength, categoryOptions, cleanCategory } from "@/lib/erp/categories";

/**
 * Category picker (v3.10), the same as the mobile app's: tap a category you already use, one suggested for your
 * business type, or write another. Sends the chosen value as a hidden input named `name`.
 */
export default function CategoryPicker({ name = "category", counts, sector, defaultValue }: {
  name?: string; counts: [string, number][]; sector: string | null; defaultValue?: string | null;
}) {
  const map = useMemo(() => new Map(counts), [counts]);
  const opts = useMemo(() => categoryOptions(map, sector), [map, sector]);
  const [value, setValue] = useState<string | null>(cleanCategory(defaultValue, map.keys()));
  const [writing, setWriting] = useState(false);
  const [other, setOther] = useState("");
  const key = value == null ? null : categoryKey(value);
  const isNew = value != null && !opts.used.some(u => categoryKey(u) === key) && !opts.suggested.some(s => categoryKey(s) === key);
  const commit = () => {
    const c = cleanCategory(other, [...opts.used, ...opts.suggested]);
    if (!c) return;
    setValue(c); setOther(""); setWriting(false);
  };
  const chip = (label: string, count?: number, suggested = false) => {
    const on = key != null && categoryKey(label) === key;
    return <button type="button" key={`${suggested ? "s" : "u"}-${label}`} className={`fv-chip${suggested ? " is-suggested" : ""}`} aria-pressed={on}
      onClick={() => { setValue(on ? null : label); setWriting(false); }}>{suggested && !on ? "+ " : ""}{label}{count != null ? ` · ${count}` : ""}</button>;
  };
  return <div className="fv-category-picker">
    <input type="hidden" name={name} value={value ?? ""} />
    <div className="fv-chips" role="group" aria-label="Categoría del producto">
      {opts.used.map(u => chip(u, map.get(u)))}
      {isNew && chip(value!)}
      {opts.suggested.map(s => chip(s, undefined, true))}
      <button type="button" className="fv-chip" aria-expanded={writing} onClick={() => setWriting(w => !w)}>✎ Otra categoría</button>
    </div>
    {writing && <span className="fv-input-row">
      <input aria-label="Nombre de la categoría" autoFocus maxLength={categoryMaxLength} value={other} placeholder="Ej.: Mascotas"
        onChange={e => setOther(e.target.value)} onKeyDown={e => { if (e.key === "Enter") { e.preventDefault(); commit(); } }} />
      <button type="button" className="fv-button secondary" onClick={commit}>Usar</button>
    </span>}
    <small className="fv-caption">{value == null ? "Sin categoría: puedes elegirla después." : `Se verá en la caja dentro de «${value}».`}</small>
  </div>;
}
