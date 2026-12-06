// Ekrani i Zyrës: agjentët, produktet, ekonomia mujore, historiku, cilësimet.
import { useEffect, useState } from 'react'
import { rpc } from './supabase.js'
import { money, dateTime, notify, notifyError, ask, askPin, Modal, Field, Empty, useLoad } from './ui.jsx'
import { Economy, MonthlyReports } from './OfficeFinance.jsx'
import Supplies from './Supplies.jsx'

// [çelësi, ikona, emri i plotë, emri i shkurtër për telefon]
const MENU = [
  ['economy', '💰', 'Ekonomia mujore', 'Ekonomia'],
  ['monthly', '📅', 'Mujore', 'Mujore'],
  ['agents', '👤', 'Agjentët', 'Agjentët'],
  ['products', '👕', 'Produktet', 'Produktet'],
  ['supplies', '📦', 'Furnizimi', 'Furnizimi'],
  ['history', '↶', 'Historiku i veprimeve', 'Historiku'],
  ['settings', '⚙️', 'Cilësimet', 'Cilësimet'],
]

export default function Office({ user, onLogout }) {
  const [page, setPage] = useState('economy')
  const [agentId, setAgentId] = useState(null) // dyqani i zgjedhur te Ekonomia (gjithmonë vetëm një)
  const base = useLoad(() => rpc('sis_office_data'), [])
  const b = base.data || { stores: [], agents: [], categories: [], products: [] }
  const props = { base: b, reload: base.reload }
  const [ver, setVer] = useState(0) // rifreskon faqen pas "Zhbëj"
  const refreshAll = () => { base.reload(); setVer((v) => v + 1) }

  const undoLast = async () => {
    try {
      const log = await rpc('sis_office_log')
      const last = log.find((x) => x.undoable)
      if (!last) return notify('Nuk ka asnjë veprim për të zhbërë.', 'error')
      if (!(await ask({ title: 'Zhbëj hapin e fundit?', message: `${last.label}\n(${dateTime(last.created_at)})`, confirm: 'Po, zhbëje' }))) return
      await rpc('sis_undo', { p_id: last.id })
      notify('U zhbë: ' + last.label)
      refreshAll()
    } catch (e) {
      notifyError(e)
    }
  }

  return (
    <div className="office-app">
      <aside className="sidebar">
        <div className="brand">SIS</div>
        <div className="who light">Zyra · {user.username}</div>
        <nav>
          {MENU.map(([k, icon, label, short]) => (
            <button key={k} className={page === k ? 'active' : ''} onClick={() => { setPage(k); base.reload() }}>
              <span className="nav-icon">{icon}</span>
              <span className="nav-full">{label}</span>
              <span className="nav-short">{short}</span>
            </button>
          ))}
        </nav>
        <div className="side-actions">
          <button className="btn undo-btn" onClick={undoLast}>↶ Zhbëj<span className="nav-full"> hapin e fundit</span></button>
          <button className="btn ghost light" onClick={onLogout}>Dil</button>
        </div>
      </aside>
      <main className="office-main" key={ver}>
        {page === 'agents' && <Agents {...props} onView={(id) => { setAgentId(id); setPage('economy') }} />}
        {page === 'products' && <Products {...props} />}
        {page === 'supplies' && <Supplies />}
        {page === 'monthly' && <MonthlyReports {...props} agentId={agentId} setAgentId={setAgentId} />}
        {page === 'economy' && <Economy {...props} agentId={agentId} setAgentId={setAgentId} />}
        {page === 'history' && <History onUndone={refreshAll} />}
        {page === 'settings' && <Settings {...props} />}
      </main>
    </div>
  )
}

// ---------------- AGJENTËT ----------------
function Agents({ base, reload, onView }) {
  const [edit, setEdit] = useState(null)
  const agents = base.agents.filter((a) => !a.archived)
  const storeName = (id) => base.stores.find((s) => s.id === id)?.name || '—'

  useEffect(() => {
    const id = setInterval(reload, 10000) // statusi online
    return () => clearInterval(id)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const setActive = async (a, active) => {
    const ok = await ask(active
      ? { title: 'AKTIVO AGJENTIN', message: `Agjenti "${a.full_name || a.username}" do të mund të hyjë përsëri në SIS.`, confirm: 'Po, aktivizoje' }
      : { title: 'ÇAKTIVO AGJENTIN', message: `Agjenti "${a.full_name || a.username}" do të bllokohet MENJËHERË.\nTë gjitha sesionet do të mbyllen dhe nuk do të mund të bëjë pagesa ose fatura.`, confirm: 'Po, çaktivizoje', danger: true })
    if (!ok) return
    try {
      await rpc('sis_set_agent_active', { p_id: a.id, p_active: active })
      notify(active ? 'Agjenti u aktivizua.' : 'Agjenti u çaktivizua menjëherë.')
      reload()
    } catch (e) {
      notifyError(e)
    }
  }
  const remove = async (a) => {
    const pin = await askPin('Fshi agjentin?', `"${a.full_name || a.username}" do të fshihet. Një agjent që ka shitje nuk fshihet pa fshirë më parë të dhënat e tij.`)
    if (!pin) return
    try {
      await rpc('sis_delete', { p_type: 'agent', p_id: a.id, p_pin: pin })
      notify('Agjenti u fshi.')
      reload()
    } catch (e) {
      notifyError(e)
    }
  }

  return (
    <>
      <div className="row between">
        <h1>Agjentët</h1>
        <button className="btn primary" onClick={() => setEdit({})}>+ Agjent i ri</button>
      </div>
      <p className="muted">Klikoni <b>Shiko agjentin</b> për të parë ekonominë e tij. Çdo dyqan llogaritet veçmas.</p>
      {!agents.length ? <div className="card"><Empty>Nuk ka agjentë. Shtoni agjentin e parë.</Empty></div> : (
        <div className="agent-cards">
          {agents.map((a) => (
            <div key={a.id} className="card agent-card">
              <div className="row">
                <span className="agent-avatar">{(a.full_name || a.username).charAt(0).toUpperCase()}</span>
                <div className="grow">
                  <h2>{a.full_name || a.username}</h2>
                  <div className="muted">📍 {storeName(a.store_id)} · {a.username}</div>
                </div>
                {a.active ? <span className="badge paguar">Aktiv</span> : <span className="badge anuluar">Çaktivizuar</span>}
              </div>
              <div className="muted small"><span className={`dot ${a.online ? 'on' : ''}`} />{a.online ? 'Online tani' : 'Offline'}</div>
              <button className="btn primary full" onClick={() => onView(a.id)}>Shiko agjentin</button>
              <div className="row wrap">
                {a.active
                  ? <button className="btn danger grow" onClick={() => setActive(a, false)}>ÇAKTIVO AGJENTIN</button>
                  : <button className="btn success grow" onClick={() => setActive(a, true)}>AKTIVO AGJENTIN</button>}
                <button className="btn ghost" onClick={() => setEdit(a)}>Ndrysho</button>
                <button className="btn danger-ghost" onClick={() => remove(a)}>Fshi</button>
              </div>
            </div>
          ))}
        </div>
      )}
      {edit && <AgentForm agent={edit} stores={base.stores} onClose={() => setEdit(null)} onSaved={() => { setEdit(null); reload() }} />}
    </>
  )
}

function AgentForm({ agent, stores, onClose, onSaved }) {
  const [f, setF] = useState({ username: agent.username || '', full_name: agent.full_name || '', store_id: agent.store_id || '', password: '' })
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value })
  const save = async (e) => {
    e.preventDefault()
    try {
      await rpc('sis_save_agent', { p_id: agent.id || null, p_username: f.username, p_full_name: f.full_name, p_store_id: f.store_id ? Number(f.store_id) : null, p_password: f.password })
      notify(agent.id ? 'Agjenti u përditësua.' : 'Agjenti u krijua.')
      onSaved()
    } catch (err) {
      notifyError(err)
    }
  }
  return (
    <Modal title={agent.id ? 'Ndrysho agjentin' : 'Agjent i ri'} onClose={onClose}>
      <form onSubmit={save}>
        <Field label="Emri i plotë"><input value={f.full_name} onChange={set('full_name')} /></Field>
        <Field label="Emri i përdoruesit (për hyrje)"><input value={f.username} onChange={set('username')} /></Field>
        <Field label="Dyqani">
          <select value={f.store_id} onChange={set('store_id')}>
            <option value="">— Zgjidhni —</option>
            {stores.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
          </select>
        </Field>
        <Field label={agent.id ? 'Fjalëkalim i ri (lëreni bosh për ta mbajtur)' : 'Fjalëkalimi'}>
          <input type="password" value={f.password} onChange={set('password')} />
        </Field>
        <div className="row end"><button type="button" className="btn ghost" onClick={onClose}>Anulo</button><button className="btn primary">Ruaj</button></div>
      </form>
    </Modal>
  )
}

// ---------------- PRODUKTET ----------------
// Emrat mund të ndryshohen për të gjitha dyqanet ose vetëm për një dyqan.
function Products(props) {
  const [tab, setTab] = useState('products')
  return (
    <>
      <div className="seg">
        <button className={tab === 'products' ? 'active' : ''} onClick={() => setTab('products')}>Produktet</button>
        <button className={tab === 'categories' ? 'active' : ''} onClick={() => setTab('categories')}>Kategoritë</button>
      </div>
      {tab === 'products' ? <ProductList {...props} /> : <Categories {...props} />}
    </>
  )
}

// Emrat e veçantë të një elementi sipas dyqanit: [{ store, name }]
const storeNames = (base, kind, id) =>
  (base.names || [])
    .filter((n) => n.kind === kind && n.item_id === id)
    .map((n) => ({ store: base.stores.find((s) => s.id === n.store_id)?.name || '?', store_id: n.store_id, name: n.name }))

// Çmimet e veçanta të një produkti sipas dyqanit: [{ store, store_id, price }]
const storePrices = (base, id) =>
  (base.prices || [])
    .filter((x) => x.item_id === id)
    .map((x) => ({ store: base.stores.find((s) => s.id === x.store_id)?.name || '?', store_id: x.store_id, price: x.price_lek }))

function PriceCell({ base, item }) {
  return (
    <td className="num">
      {item.price_lek == null ? '—' : money(item.price_lek)}
      {storePrices(base, item.id).map((o) => <div key={o.store_id} className="store-name">📍 {o.store}: <b>{money(o.price)}</b></div>)}
    </td>
  )
}

function NameCell({ base, kind, item }) {
  const own = storeNames(base, kind, item.id)
  return (
    <td>
      {item.name}
      {own.map((o) => <div key={o.store_id} className="store-name">📍 {o.store}: <b>{o.name}</b></div>)}
    </td>
  )
}

// Zgjedhja: ku vlen ndryshimi
function ScopePicker({ stores, scope, setScope }) {
  return (
    <div className="scope">
      <span>Ku të ndryshohet?</span>
      <div className="scope-opts">
        <button type="button" className={scope === 'all' ? 'active' : ''} onClick={() => setScope('all')}>
          {stores.length === 2 ? 'Të dy dyqanet' : 'Të gjitha dyqanet'}
        </button>
        {stores.map((st) => (
          <button type="button" key={st.id} className={scope === st.id ? 'active' : ''} onClick={() => setScope(st.id)}>Vetëm {st.name}</button>
        ))}
      </div>
    </div>
  )
}

function ProductList({ base, reload }) {
  const [edit, setEdit] = useState(null)
  const [search, setSearch] = useState('')
  const [cat, setCat] = useState('')
  const catName = (id) => base.categories.find((c) => c.id === id)?.name || '—'
  const q = search.toLowerCase()
  const list = base.products
    .filter((p) => !p.archived && (!cat || String(p.category_id) === cat)
      && (p.name.toLowerCase().includes(q) || storeNames(base, 'product', p.id).some((o) => o.name.toLowerCase().includes(q))))
    .sort((a, b) => catName(a.category_id).localeCompare(catName(b.category_id)) || (a.price_lek || 0) - (b.price_lek || 0))
  return (
    <>
      <div className="row between">
        <h1>Produktet</h1>
        <button className="btn primary" onClick={() => setEdit({})}>+ Produkt i ri</button>
      </div>
      <div className="card">
        <div className="row">
          <select className="cat-filter" value={cat} onChange={(e) => setCat(e.target.value)}>
            <option value="">Të gjitha kategoritë</option>
            {base.categories.filter((c) => !c.archived).map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </select>
          <input placeholder="Kërko…" value={search} onChange={(e) => setSearch(e.target.value)} />
        </div>
        <p className="muted small">{list.length} produkte · 📍 = emër i veçantë vetëm për atë dyqan</p>
        {!list.length ? <Empty>Nuk ka produkte aktive.</Empty> : (
          <table className="table">
            <thead><tr><th>Produkti</th><th>Kategoria</th><th className="num">Çmimi (LEK)</th><th className="right">Veprime</th></tr></thead>
            <tbody>
              {list.map((p) => (
                <tr key={p.id}>
                  <NameCell base={base} kind="product" item={p} />
                  <td>{catName(p.category_id)}</td>
                  <PriceCell base={base} item={p} />
                  <td className="right nowrap">
                    <button className="btn small ghost" onClick={() => setEdit(p)}>Ndrysho</button>
                    <DeleteBtn type="product" item={p} reload={reload} />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
      {edit && <ProductForm base={base} product={edit} categories={base.categories.filter((c) => !c.archived)} onClose={() => setEdit(null)} onSaved={() => { setEdit(null); reload() }} />}
    </>
  )
}

function ProductForm({ base, product, categories, onClose, onSaved }) {
  const [scope, setScope] = useState('all')
  const [f, setF] = useState({
    name: product.name || '',
    category_id: product.category_id || '',
    price_lek: product.price_lek ?? '',
    price_eur: product.price_eur ?? '',
  })
  const own = storeNames(base, 'product', product.id)
  const ownPrices = storePrices(base, product.id)
  const [storeName, setStoreName] = useState('')
  const [storePrice, setStorePrice] = useState('')
  const pickScope = (sc) => {
    setScope(sc)
    if (sc !== 'all') {
      setStoreName(own.find((o) => o.store_id === sc)?.name || product.name)
      setStorePrice(String(ownPrices.find((o) => o.store_id === sc)?.price ?? product.price_lek ?? ''))
    }
  }
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value })
  const n = (v) => (v === '' || v == null ? null : Number(String(v).replace(',', '.')))
  const save = async (e) => {
    e.preventDefault()
    try {
      if (scope === 'all') {
        await rpc('sis_save_product', { p_id: product.id || null, p_name: f.name, p_category_id: f.category_id ? Number(f.category_id) : null, p_price_lek: n(f.price_lek), p_price_eur: n(f.price_eur) })
        notify(product.id ? 'Produkti u përditësua për të gjitha dyqanet.' : 'Produkti u shtua.')
      } else {
        await rpc('sis_store_product', { p_id: product.id, p_store_id: scope, p_name: storeName, p_price: n(storePrice) })
        notify(`U ndryshua vetëm për ${base.stores.find((s) => s.id === scope)?.name}.`)
      }
      onSaved()
    } catch (err) {
      notifyError(err)
    }
  }
  return (
    <Modal title={product.id ? 'Ndrysho produktin' : 'Produkt i ri'} onClose={onClose}>
      <form onSubmit={save}>
        {product.id && <ScopePicker stores={base.stores} scope={scope} setScope={pickScope} />}
        {scope === 'all' ? (
          <>
            <Field label="Emri i produktit"><input autoFocus value={f.name} onChange={set('name')} /></Field>
            {product.id && (own.length > 0 || ownPrices.length > 0) && <p className="muted small">Nëse ndryshon emrin ose çmimin këtu, emrat ose çmimet e veçanta të dyqaneve zëvendësohen me këtë vlerë.</p>}
            <Field label="Kategoria">
              <select value={f.category_id} onChange={set('category_id')}>
                <option value="">— Pa kategori —</option>
                {categories.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
              </select>
            </Field>
            <Field label="Çmimi (LEK)"><input inputMode="decimal" value={f.price_lek} onChange={set('price_lek')} /></Field>
          </>
        ) : (
          <>
            <Field label={`Emri vetëm për ${base.stores.find((s) => s.id === scope)?.name}`}>
              <input value={storeName} onChange={(e) => setStoreName(e.target.value)} />
            </Field>
            <Field label={`Çmimi (LEK) vetëm për ${base.stores.find((s) => s.id === scope)?.name}`}>
              <input autoFocus inputMode="decimal" value={storePrice} onChange={(e) => setStorePrice(e.target.value)} />
            </Field>
            <p className="muted small">Dyqanet e tjera e mbajnë «{product.name}» me {money(product.price_lek, 'LEK')}. Kategoria ndryshohet vetëm te «{base.stores.length === 2 ? 'Të dy dyqanet' : 'Të gjitha dyqanet'}». Faturat e vjetra nuk ndryshojnë.</p>
          </>
        )}
        <div className="row end"><button type="button" className="btn ghost" onClick={onClose}>Anulo</button><button className="btn primary">Ruaj</button></div>
      </form>
    </Modal>
  )
}

// ---------------- KATEGORITË ----------------
function Categories({ base, reload }) {
  const [edit, setEdit] = useState(null)
  const list = base.categories.filter((c) => !c.archived)
  return (
    <>
      <div className="row between">
        <h1>Kategoritë</h1>
        <button className="btn primary" onClick={() => setEdit({})}>+ Kategori e re</button>
      </div>
      <div className="card">
        {!list.length ? <Empty>Nuk ka kategori.</Empty> : (
          <table className="table">
            <thead><tr><th>Kategoria</th><th className="num">Produkte</th><th className="right">Veprime</th></tr></thead>
            <tbody>
              {list.map((c) => (
                <tr key={c.id}>
                  <NameCell base={base} kind="category" item={c} />
                  <td className="num">{c.product_count}</td>
                  <td className="right nowrap">
                    <button className="btn small ghost" onClick={() => setEdit(c)}>Ndrysho</button>
                    <DeleteBtn type="category" item={c} reload={reload} />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
      {edit && <CategoryForm base={base} category={edit} onClose={() => setEdit(null)} onSaved={() => { setEdit(null); reload() }} />}
    </>
  )
}

function CategoryForm({ base, category, onClose, onSaved }) {
  const [scope, setScope] = useState('all')
  const own = storeNames(base, 'category', category.id)
  const [name, setName] = useState(category.name || '')
  const pickScope = (sc) => {
    setScope(sc)
    setName(sc === 'all' ? category.name : own.find((o) => o.store_id === sc)?.name || category.name)
  }
  const save = async (e) => {
    e.preventDefault()
    try {
      if (scope === 'all') {
        await rpc('sis_save_category', { p_id: category.id || null, p_name: name })
        notify(category.id ? 'Kategoria u ndryshua për të gjitha dyqanet.' : 'Kategoria u shtua.')
      } else {
        await rpc('sis_rename', { p_kind: 'category', p_id: category.id, p_store_id: scope, p_name: name })
        notify(`Kategoria u ndryshua vetëm për ${base.stores.find((s) => s.id === scope)?.name}.`)
      }
      onSaved()
    } catch (err) {
      notifyError(err)
    }
  }
  return (
    <Modal title={category.id ? 'Ndrysho kategorinë' : 'Kategori e re'} onClose={onClose}>
      <form onSubmit={save}>
        {category.id && <ScopePicker stores={base.stores} scope={scope} setScope={pickScope} />}
        <Field label={scope === 'all' ? 'Emri i kategorisë' : `Emri vetëm për ${base.stores.find((s) => s.id === scope)?.name}`}>
          <input autoFocus value={name} onChange={(e) => setName(e.target.value)} />
        </Field>
        {category.id && scope === 'all' && own.length > 0 && <p className="muted small">Emrat e veçantë të dyqaneve zëvendësohen me këtë emër.</p>}
        {scope !== 'all' && <p className="muted small">Dyqanet e tjera e mbajnë emrin «{category.name}».</p>}
        <div className="row end"><button type="button" className="btn ghost" onClick={onClose}>Anulo</button><button className="btn primary">Ruaj</button></div>
      </form>
    </Modal>
  )
}

// ---------------- Butoni i fshirjes ----------------
const TYPE_NAME = { product: 'produktin', category: 'kategorinë', agent: 'agjentin', invoice: 'faturën' }

function DeleteBtn({ type, item, reload }) {
  const run = async () => {
    const name = item.name || item.full_name || item.username
    let extra = ''
    if (type === 'product' && item.sold) extra = '\nFaturat e vjetra do ta ruajnë emrin dhe çmimin e produktit.'
    if (type === 'category' && item.product_count) extra = `\n${item.product_count} produkte do të mbeten pa kategori.`
    const pin = await askPin(`Fshi ${TYPE_NAME[type]}?`, `"${name}" do të fshihet. Mund ta zhbëni me butonin "Zhbëj".${extra}`)
    if (!pin) return
    try {
      await rpc('sis_delete', { p_type: type, p_id: item.id, p_pin: pin })
      notify('U fshi.')
      reload()
    } catch (e) {
      notifyError(e)
    }
  }
  return <button className="btn small danger-ghost" onClick={run}>Fshi</button>
}

// ---------------- CILËSIMET ----------------
function Settings({ base, reload }) {
  const editStore = async (s) => {
    const name = await ask({ title: s ? 'Ndrysho dyqanin' : 'Dyqan i ri', message: s ? `Emri aktual: ${s.name}` : '', input: 'Emri i dyqanit', confirm: 'Vazhdo' })
    if (!name) return
    const code = await ask({ title: 'Kodi i dyqanit', message: `Kodi shfaqet në numrin e faturës (p.sh. 5M-2026-000001).${s ? `\nKodi aktual: ${s.code}` : ''}`, input: 'Kodi (1–5 shkronja/numra)', confirm: 'Ruaj' })
    if (!code) return
    try {
      await rpc('sis_save_store', { p_id: s?.id || null, p_name: name, p_code: code })
      notify('Dyqani u ruajt.')
      reload()
    } catch (e) {
      notifyError(e)
    }
  }
  const changePin = async () => {
    const old = await ask({ title: 'Kodi aktual i fshirjes', input: 'Kodi aktual', password: true, confirm: 'Vazhdo' })
    if (!old) return
    const neu = await ask({ title: 'Kodi i ri i fshirjes', message: 'Të paktën 4 karaktere.', input: 'Kodi i ri', password: true, confirm: 'Ruaj' })
    if (!neu) return
    try {
      await rpc('sis_set_reset_pin', { p_old: old, p_new: neu })
      notify('Kodi i fshirjes u ndryshua.')
    } catch (e) {
      notifyError(e)
    }
  }
  const cleanup = async () => {
    if (!(await ask({ title: 'Pastro të dhënat e panevojshme?', message: 'Do të fshihen sesionet e skaduara dhe regjistrat e vjetër të hyrjeve. Të dhënat financiare NUK preken.', confirm: 'Po, pastro' }))) return
    try {
      const r = await rpc('sis_cleanup')
      notify(`U fshinë ${r.sessions} sesione dhe ${r.attempts} regjistra hyrjesh.`)
    } catch (e) {
      notifyError(e)
    }
  }
  return (
    <>
      <h1>Cilësimet</h1>
      <div className="two-col">
        <div className="card"><ChangePassword /></div>
        <div className="card">
          <div className="row between"><h2>Dyqanet</h2><button className="btn primary small" onClick={() => editStore(null)}>+ Dyqan i ri</button></div>
          <table className="table">
            <thead><tr><th>Dyqani</th><th>Kodi</th><th></th></tr></thead>
            <tbody>
              {base.stores.map((s) => (
                <tr key={s.id}><td>{s.name}</td><td>{s.code}</td><td className="right"><button className="btn small ghost" onClick={() => editStore(s)}>Ndrysho</button></td></tr>
              ))}
            </tbody>
          </table>
          <h2>Kodi i fshirjes</h2>
          <p className="muted">Kërkohet për çdo fshirje (fatura, turne, ID, pagesa, "Fshi të gjitha"). Kodi fillestar është 1234.</p>
          <button className="btn ghost" onClick={changePin}>Ndrysho kodin</button>
          <h2 className="top-gap">Mirëmbajtja</h2>
          <p className="muted">Fshin sesionet e vjetra dhe regjistrat e hyrjeve.</p>
          <button className="btn ghost" onClick={cleanup}>Pastro të dhënat e panevojshme</button>
        </div>
      </div>
    </>
  )
}

// ---------------- NDRYSHIMI I FJALËKALIMIT ----------------
function ChangePassword() {
  const [old, setOld] = useState('')
  const [n1, setN1] = useState('')
  const [n2, setN2] = useState('')
  const save = async (e) => {
    e.preventDefault()
    if (n1.length < 4) return notify('Fjalëkalimi i ri duhet të ketë të paktën 4 karaktere.', 'error')
    if (n1 !== n2) return notify('Fjalëkalimet e reja nuk përputhen.', 'error')
    try {
      await rpc('sis_change_password', { p_old: old, p_new: n1 })
      notify('Fjalëkalimi u ndryshua me sukses.')
      setOld('')
      setN1('')
      setN2('')
    } catch (err) {
      notifyError(err)
    }
  }
  return (
    <form onSubmit={save}>
      <h2>Ndrysho fjalëkalimin</h2>
      <Field label="Fjalëkalimi aktual"><input type="password" value={old} onChange={(e) => setOld(e.target.value)} /></Field>
      <Field label="Fjalëkalimi i ri"><input type="password" value={n1} onChange={(e) => setN1(e.target.value)} /></Field>
      <Field label="Përsërit fjalëkalimin e ri"><input type="password" value={n2} onChange={(e) => setN2(e.target.value)} /></Field>
      <button className="btn primary">Ruaj fjalëkalimin</button>
    </form>
  )
}

// ---------------- HISTORIKU I VEPRIMEVE (ZHBËJ) ----------------
function History({ onUndone }) {
  const { data, loading, reload } = useLoad(() => rpc('sis_office_log'), [])
  const undo = async (x) => {
    if (!(await ask({ title: 'Zhbëj këtë veprim?', message: x.label, confirm: 'Po, zhbëje' }))) return
    try {
      await rpc('sis_undo', { p_id: x.id })
      notify('U zhbë: ' + x.label)
      reload()
      onUndone()
    } catch (e) {
      notifyError(e)
    }
  }
  const clear = async () => {
    const pin = await askPin('Pastro gjithë listën?', 'Fshihet i gjithë Historiku i veprimeve. Pas kësaj veprimet e vjetra NUK mund të zhbëhen më.')
    if (!pin) return
    try {
      const n = await rpc('sis_clear_log', { p_pin: pin })
      notify(`Lista u pastrua (${n} veprime).`)
      reload()
    } catch (e) {
      notifyError(e)
    }
  }
  return (
    <>
      <div className="row between wrap">
        <h1 className="no-margin">Historiku i veprimeve</h1>
        <button className="btn danger" disabled={!data?.length} onClick={clear}>Fshi të gjitha – pastro listën</button>
      </div>
      <p className="muted top-gap">Çdo veprim i Zyrës regjistrohet këtu dhe mund të zhbëhet: krijime, ndryshime, fshirje, arkivime, pagesa, anulime, mbyllje muaji, çaktivizime.</p>
      <div className="card">
        {loading && !data ? <div className="spinner" /> : !data?.length ? <Empty>Ende nuk ka veprime.</Empty> : (
          <table className="table">
            <thead><tr><th>Data</th><th>Përdoruesi</th><th>Veprimi</th><th></th></tr></thead>
            <tbody>
              {data.map((x) => (
                <tr key={x.id} className={x.undone ? 'cancelled' : ''}>
                  <td className="nowrap">{dateTime(x.created_at)}</td>
                  <td>{x.user_name}</td>
                  <td>{x.label}</td>
                  <td className="right nowrap">
                    {x.undone ? <span className="badge anuluar">Zhbërë</span> : x.undoable && <button className="btn small ghost" onClick={() => undo(x)}>↶ Zhbëj</button>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
    </>
  )
}
