import { PrismaClient } from '@prisma/client';
import { AuthRequest } from './auth.middleware';

const prisma = new PrismaClient();

/**
 * True when the signed-in user may work with this clinic:
 * SUPER_ADMIN, the clinic's admin, or (unless adminOnly) a doctor scheduled at one of its branches.
 */
export async function canAccessClinic(req: AuthRequest, clinicId: string, adminOnly = false): Promise<boolean> {
  const user = req.user;
  if (!user) return false;
  if (user.role === 'SUPER_ADMIN') return true;
  const clinic = await prisma.clinic.findUnique({ where: { id: clinicId }, select: { adminId: true } });
  if (!clinic) return false;
  if (clinic.adminId === user.id) return true;
  if (adminOnly || user.role !== 'DOCTOR') return false;
  const sched = await prisma.doctorSchedule.findFirst({
    where: { doctor: { userId: user.id }, branch: { clinicId } },
    select: { id: true },
  });
  return !!sched;
}
