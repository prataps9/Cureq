import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { authenticateToken, AuthRequest } from '../../shared/middleware/auth.middleware';
import { canAccessClinic } from '../../shared/middleware/clinic-access';
import { isCloudConfigured, logMessage, normalizePhone } from '../../shared/services/whatsapp.service';
import { collectDue, getSettings, sendDue } from './reminder.service';

const router = Router();
const prisma = new PrismaClient();

const guard = async (req: AuthRequest, res: any): Promise<boolean> => {
  if (await canAccessClinic(req, req.params.clinicId, true)) return true;
  res.status(403).json({ error: 'Only the clinic admin can manage reminders.' });
  return false;
};

router.get('/:clinicId/settings', authenticateToken, async (req: AuthRequest, res) => {
  try {
    if (!(await guard(req, res))) return;
    res.json({ settings: await getSettings(req.params.clinicId), cloudConfigured: isCloudConfigured() });
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Failed to load reminder settings.' });
  }
});

router.put('/:clinicId/settings', authenticateToken, async (req: AuthRequest, res) => {
  try {
    if (!(await guard(req, res))) return;
    const b = req.body || {};
    const data: Record<string, boolean> = {};
    for (const k of ['appointmentReminders', 'followUpReminders', 'paymentReminders', 'autoSend']) {
      if (typeof b[k] === 'boolean') data[k] = b[k];
    }
    if (data.autoSend && !isCloudConfigured()) {
      return res.status(400).json({ error: 'Automatic sending needs the WhatsApp Cloud API (set WHATSAPP_TOKEN and WHATSAPP_PHONE_NUMBER_ID on the server).' });
    }
    await getSettings(req.params.clinicId);
    const settings = await prisma.reminderSetting.update({ where: { clinicId: req.params.clinicId }, data });
    res.json({ settings, cloudConfigured: isCloudConfigured() });
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Failed to save reminder settings.' });
  }
});

/** Reminders that should go out now, each with a tap-to-send WhatsApp link. */
router.get('/:clinicId/due', authenticateToken, async (req: AuthRequest, res) => {
  try {
    if (!(await guard(req, res))) return;
    res.json({ due: await collectDue(req.params.clinicId) });
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Failed to compute reminders.' });
  }
});

/** Send everything due via the Cloud API now. */
router.post('/:clinicId/run', authenticateToken, async (req: AuthRequest, res) => {
  try {
    if (!(await guard(req, res))) return;
    const summary = await sendDue(req.params.clinicId);
    if (summary.error) return res.status(400).json(summary);
    res.json(summary);
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Failed to send reminders.' });
  }
});

/** After staff tap a wa.me link: record it so the reminder is not shown/sent again. */
router.post('/:clinicId/mark-sent', authenticateToken, async (req: AuthRequest, res) => {
  const { kind, refId, branchId, phone, message } = req.body || {};
  if (!kind || !refId || !branchId || !phone || !message) return res.status(400).json({ error: 'kind, refId, branchId, phone and message are required.' });
  try {
    if (!(await guard(req, res))) return;
    const branch = await prisma.branch.findUnique({ where: { id: branchId }, select: { clinicId: true } });
    if (!branch || branch.clinicId !== req.params.clinicId) return res.status(400).json({ error: 'Branch does not belong to this clinic.' });
    const p = normalizePhone(phone);
    if (!p) return res.status(400).json({ error: 'Invalid phone number.' });
    await logMessage({ branchId, phone: p, message: String(message).slice(0, 2000), kind: String(kind), refId: String(refId) }, 'SENT');
    res.json({ message: 'Marked as sent.' });
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Failed to record the message.' });
  }
});

export default router;
