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
│   ├── OfficeFinance.jsx ← Zyra: faqja e një agjenti dhe Ekonomia mujore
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

- **Agjenti**: shet vetëm në LEK me kesh, sheh faturat dhe top produktet e turnit dhe mbyll turnin
  duke shkruar emrin e vet. Nëse turni harrohet hapur, mbyllet automatikisht në ora 00:00.
- **Zyra**: Agjentët (çdo agjent ka faqen e vet; turnet e një dite mblidhen në një rresht),
  Produktet, Ekonomia mujore (pazari, pagesat + / − dhe bilanci i një agjenti, me PDF),
  Historiku i veprimeve me "Zhbëj", Cilësimet.
- **ÇAKTIVO AGJENTIN**: bllokon agjentin menjëherë në server; çdo skedë e hapur kalon
  brenda pak sekondash te ekrani **START NEW GAME TO PLAY**. Rifreskimi ose hyrja e re
  nuk e zhbllokojnë. **AKTIVO AGJENTIN** e lejon përsëri të hyjë.
- **Faturat dhe libri financiar nuk fshihen kurrë** (mbrohen nga databaza). Përdoret
  anulimi (storno) ose arkivimi. Produktet, kategoritë dhe agjentët pa historik mund të fshihen.

## FAZA 3 – GitHub dhe Vercel (vetëm pasi gjithçka punon lokalisht)

1. Ngarkoni dosjen në një repo **private** në GitHub (skedari `.env` NUK ngarkohet).
2. Në https://vercel.com → **Add New Project** → zgjidhni repon.
3. Te **Environment Variables** shtoni `VITE_SUPABASE_URL` dhe `VITE_SUPABASE_ANON_KEY`.
4. **Deploy**.
