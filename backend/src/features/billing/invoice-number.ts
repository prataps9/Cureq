import { PrismaClient } from '@prisma/client';

/**
 * Allocate the next INV-YYYYMMDD-NNN number and run `create` with it.
 *
 * `invoiceNo` is unique across the whole database, so the sequence is derived from the highest
 * existing number for that day (not a per-branch count, which collides across branches or after a
 * deletion). On a unique-constraint race the allocation is retried with the next number.
 */
export async function withInvoiceNo<T>(
  prisma: PrismaClient,
  create: (invoiceNo: string) => Promise<T>,
  date = new Date()
): Promise<T> {
  const p = (n: number) => String(n).padStart(2, '0');
  const prefix = `INV-${date.getFullYear()}${p(date.getMonth() + 1)}${p(date.getDate())}-`;

  for (let attempt = 0; attempt < 6; attempt++) {
    const last = await prisma.invoice.findFirst({
      where: { invoiceNo: { startsWith: prefix } },
      orderBy: { invoiceNo: 'desc' },
      select: { invoiceNo: true },
    });
    const seq = (last ? parseInt(last.invoiceNo.slice(prefix.length), 10) || 0 : 0) + 1 + attempt;
    try {
      return await create(`${prefix}${String(seq).padStart(3, '0')}`);
    } catch (err: any) {
      if (err?.code !== 'P2002') throw err; // only retry unique-number collisions
    }
  }
  throw new Error('Could not allocate an invoice number.');
}
