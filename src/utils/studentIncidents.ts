import {
  JenjangType,
  ReportItem,
  StudentIncidentCategory,
  StudentIncidentHistoryRecord,
} from '../types/report';
import {
  formatReportTicketNumber,
  getReportInvolvedStudents,
  normalizeJenjangType,
  normalizeReportStudentIncident,
  normalizeTextWhitespace,
} from './formatters';

export interface StudentIncidentFilterOptions {
  startDate?: string;
  endDate?: string;
  jenjang?: 'ALL' | JenjangType;
  kelas?: 'ALL' | string;
  studentQuery?: string;
  incidentCategory?: 'ALL' | StudentIncidentCategory;
  shift?: 'ALL' | string;
}

export interface StudentTopRankingItem {
  studentId: string;
  studentName: string;
  jenjang: JenjangType;
  kelas: string;
  count: number;
  pelanggaranCount: number;
  sakitCount: number;
  lainnyaCount: number;
  lastIncidentDate: string;
}

export interface StudentIncidentSummaryStats {
  totalIncidents: number;
  pelanggaranCount: number;
  sakitCount: number;
  lainnyaCount: number;
  uniqueStudentCount: number;
  topStudents: StudentTopRankingItem[];
}

export interface BuildAccessibleStudentHistoryOptions {
  useRelationalAsSourceOfTruth?: boolean;
  currentUser?: {
    id?: string;
    roleKey?: string;
  } | null;
}

/**
 * Menggabungkan riwayat dari tabel relasional `report_students` dengan entri `involvedStudents`
 * pada laporan yang boleh diakses oleh pengguna aktif (RBAC ketat).
 * - Draft selalu dikecualikan dari rekap resmi dashboard.
 * - Riwayat kejadian pada `report_students` TETAP dipertahankan meskipun laporan induknya telah dihapus.
 * - Jika `useRelationalAsSourceOfTruth` aktif, fallback JSONB laporan tidak dijalankan agar siswa yang
 *   dihapus permanen oleh Admin tidak muncul kembali dari JSONB lama.
 */
export function buildAccessibleStudentIncidentHistory(
  reportStudentIncidents: StudentIncidentHistoryRecord[],
  accessibleReports: ReportItem[],
  options?: BuildAccessibleStudentHistoryOptions
): StudentIncidentHistoryRecord[] {
  const nonDraftAccessibleReports = (accessibleReports || []).filter(
    (r) => r.status !== 'draft'
  );
  const reportById = new Map<string, ReportItem>();
  nonDraftAccessibleReports.forEach((r) => {
    reportById.set(r.id, r);
  });

  const draftReportIds = new Set<string>(
    (accessibleReports || []).filter((r) => r.status === 'draft').map((r) => r.id)
  );

  const isKepalaSekolah = options?.currentUser?.roleKey === 'kepala_sekolah';
  const currentUserId = String(options?.currentUser?.id || '').trim();

  const combined: StudentIncidentHistoryRecord[] = [];
  const reportIdsCoveredByRelational = new Set<string>();

  for (const row of reportStudentIncidents || []) {
    if (row.reportStatusSnapshot === 'draft' || draftReportIds.has(row.reportId)) {
      continue;
    }

    const linkedReport = reportById.get(row.reportId);

    // Pertahanan RBAC di sisi klien:
    // - Kepala Sekolah melihat seluruh riwayat non-draft (termasuk yang laporan induknya sudah dihapus)
    // - Non-Kepala Sekolah (termasuk Admin) hanya melihat riwayat dari laporan yang dapat diaksesnya
    //   atau laporan yang dibuat oleh dirinya sendiri (`reporterId === currentUserId`)
    if (options?.currentUser && !isKepalaSekolah) {
      const isOwnIncident = Boolean(currentUserId && row.reporterId === currentUserId);
      if (!linkedReport && !isOwnIncident) {
        continue;
      }
    }

    if (linkedReport) {
      reportIdsCoveredByRelational.add(row.reportId);
    }

    combined.push({
      ...row,
      reportNumberSnapshot:
        row.reportNumberSnapshot || (linkedReport ? formatReportTicketNumber(linkedReport) : undefined),
      reportTitleSnapshot: row.reportTitleSnapshot || linkedReport?.title,
      reportStatusSnapshot: row.reportStatusSnapshot || linkedReport?.status,
    });
  }

  if (!options?.useRelationalAsSourceOfTruth) {
    for (const report of nonDraftAccessibleReports) {
      if (reportIdsCoveredByRelational.has(report.id)) {
        continue;
      }
      const linkedStudents = getReportInvolvedStudents(report);
      linkedStudents.forEach((link) => {
        const entryJenjang = normalizeJenjangType(link.entryJenjang) || 'SRD';
        const st = normalizeReportStudentIncident(link.item, entryJenjang);
        if (!st || !st.studentId || !st.studentName || !st.incidentCategory) return;
        const qIdx =
          Number.isFinite(Number(link.questionIndex)) && Number(link.questionIndex) > 0
            ? Number(link.questionIndex)
            : 0;
        const questionSuffix = qIdx > 0 ? `q${qIdx}` : 'b';
        combined.push({
          id: `${report.id}:${link.entryId}:${questionSuffix}:${st.studentId}`,
          reportId: report.id,
          reportNumberSnapshot: formatReportTicketNumber(report),
          reportTitleSnapshot: report.title,
          reportStatusSnapshot: report.status,
          entryId: link.entryId,
          ...(qIdx > 0
            ? {
                questionIndex: qIdx,
                questionEntryId: st.questionEntryId || `${link.entryId}::q${qIdx}`,
              }
            : {}),
          studentId: st.studentId,
          studentName: st.studentName,
          gender: st.gender,
          jenjang: st.jenjang || entryJenjang,
          kelas: st.kelas,
          incidentCategory: st.incidentCategory,
          customCategory:
            st.incidentCategory === 'Lainnya' ? st.customCategory : undefined,
          description: st.description,
          ...(String(st.followUp || '').trim()
            ? { followUp: String(st.followUp || '').trim() }
            : {}),
          incidentDate: report.incidentDate || report.createdAt.slice(0, 10),
          shift: report.shift,
          reporterId: report.userId || '',
          reporterName: report.reporterName || 'Petugas',
          createdAt: report.createdAt,
        });
      });
    }
  }

  return combined.sort((a, b) => {
    const dateCmp = String(b.incidentDate || '').localeCompare(String(a.incidentDate || ''));
    if (dateCmp !== 0) return dateCmp;
    const createdCmp = new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime();
    if (!Number.isNaN(createdCmp) && createdCmp !== 0) return createdCmp;
    return a.studentName.localeCompare(b.studentName, 'id-ID');
  });
}

export function filterStudentIncidentHistory(
  records: StudentIncidentHistoryRecord[],
  filters: StudentIncidentFilterOptions
): StudentIncidentHistoryRecord[] {
  const q = normalizeTextWhitespace(filters.studentQuery || '').toLowerCase();
  const startDate = String(filters.startDate || '').trim();
  const endDate = String(filters.endDate || '').trim();
  const jenjang = filters.jenjang && filters.jenjang !== 'ALL' ? filters.jenjang : null;
  const kelas = filters.kelas && filters.kelas !== 'ALL' ? filters.kelas : null;
  const category =
    filters.incidentCategory && filters.incidentCategory !== 'ALL'
      ? filters.incidentCategory
      : null;
  const shift = filters.shift && filters.shift !== 'ALL' ? filters.shift : null;

  return (records || []).filter((rec) => {
    if (startDate && rec.incidentDate < startDate) return false;
    if (endDate && rec.incidentDate > endDate) return false;
    if (jenjang && rec.jenjang !== jenjang) return false;
    if (kelas && rec.kelas !== kelas) return false;
    if (category && rec.incidentCategory !== category) return false;
    if (shift && (rec.shift || '') !== shift) return false;

    if (q) {
      const hay = [
        rec.studentName,
        rec.kelas,
        rec.jenjang,
        rec.incidentCategory,
        rec.customCategory || '',
        rec.description,
        rec.reporterName,
        rec.reportNumberSnapshot || '',
        rec.reportTitleSnapshot || '',
        rec.reportId || '',
      ]
        .join(' ')
        .toLowerCase();
      if (!hay.includes(q)) return false;
    }

    return true;
  });
}

export function computeStudentIncidentStats(
  records: StudentIncidentHistoryRecord[]
): StudentIncidentSummaryStats {
  let pelanggaranCount = 0;
  let sakitCount = 0;
  let lainnyaCount = 0;

  const byStudent = new Map<string, StudentTopRankingItem>();

  for (const rec of records || []) {
    if (rec.incidentCategory === 'Pelanggaran') pelanggaranCount += 1;
    else if (rec.incidentCategory === 'Sakit') sakitCount += 1;
    else lainnyaCount += 1;

    const key = rec.studentId || `${rec.studentName.toLowerCase()}|${rec.jenjang}|${rec.kelas}`;
    const existing = byStudent.get(key);
    if (existing) {
      existing.count += 1;
      if (rec.incidentCategory === 'Pelanggaran') existing.pelanggaranCount += 1;
      else if (rec.incidentCategory === 'Sakit') existing.sakitCount += 1;
      else existing.lainnyaCount += 1;
      if (rec.incidentDate > existing.lastIncidentDate) {
        existing.lastIncidentDate = rec.incidentDate;
      }
    } else {
      byStudent.set(key, {
        studentId: rec.studentId,
        studentName: rec.studentName,
        jenjang: rec.jenjang,
        kelas: rec.kelas,
        count: 1,
        pelanggaranCount: rec.incidentCategory === 'Pelanggaran' ? 1 : 0,
        sakitCount: rec.incidentCategory === 'Sakit' ? 1 : 0,
        lainnyaCount: rec.incidentCategory === 'Lainnya' ? 1 : 0,
        lastIncidentDate: rec.incidentDate,
      });
    }
  }

  const topStudents = Array.from(byStudent.values()).sort((a, b) => {
    if (b.count !== a.count) return b.count - a.count;
    const dateDiff = String(b.lastIncidentDate).localeCompare(String(a.lastIncidentDate));
    if (dateDiff !== 0) return dateDiff;
    return a.studentName.localeCompare(b.studentName, 'id-ID');
  });

  return {
    totalIncidents: (records || []).length,
    pelanggaranCount,
    sakitCount,
    lainnyaCount,
    uniqueStudentCount: byStudent.size,
    topStudents,
  };
}
