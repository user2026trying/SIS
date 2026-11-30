// Zyra – FURNIZIMI: faturat e furnizimit në EUR, një listë dhe një total për çdo furnitor.
// Krejt i ndarë: nuk prek shitjet, pazarin, Ekonominë apo agjentët.
import { useState } from 'react'
import { rpc } from './supabase.js'
import { money, dateOnly, today, notify, notifyError, askPin, Modal, Field, Empty, useLoad } from './ui.jsx'

// Furnitori i zgjedhur mbahet mend edhe pas "Zhbëj" (kur faqja rifreskohet)
let lastSupplier = null

export default function Supplies() {
  const { data, reload } = useLoad(() => rpc('sis_supplies'), [])
  const [sel, setSelState] = useState(lastSupplier)
  const setSel = (id) => { lastSupplier = id; setSelState(id) }
  const [form, setForm] = useState(null) // {} = i ri, { id, … } = ndryshim
  const sup = data?.find((s) => s.id === sel) || data?.[0]

  const del = async (x) => {
    const pin = await askPin('Fshi furnizimin?', `${sup.name}: ${money(x.amount, 'EUR')} (${dateOnly(x.day)})\nMund ta ktheni me butonin "Zhbëj".`)
    if (!pin) return
    try {
      await rpc('sis_delete', { p_type: 'supply', p_id: x.id, p_pin: pin })
      notify('Furnizimi u fshi.')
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
          <button key={s.id} className={sup?.id === s.id ? 'active' : ''} onClick={() => setSel(s.id)}>{s.name}</button>
        ))}
      </div>

      {sup && (
        <>
          <div className="sup-total">
            <span>Totali i furnizimit – {sup.name}</span>
            <b>{money(sup.total, 'EUR')}</b>
            <small>{sup.count} fatura furnizimi</small>
          </div>
          <button className="btn primary big full" onClick={() => setForm({})}>+ Furnizim i ri – {sup.name}</button>

          <div className="card top-gap">
            {!sup.items.length ? <Empty>Ende nuk ka furnizime nga {sup.name}.</Empty> : (
              <div className="sup-list">
                {sup.items.map((x) => (
                  <div key={x.id} className="sup-row">
                    <div className="grow">
                      <b>{dateOnly(x.day)}</b>
                      {x.note && <div className="muted small">{x.note}</div>}
                    </div>
                    <b className="sup-amount">{money(x.amount, 'EUR')}</b>
                    <button className="icon-btn" title="Ndrysho" onClick={() => setForm(x)}>✎</button>
                    <button className="icon-btn del" title="Fshi" onClick={() => del(x)}>🗑</button>
                  </div>
                ))}
                <div className="kv total"><span>TOTALI</span><b>{money(sup.total, 'EUR')}</b></div>
              </div>
            )}
          </div>
        </>
      )}
      {form && sup && <SupplyForm supplier={sup} item={form} onClose={() => setForm(null)} onSaved={() => { setForm(null); reload() }} />}
    </>
  )
}

function SupplyForm({ supplier, item, onClose, onSaved }) {
  const [day, setDay] = useState(item.day || today())
  const [amount, setAmount] = useState(item.amount ?? '')
  const [note, setNote] = useState(item.note || '')
  const [busy, setBusy] = useState(false)
  const save = async (e) => {
    e.preventDefault()
    const a = Number(String(amount).replace(',', '.'))
    if (!day) return notify('Shkruani datën e furnizimit.', 'error')
    if (!a || a <= 0) return notify('Shkruani shumën në EUR.', 'error')
    setBusy(true)
    try {
      await rpc('sis_supply_save', { p_id: item.id || null, p_supplier_id: supplier.id, p_day: day, p_amount: a, p_note: note })
      notify(item.id ? 'Furnizimi u ndryshua.' : 'Furnizimi u regjistrua.')
      onSaved()
    } catch (err) {
      notifyError(err)
    } finally {
      setBusy(false)
    }
  }
  return (
    <Modal title={`${item.id ? 'Ndrysho furnizimin' : 'Furnizim i ri'} – ${supplier.name}`} onClose={onClose}>
      <form onSubmit={save}>
        <Field label="Data e furnizimit"><input type="date" value={day} onChange={(e) => setDay(e.target.value)} /></Field>
        <Field label="Shuma (EUR)"><input autoFocus inputMode="decimal" placeholder="p.sh. 1250" value={amount} onChange={(e) => setAmount(e.target.value)} /></Field>
        <Field label="Shënim (opsional)"><input placeholder="p.sh. Fustane, Xhaketa…" value={note} onChange={(e) => setNote(e.target.value)} /></Field>
        <div className="row end">
          <button type="button" className="btn ghost" onClick={onClose}>Anulo</button>
          <button className="btn primary" disabled={busy}>{busy ? 'Duke ruajtur…' : 'Ruaj'}</button>
        </div>
      </form>
    </Modal>
  )
}
