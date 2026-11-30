// Ekrani i agjentit: shitja, faturat e turnit dhe mbyllja e turnit.
import { useEffect, useMemo, useRef, useState } from 'react'
import { rpc } from './supabase.js'
import { money, dateTime, notify, notifyError, ask, Modal, Empty, useLoad } from './ui.jsx'

const CUR = 'LEK'

// Ora lokale e kompjuterit (p.sh. 15:01)
const localTime = () => {
  const d = new Date()
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`
}

function Clock() {
  const [now, setNow] = useState(new Date())
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 1000)
    return () => clearInterval(id)
  }, [])
  const p = (n) => String(n).padStart(2, '0')
  return <span className="ag-clock">{p(now.getHours())}:{p(now.getMinutes())}:{p(now.getSeconds())}</span>
}

export default function Agent({ user, onLogout }) {
  const [tab, setTab] = useState('sale')
  const ov = useLoad(() => rpc('sis_agent_overview'), [])
  const shift = ov.data?.shift
  const t = shift?.totals?.LEK
  const invoices = ov.data?.invoices || []

  // rifresko herë pas here (p.sh. mbyllja automatike në 00:00)
  useEffect(() => {
    const id = setInterval(ov.reload, 30000)
    return () => clearInterval(id)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const tabs = [
    ['sale', '🛒', 'Shitja'],
    ['invoices', '🧾', `Faturat e turnit (${invoices.length})`],
    ['top', '🏆', 'Top produktet'],
    ['shift', '🔒', 'Mbyll turnin'],
  ]

  return (
    <div className="ag">
      <header className="ag-head">
        <div className="ag-logo">SIS</div>
        <div className="ag-pill">📍 {user.store_name}</div>
        <div className="ag-pill">👤 {user.full_name || user.username}</div>
        <nav className="ag-tabs">
          {tabs.map(([k, icon, label]) => (
            <button key={k} className={tab === k ? 'active' : ''} onClick={() => { setTab(k); ov.reload() }}>
              <span>{icon}</span> {label}
            </button>
          ))}
        </nav>
        <div className="grow" />
        <Clock />
        <button className="btn ghost light" onClick={onLogout}>Dil</button>
      </header>

      <main className="ag-main">
        {tab === 'sale' && <Sale onSold={ov.reload} />}
        {tab === 'invoices' && <ShiftInvoices invoices={invoices} count={shift?.invoice_count ?? 0} items={Number(ov.data?.items_sold || 0)} total={t?.neto} />}
        {tab === 'top' && <TopProducts top={ov.data?.top || []} />}
        {tab === 'shift' && <CloseShift data={ov.data} reload={ov.reload} />}
      </main>
    </div>
  )
}

// ---------------- SHITJA ----------------
function Sale({ onSold }) {
  const { data: cat, loading, reload } = useLoad(() => rpc('sis_catalog'), [])
  const [category, setCategory] = useState(null)
  const [search, setSearch] = useState('')
  const [received, setReceived] = useState('')
  const [cart, setCart] = useState([]) // [{ product, qty }]
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState(null)

  const activeCat = category ?? cat?.categories[0]?.id ?? null
  const products = useMemo(() => {
    const q = search.trim().toLowerCase()
    const all = (cat?.products || []).filter((p) => p.price_lek != null)
    // kërkimi kërkon në të gjitha kategoritë; pa kërkim shfaqet vetëm kategoria e zgjedhur
    return q ? all.filter((p) => p.name.toLowerCase().includes(q)) : all.filter((p) => p.category_id === activeCat)
  }, [cat, activeCat, search])

  const add = (p) =>
    setCart((c) => {
      const ex = c.find((x) => x.product.id === p.id)
      return ex ? c.map((x) => (x === ex ? { ...x, qty: x.qty + 1 } : x)) : [...c, { product: p, qty: 1 }]
    })
  const setQty = (id, qty) => setCart((c) => c.map((x) => (x.product.id === id ? { ...x, qty } : x)).filter((x) => x.qty > 0))

  const count = cart.reduce((s, x) => s + x.qty, 0)
  const total = cart.reduce((s, x) => s + Math.round(x.product.price_lek * x.qty * 100) / 100, 0)
  const receivedNum = received === '' ? total : Number(String(received).replace(',', '.'))
  const change = receivedNum - total
  const quick = [...new Set([Math.ceil(total / 100) * 100, Math.ceil(total / 500) * 500, Math.ceil(total / 1000) * 1000, 2000, 5000])]
    .filter((v) => v >= total && v > 0)
    .slice(0, 4)

  const busyRef = useRef(false) // mbrojtje nga pagesa e dyfishtë (Enter + klikim)
  const pay = async () => {
    if (busyRef.current) return
    if (!cart.length) return notify('Shporta është bosh.', 'error')
    if ((isNaN(receivedNum) || receivedNum < total)) return notify('Shuma e marrë është më e vogël se totali.', 'error')
    busyRef.current = true
    setBusy(true)
    try {
      const inv = await rpc('sis_create_invoice', {
        p_items: cart.map((x) => ({ product_id: x.product.id, qty: x.qty })),
        p_currency: CUR,
        p_method: 'cash',
        p_paid: receivedNum,
        p_local_time: localTime(),
      })
      setDone(inv)
      setCart([])
      setReceived('')
      onSold()
    } catch (e) {
      notifyError(e)
    } finally {
      busyRef.current = false
      setBusy(false)
    }
  }

  // ENTER = PAGUAJ (përveç kur shkruhet te kërkimi ose kur është hapur një dritare)
  const payRef = useRef(pay)
  payRef.current = pay
  useEffect(() => {
    const onKey = (e) => {
      if (e.key !== 'Enter' || e.repeat) return
      if (document.querySelector('.overlay')) return
      const el = document.activeElement
      if (el?.closest?.('.ag-search')) return
      if (el?.classList?.contains('pay')) return // butoni PAGUAJ e kryen vetë
      e.preventDefault()
      payRef.current()
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [])

  return (
    <div className="sale">
      <section className="catalog">
        <div className="ag-search">
          <span>🔍</span>
          <input placeholder="Kërko produktin…" value={search} onChange={(e) => setSearch(e.target.value)} />
          <button className="btn ghost" onClick={reload} title="Rifresko produktet">⟳</button>
        </div>
        <div className="chips">
          {cat?.categories.map((c) => (
            <button key={c.id} className={!search.trim() && activeCat === c.id ? 'chip active' : 'chip'} onClick={() => { setCategory(c.id); setSearch('') }}>{c.name}</button>
          ))}
        </div>
        {loading && !cat ? <div className="spinner" /> : products.length === 0 ? (
          <Empty>{search.trim() ? 'Nuk u gjet asnjë produkt.' : 'Nuk ka produkte në këtë kategori.'}</Empty>
        ) : (
          <div className="grid">
            {products.map((p) => {
              const inCart = cart.find((x) => x.product.id === p.id)
              return (
                <button key={p.id} className={`tile ${inCart ? 'in' : ''}`} onClick={() => add(p)}>
                  {inCart && <span className="tile-count">{inCart.qty}</span>}
                  <span className="tile-price">{money(p.price_lek).replace(',00', '')} <small>LEK</small></span>
                  <span className="tile-name">{p.name}</span>
                </button>
              )
            })}
          </div>
        )}
      </section>

      <aside className="cart">
        <div className="cart-head">
          <h3>🛒 Shporta</h3>
          <span className="cart-count">{count} artikuj</span>
        </div>
        <div className="cart-lines">
          {cart.length === 0 && <div className="cart-empty">Kliko produktet për t'i shtuar në shportë</div>}
          {cart.map((x) => (
            <div key={x.product.id} className="cart-line">
              <div className="grow">
                <div className="bold">{x.product.name}</div>
                <div className="muted small">{money(x.product.price_lek, CUR)}</div>
              </div>
              <div className="qty">
                <button onClick={() => setQty(x.product.id, x.qty - 1)}>−</button>
                <input value={x.qty} onChange={(e) => {
                  const v = Number(e.target.value.replace(',', '.'))
                  if (!isNaN(v) && v >= 0) setQty(x.product.id, v)
                }} />
                <button onClick={() => setQty(x.product.id, x.qty + 1)}>+</button>
              </div>
              <div className="line-total">{money(x.product.price_lek * x.qty)}</div>
              <button className="icon-btn" title="Hiq" onClick={() => setQty(x.product.id, 0)}>✕</button>
            </div>
          ))}
        </div>

        <div className="cart-sum">
          <span>TOTALI</span>
          <b>{money(total, CUR)}</b>
        </div>

        <div className="cash-box">
          <div className="cash-label">💵 Pagesa me kesh</div>
            <div className="row">
              <label className="field">
                <span>Shuma e marrë</span>
                <input inputMode="decimal" placeholder={money(total)} value={received} onChange={(e) => setReceived(e.target.value)} />
              </label>
              <div className="change">
                <span>Kusuri</span>
                <b className={change < 0 ? 'red' : 'green'}>{isNaN(change) ? '-' : money(change, CUR)}</b>
              </div>
            </div>
          {total > 0 && (
            <div className="quick">
              {quick.map((v) => <button key={v} onClick={() => setReceived(String(v))}>{money(v).replace(',00', '')}</button>)}
            </div>
          )}
        </div>

        <div className="row">
          <button className="btn ghost" disabled={!cart.length} onClick={async () => (await ask({ title: 'Pastro shportën?', confirm: 'Po, pastroje', danger: true })) && setCart([])}>Pastro</button>
          <button className="btn pay big grow" disabled={busy || !cart.length} onClick={pay}>
            {busy ? 'Duke ruajtur…' : <>PAGUAJ {money(total, CUR)} <span className="enter-key">Enter ⏎</span></>}
          </button>
        </div>
      </aside>

      {done && <SaleDone inv={done} onClose={() => setDone(null)} />}
    </div>
  )
}

function SaleDone({ inv, onClose }) {
  useEffect(() => {
    const id = setTimeout(onClose, 4000)
    // ENTER = Shitje e re
    const onKey = (e) => {
      if (e.key !== 'Enter' || e.repeat) return
      e.preventDefault()
      onClose()
    }
    window.addEventListener('keydown', onKey)
    return () => {
      clearTimeout(id)
      window.removeEventListener('keydown', onKey)
    }
  }, [onClose])
  return (
    <div className="overlay" onMouseDown={onClose}>
      <div className="done-card" onMouseDown={(e) => e.stopPropagation()}>
        <div className="done-check">✓</div>
        <h2>Pagesa u krye</h2>
        <p className="muted">Fatura {inv.number}</p>
        <div className="done-total">{money(inv.total, inv.currency)}</div>
        <p>Kusuri: <b>{money(inv.change_amount, inv.currency)}</b></p>
        <p className="local-time">🕒 Ora lokale e kompjuterit: <b>{inv.local_time || localTime()}</b></p>
        <button className="btn pay big" onClick={onClose}>Shitje e re <span className="enter-key">Enter ⏎</span></button>
      </div>
    </div>
  )
}

// ---------------- FATURAT E TURNIT ----------------
function ShiftInvoices({ invoices, count, items, total }) {
  const [open, setOpen] = useState(null)
  const show = async (id) => {
    try {
      setOpen(await rpc('sis_get_invoice', { p_id: id }))
    } catch (e) {
      notifyError(e)
    }
  }
  return (
    <div className="card">
      <section className="ag-stats">
        <div className="ag-stat"><span>🧾 Fatura në turn</span><b>{count}</b></div>
        <div className="ag-stat"><span>👕 Artikuj të shitur</span><b>{items}</b></div>
        <div className="ag-stat main"><span>💵 Pazari i turnit</span><b>{money(total, CUR)}</b></div>
      </section>
      <h2>🧾 Faturat e turnit aktual</h2>
      {!invoices.length ? <Empty>Nuk ka fatura në këtë turn.</Empty> : (
        <div className="inv-list">
          {invoices.map((i) => (
            <button key={i.id} className={`inv-row ${i.status}`} onClick={() => show(i.id)}>
              <span className="inv-icon">🧾</span>
              <span className="grow left">
                <b>{i.number}</b>
                <span className="muted small"> · 🕒 Ora lokale e kompjuterit: {i.local_time || dateTime(i.created_at).slice(11)}</span>
              </span>
              {i.status === 'anuluar' && <span className="badge anuluar">Anuluar</span>}
              <b className="inv-amount">{money(i.total, i.currency)}</b>
            </button>
          ))}
        </div>
      )}
      {open && (
        <Modal title={`Fatura ${open.number}`} onClose={() => setOpen(null)}>
          <p className="muted">{dateTime(open.created_at).slice(0, 10)} · 🕒 Ora lokale e kompjuterit: {open.local_time || dateTime(open.created_at).slice(11)}</p>
          {open.status === 'anuluar' && <div className="alert">ANULUAR: {open.cancel_reason}</div>}
          <table className="table compact">
            <thead><tr><th>Produkti</th><th className="num">Sasia</th><th className="num">Çmimi</th><th className="num">Vlera</th></tr></thead>
            <tbody>
              {open.items.map((it) => (
                <tr key={it.id}><td>{it.name}</td><td className="num">{Number(it.qty)}</td><td className="num">{money(it.price)}</td><td className="num">{money(it.line_total)}</td></tr>
              ))}
            </tbody>
          </table>
          <div className="cart-sum"><span>TOTALI</span><b>{money(open.total, open.currency)}</b></div>
        </Modal>
      )}
    </div>
  )
}

// ---------------- MBYLLJA E TURNIT ----------------
function CloseShift({ data, reload }) {
  const [busy, setBusy] = useState(false)
  const [name, setName] = useState('')
  const sh = data?.shift
  const t = sh?.totals?.LEK

  const close = async () => {
    const who = name.trim()
    if (who.length < 2) return notify('Shkruani emrin tuaj për të mbyllur turnin.', 'error')
    const ok = await ask({
      title: 'Mbyll turnin?',
      message: `Turnin po e mbyll: ${who}\nPazari i turnit: ${money(t.neto, CUR)} (${sh.invoice_count} fatura).\n\nBilanci i dërgohet Zyrës dhe pazari nis nga zero.`,
      confirm: 'Po, mbyll turnin',
      danger: true,
    })
    if (!ok) return
    setBusy(true)
    try {
      await rpc('sis_close_shift', { p_name: who })
      notify(`Turni u mbyll nga ${who}. Bilanci u dërgua në Zyrë.`)
      setName('')
      reload()
    } catch (e) {
      notifyError(e)
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="shift-wrap">
      <div className="card shift-card">
        <h2>🔒 Mbyllja e turnit</h2>
        {!sh ? (
          <Empty>Nuk ka turn të hapur. Turni hapet automatikisht me shitjen e parë.</Empty>
        ) : (
          <>
            <p className="muted">Turni u hap më {dateTime(sh.opened_at)}</p>
            <div className="shift-grid">
              <div><span>Fatura</span><b>{sh.invoice_count}</b></div>
              <div><span>Artikuj të shitur</span><b>{Number(data.items_sold || 0)}</b></div>
            </div>
            <div className="cart-sum"><span>PAZARI I TURNIT</span><b>{money(t.neto, CUR)}</b></div>
            <label className="field">
              <span>Emri juaj (kush po e mbyll turnin)</span>
              <input className="name-input" placeholder="p.sh. Kristina" value={name} onChange={(e) => setName(e.target.value)} onKeyDown={(e) => e.key === 'Enter' && close()} />
            </label>
            <button className="btn danger big full" disabled={busy || name.trim().length < 2} onClick={close}>{busy ? 'Duke mbyllur…' : 'MBYLL TURNIN'}</button>
          </>
        )}
        <p className="muted small center">Nëse turni nuk mbyllet, mbyllet automatikisht në ora 00:00.</p>
      </div>
    </div>
  )
}

// ---------------- TOP PRODUKTET ----------------
function TopProducts({ top }) {
  const max = Math.max(1, ...top.map((x) => Number(x.qty)))
  return (
    <div className="card top-card">
      <h2>🏆 Top produktet e shitura në këtë turn</h2>
      {!top.length ? <Empty>Ende nuk ka shitje në këtë turn.</Empty> : (
        <div className="top-list">
          {top.map((x, i) => (
            <div key={x.name} className="top-row">
              <span className={`top-rank r${i + 1}`}>{i + 1}</span>
              <div className="grow">
                <div className="row between"><b>{x.name}</b><span className="muted">{Number(x.qty)} copë · {money(x.total, CUR)}</span></div>
                <div className="top-bar"><i style={{ width: `${(Number(x.qty) / max) * 100}%` }} /></div>
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  )
}
