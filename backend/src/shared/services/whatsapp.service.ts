import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

export interface SendResult {
  /** SENT: delivered to the WhatsApp Cloud API. MANUAL: not sent; staff must tap `waLink`. FAILED: API rejected. */
  status: 'SENT' | 'MANUAL' | 'FAILED';
  waLink: string | null;
  error?: string;
}

/**
 * Normalise a phone number to international digits (no "+").
 * 10-digit numbers get DEFAULT_COUNTRY_CODE (default 91). Returns null when unusable.
 */
export function normalizePhone(raw: string | null | undefined, countryCode = process.env.DEFAULT_COUNTRY_CODE || '91'): string | null {
  if (!raw) return null;
  let digits = String(raw).replace(/\D/g, '');
  if (digits.startsWith('00')) digits = digits.slice(2);
  if (digits.length === 11 && digits.startsWith('0')) digits = digits.slice(1);
  if (digits.length === 10) digits = countryCode + digits;
  if (digits.length < 11 || digits.length > 15) return null;
  return digits;
}

export function waLink(phone: string | null, message: string): string | null {
  return phone ? `https://wa.me/${phone}?text=${encodeURIComponent(message)}` : null;
}

export function isCloudConfigured(): boolean {
  return !!(process.env.WHATSAPP_TOKEN && process.env.WHATSAPP_PHONE_NUMBER_ID);
}

interface SendOptions {
  branchId: string;
  phone: string;
  message: string;
  kind: string;
  refId?: string;
}

/** Write the audit row. Only called for messages that really went out (or that staff confirmed). */
export async function logMessage(o: SendOptions, status: 'SENT' | 'FAILED') {
  try {
    await prisma.notificationLog.create({
      data: { branchId: o.branchId, phone: o.phone, message: o.message, channel: 'WHATSAPP', status, kind: o.kind, refId: o.refId ?? null },
    });
  } catch (err) {
    console.error('Notification log error:', err);
  }
}

/**
 * Send a WhatsApp text.
 *  - With WHATSAPP_TOKEN + WHATSAPP_PHONE_NUMBER_ID set: calls the Meta WhatsApp Cloud API.
 *    (Meta only delivers free-form text inside a 24h customer-service window; for cold reminders
 *    configure approved templates in Meta and adapt `body` below.)
 *  - Otherwise returns MANUAL with a wa.me link so staff can send it from their own WhatsApp.
 */
export async function sendWhatsApp(o: SendOptions): Promise<SendResult> {
  const phone = normalizePhone(o.phone);
  if (!phone) return { status: 'FAILED', waLink: null, error: 'Invalid phone number.' };
  const link = waLink(phone, o.message);

  if (!isCloudConfigured()) return { status: 'MANUAL', waLink: link };

  try {
    const res = await fetch(
      `${process.env.WHATSAPP_API_BASE || 'https://graph.facebook.com'}/${process.env.WHATSAPP_API_VERSION || 'v20.0'}/${process.env.WHATSAPP_PHONE_NUMBER_ID}/messages`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${process.env.WHATSAPP_TOKEN}` },
        body: JSON.stringify({ messaging_product: 'whatsapp', to: phone, type: 'text', text: { body: o.message, preview_url: false } }),
      }
    );
    if (!res.ok) {
      const body: any = await res.json().catch(() => ({}));
      const error = body?.error?.message || `WhatsApp API error (HTTP ${res.status})`;
      await logMessage({ ...o, phone }, 'FAILED');
      return { status: 'FAILED', waLink: link, error };
    }
    await logMessage({ ...o, phone }, 'SENT');
    return { status: 'SENT', waLink: link };
  } catch (err: any) {
    await logMessage({ ...o, phone }, 'FAILED');
    return { status: 'FAILED', waLink: link, error: err?.message || 'Network error' };
  }
}
