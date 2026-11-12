// Ekrani i pezullimit – shfaqet menjëherë kur Zyra çaktivizon agjentin.
import { useEffect, useMemo, useRef, useState } from 'react'

const SYMBOLS = ['🍒', '🍋', '🔔', '⭐', '7️⃣', '💎', '🍀', '🍉', '🍇', '💰']
const THEMES = [
  ['#ff2d95', '#7c3aed'],
  ['#00e5ff', '#2563eb'],
  ['#ffd400', '#ff6a00'],
  ['#39ff14', '#059669'],
  ['#ff3b3b', '#9d174d'],
]
const rnd = (n) => Math.floor(Math.random() * n)
const sym = () => SYMBOLS[rnd(SYMBOLS.length)]

export default function Suspended() {
  const theme = useMemo(() => THEMES[rnd(THEMES.length)], [])
  const [reels, setReels] = useState(() => [0, 1, 2].map(() => [sym(), sym(), sym()]))
  const [spinning, setSpinning] = useState([true, true, true])
  const [win, setWin] = useState(false)
  const spinRef = useRef(spinning)
  spinRef.current = spinning

  useEffect(() => {
    let timers = []
    let alive = true
    const spinTimer = setInterval(() => {
      setReels((rs) => rs.map((r, i) => (spinRef.current[i] ? [sym(), sym(), sym()] : r)))
    }, 80)

    const round = () => {
      if (!alive) return
      setWin(false)
      spinRef.current = [true, true, true]
      setSpinning([true, true, true])
      const base = 900 + rnd(1200)
      const final = [sym(), sym(), sym()]
      if (Math.random() < 0.25) final[1] = final[2] = final[0] // herë pas here tre të njëjta
      ;[0, 1, 2].forEach((i) => {
        timers.push(setTimeout(() => {
          spinRef.current = spinRef.current.map((s, j) => (j === i ? false : s))
          setReels((rs) => rs.map((r, j) => (j === i ? [sym(), final[i], sym()] : r)))
          setSpinning((sp) => sp.map((s, j) => (j === i ? false : s)))
          if (i === 2 && final[0] === final[1] && final[1] === final[2]) setWin(true)
        }, base + i * (350 + rnd(500))))
      })
      timers.push(setTimeout(round, base + 2600 + rnd(1500)))
    }
    round()
    return () => {
      alive = false
      clearInterval(spinTimer)
      timers.forEach(clearTimeout)
    }
  }, [])

  return (
    <div className="suspended" style={{ '--c1': theme[0], '--c2': theme[1] }}>
      <div className="lights top">{Array.from({ length: 18 }, (_, i) => <i key={i} style={{ animationDelay: `${(i % 3) * 0.2}s` }} />)}</div>
      <div className="machine">
        <div className="machine-top">SIS</div>
        <div className="reels">
          {reels.map((r, i) => (
            <div key={i} className={`reel ${spinning[i] ? 'spinning' : 'stopped'}`}>
              <div className="cell small">{r[0]}</div>
              <div className="cell">{r[1]}</div>
              <div className="cell small">{r[2]}</div>
            </div>
          ))}
          <div className="payline" />
        </div>
        <div className={`win ${win ? 'show' : ''}`}>★ ★ ★</div>
      </div>
      <h1 className="neon">START NEW GAME TO PLAY</h1>
      <div className="lights bottom">{Array.from({ length: 18 }, (_, i) => <i key={i} style={{ animationDelay: `${(i % 3) * 0.2}s` }} />)}</div>
    </div>
  )
}
