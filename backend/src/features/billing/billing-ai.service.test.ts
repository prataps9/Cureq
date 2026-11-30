import { describe, it, expect } from 'vitest';
import { computeTotals, ruleBasedDraft, sanitizeDraft } from './billing-ai.service';
import { normalizePhone, waLink } from '../../shared/services/whatsapp.service';

const catalogue = [
  { description: 'Consultation', unitPrice: 500 },
  { description: 'ECG', unitPrice: 300 },
  { description: 'Dressing', unitPrice: 150 },
  { description: 'Blood Test CBC', unitPrice: 400 },
];

describe('ruleBasedDraft', () => {
  it('prices items from the price list, with quantity, discount and gst', () => {
    const r = ruleBasedDraft('consultation, ECG x2, dressing, 10% discount, gst 5%', catalogue);
    expect(r.items).toEqual([
      { description: 'Consultation', qty: 1, unitPrice: 500, matched: true },
      { description: 'ECG', qty: 2, unitPrice: 300, matched: true },
      { description: 'Dressing', qty: 1, unitPrice: 150, matched: true },
    ]);
    expect(r.discountPercent).toBe(10);
    expect(r.taxPercent).toBe(5);
    expect(r.warnings).toEqual([]);
    expect(r.usedAI).toBe(false);
  });

  it('supports leading quantity, explicit prices and flat discounts', () => {
    const r = ruleBasedDraft('2 dressing, injection rs 200, discount 50', catalogue);
    expect(r.items[0]).toMatchObject({ description: 'Dressing', qty: 2, unitPrice: 150 });
    expect(r.items[1]).toMatchObject({ description: 'Injection', qty: 1, unitPrice: 200, matched: false });
    expect(r.discountAmount).toBe(50);
  });

  it('an explicit price overrides the list price', () => {
    const r = ruleBasedDraft('ECG ₹250', catalogue);
    expect(r.items[0]).toMatchObject({ description: 'ECG', unitPrice: 250, matched: false });
  });

  it('warns instead of guessing when an item has no price', () => {
    const r = ruleBasedDraft('physiotherapy session', catalogue);
    expect(r.items[0].unitPrice).toBe(0);
    expect(r.warnings[0]).toContain('Physiotherapy Session');
  });

  it('handles empty / junk input without throwing', () => {
    expect(ruleBasedDraft('', catalogue).items).toEqual([]);
    expect(ruleBasedDraft(',, ;; and', catalogue).items).toEqual([]);
  });
});

describe('sanitizeDraft', () => {
  it('accepts a sane model answer', () => {
    const r = sanitizeDraft({ items: [{ description: 'ECG', qty: 2, unitPrice: 300, matched: true }], taxPercent: 5 });
    expect(r?.items[0].qty).toBe(2);
    expect(r?.usedAI).toBe(true);
  });
  it('rejects negative prices, absurd quantities and non-arrays', () => {
    expect(sanitizeDraft({ items: [{ description: 'x', qty: 1, unitPrice: -5 }] })).toBeNull();
    expect(sanitizeDraft({ items: [{ description: 'x', qty: 9999, unitPrice: 5 }] })).toBeNull();
    expect(sanitizeDraft({ items: 'nope' })).toBeNull();
    expect(sanitizeDraft(null)).toBeNull();
  });
  it('drops out-of-range percentages to 0', () => {
    const r = sanitizeDraft({ items: [], discountPercent: 250, taxPercent: 90 });
    expect(r?.discountPercent).toBe(0);
    expect(r?.taxPercent).toBe(0);
  });
});

describe('computeTotals', () => {
  it('applies discount first, then tax on the discounted amount', () => {
    expect(computeTotals([{ qty: 1, unitPrice: 500 }, { qty: 2, unitPrice: 300 }], 10, 0, 5)).toEqual({
      subtotal: 1100, discount: 110, tax: 49.5, total: 1039.5,
    });
  });
  it('never discounts below zero', () => {
    expect(computeTotals([{ qty: 1, unitPrice: 100 }], 0, 500, 0).total).toBe(0);
  });
});

describe('whatsapp helpers', () => {
  it('normalises Indian and international numbers', () => {
    expect(normalizePhone('98765 43210')).toBe('919876543210');
    expect(normalizePhone('09876543210')).toBe('919876543210');
    expect(normalizePhone('+91 98765-43210')).toBe('919876543210');
    expect(normalizePhone('0044 7911 123456')).toBe('447911123456');
  });
  it('rejects unusable numbers', () => {
    expect(normalizePhone('12345')).toBeNull();
    expect(normalizePhone('')).toBeNull();
    expect(normalizePhone(null)).toBeNull();
  });
  it('builds an encoded wa.me link', () => {
    expect(waLink('919876543210', 'Hi & bye')).toBe('https://wa.me/919876543210?text=Hi%20%26%20bye');
    expect(waLink(null, 'x')).toBeNull();
  });
});
