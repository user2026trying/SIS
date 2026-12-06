// Krijimi i dokumenteve PDF: fatura dhe raporti i ekonomisë sipas ID-ve.
import { jsPDF } from 'jspdf'
import { autoTable } from 'jspdf-autotable'
import { money, dateTime, dateOnly, LABELS } from './ui.jsx'

const BLUE = [29, 78, 216]

function header(doc, title, subtitle) {
  const w = doc.internal.pageSize.getWidth()
  doc.setFillColor(...BLUE)
  doc.rect(0, 0, w, 22, 'F')
  doc.setTextColor(255)
  doc.setFont('helvetica', 'bold')
  doc.setFontSize(18)
  doc.text('SIS', 12, 14)
  doc.setFontSize(12)
  doc.text(title, w - 12, 10, { align: 'right' })
  doc.setFont('helvetica', 'normal')
  doc.setFontSize(9)
  if (subtitle) doc.text(subtitle, w - 12, 16, { align: 'right' })
  doc.setTextColor(20)
  return 32
}

function footer(doc) {
  const pages = doc.getNumberOfPages()
  const w = doc.internal.pageSize.getWidth()
  const h = doc.internal.pageSize.getHeight()
  for (let i = 1; i <= pages; i++) {
    doc.setPage(i)
    doc.setFontSize(8)
    doc.setTextColor(120)
    doc.text(`Krijuar nga SIS më ${dateTime(new Date().toISOString())}`, 12, h - 8)
    doc.text(`Faqe ${i} / ${pages}`, w - 12, h - 8, { align: 'right' })
  }
}

const tableStyle = {
  styles: { font: 'helvetica', fontSize: 9, cellPadding: 1.8 },
  headStyles: { fillColor: BLUE, textColor: 255 },
  margin: { left: 12, right: 12 },
}

function simpleTable(doc, y, title, head, body, rightCols = []) {
  if (!body.length) return y
  if (y > doc.internal.pageSize.getHeight() - 40) {
    doc.addPage()
    y = 20
  }
  doc.setFont('helvetica', 'bold')
  doc.setFontSize(11)
  doc.text(title, 12, y)
  const columnStyles = {}
  rightCols.forEach((c) => (columnStyles[c] = { halign: 'right' }))
  autoTable(doc, { ...tableStyle, startY: y + 3, head: [head], body, columnStyles })
  return doc.lastAutoTable.finalY + 8
}

export function savePdf(doc, name) {
  footer(doc)
  doc.save(name)
}

export function printPdf(doc) {
  footer(doc)
  doc.autoPrint()
  window.open(doc.output('bloburl'), '_blank')
}

// ---------- Fatura ----------
export function invoicePdf(inv) {
  const doc = new jsPDF({ format: 'a5' })
  let y = header(doc, 'FATURË', inv.number)
  doc.setFontSize(10)
  const info = [
    ['Nr. i faturës:', inv.number],
    ['Data:', dateTime(inv.created_at)],
    ['Ora lokale:', inv.local_time || ''],
    ['Dyqani:', inv.store_name],
    ['Agjenti:', inv.agent_name],
    ['Pagesa:', `${LABELS[inv.method]} – ${inv.currency}`],
  ]
  info.forEach(([a, b]) => {
    doc.setFont('helvetica', 'bold')
    doc.text(a, 12, y)
    doc.setFont('helvetica', 'normal')
    doc.text(String(b ?? ''), 45, y)
    y += 5.5
  })
  if (inv.status === 'anuluar') {
    doc.setTextColor(200, 0, 0)
    doc.setFont('helvetica', 'bold')
    doc.text(`ANULUAR – ${inv.cancel_reason || ''}`, 12, y + 1)
    doc.setTextColor(20)
    y += 7
  }
  autoTable(doc, {
    ...tableStyle,
    startY: y + 2,
    head: [['Produkti', 'Sasia', 'Çmimi', 'Vlera']],
    body: inv.items.map((it) => [it.name, Number(it.qty), money(it.price), money(it.line_total)]),
    columnStyles: { 1: { halign: 'right' }, 2: { halign: 'right' }, 3: { halign: 'right' } },
  })
  y = doc.lastAutoTable.finalY + 8
  const w = doc.internal.pageSize.getWidth()
  doc.setFont('helvetica', 'bold')
  doc.setFontSize(13)
  doc.text(`TOTALI: ${money(inv.total, inv.currency)}`, w - 12, y, { align: 'right' })
  doc.setFont('helvetica', 'normal')
  doc.setFontSize(10)
  if (inv.method === 'cash') {
    y += 6
    doc.text(`Paguar: ${money(inv.paid, inv.currency)}   Kusuri: ${money(inv.change_amount, inv.currency)}`, w - 12, y, { align: 'right' })
  }
  doc.text('Faleminderit!', w / 2, y + 14, { align: 'center' })
  return doc
}

// ---------- Raporti i ekonomisë: nga një ID deri te një ID tjetër ----------
export function economyPdf(c, title) {
  const doc = new jsPDF()
  const w = doc.internal.pageSize.getWidth()
  const a = c.agent
  const store = a.store_name || a.full_name || a.username
  let y = header(doc, title ? 'RAPORTI MUJOR' : 'RAPORTI I EKONOMISË', title ? `${title} · ${store}` : store)

  // Periudha sipas ID-ve
  doc.setFillColor(238, 242, 255)
  doc.roundedRect(12, y - 5, w - 24, 20, 2, 2, 'F')
  doc.setFont('helvetica', 'bold')
  doc.setFontSize(11)
  doc.text(`ID ${c.from.code}   ${dateOnly(c.from.day)}`, 18, y + 3)
  doc.text(`ID ${c.to.code}   ${dateOnly(c.to.day)}`, w - 18, y + 3, { align: 'right' })
  doc.setFont('helvetica', 'normal')
  doc.setFontSize(9)
  doc.text('deri', w / 2, y + 3, { align: 'center' })
  doc.text(`${c.dite} ID të selektuara`, w / 2, y + 10, { align: 'center' })
  y += 24

  autoTable(doc, {
    ...tableStyle,
    startY: y,
    head: [['Shitjet', '']],
    body: [
      ['Numri i faturave', String(c.fatura)],
      ['Totali i produkteve të shitura', String(Number(c.artikuj))],
      ['Mesatarja e pazarit ditor', money(c.mes_ditore, 'LEK')],
      ['Mesatarja e çmimit të shitjes', money(c.mes_cmimi, 'LEK')],
    ],
    columnStyles: { 1: { halign: 'right' } },
  })
  y = doc.lastAutoTable.finalY + 8

  y = simpleTable(doc, y, 'Shpenzimet sipas përshkrimit', ['Përshkrimi', 'Herë', 'Shuma (LEK)'],
    c.shpenzime.length ? c.shpenzime.map((x) => [x.note || '-', x.n, money(x.total)]) : [['Nuk ka shpenzime', '', money(0)]], [1, 2])
  if (c.te_hyra.length) {
    y = simpleTable(doc, y, 'Pagesat + sipas përshkrimit', ['Përshkrimi', 'Herë', 'Shuma (LEK)'],
      c.te_hyra.map((x) => [x.note || '-', x.n, money(x.total)]), [1, 2])
  }

  if (y > doc.internal.pageSize.getHeight() - 60) {
    doc.addPage()
    y = 20
  }
  const rows = [['Totali i pazarit (para shpenzimeve)', money(c.pazari, 'LEK')]]
  if (Number(c.hyrje)) rows.push(['Pagesat +', '+' + money(c.hyrje, 'LEK')])
  rows.push(['Totali i shpenzimeve', '-' + money(c.dalje, 'LEK')])
  rows.push(['TOTALI PAS SHPENZIMEVE', money(c.pas, 'LEK')])
  autoTable(doc, {
    ...tableStyle,
    startY: y,
    head: [['Totalet', '']],
    body: rows,
    styles: { ...tableStyle.styles, fontSize: 11, cellPadding: 3 },
    columnStyles: { 1: { halign: 'right' } },
    didParseCell: (d) => {
      if (d.section === 'body' && d.row.index === rows.length - 1) {
        d.cell.styles.fontStyle = 'bold'
        d.cell.styles.fillColor = BLUE
        d.cell.styles.textColor = 255
        d.cell.styles.fontSize = 13
      }
    },
  })
  y = doc.lastAutoTable.finalY + 10

  // Në fund: ID-të e selektuara një nga një dhe totali i tyre
  if (y > doc.internal.pageSize.getHeight() - 40) {
    doc.addPage()
    y = 20
  }
  doc.setFont('helvetica', 'bold')
  doc.setFontSize(11)
  doc.setTextColor(20)
  doc.text(`ID-të e selektuara (${c.dite})`, 12, y)
  const body = c.days.map((d) => [d.code, dateOnly(d.day), d.emrat || d.turne, d.fatura, Number(d.artikuj), money(d.pazari), money(d.shpenzime), money(Number(d.pazari) + Number(d.hyrje) - Number(d.shpenzime))])
  body.push(['TOTALI', '', `${c.dite} ID`, c.fatura, Number(c.artikuj), money(c.pazari), money(c.dalje), money(c.pas)])
  autoTable(doc, {
    ...tableStyle,
    startY: y + 3,
    head: [['ID', 'Data', 'Turnet', 'Fatura', 'Produkte', 'Pazari', 'Shpenzime', 'Pas shpenz.']],
    body,
    columnStyles: { 3: { halign: 'right' }, 4: { halign: 'right' }, 5: { halign: 'right' }, 6: { halign: 'right' }, 7: { halign: 'right' } },
    didParseCell: (d) => {
      if (d.section === 'body' && d.row.index === body.length - 1) {
        d.cell.styles.fontStyle = 'bold'
        d.cell.styles.fillColor = [226, 232, 240]
      }
    },
  })
  return doc
}
