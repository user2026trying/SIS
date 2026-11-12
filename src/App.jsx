// SIS – komponenti kryesor: hyrja, kontrolli i sesionit dhe pezullimi.
import { useCallback, useEffect, useRef, useState } from 'react'
import { rpc, getToken, setToken, onAuthEvent, isConfigured } from './supabase.js'
import { Toasts, DialogHost } from './ui.jsx'
import Login from './Login.jsx'
import Suspended from './Suspended.jsx'
import Agent from './Agent.jsx'
import Office from './Office.jsx'

const CHECK_EVERY_MS = 4000

export default function App() {
  // status: 'loading' | 'login' | 'ok' | 'suspended'
  const [status, setStatus] = useState(getToken() ? 'loading' : 'login')
  const [user, setUser] = useState(null)
  const statusRef = useRef(status)
  statusRef.current = status

  const toLogin = useCallback(() => {
    setToken(null)
    setUser(null)
    setStatus('login')
  }, [])

  // Pyet serverin për gjendjen e sesionit
  const check = useCallback(async () => {
    if (!getToken() || !isConfigured) return
    try {
      const r = await rpc('sis_check')
      if (r.status === 'ok') {
        setUser(r.user)
        setStatus('ok')
      } else if (r.status === 'suspended') {
        setStatus('suspended')
      } else {
        toLogin()
      }
    } catch {
      // pa lidhje: mbajmë gjendjen; nëse ishte duke u ngarkuar, kalojmë te hyrja
      if (statusRef.current === 'loading') toLogin()
    }
  }, [toLogin])

  useEffect(() => {
    check()
    const id = setInterval(check, CHECK_EVERY_MS)
    const onVisible = () => document.visibilityState === 'visible' && check()
    const onStorage = (e) => e.key === 'sis_token' && (e.newValue ? check() : toLogin())
    document.addEventListener('visibilitychange', onVisible)
    window.addEventListener('focus', check)
    window.addEventListener('storage', onStorage)
    const off = onAuthEvent((ev) => (ev === 'suspended' ? setStatus('suspended') : toLogin()))
    return () => {
      clearInterval(id)
      document.removeEventListener('visibilitychange', onVisible)
      window.removeEventListener('focus', check)
      window.removeEventListener('storage', onStorage)
      off()
    }
  }, [check, toLogin])

  const onLogin = (r) => {
    setToken(r.token)
    if (r.status === 'suspended') {
      setStatus('suspended')
    } else {
      setUser(r.user)
      setStatus('ok')
    }
  }

  const logout = async () => {
    try {
      await rpc('sis_logout')
    } catch {
      /* edhe pa lidhje dalim */
    }
    toLogin()
  }

  let page
  if (!isConfigured) page = <SetupNeeded />
  else if (status === 'suspended') page = <Suspended />
  else if (status === 'loading') page = <div className="center-screen"><div className="spinner" /></div>
  else if (status === 'ok' && user?.role === 'office') page = <Office user={user} onLogout={logout} />
  else if (status === 'ok' && user?.role === 'agent') page = <Agent user={user} onLogout={logout} />
  else page = <Login onLogin={onLogin} />

  return (
    <>
      {page}
      <DialogHost />
      <Toasts />
    </>
  )
}

function SetupNeeded() {
  return (
    <div className="center-screen">
      <div className="card setup">
        <h1>SIS</h1>
        <h3>Lidhja me databazën mungon</h3>
        <p>Krijoni skedarin <b>.env</b> në dosjen SIS me këto dy rreshta (vlerat merren nga Supabase → Project Settings → API):</p>
        <pre>VITE_SUPABASE_URL=https://....supabase.co{'\n'}VITE_SUPABASE_ANON_KEY=....</pre>
        <p>Pastaj ndaloni terminalin (Ctrl + C) dhe nisni përsëri: <b>npm run dev</b></p>
      </div>
    </div>
  )
}
