// Zyra – Ekonomia: një dyqan (agjent) në faqe. Çdo ditë ka një ID me 1–3 turne brenda saj.
// E ndërtuar për telefon: kuti të mëdha, pa tabela të gjera.
import { useState } from 'react'
import { rpc } from './supabase.js'
import { money, dateTime, dateOnly, notify, notifyError, askPin, Modal, Field, Empty, useLoad } from './ui.jsx'
import { economyPdf, invoicePdf, savePdf } from './pdf.js'

export function Economy({ base, agentId: chosen, setAgentId }) {
  const agents = base.agents.filter((a) => !a.archived)
  const agentId = chosen ?? agents[0]?.id ?? null
  const { data: loaded, reload } = useLoad(
    () => (agentId ? rpc('sis_economy', { p_agent_id: agentId }) : Promise.resolve(null)),
    [agentId],
  )
  // kurrë mos shfaq të dhënat e dyqanit tjetër ndërsa ngarkohet ky
  const ec = loaded && loaded.agent.id === agentId ? loaded : null
  const [pay, setPay] = useState(null) // { dayId } kur është hapur dritarja e pagesës
  const [invDay, setInvDay] = useState(null) // ID-ja, faturat e së cilës po shihen

  // Fshirje me kodin e fshirjes; gjithmonë mund të zhbëhet me butonin "Zhbëj"
  const del = async (type, id, title, message, done) => {
    const pin = await askPin(title, `${message}\nMund ta ktheni me butonin "Zhbëj".`)
    if (!pin) return
    try {
      await rpc('sis_delete', { p_type: type, p_id: id, p_pin: pin })
      notify(done)
      reload()
    } catch (e) {
      notifyError(e)
    }
  }

  if (!agents.length) return (<><h1>Ekonomia mujore</h1><div className="card"><Empty>Shtoni fillimisht një agjent te "Agjentët".</Empty></div></>)
  const name = ec ? ec.agent.store_name || ec.agent.full_name : ''
  return (
    <>
      <h1>Ekonomia mujore</h1>
      <div className="agent-tabs">
        {agents.map((a) => (
          <button key={a.id} className={agentId === a.id ? 'active' : ''} onClick={() => setAgentId(a.id)}>
            📍 {a.full_name || a.username}
          </button>
        ))}
      </div>

      {!ec ? <div className="spinner" /> : (
        <>
          {ec.open && (
            <div className="open-shift">
              <b>🟢 Turn i hapur tani</b>
              <span>{ec.open.fatura} fatura · {Number(ec.open.artikuj)} produkte · <b>{money(ec.open.pazari, 'LEK')}</b></span>
              <small>Merr ID kur të mbyllet turni.</small>
            </div>
          )}

          {ec.days.length > 0 && <Calc agentId={agentId} days={ec.days} />}

          {!ec.days.length ? (
            <div className="card"><Empty>Ende nuk ka asnjë ID. ID-ja e parë krijohet kur mbyllet turni i parë.</Empty></div>
          ) : ec.days.map((d) => {
            const paz = d.turns.reduce((s, t) => s + Number(t.pazari), 0)
            const fat = d.turns.reduce((s, t) => s + Number(t.fatura), 0)
            const art = d.turns.reduce((s, t) => s + Number(t.artikuj), 0)
            const pg = d.payments.reduce((s, p) => s + Number(p.amount), 0)
            return (
              <div key={d.id} className="id-box">
                <div className="id-head">
                  <div>
                    <span className="id-code">ID {d.code}</span>
                    <span className="id-date">{dateOnly(d.day)}</span>
                  </div>
                  <b className="id-total">{money(paz, 'LEK')}</b>
                </div>

                {d.turns.map((t) => (
                  <div key={t.shift_id} className="turn-row">
                    <div className="grow">
                      <b>Turni {t.turn_no}</b> <span className="muted">· {t.name || '—'}</span>
                      <div className="turn-stats">
                        <span>🧾 {t.fatura} fatura</span>
                        <span>👕 {Number(t.artikuj)} produkte</span>
                      </div>
                    </div>
                    <b className="turn-total">{money(t.pazari)}</b>
                    <button className="icon-btn del" title="Fshi turnin"
                      onClick={() => del('shift', t.shift_id, `Fshi Turnin ${t.turn_no} të ID ${d.code}?`, `Fshihen ${t.fatura} fatura me pazar ${money(t.pazari, 'LEK')}.`, 'Turni u fshi.')}>🗑</button>
                  </div>
                ))}

                <div className="id-sum">
                  <span>{d.turns.length} turne · {fat} fatura · {art} produkte</span>
                </div>

                {d.payments.map((p) => (
                  <div key={p.id} className="pay-row">
                    <span className="grow">{p.note}</span>
                    <b className={p.amount < 0 ? 'red' : 'green'}>{p.amount > 0 ? '+' : '−'}{money(Math.abs(p.amount))}</b>
                    <button className="icon-btn del" title="Fshi pagesën"
                      onClick={() => del('payment', p.id, 'Fshi pagesën?', `${p.note}: ${money(p.amount, 'LEK')}`, 'Pagesa u fshi.')}>🗑</button>
                  </div>
                ))}
                {d.payments.length > 0 && (
                  <div className="id-after"><span>Pas pagesave</span><b>{money(paz + pg, 'LEK')}</b></div>
                )}

                <div className="id-actions">
                  <button className="btn primary" onClick={() => setPay({ dayId: d.id })}>± Pagesë</button>
                  <button className="btn ghost" onClick={() => setInvDay(d)}>Faturat</button>
                  <button className="btn danger-ghost" onClick={() => del('day', d.id, `Fshi ID ${d.code}?`, `Fshihen të gjitha turnet, faturat dhe pagesat e kësaj ID-je (${money(paz, 'LEK')}).`, 'ID-ja u fshi.')}>Fshi ID</button>
                </div>
              </div>
            )
          })}

          <div className="card danger-zone">
            <b>Fshi të gjitha – {name}</b>
            <p className="muted small">Fshin të gjitha ID-të, turnet, faturat dhe pagesat e këtij dyqani. Dyqani tjetër nuk preket.</p>
            <button className="btn danger" onClick={() => del('all', agentId, `FSHI TË GJITHA – ${name}?`, 'Fshihen të gjitha ID-të, turnet, faturat dhe pagesat e këtij dyqani.', 'Të gjitha të dhënat e dyqanit u fshinë.')}>FSHI TË GJITHA</button>
          </div>

          {pay && <PaymentModal agentId={agentId} storeName={name} days={ec.days} dayId={pay.dayId} onClose={() => setPay(null)} onSaved={() => { setPay(null); reload() }} />}
          {invDay && <DayInvoices day={invDay} onClose={() => setInvDay(null)} onChanged={reload} />}
        </>
      )}
    </>
  )
}

// ---------------- LLOGARIT ID E SELEKTUARA ----------------
function Calc({ agentId, days }) {
  const sorted = [...days].sort((a, b) => a.seq - b.seq)
  const [from, setFrom] = useState(null)
  const [to, setTo] = useState(null)
  const [res, setRes] = useState(null)
  const [busy, setBusy] = useState(false)
  const fromSeq = from ?? sorted[0].seq
  const toSeq = to ?? sorted[sorted.length - 1].seq

  const run = async () => {
    setBusy(true)
    try {
      const c = await rpc('sis_economy_calc', { p_agent_id: agentId, p_from_seq: Number(fromSeq), p_to_seq: Number(toSeq) })
      setRes(c)
      savePdf(economyPdf(c), `Ekonomia-${c.from.code}_${c.to.code}.pdf`)
      notify('Llogaritja u krye. PDF u shkarkua.')
    } catch (e) {
      notifyError(e)
    } finally {
      setBusy(false)
    }
  }
  const opt = (d) => <option key={d.id} value={d.seq}>ID {d.code} · {dateOnly(d.day)}</option>

  return (
    <div className="card calc">
      <h2>Llogarit sipas ID-ve</h2>
      <div className="calc-row">
        <Field label="Nga ID"><select value={fromSeq} onChange={(e) => { setFrom(e.target.value); setRes(null) }}>{sorted.map(opt)}</select></Field>
        <Field label="Deri ID"><select value={toSeq} onChange={(e) => { setTo(e.target.value); setRes(null) }}>{sorted.map(opt)}</select></Field>
      </div>
      <button className="btn primary big full" disabled={busy} onClick={run}>{busy ? 'Duke llogaritur…' : 'LLOGARIT ID E SELEKTUARA'}</button>

      {res && (
        <div className="calc-res">
          <p className="center muted">ID {res.from.code} · {dateOnly(res.from.day)} deri ID {res.to.code} · {dateOnly(res.to.day)}</p>
          <div className="kv"><span>Numri i faturave</span><b>{res.fatura}</b></div>
          <div className="kv"><span>Produkte të shitura</span><b>{Number(res.artikuj)}</b></div>
          <div className="kv"><span>Mesatarja e pazarit ditor</span><b>{money(res.mes_ditore)}</b></div>
          <div className="kv"><span>Mesatarja e çmimit të shitjes</span><b>{money(res.mes_cmimi)}</b></div>
          {res.shpenzime.map((x) => <div key={x.note} className="kv sub"><span>{x.note}</span><b className="red">−{money(x.total)}</b></div>)}
          {res.te_hyra.map((x) => <div key={x.note} className="kv sub"><span>{x.note}</span><b className="green">+{money(x.total)}</b></div>)}
          <div className="kv"><span>Totali para shpenzimeve</span><b>{money(res.pazari, 'LEK')}</b></div>
          <div className="kv"><span>Totali i shpenzimeve</span><b className="red">−{money(res.dalje, 'LEK')}</b></div>
          <div className="kv total"><span>Totali pas shpenzimeve</span><b>{money(res.pas, 'LEK')}</b></div>
          <button className="btn ghost full" onClick={() => savePdf(economyPdf(res), `Ekonomia-${res.from.code}_${res.to.code}.pdf`)}>Shkarko përsëri PDF</button>
        </div>
      )}
    </div>
  )
}

// ---------------- PAGESË + / − për një ID ----------------
function PaymentModal({ agentId, storeName, days, dayId, onClose, onSaved }) {
  const [kind, setKind] = useState('dalje')
  const [day, setDay] = useState(String(dayId))
  const [amount, setAmount] = useState('')
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const plus = kind === 'hyrje'

  const save = async (e) => {
    e.preventDefault()
    const a = Number(String(amount).replace(',', '.'))
    if (!a || a <= 0) return notify('Shkruani një shumë më të madhe se zero.', 'error')
    if (!note.trim()) return notify('Shkruani përshkrimin (p.sh. Qeraja).', 'error')
    setBusy(true)
    try {
      await rpc('sis_agent_payment', { p_agent_id: agentId, p_day_id: Number(day), p_kind: kind, p_amount: a, p_note: note })
      notify('Pagesa u regjistrua.')
      onSaved()
    } catch (err) {
      notifyError(err)
    } finally {
      setBusy(false)
    }
  }

  return (
    <Modal title="Pagesë e re" onClose={onClose}>
      <form onSubmit={save}>
        <div className="kv"><span>Dyqani</span><b>📍 {storeName}</b></div>
        <Field label="Për cilën ID">
          <select value={day} onChange={(e) => setDay(e.target.value)}>
            {days.map((d) => <option key={d.id} value={d.id}>ID {d.code} · {dateOnly(d.day)}</option>)}
          </select>
        </Field>
        <div className="seg full">
          <button type="button" className={!plus ? 'active minus' : ''} onClick={() => setKind('dalje')}>− Shpenzim</button>
          <button type="button" className={plus ? 'active plus' : ''} onClick={() => setKind('hyrje')}>+ Pagesë hyrëse</button>
        </div>
        <Field label="Përshkrimi"><input value={note} placeholder={plus ? 'p.sh. Depozitë' : 'p.sh. Qeraja, Paga e punëtorëve'} onChange={(e) => setNote(e.target.value)} /></Field>
        {!plus && (
          <div className="quick">
            {['Qeraja', 'Paga e punëtorëve', 'Drita', 'Uji', 'Furnizim'].map((x) => <button type="button" key={x} onClick={() => setNote(x)}>{x}</button>)}
          </div>
        )}
        <Field label="Shuma (LEK)"><input inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} /></Field>
        <div className="row end">
          <button type="button" className="btn ghost" onClick={onClose}>Anulo</button>
          <button className={`btn ${plus ? 'success' : 'danger'}`} disabled={busy}>{busy ? 'Duke ruajtur…' : 'Regjistro'}</button>
        </div>
      </form>
    </Modal>
  )
}

// ---------------- Faturat e një ID-je ----------------
function DayInvoices({ day, onClose, onChanged }) {
  const { data, loading, reload } = useLoad(() => rpc('sis_day_invoices', { p_day_id: day.id }), [day.id])
  const [open, setOpen] = useState(null)

  const show = async (id) => {
    try { setOpen(await rpc('sis_get_invoice', { p_id: id })) } catch (e) { notifyError(e) }
  }
  const remove = async (i) => {
    const pin = await askPin(`Fshi faturën ${i.number}?`, `Fatura (${money(i.total, 'LEK')}) hiqet nga pazari.\nMund ta ktheni me butonin "Zhbëj".`)
    if (!pin) return
    try {
      await rpc('sis_delete', { p_type: 'invoice', p_id: i.id, p_pin: pin })
      notify('Fatura u fshi.')
      setOpen(null)
      reload()
      onChanged()
    } catch (e) { notifyError(e) }
  }

  if (open) {
    return (
      <Modal title={`Fatura ${open.number}`} onClose={() => setOpen(null)}>
        <p className="muted">{dateTime(open.created_at).slice(0, 10)} · 🕒 Ora lokale: {open.local_time || dateTime(open.created_at).slice(11)}</p>
        {open.items.map((it) => (
          <div key={it.id} className="kv"><span>{Number(it.qty)} × {it.name}</span><b>{money(it.line_total)}</b></div>
        ))}
        <div className="kv total"><span>TOTALI</span><b>{money(open.total, open.currency)}</b></div>
        <div className="row end wrap">
          <button className="btn danger-ghost" onClick={() => remove(open)}>Fshi</button>
          <button className="btn ghost" onClick={() => savePdf(invoicePdf(open), `Fatura-${open.number}.pdf`)}>PDF</button>
          <button className="btn primary" onClick={() => setOpen(null)}>Mbyll</button>
        </div>
      </Modal>
    )
  }
  return (
    <Modal title={`Faturat – ID ${day.code}`} onClose={onClose}>
      {loading && !data ? <div className="spinner" /> : !data?.length ? <Empty>Nuk ka fatura.</Empty> : (
        <div className="inv-list">
          {data.map((i) => (
            <div key={i.id} className="inv-row static">
              <button className="grow left plain" onClick={() => show(i.id)}>
                <b>{i.number}</b>
                <div className="muted small">Turni {i.turn_no} · 🕒 {i.local_time || dateTime(i.created_at).slice(11)}</div>
              </button>
              <b className="inv-amount">{money(i.total)}</b>
              <button className="icon-btn del" title="Fshi faturën" onClick={() => remove(i)}>🗑</button>
            </div>
          ))}
        </div>
      )}
    </Modal>
  )
}
