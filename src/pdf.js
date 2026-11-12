// Krijimi i dokumenteve PDF: fatura dhe ekonomia mujore e një agjenti.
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

// ---------- Ekonomia e një agjenti për periudhën e tij ----------
export function economyPdf(ec) {
  const doc = new jsPDF()
  const a = ec.agent
  let y = header(doc, 'EKONOMIA MUJORE', `${a.full_name || a.username} · ${dateOnly(ec.from)} - ${dateOnly(ec.to)}`)
  if (ec.reset_at) {
    doc.setFontSize(9)
    doc.text(`Pazari u resetua më ${dateTime(ec.reset_at)}. Shifrat numërohen nga ai moment.`, 12, y)
    y += 6
  }
  autoTable(doc, {
    ...tableStyle,
    startY: y,
    head: [['Përmbledhja', 'LEK']],
    body: [
      ['Pazari', money(ec.pazari)],
      ['Pagesa +', money(ec.hyrje)],
      ['Pagesa -', money(ec.dalje)],
      ['BILANCI', money(ec.bilanci)],
    ],
    columnStyles: { 1: { halign: 'right' } },
    didParseCell: (d) => {
      if (d.section === 'body' && d.row.index === 3) d.cell.styles.fontStyle = 'bold'
    },
  })
  autoTable(doc, {
    ...tableStyle,
    startY: doc.lastAutoTable.finalY + 6,
    head: [['Statistikat', '']],
    body: [
      ['Fatura të gjeneruara', String(ec.fatura)],
      ['Produkte të shitura', String(Number(ec.artikuj))],
      ['Mesatarja ditore (LEK)', money(ec.mes_ditore)],
      ['Mesatarja e çmimit (LEK)', money(ec.mes_cmimi)],
    ],
    columnStyles: { 1: { halign: 'right' } },
  })
  simpleTable(doc, doc.lastAutoTable.finalY + 8, 'Pagesat', ['Data', 'Përshkrimi', 'Shuma (LEK)'],
    ec.payments.map((p) => [dateOnly(p.created_at), p.note || '', (p.amount > 0 ? '+' : '') + money(p.amount)]), [2])
  return doc
}
