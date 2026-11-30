import { PrismaClient } from '@prisma/client';
import { isCloudConfigured, normalizePhone, sendWhatsApp, waLink } from '../../shared/services/whatsapp.service';

const prisma = new PrismaClient();

export type ReminderKind = 'APPT_REMINDER' | 'FOLLOWUP_REMINDER' | 'PAYMENT_REMINDER';

export interface DueReminder {
  kind: ReminderKind;
  refId: string;
  branchId: string;
  patientName: string;
  phone: string; // normalised international digits
  message: string;
  dueLabel: string; // "Tomorrow 10:30" etc. for the UI
  waLink: string | null;
}

const ymd = (d: Date) => {
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
};

const niceDate = (iso: string) => {
  const [y, m, d] = iso.split('-').map(Number);
  return new Date(y, m - 1, d).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', weekday: 'short' });
};

export const messages = {
  appointment: (clinic: string, patient: string, doctor: string, date: string, time: string) =>
    `Hello ${patient}, this is a reminder from ${clinic}: your appointment with Dr. ${doctor} is on ${niceDate(date)} at ${time}. ` +
    `Reply YES to confirm or call us to reschedule.`,
  followUp: (clinic: string, patient: string, doctor: string, date: string) =>
    `Hello ${patient}, ${clinic} here. Dr. ${doctor} advised a follow-up visit on ${niceDate(date)}. Please book a slot or walk in. Take care!`,
  payment: (clinic: string, patient: string, invoiceNo: string, total: number) =>
    `Hello ${patient}, a gentle reminder from ${clinic}: invoice ${invoiceNo} of ₹${total.toFixed(2)} is still pending. Please clear it at your next visit. Thank you.`,
};

export async function getSettings(clinicId: string) {
  return prisma.reminderSetting.upsert({ where: { clinicId }, update: {}, create: { clinicId } });
}

async function alreadySent(kind: string, refId: string) {
  // Done when delivered, or after 3 failed attempts (e.g. a number that is not on WhatsApp).
  const sent = await prisma.notificationLog.findFirst({ where: { kind, refId, status: 'SENT' }, select: { id: true } });
  if (sent) return true;
  return (await prisma.notificationLog.count({ where: { kind, refId, status: 'FAILED' } })) >= 3;
}

/** Everything that should be reminded right now for one clinic (respecting its switches). */
export async function collectDue(clinicId: string, now = new Date()): Promise<DueReminder[]> {
  const clinic = await prisma.clinic.findUnique({
    where: { id: clinicId },
    include: { branches: { select: { id: true }, orderBy: { createdAt: 'asc' } } },
  });
  if (!clinic || clinic.branches.length === 0) return [];
  const settings = await getSettings(clinicId);
  const out: DueReminder[] = [];

  const today = ymd(now);
  const tomorrowDate = new Date(now);
  tomorrowDate.setDate(tomorrowDate.getDate() + 1);
  const tomorrow = ymd(tomorrowDate);
  const hhmm = `${String(now.getHours()).padStart(2, '0')}:${String(now.getMinutes()).padStart(2, '0')}`;

  if (settings.appointmentReminders) {
    const appts = await prisma.appointment.findMany({
      where: { branch: { clinicId }, status: 'BOOKED', date: { in: [today, tomorrow] } },
      include: { patient: { select: { name: true, phone: true } }, doctor: { include: { user: { select: { name: true } } } } },
      orderBy: [{ date: 'asc' }, { timeSlot: 'asc' }],
    });
    for (const a of appts) {
      if (a.date === today && a.timeSlot <= hhmm) continue; // slot already passed
      const phone = normalizePhone(a.patient.phone);
      if (!phone || (await alreadySent('APPT_REMINDER', a.id))) continue;
      out.push({
        kind: 'APPT_REMINDER', refId: a.id, branchId: a.branchId, patientName: a.patient.name, phone,
        message: messages.appointment(clinic.name, a.patient.name, a.doctor.user.name, a.date, a.timeSlot),
        dueLabel: `${a.date === today ? 'Today' : 'Tomorrow'} ${a.timeSlot}`,
        waLink: null,
      });
    }
  }

  if (settings.followUpReminders) {
    const logs = await prisma.visitLog.findMany({
      where: { followUpDate: { in: [today, tomorrow] }, patient: { tokens: { some: { branch: { clinicId } } } } },
      include: { patient: { select: { name: true, phone: true } } },
    });
    for (const v of logs) {
      const phone = normalizePhone(v.patient.phone);
      if (!phone || !v.followUpDate || (await alreadySent('FOLLOWUP_REMINDER', v.id))) continue;
      out.push({
        kind: 'FOLLOWUP_REMINDER', refId: v.id, branchId: clinic.branches[0].id, patientName: v.patient.name, phone,
        message: messages.followUp(clinic.name, v.patient.name, v.doctorName, v.followUpDate),
        dueLabel: `Follow-up ${v.followUpDate === today ? 'today' : 'tomorrow'}`,
        waLink: null,
      });
    }
  }

  if (settings.paymentReminders) {
    const cutoff = new Date(now.getTime() - 24 * 3600 * 1000);
    const invoices = await prisma.invoice.findMany({ where: { clinicId, status: 'PENDING', createdAt: { lt: cutoff } }, take: 200 });
    for (const inv of invoices) {
      const phone = normalizePhone(inv.patientPhone);
      if (!phone || (await alreadySent('PAYMENT_REMINDER', inv.id))) continue;
      out.push({
        kind: 'PAYMENT_REMINDER', refId: inv.id, branchId: inv.branchId, patientName: inv.patientName, phone,
        message: messages.payment(clinic.name, inv.patientName, inv.invoiceNo, inv.total),
        dueLabel: `Unpaid ${inv.invoiceNo}`,
        waLink: null,
      });
    }
  }

  return out.map((d) => ({ ...d, waLink: waLink(d.phone, d.message) }));
}

export interface SweepSummary { sent: number; failed: number; skipped: number; error?: string }

/** Send every due reminder for a clinic through the WhatsApp Cloud API. */
export async function sendDue(clinicId: string): Promise<SweepSummary> {
  if (!isCloudConfigured()) {
    return { sent: 0, failed: 0, skipped: 0, error: 'WhatsApp Cloud API is not configured (WHATSAPP_TOKEN / WHATSAPP_PHONE_NUMBER_ID). Use tap-to-send instead.' };
  }
  const due = await collectDue(clinicId);
  const summary: SweepSummary = { sent: 0, failed: 0, skipped: 0 };
  for (const d of due) {
    const r = await sendWhatsApp({ branchId: d.branchId, phone: d.phone, message: d.message, kind: d.kind, refId: d.refId });
    if (r.status === 'SENT') summary.sent++;
    else if (r.status === 'FAILED') summary.failed++;
    else summary.skipped++;
  }
  return summary;
}

/** Hourly job: clinics that switched on autoSend get their reminders without anyone tapping. */
export async function runAutoSweep() {
  if (!isCloudConfigured()) return;
  const clinics = await prisma.reminderSetting.findMany({ where: { autoSend: true }, select: { clinicId: true } });
  for (const c of clinics) {
    try {
      const s = await sendDue(c.clinicId);
      if (s.sent || s.failed) console.log(`[reminders] clinic ${c.clinicId}: sent=${s.sent} failed=${s.failed}`);
    } catch (err) {
      console.error('[reminders] sweep failed for', c.clinicId, err);
    }
  }
}

export function startReminderScheduler(intervalMs = 60 * 60 * 1000) {
  if (process.env.REMINDERS_ENABLED === 'false') return null;
  const t = setInterval(() => void runAutoSweep(), intervalMs);
  t.unref();
  return t;
}
