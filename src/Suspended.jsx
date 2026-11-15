// Ekrani që sheh agjenti kur Zyra e çaktivizon: një faqe radioje që "nuk punon".
import { useEffect, useState } from 'react'

export default function Suspended() {
  const [tick, setTick] = useState(0)
  useEffect(() => {
    const id = setInterval(() => setTick((t) => t + 1), 1500)
    return () => clearInterval(id)
  }, [])

  return (
    <div className="radio">
      <div className="radio-card">
        <div className="radio-top">
          <span className="radio-live">● OFFLINE</span>
          <span className="radio-band">FM</span>
        </div>
        <div className="radio-freq">98.1</div>
        <h1 className="radio-title">PLAY RADIO FM 98.1</h1>
        <div className="radio-bars">
          {Array.from({ length: 24 }, (_, i) => <i key={i} />)}
        </div>
        <button className="radio-play" title="Play" onClick={() => setTick((t) => t + 1)}>▶</button>
        <p key={tick} className="radio-error">
          MUSIC NOT WORKING AT THE MOMENT
          <br />
          CHECK YOUR NETWORK INTERNET
        </p>
      </div>
    </div>
  )
}
