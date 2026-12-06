// Përbërës dhe funksione të përbashkëta: formatimi, njoftimet, dritaret e konfirmimit.
import { useEffect, useState } from 'react'

// ---------- Formatimi ----------
export function money(n, cur) {
  const v = Number(n || 0)
  const sign = v < 0 ? '-' : ''
  const [int, dec] = Math.abs(v).toFixed(2).split('.')
  const s = sign + int.replace(/\B(?=(\d{3})+(?!\d))/g, ' ') + ',' + dec
  return cur ? `${s} ${cur}` : s
}

const pad = (n) => String(n).padStart(2, '0')
export function dateTime(iso) {
  if (!iso) return ''
  const d = new Date(iso)
  return `${pad(d.getDate())}.${pad(d.getMonth() + 1)}.${d.getFullYear()} ${pad(d.getHours())}:${pad(d.getMinutes())}`
}
export function dateOnly(iso) {
  if (!iso) return ''
  const d = new Date(iso.length === 10 ? iso + 'T12:00:00' : iso)
  return `${pad(d.getDate())}.${pad(d.getMonth() + 1)}.${d.getFullYear()}`
}
export const today = () => {
  const d = new Date()
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
}
export const firstOfMonth = () => today().slice(0, 8) + '01'

const MONTHS = ['Janar', 'Shkurt', 'Mars', 'Prill', 'Maj', 'Qershor', 'Korrik', 'Gusht', 'Shtator', 'Tetor', 'Nëntor', 'Dhjetor']
export const monthName = (ym) => `${MONTHS[Number(ym.slice(5, 7)) - 1]} ${ym.slice(0, 4)}`

export const LABELS = {
  cash: 'Kesh',
  card: 'Kartë',
  shitje: 'Shitje',
  storno: 'Storno',
  hyrje: 'Pagesë +',
  dalje: 'Pagesë −',
  paguar: 'Paguar',
  anuluar: 'Anuluar',
}

// ---------- Njoftimet (toast) ----------
let toastSubs = []
let toastId = 0
export function notify(text, type = 'ok') {
  const t = { id: ++toastId, text, type }
  toastSubs.forEach((fn) => fn((list) => [...list, t].slice(-2))) // maksimumi 2 njoftime njëherësh
  setTimeout(() => toastSubs.forEach((fn) => fn((list) => list.filter((x) => x.id !== t.id))), 3500)
}
export const notifyError = (e) => notify(e?.message || String(e), 'error')

export function Toasts() {
  const [list, setList] = useState([])
  useEffect(() => {
    toastSubs.push(setList)
    return () => (toastSubs = toastSubs.filter((f) => f !== setList))
  }, [])
  return (
    <div className="toasts">
      {list.map((t) => (
        <div key={t.id} className={`toast ${t.type}`}>{t.text}</div>
      ))}
    </div>
  )
}

// ---------- Dritarja e konfirmimit ----------
let openDialog = null
// ask({ title, message, confirm, danger, input }) → true / false / tekst
export function ask(opts) {
  return new Promise((resolve) => openDialog?.({ ...opts, resolve }))
}

// Çdo fshirje kërkon kodin e fshirjes (verifikohet në server). Kthen kodin ose false.
export const askPin = (title, message) =>
  ask({ title, message, input: 'Kodi i fshirjes', password: true, confirm: 'Fshi', danger: true })

export function DialogHost() {
  const [d, setD] = useState(null)
  const [text, setText] = useState('')
  useEffect(() => {
    openDialog = (o) => {
      setText(o.value || '')
      setD(o)
    }
    return () => (openDialog = null)
  }, [])
  if (!d) return null
  const close = (val) => {
    d.resolve(val)
    setD(null)
  }
  const ok = () => {
    if (d.input) {
      if (!text.trim()) return
      close(text.trim())
    } else close(true)
  }
  return (
    <div className="overlay" onMouseDown={() => close(false)}>
      <div className="dialog" onMouseDown={(e) => e.stopPropagation()}>
        <h3>{d.title || 'Konfirmim'}</h3>
        {d.message && <p className="pre">{d.message}</p>}
        {d.input && (
          <input autoFocus type={d.password ? 'password' : 'text'} placeholder={d.input} value={text} onChange={(e) => setText(e.target.value)}
            onKeyDown={(e) => e.key === 'Enter' && ok()} />
        )}
        <div className="row end">
          <button className="btn ghost" onClick={() => close(false)}>Anulo</button>
          <button className={`btn ${d.danger ? 'danger' : 'primary'}`} onClick={ok}>{d.confirm || 'Po, vazhdo'}</button>
        </div>
      </div>
    </div>
  )
}

// ---------- Përbërës të vegjël ----------
export function Modal({ title, onClose, children, wide }) {
  return (
    <div className="overlay" onMouseDown={onClose}>
      <div className={`modal ${wide ? 'wide' : ''}`} onMouseDown={(e) => e.stopPropagation()}>
        <div className="modal-head">
          <h3>{title}</h3>
          <button className="icon-btn" onClick={onClose} title="Mbyll">✕</button>
        </div>
        {children}
      </div>
    </div>
  )
}

export function Field({ label, children }) {
  return (
    <label className="field">
      <span>{label}</span>
      {children}
    </label>
  )
}

export function Empty({ children }) {
  return <div className="empty">{children}</div>
}

// Tabelë e thjeshtë me totalet LEK/EUR
export function TotalsTable({ totals, rows }) {
  const r = rows || [
    ['shitje', 'Shitje'],
    ['storno', 'Storno (−)'],
    ['hyrje', 'Pagesa +'],
    ['dalje', 'Pagesa − (−)'],
    ['kesh', 'Lëvizja në kesh'],
    ['karte', 'Lëvizja me kartë'],
    ['neto', 'NETO'],
  ]
  return (
    <table className="table compact">
      <thead>
        <tr><th></th><th className="num">LEK</th><th className="num">EUR</th></tr>
      </thead>
      <tbody>
        {r.map(([k, label]) => (
          <tr key={k} className={k === 'neto' || k === 'mbyllje' ? 'bold' : ''}>
            <td>{label}</td>
            <td className="num">{money(totals?.LEK?.[k])}</td>
            <td className="num">{money(totals?.EUR?.[k])}</td>
          </tr>
        ))}
      </tbody>
    </table>
  )
}

// Hook i thjeshtë për të ngarkuar të dhëna nga serveri
export function useLoad(fn, deps) {
  const [data, setData] = useState(null)
  const [loading, setLoading] = useState(true)
  const [tick, setTick] = useState(0)
  useEffect(() => {
    let alive = true
    setLoading(true)
    fn()
      .then((d) => alive && setData(d))
      .catch((e) => alive && notifyError(e))
      .finally(() => alive && setLoading(false))
    return () => (alive = false)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [...deps, tick])
  return { data, loading, reload: () => setTick((t) => t + 1), setData }
}
