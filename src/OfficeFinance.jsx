// Zyra – Ekonomia: një dyqan (agjent) në faqe. Çdo ditë ka një ID me 1–3 turne brenda saj.
// E ndërtuar për telefon: kuti të mëdha, pa tabela të gjera.
import { useEffect, useState } from 'react'
import { rpc } from './supabase.js'
import { money, dateTime, dateOnly, monthName, notify, notifyError, ask, askPin, Modal, Field, Empty, useLoad } from './ui.jsx'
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
  const [live, setLive] = useState(false) // dritarja LIVE e turnit të hapur

  // LIVE: Ekonomia rifreskohet vetë çdo 10 sekonda (shitjet e turnit të hapur)
  useEffect(() => {
    const id = setInterval(reload, 10000)
    return () => clearInterval(id)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])
  const [sel, setSel] = useState([]) // ID-të e selektuara me tik për llogaritje
  const toggle = (id) => setSel((x) => (x.includes(id) ? x.filter((y) => y !== id) : [...x, id]))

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
          <button key={a.id} className={agentId === a.id ? 'active' : ''} onClick={() => { setAgentId(a.id); setSel([]) }}>
            📍 {a.full_name || a.username}
          </button>
        ))}
      </div>

      {!ec ? <div className="spinner" /> : (
        <>
          {ec.open && (
            <button className="open-shift" onClick={() => setLive(true)}>
              <b><span className="live-dot" /> LIVE · Turn i hapur tani</b>
              <span>{ec.open.fatura} fatura · {Number(ec.open.artikuj)} produkte · <b>{money(ec.open.pazari, 'LEK')}</b></span>
              <small>Kliko për të parë faturat dhe produktet live, ose për të fshirë një faturë.</small>
            </button>
          )}

          {ec.days.length > 0 && <Calc agentId={agentId} days={ec.days} sel={sel.filter((id) => ec.days.some((d) => d.id === id))} setSel={setSel} onChanged={reload} />}

          {!ec.days.length ? (
            <div className="card"><Empty>Ende nuk ka asnjë ID. ID-ja e parë krijohet kur mbyllet turni i parë.</Empty></div>
          ) : ec.days.map((d) => {
            const paz = d.turns.reduce((s, t) => s + Number(t.pazari), 0)
            const fat = d.turns.reduce((s, t) => s + Number(t.fatura), 0)
            const art = d.turns.reduce((s, t) => s + Number(t.artikuj), 0)
            const pg = d.payments.reduce((s, p) => s + Number(p.amount), 0)
            return (
              <div key={d.id} className={`id-box ${sel.includes(d.id) ? 'picked' : ''}`}>
                <label className="id-head">
                  <input type="checkbox" className="tick" checked={sel.includes(d.id)} onChange={() => toggle(d.id)} />
                  <div className="grow">
                    <span className="id-code">ID {d.code}</span>
                    <span className="id-date">{dateOnly(d.day)}</span>
                    {d.monthly && <span className="monthly-badge">✓ Në Mujore: {d.monthly}</span>}
                  </div>
                  <b className="id-total">{money(paz, 'LEK')}</b>
                </label>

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
          {invDay && <DayInvoices title={`Faturat – ID ${invDay.code}`} load={() => rpc('sis_day_invoices', { p_day_id: invDay.id })} onClose={() => setInvDay(null)} onChanged={reload} />}
          {live && <DayInvoices live title={`LIVE – ${name}`} load={() => rpc('sis_open_invoices', { p_agent_id: agentId })} onClose={() => setLive(false)} onChanged={reload} />}
        </>
      )}
    </>
  )
}

// ---------------- LLOGARIT ID E SELEKTUARA ----------------
// ID-të zgjidhen me tik te kutitë. PDF nxirret vetëm kur shtypet butoni "NXIRR PDF".
function Calc({ agentId, days, sel, setSel, onChanged }) {
  const [res, setRes] = useState(null)
  const [busy, setBusy] = useState(false)
  const key = [...sel].sort((a, b) => a - b).join(',')
  const shown = res && res.key === key ? res.data : null // rezultati vlen vetëm për selektimin aktual
  const all = sel.length === days.length

  const run = async () => {
    if (!sel.length) return notify('Selektoni me tik të paktën një ID.', 'error')
    setBusy(true)
    try {
      setRes({ key, data: await rpc('sis_economy_calc', { p_agent_id: agentId, p_day_ids: sel }) })
    } catch (e) {
      notifyError(e)
    } finally {
      setBusy(false)
    }
  }
  const pdf = () => savePdf(economyPdf(shown), `Ekonomia-${shown.agent.username}-${shown.dite}-ID.pdf`)

  // ID-të e selektuara ruhen në MUJORE (si kopje e shifrave)
  const picked = days.filter((d) => sel.includes(d.id)).sort((a, b) => a.seq - b.seq)
  const notMoved = picked.filter((d) => !d.monthly)
  const transfer = async () => {
    const last = picked[picked.length - 1]
    const title = await ask({
      title: 'Transfero në Mujore',
      message: `${picked.length} ID: ${picked[0].code} – ${last.code}\nShkruani emrin e muajit:`,
      input: 'Emri i muajit', value: monthName(last.day.slice(0, 7)),
      confirm: 'Transfero',
    })
    if (!title) return
    try {
      await rpc('sis_monthly_create', { p_agent_id: agentId, p_day_ids: sel, p_title: title })
      notify(`U transferua në Mujore: ${title}`)
      onChanged()
    } catch (e) {
      notifyError(e)
    }
  }
  const removeSelected = async () => {
    const warn = notMoved.length ? `\n\nKUJDES: ${notMoved.length} nga këto ID NUK janë transferuar në Mujore. Shifrat e tyre humbasin.` : '\n\nTë gjitha janë të ruajtura në Mujore.'
    const pin = await askPin(`Fshi ${picked.length} ID të selektuara?`, `Fshihen turnet, faturat dhe pagesat e tyre nga Ekonomia.${warn}\nMund ta ktheni me "Zhbëj".`)
    if (!pin) return
    try {
      const n = await rpc('sis_delete_days', { p_agent_id: agentId, p_day_ids: sel, p_pin: pin })
      notify(`U fshinë ${n} ID.`)
      setSel([])
      onChanged()
    } catch (e) {
      notifyError(e)
    }
  }

  return (
    <div className="card calc">
      <div className="row between">
        <h2 className="no-margin">Llogarit ID-të</h2>
        <button className="btn ghost small" onClick={() => setSel(all ? [] : days.map((d) => d.id))}>{all ? 'Hiq të gjitha' : 'Selekto të gjitha'}</button>
      </div>
      <p className="muted small">Vendos tik ☑ te ID-të poshtë. Pagesat e tyre mblidhen bashkë.</p>
      <div className="sel-count">{sel.length ? `${sel.length} ID të selektuara` : 'Asnjë ID e selektuar'}</div>
      <button className="btn primary big full" disabled={busy || !sel.length} onClick={run}>{busy ? 'Duke llogaritur…' : 'LLOGARIT ID E SELEKTUARA'}</button>
      {sel.length > 0 && (
        <div className="calc-actions">
          <button className="btn monthly-btn" onClick={transfer}>📅 TRANSFERO NË MUJORE</button>
          <button className="btn danger-ghost" onClick={removeSelected}>🗑 FSHI ID E SELEKTUARA</button>
        </div>
      )}

      {shown && (
        <div className="calc-res">
          <p className="center muted">{shown.dite} ID: {shown.from.code} · {dateOnly(shown.from.day)}{shown.dite > 1 ? ` deri ${shown.to.code} · ${dateOnly(shown.to.day)}` : ''}</p>
          <div className="kv"><span>Numri i faturave</span><b>{shown.fatura}</b></div>
          <div className="kv"><span>Produkte të shitura</span><b>{Number(shown.artikuj)}</b></div>
          <div className="kv"><span>Mesatarja e pazarit ditor</span><b>{money(shown.mes_ditore)}</b></div>
          <div className="kv"><span>Mesatarja e çmimit të shitjes</span><b>{money(shown.mes_cmimi)}</b></div>
          {shown.shpenzime.map((x) => <div key={x.note} className="kv sub"><span>{x.note}</span><b className="red">−{money(x.total)}</b></div>)}
          {shown.te_hyra.map((x) => <div key={x.note} className="kv sub"><span>{x.note}</span><b className="green">+{money(x.total)}</b></div>)}
          <div className="kv"><span>Totali para shpenzimeve</span><b>{money(shown.pazari, 'LEK')}</b></div>
          <div className="kv"><span>Totali i shpenzimeve</span><b className="red">−{money(shown.dalje, 'LEK')}</b></div>
          <div className="kv total"><span>Totali pas shpenzimeve</span><b>{money(shown.pas, 'LEK')}</b></div>
          <button className="btn success big full" onClick={pdf}>NXIRR PDF</button>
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
// Përdoret për faturat e një ID-je dhe për faturat LIVE të turnit të hapur
function DayInvoices({ title, load, live, onClose, onChanged }) {
  const { data, loading, reload } = useLoad(load, [title])
  const [open, setOpen] = useState(null)

  // LIVE: lista rifreskohet vetë çdo 5 sekonda
  useEffect(() => {
    if (!live) return
    const id = setInterval(reload, 5000)
    return () => clearInterval(id)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [live])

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
    <Modal title={title} onClose={onClose}>
      {live && data && (
        <div className="live-sum">
          <span><span className="live-dot" /> {data.length} fatura</span>
          <b>{money(data.reduce((s, i) => s + Number(i.total), 0), 'LEK')}</b>
        </div>
      )}
      {loading && !data ? <div className="spinner" /> : !data?.length ? <Empty>{live ? 'Ende nuk ka fatura në këtë turn.' : 'Nuk ka fatura.'}</Empty> : (
        <div className="inv-list">
          {data.map((i) => (
            <div key={i.id} className="inv-row static">
              <button className="grow left plain" onClick={() => show(i.id)}>
                <b>{i.number}</b>
                <div className="muted small">{i.turn_no ? `Turni ${i.turn_no} · ` : ''}🕒 {i.local_time || dateTime(i.created_at).slice(11)}</div>
                <div className="inv-items">{i.produkte}</div>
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

// ---------------- MUJORE ----------------
// Raportet mujore të ruajtura nga Ekonomia. Shifrat mbeten edhe pasi fshihen ID-të.
export function MonthlyReports({ base, agentId: chosen, setAgentId }) {
  const agents = base.agents.filter((a) => !a.archived)
  const agentId = chosen ?? agents[0]?.id ?? null
  const { data: loaded, reload } = useLoad(
    () => (agentId ? rpc('sis_monthly_list', { p_agent_id: agentId }).then((list) => ({ agentId, list })) : Promise.resolve(null)),
    [agentId],
  )
  const list = loaded && loaded.agentId === agentId ? loaded.list : null

  const del = async (m) => {
    const pin = await askPin(`Fshi "${m.title}" nga Mujore?`, 'Raporti mujor fshihet. Mund ta ktheni me "Zhbëj".')
    if (!pin) return
    try {
      await rpc('sis_delete', { p_type: 'monthly', p_id: m.id, p_pin: pin })
      notify('U fshi nga Mujore.')
      reload()
    } catch (e) {
      notifyError(e)
    }
  }
  const sum = (k) => (list || []).reduce((t, m) => t + Number(m.data[k] || 0), 0)

  if (!agents.length) return (<><h1>Mujore</h1><div className="card"><Empty>Shtoni fillimisht një agjent.</Empty></div></>)
  return (
    <>
      <h1>Mujore</h1>
      <div className="agent-tabs">
        {agents.map((a) => (
          <button key={a.id} className={agentId === a.id ? 'active' : ''} onClick={() => setAgentId(a.id)}>📍 {a.full_name || a.username}</button>
        ))}
      </div>
      {!list ? <div className="spinner" /> : !list.length ? (
        <div className="card"><Empty>Ende nuk ka muaj. Te Ekonomia selektoni ID-të me tik dhe shtypni "TRANSFERO NË MUJORE".</Empty></div>
      ) : (
        <>
          {list.length > 1 && (
            <div className="card">
              <h2>Totali i {list.length} muajve</h2>
              <div className="kv"><span>Totali para shpenzimeve</span><b>{money(sum('pazari'), 'LEK')}</b></div>
              <div className="kv"><span>Totali i shpenzimeve</span><b className="red">−{money(sum('dalje'), 'LEK')}</b></div>
              <div className="kv total"><span>Totali pas shpenzimeve</span><b>{money(sum('pas'), 'LEK')}</b></div>
            </div>
          )}
          {list.map((m) => {
            const c = m.data
            return (
              <div key={m.id} className="id-box">
                <div className="id-head">
                  <div className="grow">
                    <span className="id-code">📅 {m.title}</span>
                    <span className="id-date">{c.dite} ID: {c.from.code} ({dateOnly(c.from.day)}) – {c.to.code} ({dateOnly(c.to.day)})</span>
                  </div>
                  <b className="id-total">{money(c.pas, 'LEK')}</b>
                </div>
                <div className="month-body">
                  <div className="kv"><span>Fatura</span><b>{c.fatura}</b></div>
                  <div className="kv"><span>Produkte të shitura</span><b>{Number(c.artikuj)}</b></div>
                  <div className="kv"><span>Mesatarja e pazarit ditor</span><b>{money(c.mes_ditore)}</b></div>
                  <div className="kv"><span>Mesatarja e çmimit</span><b>{money(c.mes_cmimi)}</b></div>
                  {c.shpenzime.map((x) => <div key={x.note} className="kv sub"><span>{x.note}</span><b className="red">−{money(x.total)}</b></div>)}
                  {c.te_hyra.map((x) => <div key={x.note} className="kv sub"><span>{x.note}</span><b className="green">+{money(x.total)}</b></div>)}
                  <div className="kv"><span>Totali para shpenzimeve</span><b>{money(c.pazari, 'LEK')}</b></div>
                  <div className="kv"><span>Totali i shpenzimeve</span><b className="red">−{money(c.dalje, 'LEK')}</b></div>
                  <div className="kv"><span><b>Totali pas shpenzimeve</b></span><b>{money(c.pas, 'LEK')}</b></div>
                </div>
                <div className="id-actions">
                  <button className="btn success" onClick={() => savePdf(economyPdf(c, m.title), `Mujore-${c.agent.username}-${m.title.replace(/\s+/g, '-')}.pdf`)}>NXIRR PDF</button>
                  <button className="btn danger-ghost" onClick={() => del(m)}>Fshi</button>
                </div>
              </div>
            )
          })}
        </>
      )}
    </>
  )
}
