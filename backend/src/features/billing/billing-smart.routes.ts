import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { authenticateToken, AuthRequest } from '../../shared/middleware/auth.middleware';
import { canAccessClinic } from '../../shared/middleware/clinic-access';
import { sendWhatsApp } from '../../shared/services/whatsapp.service';
import { withInvoiceNo } from './invoice-number';
import { CatalogueItem, computeTotals, draftInvoice } from './billing-ai.service';

const router = Router();
const prisma = new PrismaClient();

interface TemplateItem { description: string; qty: number; unitPrice: number; preset: boolean }

/** Validate + normalise template items coming from the client. */
function cleanItems(raw: any): TemplateItem[] | string {
  if (!Array.isArray(raw)) return 'items must be an array.';
  if (raw.length > 100) return 'Too many items (max 100).';
  const out: TemplateItem[] = [];
  for (const it of raw) {
    const description = typeof it?.description === 'string' ? it.description.trim().slice(0, 120) : '';
    const unitPrice = Number(it?.unitPrice);
    const qty = Math.max(1, Math.round(Number(it?.qty ?? 1)));
    if (!description) return 'Every item needs a description.';
    if (!Number.isFinite(unitPrice) || unitPrice < 0 || unitPrice > 10_000_000) return `Invalid price for "${description}".`;
    out.push({ description, qty, unitPrice, preset: !!it?.preset });
  }
  return out;
}

const pct = (v: any, max = 100) => {
  const n = Number(v ?? 0);
  return Number.isFinite(n) && n >= 0 && n <= max ? n : 0;
};

/** Doctor's own default template → any doctor template → clinic default → first clinic-wide template. */
async function pickTemplate(clinicId: string, doctorId: string | null | undefined) {
  const all = await prisma.billTemplate.findMany({ where: { clinicId }, orderBy: [{ isDefault: 'desc' }, { createdAt: 'desc' }] });
  const mine = doctorId ? all.filter((t) => t.doctorId === doctorId) : [];
  return mine[0] ?? all.find((t) => !t.doctorId) ?? null;
}

// ─── TEMPLATES ───────────────────────────────────────────────────────────────

router.get('/templates/:clinicId', authenticateToken, async (req: AuthRequest, res) => {
  try {
    if (!(await canAccessClinic(req, req.params.clinicId))) return res.status(403).json({ error: 'Access denied.' });
    const templates = await prisma.billTemplate.findMany({
      where: { clinicId: req.params.clinicId },
      orderBy: [{ isDefault: 'desc' }, { name: 'asc' }],
    });
    res.json({ templates });
  } catch (err) {
    console.error('List templates error:', err);
    res.status(500).json({ error: 'Failed to load bill templates.' });
  }
});

async function saveTemplate(req: AuthRequest, res: any, id?: string) {
  const { clinicId } = req.params;
  const b = req.body || {};
  try {
    if (!(await canAccessClinic(req, clinicId, true))) return res.status(403).json({ error: 'Only the clinic admin can manage bill templates.' });
    const name = typeof b.name === 'string' ? b.name.trim().slice(0, 80) : '';
    if (!name) return res.status(400).json({ error: 'Template name is required.' });
    const items = cleanItems(b.items ?? []);
    if (typeof items === 'string') return res.status(400).json({ error: items });

    let doctorId: string | null = b.doctorId || null;
    if (doctorId) {
      const doc = await prisma.doctorSchedule.findFirst({ where: { doctorId, branch: { clinicId } }, select: { id: true } });
      if (!doc) return res.status(400).json({ error: 'That doctor does not belong to this clinic.' });
    }

    const data = {
      name, items: items as any, doctorId,
      taxPercent: pct(b.taxPercent, 40), discountPercent: pct(b.discountPercent),
      gstin: b.gstin ? String(b.gstin).trim().slice(0, 20) : null,
      headerText: b.headerText ? String(b.headerText).slice(0, 400) : null,
      footerText: b.footerText ? String(b.footerText).slice(0, 400) : null,
      isDefault: !!b.isDefault,
    };

    if (id) {
      const existing = await prisma.billTemplate.findUnique({ where: { id } });
      if (!existing || existing.clinicId !== clinicId) return res.status(404).json({ error: 'Template not found.' });
    }
    if (data.isDefault) {
      // one default per scope (clinic-wide, or per doctor)
      await prisma.billTemplate.updateMany({ where: { clinicId, doctorId, NOT: id ? { id } : undefined }, data: { isDefault: false } });
    }
    const template = id
      ? await prisma.billTemplate.update({ where: { id }, data })
      : await prisma.billTemplate.create({ data: { ...data, clinicId } });
    res.status(id ? 200 : 201).json({ template });
  } catch (err) {
    console.error('Save template error:', err);
    res.status(500).json({ error: 'Failed to save bill template.' });
  }
}

router.post('/templates/:clinicId', authenticateToken, (req: AuthRequest, res) => saveTemplate(req, res));
router.put('/templates/:clinicId/:id', authenticateToken, (req: AuthRequest, res) => saveTemplate(req, res, req.params.id));

router.delete('/templates/:clinicId/:id', authenticateToken, async (req: AuthRequest, res) => {
  try {
    if (!(await canAccessClinic(req, req.params.clinicId, true))) return res.status(403).json({ error: 'Only the clinic admin can manage bill templates.' });
    const t = await prisma.billTemplate.findUnique({ where: { id: req.params.id } });
    if (!t || t.clinicId !== req.params.clinicId) return res.status(404).json({ error: 'Template not found.' });
    await prisma.billTemplate.delete({ where: { id: t.id } });
    res.json({ message: 'Template deleted.' });
  } catch (err) {
    console.error('Delete template error:', err);
    res.status(500).json({ error: 'Failed to delete template.' });
  }
});

// ─── AI DRAFT ────────────────────────────────────────────────────────────────

/**
 * POST /api/billing/:branchId/ai-draft  { text, doctorId? }
 * Turns "consultation, ECG x2, 10% discount" into invoice lines using the doctor's price list.
 * Returns a DRAFT — nothing is saved.
 */
router.post('/:branchId/ai-draft', authenticateToken, async (req: AuthRequest, res) => {
  const { text, doctorId } = req.body || {};
  if (typeof text !== 'string' || !text.trim()) return res.status(400).json({ error: 'Describe the visit or services to bill.' });
  try {
    const branch = await prisma.branch.findUnique({ where: { id: req.params.branchId }, select: { clinicId: true } });
    if (!branch) return res.status(404).json({ error: 'Branch not found.' });
    if (!(await canAccessClinic(req, branch.clinicId))) return res.status(403).json({ error: 'Access denied.' });

    const template = await pickTemplate(branch.clinicId, doctorId);
    // Price list = doctor's template + clinic-wide template (doctor's prices win).
    // Default template first, then newest, so the template staff actually use decides the prices.
    const all = await prisma.billTemplate.findMany({ where: { clinicId: branch.clinicId }, orderBy: [{ isDefault: 'desc' }, { createdAt: 'desc' }] });
    const ordered = [...all.filter((t) => t.doctorId && t.doctorId === doctorId), ...all.filter((t) => !t.doctorId)];
    const catalogue: CatalogueItem[] = [];
    const seen = new Set<string>();
    for (const t of ordered) {
      for (const it of (t.items as unknown as TemplateItem[]) || []) {
        const k = it.description.toLowerCase();
        if (!seen.has(k)) { seen.add(k); catalogue.push(it); }
      }
    }

    const draft = await draftInvoice(text, catalogue);
    res.json({
      draft,
      defaults: template
        ? { templateId: template.id, taxPercent: template.taxPercent, discountPercent: template.discountPercent }
        : null,
    });
  } catch (err) {
    console.error('AI draft error:', err);
    res.status(500).json({ error: 'Failed to draft the bill.' });
  }
});

// ─── ONE-TAP BILL FROM A TOKEN ───────────────────────────────────────────────

/** POST /api/billing/:branchId/from-token/:tokenId — bill a visit from the doctor's template. */
router.post('/:branchId/from-token/:tokenId', authenticateToken, async (req: AuthRequest, res) => {
  const { branchId, tokenId } = req.params;
  try {
    const token = await prisma.token.findUnique({ where: { id: tokenId }, include: { doctor: { include: { user: true } }, branch: true } });
    if (!token || token.branchId !== branchId) return res.status(404).json({ error: 'Token not found.' });
    if (!(await canAccessClinic(req, token.branch.clinicId))) return res.status(403).json({ error: 'Access denied.' });

    const dup = await prisma.invoice.findFirst({ where: { tokenId, status: { not: 'CANCELLED' } } });
    if (dup) return res.status(409).json({ error: `A bill (${dup.invoiceNo}) already exists for this visit.`, invoice: dup });

    const template = await pickTemplate(token.branch.clinicId, token.doctorId);
    if (!template) return res.status(400).json({ error: 'No bill template yet. Create one under Clinic → Bill templates.' });

    const presets = ((template.items as unknown as TemplateItem[]) || []).filter((i) => i.preset);
    if (presets.length === 0) return res.status(400).json({ error: `Template "${template.name}" has no default items (mark e.g. the consultation fee as "added to every bill").` });

    const items = presets.map((i) => ({ description: i.description, qty: i.qty || 1, unitPrice: i.unitPrice, total: (i.qty || 1) * i.unitPrice }));
    const t = computeTotals(items, template.discountPercent, 0, template.taxPercent);

    const invoice = await withInvoiceNo(prisma, (invoiceNo) => prisma.$transaction(async (tx) => {
      const inv = await tx.invoice.create({
        data: {
          invoiceNo,
          patientName: token.patientName, patientPhone: token.patientPhone, patientId: token.patientId,
          doctorName: token.doctor.user.name, doctorId: token.doctorId, branchId, clinicId: token.branch.clinicId,
          items: items as any, subtotal: t.subtotal, discount: t.discount, tax: t.tax, total: t.total,
          tokenId, source: 'TEMPLATE', templateId: template.id,
        },
      });
      await tx.token.update({ where: { id: tokenId }, data: { consultationFee: t.total } });
      return inv;
    }));
    res.status(201).json(invoice);
  } catch (err) {
    console.error('Bill from token error:', err);
    res.status(500).json({ error: 'Failed to generate the bill.' });
  }
});

// ─── SEND INVOICE ON WHATSAPP ────────────────────────────────────────────────

router.post('/invoice/:id/send-whatsapp', authenticateToken, async (req: AuthRequest, res) => {
  try {
    const inv = await prisma.invoice.findUnique({ where: { id: req.params.id } });
    if (!inv) return res.status(404).json({ error: 'Invoice not found.' });
    if (!(await canAccessClinic(req, inv.clinicId))) return res.status(403).json({ error: 'Access denied.' });
    const clinic = await prisma.clinic.findUnique({ where: { id: inv.clinicId }, select: { name: true } });
    const tpl = inv.templateId ? await prisma.billTemplate.findUnique({ where: { id: inv.templateId } }) : null;

    const lines = ((inv.items as any[]) || []).map((i) => `• ${i.description} × ${i.qty} — ₹${Number(i.total ?? i.qty * i.unitPrice).toFixed(2)}`).join('\n');
    const message =
      `*${clinic?.name ?? 'Clinic'}* — Bill ${inv.invoiceNo}\n` +
      `Patient: ${inv.patientName}\nDoctor: Dr. ${inv.doctorName}\n\n${lines}\n\n` +
      (inv.discount > 0 ? `Discount: -₹${inv.discount.toFixed(2)}\n` : '') +
      (inv.tax > 0 ? `Tax: ₹${inv.tax.toFixed(2)}\n` : '') +
      `*Total: ₹${inv.total.toFixed(2)}* (${inv.status === 'PAID' ? `Paid${inv.paymentMethod ? ' via ' + inv.paymentMethod : ''}` : inv.status === 'CANCELLED' ? 'Cancelled' : 'Payment pending'})` +
      (tpl?.footerText ? `\n\n${tpl.footerText}` : '');

    const result = await sendWhatsApp({ branchId: inv.branchId, phone: inv.patientPhone, message, kind: 'INVOICE', refId: inv.id });
    if (result.status === 'FAILED' && !result.waLink) return res.status(400).json({ error: result.error });
    res.json({ ...result, message });
  } catch (err) {
    console.error('Send invoice error:', err);
    res.status(500).json({ error: 'Failed to send the bill.' });
  }
});

export default router;
