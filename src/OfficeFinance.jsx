// Zyra – faqja e një agjenti dhe Ekonomia mujore (gjithmonë një agjent i vetëm në faqe).
import { useState } from 'react'
import { rpc } from './supabase.js'
import { money, dateTime, dateOnly, today, monthName, LABELS, notify, notifyError, ask, Modal, Field, Empty, useLoad } from './ui.jsx'
import { economyPdf, invoicePdf, savePdf, printPdf } from './pdf.js'

// ---------------- Pamja e faturës (me PDF) ----------------
function InvoiceView({ invoice: inv, onClose, children }) {
  return (
    <Modal title={`Fatura ${inv.number}`} onClose={onClose}>
      <div className="invoice-meta">
        <div><span>Data</span><b>{dateTime(inv.created_at)}</b></div>
        <div><span>Dyqani</span><b>{inv.store_name}</b></div>
        <div><span>Agjenti</span><b>{inv.agent_name}</b></div>
        <div><span>Pagesa</span><b>{LABELS[inv.method]} · {inv.currency}</b></div>
      </div>
      {inv.status === 'anuluar' && <div className="alert">ANULUAR: {inv.cancel_reason} ({dateTime(inv.cancelled_at)})</div>}
      <table className="table compact">
        <thead><tr><th>Produkti</th><th className="num">Sasia</th><th className="num">Çmimi</th><th className="num">Vlera</th></tr></thead>
        <tbody>
          {inv.items.map((it) => (
            <tr key={it.id}><td>{it.name}</td><td className="num">{Number(it.qty)}</td><td className="num">{money(it.price)}</td><td className="num">{money(it.line_total)}</td></tr>
          ))}
        </tbody>
      </table>
      <div className="cart-sum"><span>TOTALI</span><b>{money(inv.total, inv.currency)}</b></div>
      {inv.method === 'cash' && <p className="muted right">Paguar: {money(inv.paid, inv.currency)} · Kusuri: {money(inv.change_amount, inv.currency)}</p>}
      <div className="row end wrap">
        {children}
        <button className="btn ghost" onClick={() => printPdf(invoicePdf(inv))}>Printo</button>
        <button className="btn primary" onClick={() => savePdf(invoicePdf(inv), `Fatura-${inv.number}.pdf`)}>Shkarko PDF</button>
      </div>
    </Modal>
  )
}

// Zgjedhja e muajit me shigjeta (nuk kalon përtej muajit aktual)
const thisMonth = () => today().slice(0, 7)
function shiftMonth(ym, delta) {
  const d = new Date(Number(ym.slice(0, 4)), Number(ym.slice(5, 7)) - 1 + delta, 1)
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`
}
function MonthNav({ month, setMonth }) {
  return (
    <div className="month-nav">
      <button className="btn ghost" onClick={() => setMonth(shiftMonth(month, -1))}>‹</button>
      <b>{monthName(month)}</b>
      <button className="btn ghost" disabled={month >= thisMonth()} onClick={() => setMonth(shiftMonth(month, 1))}>›</button>
    </div>
  )
}

// ---------------- FAQJA E NJË AGJENTI ----------------
// Çdo ditë është një rresht i vetëm, edhe kur ka disa turne (p.sh. Kristina + Fabina).
export function AgentView({ agentId, onBack }) {
  const [month, setMonth] = useState(thisMonth())
  const { data: st, loading, reload } = useLoad(() => rpc('sis_agent_month', { p_agent_id: agentId, p_month: month }), [agentId, month])
  const [day, setDay] = useState(null)
  if (loading && !st) return <div className="spinner" />
  if (!st || st.agent.id !== agentId) return <button className="btn ghost" onClick={onBack}>← Agjentët</button>
  const a = st.agent
  return (
    <>
      <div className="row between wrap">
        <div className="row">
          <button className="btn ghost" onClick={onBack}>← Agjentët</button>
          <h1 className="no-margin">{a.full_name || a.username}</h1>
          <span className="muted">📍 {a.store_name}</span>
        </div>
        <MonthNav month={month} setMonth={(m) => { setMonth(m); setDay(null) }} />
      </div>

      <div className="stats">
        <div className="stat hero"><span>Pazari i muajit</span><b>{money(st.pazari, 'LEK')}</b></div>
        <div className="stat"><span>Fatura</span><b>{st.fatura}</b></div>
        <div className="stat"><span>Produkte të shitura</span><b>{Number(st.artikuj)}</b></div>
      </div>

      <div className="card">
        <h2>Ditët – {monthName(month)}</h2>
        {!st.days.length ? <Empty>Nuk ka shitje në këtë muaj.</Empty> : (
          <table className="table">
            <thead><tr><th>Data</th><th>Turnet</th><th className="num">Fatura</th><th className="num">Produkte</th><th className="num">Pazari</th><th></th></tr></thead>
            <tbody>
              {st.days.map((d) => (
                <tr key={d.day} className={day === d.day ? 'selected' : ''}>
                  <td className="bold">{dateOnly(d.day)}</td>
                  <td className="muted">{d.names || 'turn i hapur'}</td>
                  <td className="num">{d.fatura}</td>
                  <td className="num">{Number(d.artikuj)}</td>
                  <td className="num bold">{money(d.pazari, 'LEK')}</td>
                  <td className="right"><button className="btn small ghost" onClick={() => setDay(day === d.day ? null : d.day)}>{day === d.day ? 'Mbyll' : 'Faturat'}</button></td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>

      {day && <DayInvoices agentId={agentId} day={day} onChanged={reload} />}
    </>
  )
}

// Faturat e një dite të agjentit (shiko, anulo, arkivo, fshi)
function DayInvoices({ agentId, day, onChanged }) {
  const { data, loading, reload } = useLoad(() => rpc('sis_invoices', {
    p_from: day, p_to: day, p_store_id: null, p_agent_id: agentId, p_status: null, p_archived: false,
  }), [agentId, day])
  const [open, setOpen] = useState(null)
  const refresh = () => { reload(); onChanged() }

  const show = async (id) => {
    try { setOpen(await rpc('sis_get_invoice', { p_id: id })) } catch (e) { notifyError(e) }
  }
  const cancel = async () => {
    const reason = await ask({
      title: `Anulo faturën ${open.number}?`,
      message: `Fatura shënohet "Anuluar" dhe pazari ulet me ${money(open.total, open.currency)}.`,
      input: 'Arsyeja e anulimit', confirm: 'Po, anuloje', danger: true,
    })
    if (!reason) return
    try {
      setOpen(await rpc('sis_cancel_invoice', { p_id: open.id, p_reason: reason }))
      notify('Fatura u anulua.')
      refresh()
    } catch (e) { notifyError(e) }
  }
  const remove = async () => {
    if (!(await ask({
      title: `Fshi faturën ${open.number}?`,
      message: `Fatura (${money(open.total, open.currency)}) hiqet nga pazari.\nMund ta zhbëni nga "Historiku i veprimeve".`,
      confirm: 'Po, fshije', danger: true,
    }))) return
    try {
      await rpc('sis_delete', { p_type: 'invoice', p_id: open.id })
      notify('Fatura u fshi.')
      setOpen(null)
      refresh()
    } catch (e) { notifyError(e) }
  }

  return (
    <div className="card">
      <h2>Faturat e datës {dateOnly(day)}</h2>
      {loading && !data ? <div className="spinner" /> : !data?.length ? <Empty>Nuk ka fatura.</Empty> : (
        <table className="table">
          <thead><tr><th>Nr.</th><th>Ora</th><th className="num">Totali</th><th>Statusi</th><th></th></tr></thead>
          <tbody>
            {data.map((i) => (
              <tr key={i.id} className={i.status === 'anuluar' ? 'cancelled' : ''}>
                <td>{i.number}</td><td>{dateTime(i.created_at).slice(11)}</td>
                <td className="num">{money(i.total, i.currency)}</td>
                <td><span className={`badge ${i.status}`}>{LABELS[i.status]}</span></td>
                <td className="right"><button className="btn small ghost" onClick={() => show(i.id)}>Shiko</button></td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {open && (
        <InvoiceView invoice={open} onClose={() => setOpen(null)}>
          {open.status === 'paguar' && <button className="btn danger" onClick={cancel}>Anulo</button>}
          <button className="btn danger-ghost" onClick={remove}>Fshi</button>
        </InvoiceView>
      )}
    </div>
  )
}

// ---------------- EKONOMIA MUJORE ----------------
// Zgjidhet NJË agjent; shfaqen vetëm të dhënat e tij për periudhën që Zyra ka ruajtur për të.
export function Economy({ base }) {
  const agents = base.agents.filter((a) => !a.archived)
  const [agent, setAgent] = useState(null)
  const agentId = agent ?? agents[0]?.id ?? null
  const { data: loaded, reload } = useLoad(
    () => (agentId ? rpc('sis_economy', { p_agent_id: agentId }) : Promise.resolve(null)),
    [agentId],
  )
  // kurrë mos shfaq të dhënat e agjentit të mëparshëm ndërsa ngarkohet tjetri
  const ec = loaded && loaded.agent.id === agentId ? loaded : null
  const [form, setForm] = useState(null) // 'hyrje' | 'dalje'
  const [dates, setDates] = useState(null) // datat që po ndryshohen, para ruajtjes
  const from = dates?.from ?? ec?.from ?? ''
  const to = dates?.to ?? ec?.to ?? ''

  const savePeriod = async () => {
    try {
      await rpc('sis_economy_period', { p_agent_id: agentId, p_from: from, p_to: to })
      notify('Periudha u ruajt për këtë agjent.')
      setDates(null)
      reload()
    } catch (e) { notifyError(e) }
  }
  const reset = async () => {
    const pin = await ask({
      title: `Reseto pazarin e ${name}?`,
      message: 'Bilanci, pazari dhe statistikat e këtij agjenti dalin 0,00 dhe numërimi fillon nga ky moment.\nFaturat nuk fshihen. Mund ta zhbëni nga "Historiku i veprimeve".',
      input: 'Kodi i resetimit', password: true, confirm: 'Reseto pazarin', danger: true,
    })
    if (!pin) return
    try {
      await rpc('sis_reset_pazari', { p_agent_id: agentId, p_pin: pin })
      notify('Pazari u resetua. Bilanci është 0,00.')
      reload()
    } catch (e) { notifyError(e) }
  }
  const del = async (p) => {
    if (!(await ask({ title: 'Fshi pagesën?', message: `${money(p.amount, 'LEK')} – ${p.note}\nMund ta zhbëni nga "Historiku i veprimeve".`, confirm: 'Po, fshije', danger: true }))) return
    try {
      await rpc('sis_delete', { p_type: 'payment', p_id: p.id })
      notify('Pagesa u fshi.')
      reload()
    } catch (e) { notifyError(e) }
  }

  if (!agents.length) return (<><h1>Ekonomia mujore</h1><div className="card"><Empty>Shtoni fillimisht një agjent.</Empty></div></>)
  const name = ec ? ec.agent.full_name || ec.agent.username : ''
  return (
    <>
      <h1>Ekonomia mujore</h1>
      <p className="muted">Zgjidhni agjentin. Çdo agjent ka ekonominë dhe periudhën e vet, të ndarë nga të tjerët.</p>
      <div className="agent-tabs">
        {agents.map((a) => (
          <button key={a.id} className={agentId === a.id ? 'active' : ''} onClick={() => { setAgent(a.id); setForm(null); setDates(null) }}>
            {a.full_name || a.username}
          </button>
        ))}
      </div>

      {!ec ? <div className="spinner" /> : (
        <>
          <div className="card filters">
            <Field label={`Periudha e ${name} – nga data`}><input type="date" value={from} onChange={(e) => setDates({ from: e.target.value, to })} /></Field>
            <Field label="Deri më (përfshirë)"><input type="date" value={to} onChange={(e) => setDates({ from, to: e.target.value })} /></Field>
            <button className="btn primary" disabled={!dates} onClick={savePeriod}>Ruaj periudhën</button>
            {!ec.saved && !dates && <span className="muted small">Pa periudhë të ruajtur: shfaqet muaji aktual.</span>}
            <span className="grow" />
            <button className="btn danger-ghost" onClick={reset}>Reseto pazarin</button>
          </div>
          {ec.reset_at && <p className="muted small">Pazari u resetua më {dateTime(ec.reset_at)}. Shifrat numërohen nga ai moment.</p>}

          <div className="stats">
            <div className="stat"><span>Pazari</span><b>{money(ec.pazari)}</b></div>
            <div className="stat"><span>Pagesa +</span><b className="green">+{money(ec.hyrje)}</b></div>
            <div className="stat"><span>Pagesa −</span><b className="red">−{money(ec.dalje)}</b></div>
            <div className="stat hero"><span>Bilanci</span><b>{money(ec.bilanci, 'LEK')}</b></div>
          </div>
          <div className="stats">
            <div className="stat"><span>Fatura të gjeneruara</span><b>{ec.fatura}</b></div>
            <div className="stat"><span>Produkte të shitura</span><b>{Number(ec.artikuj)}</b></div>
            <div className="stat"><span>Mesatarja ditore</span><b>{money(ec.mes_ditore)}</b></div>
            <div className="stat"><span>Mesatarja e çmimit</span><b>{money(ec.mes_cmimi)}</b></div>
          </div>

          <div className="card">
            <div className="row between wrap">
              <h2 className="no-margin">Pagesat – {name}</h2>
              <div className="row">
                <button className="btn success" onClick={() => setForm('hyrje')}>+ Pagesë +</button>
                <button className="btn danger" onClick={() => setForm('dalje')}>− Pagesë −</button>
                <button className="btn ghost" onClick={() => savePdf(economyPdf(ec), `Ekonomia-${ec.agent.username}-${ec.from}_${ec.to}.pdf`)}>PDF</button>
              </div>
            </div>
            {!ec.payments.length ? <Empty>Nuk ka pagesa në këtë periudhë. Shtoni p.sh. qeranë ose pagat.</Empty> : (
              <table className="table">
                <thead><tr><th>Data</th><th>Përshkrimi</th><th className="num">Shuma</th><th></th></tr></thead>
                <tbody>
                  {ec.payments.map((p) => (
                    <tr key={p.id}>
                      <td>{dateOnly(p.created_at)}</td><td>{p.note}</td>
                      <td className={`num bold ${p.amount < 0 ? 'red' : 'green'}`}>{p.amount > 0 ? '+' : '−'}{money(Math.abs(p.amount), 'LEK')}</td>
                      <td className="right"><button className="btn small danger-ghost" onClick={() => del(p)}>Fshi</button></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </div>
          {form && <PaymentModal kind={form} agentId={agentId} agentName={name} onClose={() => setForm(null)} onSaved={() => { setForm(null); reload() }} />}
        </>
      )}
    </>
  )
}

function PaymentModal({ kind, agentId, agentName, onClose, onSaved }) {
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
      await rpc('sis_agent_payment', { p_agent_id: agentId, p_kind: kind, p_amount: a, p_note: note })
      notify('Pagesa u regjistrua.')
      onSaved()
    } catch (err) {
      notifyError(err)
    } finally {
      setBusy(false)
    }
  }
  return (
    <Modal title={`${plus ? 'Pagesë +' : 'Pagesë −'} për ${agentName}`} onClose={onClose}>
      <form onSubmit={save}>
        <Field label="Përshkrimi"><input autoFocus value={note} placeholder={plus ? 'p.sh. Depozitë' : 'p.sh. Qeraja, Paga e punëtorëve'} onChange={(e) => setNote(e.target.value)} /></Field>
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
