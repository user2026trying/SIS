# SIS

Sistemi i shitjeve dhe kontabilitetit për dyqanet **5 Maji** dhe **Myslymshyri**.

## Struktura (e thjeshtë)

```
SIS/
├── supabase/sis.sql      ← E GJITHË databaza, siguria dhe logjika financiare
├── src/
│   ├── main.jsx          ← pika e nisjes
│   ├── App.jsx           ← hyrja, kontrolli i sesionit, pezullimi
│   ├── supabase.js       ← konfigurimi i vetëm i Supabase
│   ├── ui.jsx            ← formatimi, njoftimet, dritaret e konfirmimit
│   ├── Login.jsx         ← faqja e hyrjes
│   ├── Suspended.jsx     ← ekrani "START NEW GAME TO PLAY"
│   ├── Agent.jsx         ← shitja, shporta, faturat e turnit, mbyllja e turnit
│   ├── Office.jsx        ← Zyra: agjentët, produktet, historiku, cilësimet
│   ├── OfficeFinance.jsx ← Zyra: Ekonomia mujore
│   ├── Supplies.jsx      ← Zyra: Furnizimi
│   ├── pdf.js            ← të gjitha PDF-të
│   └── styles.css        ← stili i vetëm
├── .env.example          ← modeli për lidhjen me Supabase
└── package.json
```

## FAZA 1 + 2 – Nisja lokale

1. Instaloni paketat (vetëm herën e parë):
   ```
   npm install
   ```
2. Krijoni një projekt falas në https://supabase.com → **New project**.
3. Supabase → **SQL Editor** → **New query** → ngjisni gjithë skedarin `supabase/sis.sql` → **Run**.
4. Supabase → **Project Settings → API**: kopjoni **Project URL** dhe çelësin **anon public**.
5. Krijoni skedarin `.env` (kopje e `.env.example`) dhe vendosni dy vlerat.
6. Nisni SIS:
   ```
   npm run dev
   ```
7. Hapni http://localhost:5173 dhe hyni me **office / 1234**.
   Ndryshoni menjëherë fjalëkalimin te **Cilësimet**.

## Si funksionon

- **Agjenti** (kompjuter): shet vetëm në LEK me kesh; çdo faturë tregon orën lokale të kompjuterit.
  Mbyll turnin duke shkruar emrin e vet (maksimumi 3 turne në ditë; pa mbyllje, turni mbyllet vetë në 00:00).
- **Zyra** (telefon): Ekonomia mujore – çdo ditë ka një ID (p.sh. 001-5Maji) me 1–3 turne brenda saj;
  pagesat + / − lidhen me një ID; "LLOGARIT ID E SELEKTUARA" nxjerr raportin PDF nga një ID te tjetra.
  Çdo fshirje kërkon kodin e fshirjes dhe mund të kthehet me "Zhbëj".
- **Furnizimi** (Zyra): furnitorët (Fatoni, Malli i Fushë Kosovës, Turqia) me furnizime, pagesa,
  borxhin aktual dhe statistika; "BORXHE TË TJERA" për personat nga të cilët dyqani ka marrë borxh.
- **Emrat dhe çmimet sipas dyqanit**: Produktet → Ndrysho → "Të gjitha dyqanet" ose "Vetëm <dyqani>".
- **Mujore**: ID-të e selektuara te Ekonomia transferohen si raport mujor (me PDF); pastaj mund të fshihen
  nga Ekonomia me "FSHI ID E SELEKTUARA" (kodi i fshirjes).
- **ÇAKTIVO AGJENTIN**: bllokon agjentin menjëherë në server; çdo skedë e hapur kalon
  brenda pak sekondash te faqja **PLAY RADIO FM 98.1**. Rifreskimi ose hyrja e re
  nuk e zhbllokojnë. **AKTIVO AGJENTIN** e lejon përsëri të hyjë.
- **Faturat dhe libri financiar nuk fshihen kurrë** (mbrohen nga databaza). Përdoret
  anulimi (storno) ose arkivimi. Produktet, kategoritë dhe agjentët pa historik mund të fshihen.

## FAZA 3 – GitHub dhe Vercel (vetëm pasi gjithçka punon lokalisht)

1. Ngarkoni dosjen në një repo **private** në GitHub (skedari `.env` NUK ngarkohet).
2. Në https://vercel.com → **Add New Project** → zgjidhni repon.
3. Te **Environment Variables** shtoni `VITE_SUPABASE_URL` dhe `VITE_SUPABASE_ANON_KEY`.
4. **Deploy**.
