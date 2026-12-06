// Zyra – FURNIZIMI: furnitorët (Fatoni, Malli i Fushë Kosovës, Turqia) dhe BORXHE TË TJERA (persona).
// Furnizim/borxh i marrë (+), pagesë/kthim (−), borxhi aktual live. I ndarë nga shitjet, Ekonomia dhe agjentët.
import { useEffect, useState } from 'react'
import { rpc } from './supabase.js'
import { money, dateOnly, monthName, notify, notifyError, askPin, Modal, Field, Empty, useLoad } from './ui.jsx'

const KIND = {
  furnizim: { sign: '+', label: 'Furnizim', cls: 'red' },
  pagese: { sign: '−', label: 'Pagesë', cls: 'green' },
  borxh: { sign: '', label: 'Borxh fillestar', cls: 'red' },
}

// Fjalët sipas llojit: furnitor (mall) ose person (borxhe të tjera)
const WORDS = {
  furnitor: {
    plus: 'Furnizim', minus: 'Pagesë', count: 'Furnizime / Pagesa', totPlus: 'Totali i furnizimit', totMinus: 'Totali i pagesave',
    avgPlus: 'Mesatarja e një furnizimi', avgMinus: 'Mesatarja e një pagese', maxPlus: 'Furnizimi më i madh', maxMinus: 'Pagesa më e madhe',
    lastPlus: 'Furnizimi i fundit', lastMinus: 'Pagesa e fundit', every: 'Paguan çdo',
  },
  person: {
    plus: 'Borxh i marrë', minus: 'Kthim', count: 'Borxhe të marra / Kthime', totPlus: 'Totali i borxhit të marrë', totMinus: 'Totali i kthyer',
    avgPlus: 'Mesatarja e një borxhi', avgMinus: 'Mesatarja e një kthimi', maxPlus: 'Borxhi më i madh i marrë', maxMinus: 'Kthimi më i madh',
    lastPlus: 'Borxhi i fundit i marrë', lastMinus: 'Kthimi i fundit', every: 'Kthen çdo',
  },
}
const label = (s, kind) => (kind === 'borxh' ? 'Borxh fillestar' : kind === 'pagese' ? WORDS[s.type].minus : WORDS[s.type].plus)

// Zgjedhja mbahet mend edhe pas "Zhbëj" (kur faqja rifreskohet)
let lastSupplier = null
let lastTab = 'furnitor'

export default function Supplies() {
  const { data, reload } = useLoad(() => rpc('sis_supplies'), [])
  const [tab, setTabState] = useState(lastTab)
  const setTab = (t) => { lastTab = t; setTabState(t) }
  const [sel, setSelState] = useState(lastSupplier)
  const setSel = (id) => { lastSupplier = id; setSelState(id) }
  const [form, setForm] = useState(null) // { kind } = i ri, { id, … } = ndryshim
  const [person, setPerson] = useState(null) // dritarja e personit të ri / ndryshimit
  const [showDates, setShowDates] = useState(false)
  const [showMonths, setShowMonths] = useState(false)
  const list = (data || []).filter((s) => s.type === tab)
  const sup = list.find((s) => s.id === sel) || (tab === 'furnitor' ? list[0] : null)

  // borxhi live: rifreskohet vetë çdo 15 sekonda
  useEffect(() => {
    const id = setInterval(reload, 15000)
    return () => clearInterval(id)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const cur = (v) => money(v, sup?.currency === 'LEK' ? 'LEK' : '€')
  const del = async (x) => {
    const pin = await askPin(`Fshi: ${label(sup, x.kind).toLowerCase()}?`, `${sup.name}: ${KIND[x.kind].sign}${cur(x.amount)} (${dateOnly(x.day)})\nMund ta ktheni me butonin "Zhbëj".`)
    if (!pin) return
    try {
      await rpc('sis_delete', { p_type: 'supply', p_id: x.id, p_pin: pin })
      notify('U fshi.')
      reload()
    } catch (e) {
      notifyError(e)
    }
  }
  const delPerson = async () => {
    const pin = await askPin(`Fshi personin ${sup.name}?`, `Fshihen edhe të gjitha lëvizjet e tij (${sup.count}).\nMund ta ktheni me butonin "Zhbëj".`)
    if (!pin) return
    try {
      await rpc('sis_delete', { p_type: 'person', p_id: sup.id, p_pin: pin })
      notify('Personi u fshi.')
      setSel(null)
      reload()
    } catch (e) {
      notifyError(e)
    }
  }

  if (!data) return <div className="spinner" />
  const suppliersTotal = data.filter((s) => s.type === 'furnitor').reduce((t, s) => t + Number(s.borxhi), 0)
  const personTotals = ['EUR', 'LEK'].map((c) => [c, data.filter((s) => s.type === 'person' && s.currency === c).reduce((t, s) => t + Number(s.borxhi), 0)])
  const w = sup ? WORDS[sup.type] : WORDS.furnitor

  return (
    <>
      <h1>Furnizimi</h1>
      <div className="seg full big-seg">
        <button className={tab === 'furnitor' ? 'active' : ''} onClick={() => { setTab('furnitor'); setSel(null) }}>📦 FURNITORËT</button>
        <button className={tab === 'person' ? 'active' : ''} onClick={() => { setTab('person'); setSel(null) }}>🤝 BORXHE TË TJERA</button>
      </div>

      {tab === 'furnitor' && (
        <>
          <div className="kv total"><span>Borxhi total te furnitorët</span><b>{money(suppliersTotal, '€')}</b></div>
          <div className="agent-tabs">
            {list.map((s) => (
              <button key={s.id} className={sup?.id === s.id ? 'active' : ''} onClick={() => { setSel(s.id); setShowDates(false); setShowMonths(false) }}>
                {s.name}
                <small className="tab-debt">{money(s.borxhi, '€')}</small>
              </button>
            ))}
          </div>
        </>
      )}

      {tab === 'person' && !sup && (
        <>
          <div className="kv total"><span>Totali i borxheve të tjera</span><b>{personTotals.filter(([, v]) => v).map(([c, v]) => money(v, c === 'EUR' ? '€' : 'LEK')).join(' · ') || money(0, '€')}</b></div>
          <button className="btn primary big full" onClick={() => setPerson({})}>+ Person i ri</button>
          <div className="card top-gap">
            {!list.length ? <Empty>Ende nuk ka borxhe të tjera. Shtoni personin nga i cili keni marrë borxh.</Empty> : (
              <div className="sup-list">
                {list.map((s) => (
                  <button key={s.id} className="person-row" onClick={() => setSel(s.id)}>
                    <span className="grow left"><b>{s.name}</b><div className="muted small">{s.count} lëvizje{s.pagese_fundit ? ` · kthimi i fundit ${dateOnly(s.pagese_fundit)}` : ''}</div></span>
                    <b className="red">{money(s.borxhi, s.currency === 'LEK' ? 'LEK' : '€')}</b>
                    <span className="muted">›</span>
                  </button>
                ))}
              </div>
            )}
          </div>
        </>
      )}

      {sup && (
        <>
          {tab === 'person' && (
            <div className="row between top-gap">
              <button className="btn ghost" onClick={() => setSel(null)}>← Të gjithë personat</button>
              <div className="row">
                <button className="btn ghost small" onClick={() => setPerson(sup)}>✎ Emri</button>
                <button className="btn danger-ghost small" onClick={delPerson}>Fshi personin</button>
              </div>
            </div>
          )}
          <div className="debt-card">
            <span><span className="live-dot red-dot" /> Borxhi aktual – {sup.name}</span>
            <b>{cur(sup.borxhi)}</b>
          </div>

          <div className="sup-actions">
            <button className="btn sup-plus" onClick={() => setForm({ kind: 'furnizim' })}>+ {w.plus}</button>
            <button className="btn sup-minus" onClick={() => setForm({ kind: 'pagese' })}>− {w.minus}</button>
          </div>

          <div className="card">
            <h2>Statistikat</h2>
            <div className="kv"><span>{w.totPlus}</span><b className="red">+{cur(sup.tot_furnizim)}</b></div>
            <div className="kv"><span>{w.totMinus}</span><b className="green">−{cur(sup.tot_pagese)}</b></div>
            {Number(sup.borxh_fillestar) > 0 && <div className="kv"><span>Borxh fillestar</span><b className="red">{cur(sup.borxh_fillestar)}</b></div>}
            <div className="kv"><span>{w.count}</span><b>{sup.n_furnizim} / {sup.n_pagese}</b></div>
            <div className="kv"><span>{w.avgPlus}</span><b>{sup.mes_furnizim ? cur(sup.mes_furnizim) : '—'}</b></div>
            <div className="kv"><span>{w.avgMinus}</span><b>{sup.mes_pagese ? cur(sup.mes_pagese) : '—'}</b></div>
            <div className="kv"><span>{w.maxPlus}</span><b>{sup.max_furnizim ? cur(sup.max_furnizim) : '—'}</b></div>
            <div className="kv"><span>{w.maxMinus}</span><b>{sup.max_pagese ? cur(sup.max_pagese) : '—'}</b></div>
            <div className="kv"><span>Borxhi më i lartë</span><b className="red">{sup.max_borxh ? cur(sup.max_borxh) : '—'}</b></div>
            {sup.type === 'furnitor' && <div className="kv"><span>Merr mall çdo</span><b>{sup.cdo_furnizim ? `${days(sup.cdo_furnizim)} ditë` : '—'}</b></div>}
            <div className="kv"><span>{w.every}</span><b>{sup.cdo_pagese ? `${days(sup.cdo_pagese)} ditë` : '—'}</b></div>
            <div className="kv"><span>{w.lastPlus}</span><b>{sup.furnizim_fundit ? `${dateOnly(sup.furnizim_fundit)} (${ago(sup.dite_pa_furnizim)})` : '—'}</b></div>
            <div className="kv"><span>{w.lastMinus}</span><b>{sup.pagese_fundit ? `${dateOnly(sup.pagese_fundit)} (${ago(sup.dite_pa_pagese)})` : '—'}</b></div>

            {sup.muaj.length > 0 && (
              <>
                <button className="btn ghost full top-gap" onClick={() => setShowMonths(!showMonths)}>
                  {showMonths ? 'Fshih' : 'Shiko'} sipas muajve ({sup.muaj.length})
                </button>
                {showMonths && (
                  <div className="date-list">
                    {sup.muaj.map((m) => (
                      <div key={m.month} className="month-row">
                        <b>{monthName(m.month)}</b>
                        <div className="kv sub"><span>{w.totPlus} ({m.n_furnizim})</span><b className="red">+{cur(m.furnizim)}</b></div>
                        <div className="kv sub"><span>{w.totMinus}</span><b className="green">−{cur(m.pagese)}</b></div>
                        <div className="kv sub"><span>Borxhi në fund të muajit</span><b className="red">{cur(m.borxhi_fund)}</b></div>
                      </div>
                    ))}
                  </div>
                )}
              </>
            )}
            {sup.type === 'furnitor' && sup.datat_furnizim.length > 0 && (
              <>
                <button className="btn ghost full top-gap" onClick={() => setShowDates(!showDates)}>
                  {showDates ? 'Fshih' : 'Shiko'} datat e furnizimit ({sup.datat_furnizim.length})
                </button>
                {showDates && (
                  <div className="date-list">
                    {sup.datat_furnizim.map((d) => (
                      <div key={d.day} className="kv sub"><span>{dateOnly(d.day)}</span><b className="red">+{cur(d.amount)}</b></div>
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
                        <b className={KIND[x.kind].cls}>{KIND[x.kind].sign}{cur(x.amount)}</b>{' '}
                        <span className="muted">{label(sup, x.kind).toLowerCase()} · {dateOnly(x.day)}</span>
                      </div>
                      {x.note && x.kind !== 'borxh' && <div className="muted small">{x.note}</div>}
                      <div className="small">Borxhi aktual <b className="red">{cur(x.balance)}</b></div>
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
      {person && <PersonForm person={person} onClose={() => setPerson(null)} onSaved={(id) => { setPerson(null); setSel(id); reload() }} />}
    </>
  )
}

const ago = (n) => (n == null ? '' : n === 0 ? 'sot' : n === 1 ? 'dje' : `para ${n} ditësh`)

function PersonForm({ person, onClose, onSaved }) {
  const [name, setName] = useState(person.name || '')
  const [currency, setCurrency] = useState(person.currency || 'EUR')
  const save = async (e) => {
    e.preventDefault()
    try {
      const id = await rpc('sis_person_save', { p_id: person.id || null, p_name: name, p_currency: currency })
      notify(person.id ? 'Personi u ndryshua.' : 'Personi u shtua.')
      onSaved(id)
    } catch (err) {
      notifyError(err)
    }
  }
  return (
    <Modal title={person.id ? 'Ndrysho personin' : 'Person i ri – borxhe të tjera'} onClose={onClose}>
      <form onSubmit={save}>
        <Field label="Emri i personit"><input autoFocus value={name} placeholder="p.sh. Arben Krasniqi" onChange={(e) => setName(e.target.value)} /></Field>
        <div className="field">
          <span>Monedha e borxhit</span>
          <div className="seg full">
            <button type="button" className={currency === 'EUR' ? 'active' : ''} onClick={() => setCurrency('EUR')}>€ EUR</button>
            <button type="button" className={currency === 'LEK' ? 'active' : ''} onClick={() => setCurrency('LEK')}>LEK</button>
          </div>
        </div>
        <div className="row end">
          <button type="button" className="btn ghost" onClick={onClose}>Anulo</button>
          <button className="btn primary">Ruaj</button>
        </div>
      </form>
    </Modal>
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
  const curName = supplier.currency === 'LEK' ? 'LEK' : '€'

  const save = async (e) => {
    e.preventDefault()
    const a = Number(String(amount).replace(/\s/g, '').replace(',', '.'))
    if (!iso) return notify('Data nuk është e saktë. Shkruani p.sh. 30.11.2026 ose 30112026.', 'error')
    if (!a || a <= 0) return notify('Shkruani shumën.', 'error')
    setBusy(true)
    try {
      await rpc('sis_supply_save', { p_id: item.id || null, p_supplier_id: supplier.id, p_day: iso, p_amount: a, p_note: note, p_kind: kind })
      notify(item.id ? 'U ndryshua.' : `${label(supplier, kind)} u regjistrua.`)
      onSaved()
    } catch (err) {
      notifyError(err)
    } finally {
      setBusy(false)
    }
  }
  const yesterday = () => { const d = new Date(); d.setDate(d.getDate() - 1); return d }

  return (
    <Modal title={`${item.id ? 'Ndrysho' : label(supplier, kind)} – ${supplier.name}`} onClose={onClose}>
      <form onSubmit={save}>
        <div className="seg full">
          <button type="button" className={kind === 'furnizim' ? 'active minus' : ''} onClick={() => setKind('furnizim')}>+ {WORDS[supplier.type].plus}</button>
          <button type="button" className={kind === 'pagese' ? 'active plus' : ''} onClick={() => setKind('pagese')}>− {WORDS[supplier.type].minus}</button>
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
        <Field label={`Shuma (${curName})`}><input autoFocus inputMode="decimal" placeholder="p.sh. 2482" value={amount} onChange={(e) => setAmount(e.target.value)} /></Field>
        <Field label="Shënim (opsional)"><input placeholder={kind === 'pagese' ? 'p.sh. Cash, Bankë…' : supplier.type === 'person' ? 'p.sh. Për qiranë…' : 'p.sh. Fustane, Xhaketa…'} value={note} onChange={(e) => setNote(e.target.value)} /></Field>
        <div className="row end">
          <button type="button" className="btn ghost" onClick={onClose}>Anulo</button>
          <button className={`btn ${kind === 'pagese' ? 'success' : 'danger'}`} disabled={busy}>{busy ? 'Duke ruajtur…' : 'Ruaj'}</button>
        </div>
      </form>
    </Modal>
  )
}
