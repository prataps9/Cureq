import { describe, it, expect } from 'vitest';
import { mockDeep } from 'vitest-mock-extended';
import { PrismaClient } from '@prisma/client';
import { withInvoiceNo } from './invoice-number';

const day = new Date(2026, 10, 30);

describe('withInvoiceNo', () => {
  it('starts at 001 on a fresh day and continues from the highest number (not a count)', async () => {
    const db = mockDeep<PrismaClient>();
    (db.invoice.findFirst as any).mockResolvedValueOnce(null);
    expect(await withInvoiceNo(db, async (n) => n, day)).toBe('INV-20261130-001');
    (db.invoice.findFirst as any).mockResolvedValueOnce({ invoiceNo: 'INV-20261130-006' });
    expect(await withInvoiceNo(db, async (n) => n, day)).toBe('INV-20261130-007');
  });

  it('retries with the next number when another request took the same one', async () => {
    const db = mockDeep<PrismaClient>();
    (db.invoice.findFirst as any).mockResolvedValue({ invoiceNo: 'INV-20261130-002' });
    const tried: string[] = [];
    const out = await withInvoiceNo(db, async (n) => {
      tried.push(n);
      if (tried.length === 1) throw Object.assign(new Error('unique'), { code: 'P2002' });
      return n;
    }, day);
    expect(tried).toEqual(['INV-20261130-003', 'INV-20261130-004']);
    expect(out).toBe('INV-20261130-004');
  });

  it('does not swallow unrelated errors', async () => {
    const db = mockDeep<PrismaClient>();
    (db.invoice.findFirst as any).mockResolvedValue(null);
    await expect(withInvoiceNo(db, async () => { throw new Error('db down'); }, day)).rejects.toThrow('db down');
  });
});
