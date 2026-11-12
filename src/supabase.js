// Konfigurimi i vetëm i Supabase për SIS.
// Të dhënat lexohen nga skedari .env (shih .env.example).
import { createClient } from '@supabase/supabase-js'

// Heqim çdo karakter të padukshëm që mund të jetë futur gjatë kopjimit
const clean = (v) => String(v || '').replace(/[^\x21-\x7E]/g, '')
const url = clean(import.meta.env.VITE_SUPABASE_URL)
const key = clean(import.meta.env.VITE_SUPABASE_ANON_KEY)

export const isConfigured = Boolean(url && key && !url.includes('XXXX'))

const supabase = isConfigured
  ? createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } })
  : null

const TOKEN_KEY = 'sis_token'
export const getToken = () => localStorage.getItem(TOKEN_KEY)
export const setToken = (t) => (t ? localStorage.setItem(TOKEN_KEY, t) : localStorage.removeItem(TOKEN_KEY))

// Njoftohet App kur serveri thotë "pezulluar" ose "sesion i pavlefshëm"
const listeners = new Set()
export const onAuthEvent = (fn) => {
  listeners.add(fn)
  return () => listeners.delete(fn)
}
const emit = (ev) => listeners.forEach((fn) => fn(ev))

// Thirrje e një funksioni në server. Të gjitha veprimet kalojnë këtu.
export async function rpc(name, params = {}, { auth = true } = {}) {
  if (!supabase) throw new Error('SIS nuk është lidhur me Supabase. Plotësoni skedarin .env.')
  const body = auth ? { p_token: getToken(), ...params } : params
  let res
  try {
    res = await supabase.rpc(name, body)
  } catch {
    throw new Error('Nuk ka lidhje me serverin. Kontrolloni internetin.')
  }
  const { data, error } = res
  if (error) {
    const msg = error.message || ''
    if (msg.includes('SIS_SUSPENDED')) {
      emit('suspended')
      throw new Error('Llogaria juaj është pezulluar.')
    }
    if (msg.includes('SIS_SESSION')) {
      emit('invalid')
      throw new Error('Sesioni ka skaduar. Hyni përsëri.')
    }
    if (/invalid api key|no api key/i.test(msg)) throw new Error('Çelësi i Supabase në skedarin .env është i gabuar.')
    if (/fetch|network/i.test(msg)) throw new Error('Nuk ka lidhje me serverin. Kontrolloni internetin.')
    if (/permission denied/i.test(msg)) throw new Error('Nuk keni leje për këtë veprim.')
    if (/invalid input syntax/i.test(msg)) throw new Error('Të dhëna të pavlefshme. Kontrolloni fushat.')
    throw new Error(msg)
  }
  return data
}
