import React, { useEffect, useMemo, useState } from 'react';
import {
  Activity,
  AlertTriangle,
  ExternalLink,
  Eye,
  FileText,
  Filter,
  HeartPulse,
  Printer,
  RotateCcw,
  Search,
  Tag,
  UserCheck,
  Users,
  X,
} from 'lucide-react';
import {
  AppSettings,
  JENJANG_OPTIONS,
  JenjangType,
  ReportItem,
  SHIFT_OPTIONS,
  STUDENT_INCIDENT_CATEGORY_OPTIONS,
  StudentIncidentCategory,
  StudentIncidentHistoryRecord,
} from '../types/report';
import { formatDateOnly, getStudentIncidentCategoryDisplay } from '../utils/formatters';
import {
  buildAccessibleStudentIncidentHistory,
  computeStudentIncidentStats,
  filterStudentIncidentHistory,
} from '../utils/studentIncidents';
import { openStudentIncidentRecapPdfTab } from '../utils/printPdf';

interface StudentIncidentRecapSectionProps {
  accessibleReports: ReportItem[];
  reportStudentIncidents: StudentIncidentHistoryRecord[];
  isKepalaSekolah: boolean;
  currentUser?: {
    id?: string;
    roleKey?: string;
  } | null;
  useRelationalSource?: boolean;
  appSettings?: AppSettings;
  onViewReport: (report: ReportItem) => void;
}

export const StudentIncidentRecapSection: React.FC<StudentIncidentRecapSectionProps> = ({
  accessibleReports,
  reportStudentIncidents,
  isKepalaSekolah,
  currentUser = null,
  useRelationalSource = false,
  appSettings,
  onViewReport,
}) => {
  const [startDate, setStartDate] = useState('');
  const [endDate, setEndDate] = useState('');
  const [jenjangFilter, setJenjangFilter] = useState<'ALL' | JenjangType>('ALL');
  const [kelasFilter, setKelasFilter] = useState<string>('ALL');
  const [studentQuery, setStudentQuery] = useState('');
  const [categoryFilter, setCategoryFilter] = useState<'ALL' | StudentIncidentCategory>('ALL');
  const [shiftFilter, setShiftFilter] = useState<string>('ALL');
  const [showAllHistory, setShowAllHistory] = useState(false);
  const [selectedDetachedIncident, setSelectedDetachedIncident] =
    useState<StudentIncidentHistoryRecord | null>(null);
  const [printNotice, setPrintNotice] = useState<string | null>(null);

  useEffect(() => {
    setPrintNotice(null);
  }, [startDate, endDate, jenjangFilter, kelasFilter, studentQuery, categoryFilter, shiftFilter]);

  const reportById = useMemo(() => {
    const map = new Map<string, ReportItem>();
    accessibleReports.forEach((r) => map.set(r.id, r));
    return map;
  }, [accessibleReports]);

  const allAccessibleIncidents = useMemo(
    () =>
      buildAccessibleStudentIncidentHistory(reportStudentIncidents, accessibleReports, {
        useRelationalAsSourceOfTruth: useRelationalSource,
        currentUser,
      }),
    [reportStudentIncidents, accessibleReports, useRelationalSource, currentUser]
  );

  const availableKelasOptions = useMemo(() => {
    const set = new Set<string>();
    allAccessibleIncidents.forEach((rec) => {
      if (jenjangFilter === 'ALL' || rec.jenjang === jenjangFilter) {
        if (rec.kelas) set.add(rec.kelas);
      }
    });
    return Array.from(set).sort((a, b) => a.localeCompare(b, 'id-ID', { numeric: true }));
  }, [allAccessibleIncidents, jenjangFilter]);

  const filteredIncidents = useMemo(
    () =>
      filterStudentIncidentHistory(allAccessibleIncidents, {
        startDate,
        endDate,
        jenjang: jenjangFilter,
        kelas: kelasFilter,
        studentQuery,
        incidentCategory: categoryFilter,
        shift: shiftFilter,
      }),
    [
      allAccessibleIncidents,
      startDate,
      endDate,
      jenjangFilter,
      kelasFilter,
      studentQuery,
      categoryFilter,
      shiftFilter,
    ]
  );

  const stats = useMemo(
    () => computeStudentIncidentStats(filteredIncidents),
    [filteredIncidents]
  );

  const hasActiveFilter = Boolean(
    startDate ||
      endDate ||
      jenjangFilter !== 'ALL' ||
      kelasFilter !== 'ALL' ||
      studentQuery.trim() ||
      categoryFilter !== 'ALL' ||
      shiftFilter !== 'ALL'
  );

  const resetFilters = () => {
    setStartDate('');
    setEndDate('');
    setJenjangFilter('ALL');
    setKelasFilter('ALL');
    setStudentQuery('');
    setCategoryFilter('ALL');
    setShiftFilter('ALL');
  };

  const handlePrintPdf = () => {
    if (!isKepalaSekolah) return;

    if (startDate && endDate && startDate > endDate) {
      setPrintNotice(
        'Rentang tanggal tidak valid. Tanggal mulai tidak boleh lebih besar dari tanggal akhir.'
      );
      return;
    }

    if (filteredIncidents.length === 0) {
      setPrintNotice(
        startDate || endDate
          ? 'Tidak ada data kejadian siswa untuk dicetak pada rentang tanggal yang dipilih.'
          : 'Tidak ada data kejadian siswa untuk dicetak.'
      );
      return;
    }

    setPrintNotice(null);
    const result = openStudentIncidentRecapPdfTab(filteredIncidents, {
      startDate,
      endDate,
      jenjangFilter,
      kelasFilter,
      categoryFilter,
      shiftFilter,
      studentQuery,
      appSettings,
    });

    if (result.blocked) {
      setPrintNotice(
        'Browser memblokir pembukaan tab PDF baru. Izinkan pop-up untuk situs SIBAHAR lalu klik Cetak PDF kembali.'
      );
    }
  };

  const displayedHistory = showAllHistory
    ? filteredIncidents
    : filteredIncidents.slice(0, 12);

  return (
    <section className="bg-white rounded-2xl border border-slate-200 overflow-hidden">
      {/* Header */}
      <div className="p-5 border-b border-slate-200 flex flex-col sm:flex-row sm:items-center sm:justify-between gap-2 bg-slate-50/60">
        <div>
          <h3 className="text-sm sm:text-base font-bold text-slate-900 flex items-center gap-2">
            <Users className="w-4 h-4 text-indigo-600 shrink-0" />
            <span>Rekapitulasi Kejadian Siswa</span>
          </h3>
          <p className="text-xs text-slate-500 mt-0.5">
            {isKepalaSekolah
              ? 'Riwayat kejadian siswa dari seluruh laporan staf yang masuk ke Kepala Sekolah (snapshot historis tetap terjaga walau laporan dihapus).'
              : 'Riwayat kejadian siswa yang tercatat pada laporan milik akun Anda (tetap terjaga walau laporan selesai dihapus).'}
          </p>
        </div>

        {(isKepalaSekolah || hasActiveFilter) && (
          <div className="flex items-center gap-2 flex-wrap self-start sm:self-center">
            {isKepalaSekolah && (
              <button
                type="button"
                onClick={handlePrintPdf}
                className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg border border-indigo-600 bg-indigo-600 hover:bg-indigo-700 text-white text-xs font-semibold transition shadow-2xs cursor-pointer"
                title="Cetak Rekapitulasi Kejadian Siswa (PDF A4 Landscape)"
              >
                <Printer className="w-3.5 h-3.5" />
                <span>Cetak PDF</span>
              </button>
            )}

            {hasActiveFilter && (
              <button
                type="button"
                onClick={resetFilters}
                className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg border border-slate-300 bg-white hover:bg-slate-50 text-xs font-semibold text-slate-700 cursor-pointer"
              >
                <RotateCcw className="w-3.5 h-3.5" />
                <span>Reset Filter</span>
              </button>
            )}
          </div>
        )}
      </div>

      <div className="p-5 space-y-5">
        {isKepalaSekolah && printNotice && (
          <div
            role="alert"
            className="p-3 rounded-xl border border-amber-300 bg-amber-50 text-xs text-amber-900 flex items-start justify-between gap-2"
          >
            <div className="flex items-start gap-2">
              <AlertTriangle className="w-4 h-4 text-amber-600 shrink-0 mt-0.5" />
              <span>{printNotice}</span>
            </div>
            <button
              type="button"
              onClick={() => setPrintNotice(null)}
              className="text-amber-700 hover:text-amber-950 p-0.5 rounded cursor-pointer"
              aria-label="Tutup pemberitahuan"
            >
              <X className="w-3.5 h-3.5" />
            </button>
          </div>
        )}

        {/* Metrics Strip */}
        <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-5 gap-3">
          <div className="p-3.5 rounded-xl border border-slate-200 bg-slate-50/50">
            <div className="flex items-center justify-between text-[11px] font-medium text-slate-500">
              <span>Total Kejadian Siswa</span>
              <Activity className="w-3.5 h-3.5 text-slate-400" />
            </div>
            <p className="text-xl font-bold text-slate-900 tabular-nums mt-1">
              {stats.totalIncidents}
            </p>
          </div>

          <div className="p-3.5 rounded-xl border border-rose-200 bg-rose-50/40">
            <div className="flex items-center justify-between text-[11px] font-medium text-rose-800">
              <span>Pelanggaran</span>
              <AlertTriangle className="w-3.5 h-3.5 text-rose-600" />
            </div>
            <p className="text-xl font-bold text-rose-800 tabular-nums mt-1">
              {stats.pelanggaranCount}
            </p>
          </div>

          <div className="p-3.5 rounded-xl border border-amber-200 bg-amber-50/40">
            <div className="flex items-center justify-between text-[11px] font-medium text-amber-800">
              <span>Sakit</span>
              <HeartPulse className="w-3.5 h-3.5 text-amber-600" />
            </div>
            <p className="text-xl font-bold text-amber-800 tabular-nums mt-1">
              {stats.sakitCount}
            </p>
          </div>

          <div className="p-3.5 rounded-xl border border-indigo-200 bg-indigo-50/40">
            <div className="flex items-center justify-between text-[11px] font-medium text-indigo-800">
              <span>Lainnya</span>
              <Tag className="w-3.5 h-3.5 text-indigo-600" />
            </div>
            <p className="text-xl font-bold text-indigo-800 tabular-nums mt-1">
              {stats.lainnyaCount}
            </p>
          </div>

          <div className="p-3.5 rounded-xl border border-emerald-200 bg-emerald-50/40 col-span-2 sm:col-span-1">
            <div className="flex items-center justify-between text-[11px] font-medium text-emerald-800">
              <span>Siswa Unik Tercatat</span>
              <UserCheck className="w-3.5 h-3.5 text-emerald-600" />
            </div>
            <p className="text-xl font-bold text-emerald-800 tabular-nums mt-1">
              {stats.uniqueStudentCount}
            </p>
          </div>
        </div>

        {/* Filter Bar */}
        <div className="p-3.5 rounded-xl border border-slate-200 bg-slate-50/60 space-y-2.5">
          <div className="flex items-center justify-between text-xs font-semibold text-slate-700">
            <span className="flex items-center gap-1.5">
              <Filter className="w-3.5 h-3.5 text-slate-500" />
              <span>Filter Rekapitulasi Kejadian Siswa</span>
            </span>
            <span className="font-mono text-[11px] text-slate-500 tabular-nums">
              {filteredIncidents.length} catatan ditampilkan
            </span>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-6 gap-2.5 text-xs">
            <div className="lg:col-span-2 relative">
              <Search className="w-3.5 h-3.5 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2" />
              <input
                type="text"
                value={studentQuery}
                onChange={(e) => setStudentQuery(e.target.value)}
                placeholder="Cari nama siswa, kelas, keterangan..."
                className="w-full pl-8 pr-3 py-2 rounded-lg border border-slate-300 bg-white focus:outline-hidden focus:border-indigo-500"
              />
            </div>

            <div>
              <input
                type="date"
                value={startDate}
                onChange={(e) => setStartDate(e.target.value)}
                aria-label="Tanggal Mulai"
                title="Tanggal Mulai"
                className="w-full px-2.5 py-2 rounded-lg border border-slate-300 bg-white focus:outline-hidden focus:border-indigo-500"
              />
            </div>

            <div>
              <input
                type="date"
                value={endDate}
                onChange={(e) => setEndDate(e.target.value)}
                aria-label="Tanggal Akhir"
                title="Tanggal Akhir"
                className="w-full px-2.5 py-2 rounded-lg border border-slate-300 bg-white focus:outline-hidden focus:border-indigo-500"
              />
            </div>

            <select
              value={jenjangFilter}
              onChange={(e) => {
                setJenjangFilter(e.target.value as 'ALL' | JenjangType);
                setKelasFilter('ALL');
              }}
              aria-label="Filter Jenjang Kejadian Siswa"
              className="w-full px-2.5 py-2 rounded-lg border border-slate-300 bg-white focus:outline-hidden focus:border-indigo-500"
            >
              <option value="ALL">Semua Jenjang</option>
              {JENJANG_OPTIONS.map((j) => (
                <option key={j} value={j}>
                  {j}
                </option>
              ))}
            </select>

            <select
              value={kelasFilter}
              onChange={(e) => setKelasFilter(e.target.value)}
              aria-label="Filter Kelas Kejadian Siswa"
              className="w-full px-2.5 py-2 rounded-lg border border-slate-300 bg-white focus:outline-hidden focus:border-indigo-500"
            >
              <option value="ALL">Semua Kelas</option>
              {availableKelasOptions.map((kls) => (
                <option key={kls} value={kls}>
                  Kelas {kls}
                </option>
              ))}
            </select>

            <select
              value={categoryFilter}
              onChange={(e) =>
                setCategoryFilter(e.target.value as 'ALL' | StudentIncidentCategory)
              }
              aria-label="Filter Kategori Kejadian Siswa"
              className="w-full px-2.5 py-2 rounded-lg border border-slate-300 bg-white focus:outline-hidden focus:border-indigo-500 lg:col-span-3"
            >
              <option value="ALL">Semua Kategori Kejadian</option>
              {STUDENT_INCIDENT_CATEGORY_OPTIONS.map((opt) => (
                <option key={opt} value={opt}>
                  {opt}
                </option>
              ))}
            </select>

            <select
              value={shiftFilter}
              onChange={(e) => setShiftFilter(e.target.value)}
              aria-label="Filter Shift Kejadian Siswa"
              className="w-full px-2.5 py-2 rounded-lg border border-slate-300 bg-white focus:outline-hidden focus:border-indigo-500 lg:col-span-3"
            >
              <option value="ALL">Semua Shift</option>
              {SHIFT_OPTIONS.map((opt) => (
                <option key={opt} value={opt}>
                  {opt}
                </option>
              ))}
            </select>
          </div>
        </div>

        {/* Ranking & Chronological History */}
        <div className="grid grid-cols-1 lg:grid-cols-12 gap-5">
          {/* Siswa Paling Sering Tercatat */}
          <div className="lg:col-span-4 border border-slate-200 rounded-xl overflow-hidden flex flex-col">
            <div className="px-4 py-3 bg-slate-50 border-b border-slate-200">
              <h4 className="text-xs font-bold text-slate-900 uppercase tracking-wider">
                Siswa Paling Sering Tercatat
              </h4>
              <p className="text-[11px] text-slate-500 mt-0.5">
                Klik nama siswa untuk menyaring riwayat kronologisnya
              </p>
            </div>

            {stats.topStudents.length === 0 ? (
              <div className="p-6 text-center text-xs text-slate-400">
                Belum ada catatan siswa pada filter saat ini.
              </div>
            ) : (
              <div className="divide-y divide-slate-100">
                {stats.topStudents.slice(0, 8).map((item, idx) => (
                  <button
                    key={`${item.studentId}-${item.jenjang}-${item.kelas}`}
                    type="button"
                    onClick={() => setStudentQuery(item.studentName)}
                    className="w-full text-left px-4 py-3 hover:bg-slate-50 transition flex items-start justify-between gap-2 cursor-pointer"
                  >
                    <div className="min-w-0">
                      <p className="text-xs font-bold text-slate-900 truncate">
                        <span className="font-mono text-slate-400 mr-1.5">#{idx + 1}</span>
                        {item.studentName}
                      </p>
                      <p className="text-[11px] text-slate-500 mt-0.5">
                        {item.jenjang} · Kelas {item.kelas || '-'}
                      </p>
                      <p className="text-[10.5px] text-slate-500 mt-0.5">
                        Pelanggaran: <strong>{item.pelanggaranCount}</strong> · Sakit:{' '}
                        <strong>{item.sakitCount}</strong> · Lainnya:{' '}
                        <strong>{item.lainnyaCount}</strong>
                      </p>
                    </div>
                    <span className="shrink-0 font-mono tabular-nums text-xs font-bold text-indigo-800 bg-indigo-50 border border-indigo-200 px-2 py-0.5 rounded">
                      {item.count}x
                    </span>
                  </button>
                ))}
              </div>
            )}
          </div>

          {/* Daftar Riwayat Kronologis */}
          <div className="lg:col-span-8 border border-slate-200 rounded-xl overflow-hidden flex flex-col">
            <div className="px-4 py-3 bg-slate-50 border-b border-slate-200 flex items-center justify-between gap-2">
              <div>
                <h4 className="text-xs font-bold text-slate-900 uppercase tracking-wider">
                  Riwayat Kejadian Siswa (Kronologis)
                </h4>
                <p className="text-[11px] text-slate-500 mt-0.5">
                  Klik baris atau tombol detail untuk membuka laporan lengkap terkait
                </p>
              </div>
              {filteredIncidents.length > 12 && (
                <button
                  type="button"
                  onClick={() => setShowAllHistory((v) => !v)}
                  className="text-xs font-semibold text-indigo-700 hover:underline cursor-pointer"
                >
                  {showAllHistory ? 'Tampilkan 12 Terbaru' : `Lihat Semua (${filteredIncidents.length})`}
                </button>
              )}
            </div>

            {displayedHistory.length === 0 ? (
              <div className="p-8 text-center text-xs text-slate-400">
                Belum ada riwayat kejadian siswa yang sesuai dengan kriteria filter.
              </div>
            ) : (
              <div className="overflow-x-auto">
                <table className="w-full text-left border-collapse text-xs">
                  <thead>
                    <tr className="border-b border-slate-200 bg-slate-50/70 text-[10.5px] font-semibold uppercase text-slate-500">
                      <th className="py-2.5 px-3">Tanggal &amp; Shift</th>
                      <th className="py-2.5 px-3">Siswa &amp; Kelas</th>
                      <th className="py-2.5 px-3">Kategori</th>
                      <th className="py-2.5 px-3">Keterangan Kejadian</th>
                      <th className="py-2.5 px-3">Tindak Lanjut</th>
                      <th className="py-2.5 px-3">Pelapor</th>
                      <th className="py-2.5 px-3 text-right">Laporan</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-100">
                    {displayedHistory.map((rec) => {
                      const linkedReport = reportById.get(rec.reportId);
                      const catDisplay = getStudentIncidentCategoryDisplay(
                        rec.incidentCategory,
                        rec.customCategory
                      );

                      return (
                        <tr
                          key={rec.id}
                          onClick={() =>
                            linkedReport
                              ? onViewReport(linkedReport)
                              : setSelectedDetachedIncident(rec)
                          }
                          className="hover:bg-slate-50 transition cursor-pointer"
                        >
                          <td className="py-2.5 px-3 whitespace-nowrap align-top">
                            <p className="font-mono text-slate-800 font-semibold tabular-nums">
                              {formatDateOnly(rec.incidentDate)}
                            </p>
                            {rec.shift && (
                              <p className="text-[10.5px] text-slate-500 mt-0.5 max-w-[140px] truncate">
                                {rec.shift}
                              </p>
                            )}
                          </td>
                          <td className="py-2.5 px-3 align-top">
                            <p className="font-bold text-slate-900">{rec.studentName}</p>
                            <p className="text-[11px] text-slate-500">
                              <span className="font-mono font-semibold text-slate-700">
                                {rec.jenjang}
                              </span>{' '}
                              · Kelas {rec.kelas || '-'}
                            </p>
                          </td>
                          <td className="py-2.5 px-3 align-top whitespace-nowrap">
                            <span
                              className={`inline-block px-2 py-0.5 rounded border text-[10.5px] font-semibold ${
                                rec.incidentCategory === 'Pelanggaran'
                                  ? 'bg-rose-50 text-rose-800 border-rose-200'
                                  : rec.incidentCategory === 'Sakit'
                                  ? 'bg-amber-50 text-amber-800 border-amber-200'
                                  : 'bg-indigo-50 text-indigo-800 border-indigo-200'
                              }`}
                            >
                              {catDisplay}
                            </span>
                          </td>
                          <td className="py-2.5 px-3 align-top min-w-[170px] max-w-[230px]">
                            {rec.questionIndex ? (
                              <span className="inline-block mb-1 font-mono text-[10px] font-semibold px-1.5 py-0.5 rounded bg-amber-50 text-amber-900 border border-amber-200">
                                Pertanyaan No. {rec.questionIndex}
                              </span>
                            ) : null}
                            <p className="text-slate-700 line-clamp-2 leading-relaxed">
                              {rec.description || '-'}
                            </p>
                          </td>
                          <td className="py-2.5 px-3 align-top min-w-[170px] max-w-[230px]">
                            <p className="text-slate-700 line-clamp-2 leading-relaxed">
                              {rec.followUp?.trim() || '-'}
                            </p>
                          </td>
                          <td className="py-2.5 px-3 align-top whitespace-nowrap text-slate-700">
                            {rec.reporterName || '-'}
                          </td>
                          <td className="py-2.5 px-3 align-top text-right whitespace-nowrap">
                            {linkedReport ? (
                              <button
                                type="button"
                                onClick={(e) => {
                                  e.stopPropagation();
                                  onViewReport(linkedReport);
                                }}
                                className="inline-flex items-center gap-1 px-2 py-1 rounded border border-indigo-200 bg-indigo-50 hover:bg-indigo-100 text-indigo-800 text-[11px] font-semibold cursor-pointer"
                              >
                                <span>Buka</span>
                                <ExternalLink className="w-3 h-3" />
                              </button>
                            ) : (
                              <div className="inline-flex flex-col items-end gap-1">
                                <span className="inline-flex items-center px-1.5 py-0.5 rounded border border-slate-200 bg-slate-100 text-slate-600 text-[10px] font-semibold">
                                  Laporan Dihapus
                                </span>
                                <button
                                  type="button"
                                  onClick={(e) => {
                                    e.stopPropagation();
                                    setSelectedDetachedIncident(rec);
                                  }}
                                  className="inline-flex items-center gap-1 px-2 py-1 rounded border border-slate-300 bg-white hover:bg-slate-50 text-slate-700 text-[11px] font-semibold cursor-pointer"
                                >
                                  <Eye className="w-3 h-3" />
                                  <span>Detail Riwayat</span>
                                </button>
                              </div>
                            )}
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        </div>
      </div>

      {/* Modal Detail Riwayat Kejadian Siswa (ketika laporan induk sudah dihapus) */}
      {selectedDetachedIncident && (
        <div
          className="fixed inset-0 z-50 bg-slate-900/60 backdrop-blur-xs flex items-center justify-center p-4"
          onClick={() => setSelectedDetachedIncident(null)}
        >
          <div
            className="w-full max-w-lg bg-white rounded-2xl border border-slate-200 shadow-2xl overflow-hidden"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="px-5 py-4 border-b border-slate-200 bg-slate-50 flex items-center justify-between gap-3">
              <div className="flex items-center gap-2">
                <FileText className="w-4 h-4 text-indigo-600 shrink-0" />
                <div>
                  <h3 className="text-sm font-bold text-slate-900">
                    Detail Snapshot Riwayat Kejadian Siswa
                  </h3>
                  <p className="text-[11px] text-slate-500">
                    Arsip historis mandiri · Laporan induk telah dihapus
                  </p>
                </div>
              </div>
              <button
                type="button"
                onClick={() => setSelectedDetachedIncident(null)}
                className="p-1 rounded-lg hover:bg-slate-200/60 text-slate-500 cursor-pointer"
                aria-label="Tutup detail riwayat"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            <div className="p-5 space-y-4 text-xs sm:text-sm">
              <div className="p-3 rounded-lg bg-amber-50 border border-amber-200 text-xs text-amber-900 leading-relaxed">
                Laporan asal berstatus <strong>Selesai</strong> telah dihapus oleh pemilik atau Kepala Sekolah, namun seluruh informasi historis kejadian siswa tetap tersimpan secara mandiri di database SIBAHAR.
              </div>

              <div className="grid grid-cols-2 gap-3 p-3.5 rounded-xl border border-slate-200 bg-slate-50/70">
                <div>
                  <span className="text-[11px] font-medium text-slate-500">Nama Siswa</span>
                  <p className="font-bold text-slate-900 mt-0.5">
                    {selectedDetachedIncident.studentName}
                  </p>
                </div>
                <div>
                  <span className="text-[11px] font-medium text-slate-500">Jenis Kelamin</span>
                  <p className="font-medium text-slate-800 mt-0.5">
                    {selectedDetachedIncident.gender}
                  </p>
                </div>
                <div>
                  <span className="text-[11px] font-medium text-slate-500">Jenjang</span>
                  <p className="font-mono font-bold text-slate-800 mt-0.5">
                    {selectedDetachedIncident.jenjang}
                  </p>
                </div>
                <div>
                  <span className="text-[11px] font-medium text-slate-500">Kelas</span>
                  <p className="font-medium text-slate-800 mt-0.5">
                    {selectedDetachedIncident.kelas || '-'}
                  </p>
                </div>
              </div>

              <div className="space-y-2.5 text-xs">
                <div className="grid grid-cols-2 gap-3">
                  <div>
                    <span className="text-[11px] font-medium text-slate-500">Tanggal Kejadian</span>
                    <p className="font-mono font-semibold text-slate-900 mt-0.5">
                      {formatDateOnly(selectedDetachedIncident.incidentDate)}
                    </p>
                  </div>
                  <div>
                    <span className="text-[11px] font-medium text-slate-500">Shift</span>
                    <p className="font-medium text-slate-800 mt-0.5">
                      {selectedDetachedIncident.shift || '-'}
                    </p>
                  </div>
                </div>

                <div>
                  <span className="text-[11px] font-medium text-slate-500">Kategori Kejadian</span>
                  <p className="font-semibold text-slate-900 mt-0.5">
                    {getStudentIncidentCategoryDisplay(
                      selectedDetachedIncident.incidentCategory,
                      selectedDetachedIncident.customCategory
                    )}
                  </p>
                </div>

                <div>
                  <span className="text-[11px] font-medium text-slate-500">
                    Deskripsi Kejadian
                    {selectedDetachedIncident.questionIndex
                      ? ` (Pertanyaan No. ${selectedDetachedIncident.questionIndex})`
                      : ''}
                  </span>
                  <p className="text-slate-800 mt-1 p-3 rounded-lg bg-slate-50 border border-slate-200 whitespace-pre-wrap leading-relaxed">
                    {selectedDetachedIncident.description || '-'}
                  </p>
                </div>

                <div>
                  <span className="text-[11px] font-medium text-slate-500">
                    Tindak Lanjut
                  </span>
                  <p className="text-slate-800 mt-1 p-3 rounded-lg bg-slate-50 border border-slate-200 whitespace-pre-wrap leading-relaxed">
                    {selectedDetachedIncident.followUp?.trim() || '-'}
                  </p>
                </div>

                <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 pt-1 border-t border-slate-100">
                  <div>
                    <span className="text-[11px] font-medium text-slate-500">Pelapor</span>
                    <p className="font-semibold text-slate-800 mt-0.5">
                      {selectedDetachedIncident.reporterName || '-'}
                    </p>
                  </div>
                  <div>
                    <span className="text-[11px] font-medium text-slate-500">Referensi Laporan Asal</span>
                    <p className="font-mono text-slate-700 mt-0.5">
                      {selectedDetachedIncident.reportNumberSnapshot ||
                        selectedDetachedIncident.reportId}
                    </p>
                    {selectedDetachedIncident.reportTitleSnapshot && (
                      <p className="text-[11px] text-slate-500 mt-0.5 line-clamp-1">
                        {selectedDetachedIncident.reportTitleSnapshot}
                      </p>
                    )}
                  </div>
                </div>
              </div>

              <div className="pt-2 flex justify-end">
                <button
                  type="button"
                  onClick={() => setSelectedDetachedIncident(null)}
                  className="px-4 py-2 rounded-lg bg-slate-900 hover:bg-slate-800 text-white text-xs font-semibold cursor-pointer"
                >
                  Tutup
                </button>
              </div>
            </div>
          </div>
        </div>
      )}
    </section>
  );
};
