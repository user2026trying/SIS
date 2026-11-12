// Faqja e hyrjes në SIS – me "RUAJ HYRJEN" për hyrje me një klikim
import { useState } from 'react'
import { rpc } from './supabase.js'

// Në pajisje ruhet vetëm një kod i rastësishëm, kurrë fjalëkalimi
const KEY = 'sis_saved'
const loadSaved = () => {
  try {
    return JSON.parse(localStorage.getItem(KEY)) || []
  } catch {
    return []
  }
}
const storeSaved = (list) => localStorage.setItem(KEY, JSON.stringify(list))

export default function Login({ onLogin }) {
  const [saved, setSaved] = useState(loadSaved)
  const [username, setUsername] = useState('')
  const [password, setPassword] = useState('')
  const [remember, setRemember] = useState(true)
  const [showForm, setShowForm] = useState(saved.length === 0)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  const forget = (acc) => {
    const list = saved.filter((x) => x.username !== acc.username)
    setSaved(list)
    storeSaved(list)
    if (!list.length) setShowForm(true)
    rpc('sis_forget_login', { p_remember: acc.token }, { auth: false }).catch(() => {})
  }

  // Hyrje me një klikim
  const quick = async (acc) => {
    setError('')
    setBusy(true)
    try {
      const r = await rpc('sis_login_saved', { p_remember: acc.token }, { auth: false })
      if (r.status === 'error') {
        forget(acc)
        setUsername(acc.username)
        setShowForm(true)
        setError(r.message)
      } else onLogin(r)
    } catch (err) {
      setError(err.message)
    } finally {
      setBusy(false)
    }
  }

  const submit = async (e) => {
    e.preventDefault()
    setError('')
    if (!username.trim() || !password) return setError('Plotësoni emrin e përdoruesit dhe fjalëkalimin.')
    setBusy(true)
    try {
      const r = await rpc('sis_login', { p_username: username, p_password: password, p_remember: remember }, { auth: false })
      if (r.status === 'error') return setError(r.message)
      if (r.remember && r.user) {
        const acc = { username: r.user.username, name: r.user.full_name || r.user.username, store: r.user.store_name || 'Zyra', token: r.remember }
        storeSaved([acc, ...loadSaved().filter((x) => x.username !== acc.username)])
      }
      onLogin(r)
    } catch (err) {
      setError(err.message)
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="login-screen">
      <div className="card login">
        <div className="logo">SIS</div>

        {saved.length > 0 && (
          <div className="saved-list">
            {saved.map((acc) => (
              <div key={acc.username} className="saved-row">
                <button className="saved-btn" disabled={busy} onClick={() => quick(acc)}>
                  <span className="saved-avatar">{acc.name.charAt(0).toUpperCase()}</span>
                  <span className="grow left">
                    <b>{acc.name}</b>
                    <small>{acc.store}</small>
                  </span>
                  <span className="saved-go">HYR ➜</span>
                </button>
                <button className="icon-btn" title="Hiq hyrjen e ruajtur" onClick={() => forget(acc)}>✕</button>
              </div>
            ))}
          </div>
        )}

        {error && <div className="alert">{error}</div>}

        {!showForm ? (
          <button className="btn ghost full" onClick={() => setShowForm(true)}>Hyr me llogari tjetër</button>
        ) : (
          <form onSubmit={submit}>
            <label className="field">
              <span>Emri i përdoruesit</span>
              <input autoFocus={!saved.length} autoComplete="username" value={username} onChange={(e) => setUsername(e.target.value)} />
            </label>
            <label className="field">
              <span>Fjalëkalimi</span>
              <input type="password" autoComplete="current-password" value={password} onChange={(e) => setPassword(e.target.value)} />
            </label>
            <label className={`save-login ${remember ? 'on' : ''}`}>
              <input type="checkbox" checked={remember} onChange={(e) => setRemember(e.target.checked)} />
              <span className="save-box">{remember ? '✅' : '⬜'}</span>
              <b>RUAJ HYRJEN</b>
              <small>herën tjetër hyni me një klikim</small>
            </label>
            <button className="btn primary big" disabled={busy}>{busy ? 'Duke hyrë…' : 'HYR'}</button>
          </form>
        )}
      </div>
    </div>
  )
}
