// Zyra – FURNIZIMI: për çdo furnitor (Fatoni, Malli i Fushë Kosovës, Turqia) furnizimet (+ borxh),
// pagesat (− borxh) dhe borxhi aktual live. Krejt i ndarë nga shitjet, Ekonomia dhe agjentët.
import { useEffect, useState } from 'react'
import { rpc } from './supabase.js'
import { money, dateOnly, notify, notifyError, askPin, Modal, Field, Empty, useLoad } from './ui.jsx'

const KIND = {
  furnizim: { sign: '+', label: 'Furnizim', cls: 'red' },
  pagese: { sign: '−', label: 'Pagesë', cls: 'green' },
  borxh: { sign: '', label: 'Borxh fillestar', cls: 'red' },
}
const eur = (v) => money(v, '€')

// Furnitori i zgjedhur mbahet mend edhe pas "Zhbëj" (kur faqja rifreskohet)
let lastSupplier = null

export default function Supplies() {
  const { data, reload } = useLoad(() => rpc('sis_supplies'), [])
  const [sel, setSelState] = useState(lastSupplier)
  const setSel = (id) => { lastSupplier = id; setSelState(id) }
  const [form, setForm] = useState(null) // { kind } = i ri, { id, … } = ndryshim
  const [showDates, setShowDates] = useState(false)
  const sup = data?.find((s) => s.id === sel) || data?.[0]

  // borxhi live: rifreskohet vetë çdo 15 sekonda
  useEffect(() => {
    const id = setInterval(reload, 15000)
    return () => clearInterval(id)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const del = async (x) => {
    const pin = await askPin(`Fshi këtë ${KIND[x.kind].label.toLowerCase()}?`, `${sup.name}: ${KIND[x.kind].sign}${eur(x.amount)} (${dateOnly(x.day)})\nMund ta ktheni me butonin "Zhbëj".`)
    if (!pin) return
    try {
      await rpc('sis_delete', { p_type: 'supply', p_id: x.id, p_pin: pin })
      notify('U fshi.')
      reload()
    } catch (e) {
      notifyError(e)
    }
  }

  if (!data) return <div className="spinner" />
  return (
    <>
      <h1>Furnizimi</h1>
      <div className="agent-tabs">
        {data.map((s) => (
          <button key={s.id} className={sup?.id === s.id ? 'active' : ''} onClick={() => { setSel(s.id); setShowDates(false) }}>{s.name}</button>
        ))}
      </div>

      {sup && (
        <>
          <div className="debt-card">
            <span><span className="live-dot red-dot" /> Borxhi aktual – {sup.name}</span>
            <b>{eur(sup.borxhi)}</b>
          </div>

          <div className="sup-actions">
            <button className="btn sup-plus" onClick={() => setForm({ kind: 'furnizim' })}>+ Furnizim</button>
            <button className="btn sup-minus" onClick={() => setForm({ kind: 'pagese' })}>− Pagesë</button>
          </div>

          <div className="card">
            <div className="kv"><span>Totali i furnizimit</span><b className="red">+{eur(sup.tot_furnizim)}</b></div>
            <div className="kv"><span>Totali i pagesave</span><b className="green">−{eur(sup.tot_pagese)}</b></div>
            {Number(sup.borxh_fillestar) > 0 && <div className="kv"><span>Borxh fillestar</span><b className="red">{eur(sup.borxh_fillestar)}</b></div>}
            <div className="kv"><span>Merr mall çdo</span><b>{sup.cdo_furnizim ? `${days(sup.cdo_furnizim)} ditë` : '—'}</b></div>
            <div className="kv"><span>Paguan çdo</span><b>{sup.cdo_pagese ? `${days(sup.cdo_pagese)} ditë` : '—'}</b></div>
            <div className="kv"><span>Furnizime / Pagesa</span><b>{sup.n_furnizim} / {sup.n_pagese}</b></div>
            <div className="kv"><span>Furnizimi i fundit</span><b>{sup.furnizim_fundit ? dateOnly(sup.furnizim_fundit) : '—'}</b></div>
            <div className="kv"><span>Pagesa e fundit</span><b>{sup.pagese_fundit ? dateOnly(sup.pagese_fundit) : '—'}</b></div>
            {sup.datat_furnizim.length > 0 && (
              <>
                <button className="btn ghost full top-gap" onClick={() => setShowDates(!showDates)}>
                  {showDates ? 'Fshih' : 'Shiko'} datat e furnizimit ({sup.datat_furnizim.length})
                </button>
                {showDates && (
                  <div className="date-list">
                    {sup.datat_furnizim.map((d) => (
                      <div key={d.day} className="kv sub"><span>{dateOnly(d.day)}</span><b className="red">+{eur(d.amount)}</b></div>
                    ))}
                  </div>
                )}
              </>
            )}
          </div>

          <div className="card">
            <h2>Lëvizjet – {sup.name}</h2>
            {!sup.items.length ? (
              <Empty>
                Ende nuk ka lëvizje.
                <br />
                <button className="btn ghost top-gap" onClick={() => setForm({ kind: 'borxh' })}>Shto borxhin fillestar</button>
              </Empty>
            ) : (
              <div className="sup-list">
                {sup.items.map((x) => (
                  <div key={x.id} className="sup-row">
                    <div className="grow">
                      <div>
                        <b className={KIND[x.kind].cls}>{KIND[x.kind].sign}{eur(x.amount)}</b>{' '}
                        <span className="muted">{KIND[x.kind].label.toLowerCase()} · {dateOnly(x.day)}</span>
                      </div>
                      {x.note && x.kind !== 'borxh' && <div className="muted small">{x.note}</div>}
                      <div className="small">Borxhi aktual <b className="red">{eur(x.balance)}</b></div>
                    </div>
                    <button className="icon-btn" title="Ndrysho" onClick={() => setForm(x)}>✎</button>
                    <button className="icon-btn del" title="Fshi" onClick={() => del(x)}>🗑</button>
                  </div>
                ))}
              </div>
            )}
          </div>
        </>
      )}
      {form && sup && <SupplyForm supplier={sup} item={form} onClose={() => setForm(null)} onSaved={() => { setForm(null); reload() }} />}
    </>
  )
}

const days = (v) => String(Number(v)).replace('.', ',')

// ---------------- Data me shkrim të lehtë: 30112026 → 30.11.2026 ----------------
const pad = (n) => String(n).padStart(2, '0')
const toText = (d) => `${pad(d.getDate())}.${pad(d.getMonth() + 1)}.${d.getFullYear()}`
const isoToText = (iso) => (iso ? `${iso.slice(8, 10)}.${iso.slice(5, 7)}.${iso.slice(0, 4)}` : '')
function autoDots(v) {
  const clean = v.replace(/[^\d.]/g, '').slice(0, 10)
  const parts = clean.split('.')
  // pikat e vendosura me dorë (p.sh. "7.11.26") mbeten siç janë
  if (parts.length > 3 || parts.slice(0, -1).some((x) => x.length !== 2)) return clean
  const d = clean.replace(/\./g, '').slice(0, 8)
  if (d.length <= 2) return d
  if (d.length <= 4) return `${d.slice(0, 2)}.${d.slice(2)}`
  return `${d.slice(0, 2)}.${d.slice(2, 4)}.${d.slice(4)}`
}
// "7.11" → viti aktual; "7.11.26" → 2026. Kthen 'YYYY-MM-DD' ose null
function parseDate(t) {
  const m = t.trim().match(/^(\d{1,2})\.(\d{1,2})(?:\.(\d{2}|\d{4}))?$/)
  if (!m) return null
  const day = Number(m[1])
  const mon = Number(m[2])
  let y = m[3] ? Number(m[3]) : new Date().getFullYear()
  if (y < 100) y += 2000
  const d = new Date(y, mon - 1, day)
  if (d.getFullYear() !== y || d.getMonth() !== mon - 1 || d.getDate() !== day) return null
  return `${y}-${pad(mon)}-${pad(day)}`
}

function SupplyForm({ supplier, item, onClose, onSaved }) {
  const [kind, setKind] = useState(item.kind || 'furnizim')
  const [dayText, setDayText] = useState(item.day ? isoToText(item.day) : toText(new Date()))
  const [amount, setAmount] = useState(item.amount ?? '')
  const [note, setNote] = useState(item.note || '')
  const [busy, setBusy] = useState(false)
  const iso = parseDate(dayText)

  const save = async (e) => {
    e.preventDefault()
    const a = Number(String(amount).replace(/\s/g, '').replace(',', '.'))
    if (!iso) return notify('Data nuk është e saktë. Shkruani p.sh. 30.11.2026 ose 30112026.', 'error')
    if (!a || a <= 0) return notify('Shkruani shumën në euro.', 'error')
    setBusy(true)
    try {
      await rpc('sis_supply_save', { p_id: item.id || null, p_supplier_id: supplier.id, p_day: iso, p_amount: a, p_note: note, p_kind: kind })
      notify(item.id ? 'U ndryshua.' : `${KIND[kind].label} u regjistrua.`)
      onSaved()
    } catch (err) {
      notifyError(err)
    } finally {
      setBusy(false)
    }
  }
  const yesterday = () => { const d = new Date(); d.setDate(d.getDate() - 1); return d }

  return (
    <Modal title={`${item.id ? 'Ndrysho' : KIND[kind].label} – ${supplier.name}`} onClose={onClose}>
      <form onSubmit={save}>
        <div className="seg full">
          <button type="button" className={kind === 'furnizim' ? 'active minus' : ''} onClick={() => setKind('furnizim')}>+ Furnizim</button>
          <button type="button" className={kind === 'pagese' ? 'active plus' : ''} onClick={() => setKind('pagese')}>− Pagesë</button>
          <button type="button" className={kind === 'borxh' ? 'active' : ''} onClick={() => setKind('borxh')}>Borxh fillestar</button>
        </div>
        <Field label="Data (p.sh. 30.11.2026 ose 30112026)">
          <div className="date-row">
            <input inputMode="numeric" placeholder="dd.mm.vvvv" value={dayText} onChange={(e) => setDayText(autoDots(e.target.value))} />
            <button type="button" className="btn ghost" onClick={() => setDayText(toText(new Date()))}>Sot</button>
            <button type="button" className="btn ghost" onClick={() => setDayText(toText(yesterday()))}>Dje</button>
          </div>
        </Field>
        <p className={`small ${iso ? 'muted' : 'red'}`}>{iso ? `📅 ${dateOnly(iso)}` : 'Data nuk është e plotë ose e saktë'}</p>
        <Field label="Shuma (€)"><input autoFocus inputMode="decimal" placeholder="p.sh. 2482" value={amount} onChange={(e) => setAmount(e.target.value)} /></Field>
        <Field label="Shënim (opsional)"><input placeholder={kind === 'pagese' ? 'p.sh. Cash, Bankë…' : 'p.sh. Fustane, Xhaketa…'} value={note} onChange={(e) => setNote(e.target.value)} /></Field>
        <div className="row end">
          <button type="button" className="btn ghost" onClick={onClose}>Anulo</button>
          <button className={`btn ${kind === 'pagese' ? 'success' : 'danger'}`} disabled={busy}>{busy ? 'Duke ruajtur…' : 'Ruaj'}</button>
        </div>
      </form>
    </Modal>
  )
}
