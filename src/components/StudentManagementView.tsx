import React, { useMemo, useRef, useState } from 'react';
import {
  AlertCircle,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  Download,
  Edit3,
  FileSpreadsheet,
  Filter,
  GraduationCap,
  Loader2,
  Plus,
  Power,
  PowerOff,
  Search,
  ShieldAlert,
  Trash2,
  Upload,
  Users,
  X,
} from 'lucide-react';
import {
  JENJANG_OPTIONS,
  JenjangType,
  STUDENT_GENDER_OPTIONS,
  StudentGender,
  StudentRecord,
  UserProfile,
} from '../types/report';
import {
  findDuplicateStudent,
  normalizeTextWhitespace,
} from '../utils/formatters';
import {
  bulkImportStudentsToSupabase,
  createStudentInSupabase,
  deleteStudentInSupabase,
  getSupabaseClient,
  toggleStudentStatusInSupabase,
  updateStudentInSupabase,
} from '../lib/supabase';
import {
  downloadStudentExcelTemplate,
  parseAndValidateStudentExcel,
  StudentExcelImportParseResult,
} from '../utils/studentExcel';

interface StudentManagementViewProps {
  currentUser: UserProfile;
  students: StudentRecord[];
  onStudentsChanged: () => Promise<void> | void;
  tableMissing?: boolean;
  loadError?: string;
}

type StatusFilter = 'ALL' | 'active' | 'inactive';
type SortMode = 'name_asc' | 'name_desc' | 'jenjang_kelas' | 'newest';
type PreviewTab = 'all' | 'valid' | 'invalid';

const PAGE_SIZE = 15;

export const StudentManagementView: React.FC<StudentManagementViewProps> = ({
  currentUser,
  students,
  onStudentsChanged,
  tableMissing = false,
  loadError = '',
}) => {
  const isAdmin = currentUser.roleKey === 'admin';

  const [searchQuery, setSearchQuery] = useState('');
  const [jenjangFilter, setJenjangFilter] = useState<'ALL' | JenjangType>('ALL');
  const [kelasFilter, setKelasFilter] = useState<string>('ALL');
  const [statusFilter, setStatusFilter] = useState<StatusFilter>('ALL');
  const [sortMode, setSortMode] = useState<SortMode>('jenjang_kelas');
  const [currentPage, setCurrentPage] = useState(1);

  const [feedbackBanner, setFeedbackBanner] = useState<{
    type: 'success' | 'error' | 'info';
    text: string;
  } | null>(null);

  // Add / Edit Modal state
  const [isFormModalOpen, setIsFormModalOpen] = useState(false);
  const [editingStudent, setEditingStudent] = useState<StudentRecord | null>(null);
  const [formFullName, setFormFullName] = useState('');
  const [formGender, setFormGender] = useState<StudentGender | ''>('');
  const [formJenjang, setFormJenjang] = useState<JenjangType | ''>('');
  const [formKelas, setFormKelas] = useState('');
  const [formError, setFormError] = useState('');
  const [isSavingForm, setIsSavingForm] = useState(false);

  // Toggle active/inactive confirmation modal
  const [statusTarget, setStatusTarget] = useState<StudentRecord | null>(null);
  const [isTogglingStatus, setIsTogglingStatus] = useState(false);

  // Permanent delete confirmation modal (Admin only)
  const [deleteTarget, setDeleteTarget] = useState<StudentRecord | null>(null);
  const [isDeletingStudent, setIsDeletingStudent] = useState(false);
  const [deleteError, setDeleteError] = useState('');

  // Excel import modal state
  const fileInputRef = useRef<HTMLInputElement>(null);
  const [isDownloadingTemplate, setIsDownloadingTemplate] = useState(false);
  const [isParsingExcel, setIsParsingExcel] = useState(false);
  const [excelFileName, setExcelFileName] = useState('');
  const [excelParseResult, setExcelParseResult] =
    useState<StudentExcelImportParseResult | null>(null);
  const [previewTab, setPreviewTab] = useState<PreviewTab>('all');
  const [isImportingExcel, setIsImportingExcel] = useState(false);

  // Dynamic Kelas filter options based on master data (and selected Jenjang)
  const availableKelasOptions = useMemo(() => {
    const set = new Set<string>();
    students.forEach((s) => {
      if (jenjangFilter === 'ALL' || s.jenjang === jenjangFilter) {
        if (s.kelas) set.add(s.kelas);
      }
    });
    return Array.from(set).sort((a, b) => a.localeCompare(b, 'id-ID', { numeric: true }));
  }, [students, jenjangFilter]);

  const metrics = useMemo(() => {
    let active = 0;
    let inactive = 0;
    const byJenjang: Record<JenjangType, number> = { SRD: 0, SRMP: 0, SRMA: 0 };
    students.forEach((s) => {
      if (s.isActive) active += 1;
      else inactive += 1;
      if (s.jenjang in byJenjang) {
        byJenjang[s.jenjang] += 1;
      }
    });
    return { total: students.length, active, inactive, byJenjang };
  }, [students]);

  const filteredStudents = useMemo(() => {
    const q = normalizeTextWhitespace(searchQuery).toLowerCase();
    const list = students.filter((s) => {
      if (jenjangFilter !== 'ALL' && s.jenjang !== jenjangFilter) return false;
      if (kelasFilter !== 'ALL' && s.kelas !== kelasFilter) return false;
      if (statusFilter === 'active' && !s.isActive) return false;
      if (statusFilter === 'inactive' && s.isActive) return false;
      if (q) {
        const hay = `${s.fullName} ${s.kelas} ${s.jenjang} ${s.gender}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });

    const sorted = [...list];
    sorted.sort((a, b) => {
      if (sortMode === 'name_asc') {
        return a.fullName.localeCompare(b.fullName, 'id-ID');
      }
      if (sortMode === 'name_desc') {
        return b.fullName.localeCompare(a.fullName, 'id-ID');
      }
      if (sortMode === 'newest') {
        return new Date(b.createdAt || 0).getTime() - new Date(a.createdAt || 0).getTime();
      }
      // jenjang_kelas default
      const jOrder: Record<JenjangType, number> = { SRD: 1, SRMP: 2, SRMA: 3 };
      const jDiff = (jOrder[a.jenjang] || 9) - (jOrder[b.jenjang] || 9);
      if (jDiff !== 0) return jDiff;
      const kDiff = a.kelas.localeCompare(b.kelas, 'id-ID', { numeric: true });
      if (kDiff !== 0) return kDiff;
      return a.fullName.localeCompare(b.fullName, 'id-ID');
    });

    return sorted;
  }, [students, searchQuery, jenjangFilter, kelasFilter, statusFilter, sortMode]);

  const totalPages = Math.max(1, Math.ceil(filteredStudents.length / PAGE_SIZE));
  const safePage = Math.min(currentPage, totalPages);
  const paginatedStudents = useMemo(() => {
    const start = (safePage - 1) * PAGE_SIZE;
    return filteredStudents.slice(start, start + PAGE_SIZE);
  }, [filteredStudents, safePage]);

  if (!isAdmin) {
    return (
      <div className="max-w-3xl mx-auto my-8 bg-white border border-rose-200 rounded-xl p-6 text-center space-y-3">
        <div className="w-12 h-12 rounded-xl bg-rose-50 border border-rose-200 text-rose-700 flex items-center justify-center mx-auto">
          <ShieldAlert className="w-6 h-6" />
        </div>
        <h2 className="text-base font-bold text-slate-900">Akses Menu Data Siswa Dibatasi</h2>
        <p className="text-sm text-slate-600 max-w-md mx-auto">
          Pengelolaan master data siswa (tambah, ubah, nonaktifkan, dan impor Excel) hanya dapat diakses oleh akun Admin.
        </p>
      </div>
    );
  }

  const openAddModal = () => {
    setEditingStudent(null);
    setFormFullName('');
    setFormGender('');
    setFormJenjang('');
    setFormKelas('');
    setFormError('');
    setIsFormModalOpen(true);
  };

  const openEditModal = (student: StudentRecord) => {
    setEditingStudent(student);
    setFormFullName(student.fullName);
    setFormGender(student.gender);
    setFormJenjang(student.jenjang);
    setFormKelas(student.kelas);
    setFormError('');
    setIsFormModalOpen(true);
  };

  const handleSaveStudent = async (e: React.FormEvent) => {
    e.preventDefault();
    setFormError('');

    const cleanedName = normalizeTextWhitespace(formFullName);
    const cleanedKelas = normalizeTextWhitespace(formKelas);

    if (!cleanedName || cleanedName.length < 2) {
      setFormError('Nama lengkap siswa wajib diisi minimal 2 karakter.');
      return;
    }
    if (!formGender) {
      setFormError('Jenis kelamin wajib dipilih.');
      return;
    }
    if (!formJenjang) {
      setFormError('Jenjang wajib dipilih.');
      return;
    }
    if (!cleanedKelas) {
      setFormError('Kelas wajib diisi.');
      return;
    }

    const duplicate = findDuplicateStudent(
      {
        fullName: cleanedName,
        gender: formGender,
        jenjang: formJenjang,
        kelas: cleanedKelas,
      },
      students,
      editingStudent?.id
    );

    if (duplicate) {
      setFormError(
        `Siswa "${duplicate.fullName}" (${duplicate.jenjang} · Kelas ${duplicate.kelas}) sudah terdaftar (${duplicate.isActive ? 'Aktif' : 'Tidak Aktif'}).`
      );
      return;
    }

    const client = getSupabaseClient();
    if (!client) {
      setFormError('Koneksi Supabase belum aktif. Hubungkan ke Supabase untuk menyimpan data siswa.');
      return;
    }

    setIsSavingForm(true);
    try {
      const result = editingStudent
        ? await updateStudentInSupabase(
            client,
            editingStudent.id,
            {
              fullName: cleanedName,
              gender: formGender,
              jenjang: formJenjang,
              kelas: cleanedKelas,
              isActive: editingStudent.isActive,
            },
            currentUser.id
          )
        : await createStudentInSupabase(
            client,
            {
              fullName: cleanedName,
              gender: formGender,
              jenjang: formJenjang,
              kelas: cleanedKelas,
              isActive: true,
            },
            currentUser.id
          );

      if (!result.success) {
        setFormError(result.error || 'Gagal menyimpan data siswa.');
        return;
      }

      setIsFormModalOpen(false);
      await onStudentsChanged();
      setFeedbackBanner({
        type: 'success',
        text: editingStudent
          ? `Data siswa "${cleanedName}" berhasil diperbarui.`
          : `Siswa "${cleanedName}" berhasil ditambahkan ke master data.`,
      });
    } finally {
      setIsSavingForm(false);
    }
  };

  const handleConfirmToggleStatus = async () => {
    if (!statusTarget) return;
    const client = getSupabaseClient();
    if (!client) {
      setFeedbackBanner({
        type: 'error',
        text: 'Koneksi Supabase belum aktif.',
      });
      setStatusTarget(null);
      return;
    }

    const nextActive = !statusTarget.isActive;
    setIsTogglingStatus(true);
    try {
      const res = await toggleStudentStatusInSupabase(
        client,
        statusTarget.id,
        nextActive,
        currentUser.id
      );

      if (!res.success) {
        setFeedbackBanner({
          type: 'error',
          text: res.error || 'Gagal mengubah status aktif siswa.',
        });
      } else {
        await onStudentsChanged();
        setFeedbackBanner({
          type: 'success',
          text: nextActive
            ? `Siswa "${statusTarget.fullName}" diaktifkan kembali.`
            : `Siswa "${statusTarget.fullName}" dinonaktifkan. Riwayat laporan terdahulu tetap terjaga.`,
        });
      }
    } finally {
      setIsTogglingStatus(false);
      setStatusTarget(null);
    }
  };

  const handleConfirmPermanentDelete = async () => {
    if (!deleteTarget || isDeletingStudent) return;
    const client = getSupabaseClient();
    if (!client) {
      setDeleteError('Koneksi Supabase belum aktif. Hubungkan ke Supabase terlebih dahulu.');
      return;
    }

    setDeleteError('');
    setIsDeletingStudent(true);
    const targetSnapshot = deleteTarget;
    try {
      const res = await deleteStudentInSupabase(client, targetSnapshot.id);
      if (!res.success) {
        setDeleteError(res.error || 'Gagal menghapus permanen data siswa dari database.');
        return;
      }

      setDeleteTarget(null);
      await onStudentsChanged();
      setFeedbackBanner({
        type: 'success',
        text: `Siswa "${targetSnapshot.fullName}" beserta seluruh riwayat kejadiannya berhasil dihapus permanen dari Data Siswa dan Rekapitulasi.`,
      });
    } finally {
      setIsDeletingStudent(false);
    }
  };

  const handleDownloadTemplate = async () => {
    setIsDownloadingTemplate(true);
    try {
      await downloadStudentExcelTemplate();
      setFeedbackBanner({
        type: 'info',
        text: 'Template Excel Data Siswa berhasil diunduh. Isi kolom Nama Lengkap, Jenis Kelamin, Jenjang, dan Kelas lalu unggah kembali.',
      });
    } catch (err: any) {
      setFeedbackBanner({
        type: 'error',
        text: err?.message || 'Gagal membuat file template Excel.',
      });
    } finally {
      setIsDownloadingTemplate(false);
    }
  };

  const handleExcelFileSelected = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;

    if (!file.name.toLowerCase().endsWith('.xlsx')) {
      setFeedbackBanner({
        type: 'error',
        text: 'Format file harus .xlsx sesuai template resmi SIBAHAR.',
      });
      return;
    }

    setIsParsingExcel(true);
    setExcelFileName(file.name);
    setPreviewTab('all');
    try {
      const result = await parseAndValidateStudentExcel(file, students);
      setExcelParseResult(result);
    } finally {
      setIsParsingExcel(false);
    }
  };

  const handleConfirmExcelImport = async () => {
    if (!excelParseResult || excelParseResult.validRows.length === 0) return;

    const client = getSupabaseClient();
    if (!client) {
      setFeedbackBanner({
        type: 'error',
        text: 'Koneksi Supabase belum aktif. Hubungkan ke Supabase terlebih dahulu.',
      });
      return;
    }

    setIsImportingExcel(true);
    try {
      const payloadRows = excelParseResult.validRows
        .filter((r): r is typeof r & { gender: StudentGender; jenjang: JenjangType } =>
          Boolean(r.gender && r.jenjang)
        )
        .map((r) => ({
          fullName: r.fullName,
          gender: r.gender,
          jenjang: r.jenjang,
          kelas: r.kelas,
        }));

      const importRes = await bulkImportStudentsToSupabase(
        client,
        payloadRows,
        currentUser.id
      );

      await onStudentsChanged();
      setExcelParseResult(null);

      if (importRes.insertedStudents.length > 0 && importRes.failedRows.length === 0) {
        setFeedbackBanner({
          type: 'success',
          text: `${importRes.insertedStudents.length} data siswa berhasil diimpor dari file "${excelFileName}".`,
        });
      } else if (importRes.insertedStudents.length > 0 && importRes.failedRows.length > 0) {
        setFeedbackBanner({
          type: 'info',
          text: `${importRes.insertedStudents.length} siswa tersimpan, sedangkan ${importRes.failedRows.length} baris ditolak oleh database (kemungkinan duplikat).`,
        });
      } else {
        setFeedbackBanner({
          type: 'error',
          text: importRes.error || 'Tidak ada data siswa yang berhasil disimpan ke database.',
        });
      }
    } finally {
      setIsImportingExcel(false);
    }
  };

  const previewRows = useMemo(() => {
    if (!excelParseResult) return [];
    if (previewTab === 'valid') return excelParseResult.validRows;
    if (previewTab === 'invalid') return excelParseResult.invalidRows;
    return excelParseResult.allRows;
  }, [excelParseResult, previewTab]);

  return (
    <div className="max-w-7xl mx-auto space-y-5 animate-in fade-in duration-200">
      {/* Warning if SQL migration hasn't been executed */}
      {(tableMissing || loadError) && (
        <div className="bg-amber-50 border border-amber-200 rounded-xl p-4 flex items-start gap-3 text-sm text-amber-950">
          <AlertCircle className="w-5 h-5 text-amber-700 shrink-0 mt-0.5" />
          <div className="space-y-1">
            <p className="font-semibold">Status Database Data Siswa</p>
            <p className="text-xs text-amber-900 leading-relaxed">
              {loadError ||
                'Tabel public.students belum tersedia di Supabase. Jalankan file migrasi SQL supabase/migrations/20261203_students_and_report_students.sql di SQL Editor Supabase sebelum menambah atau mengimpor data siswa.'}
            </p>
          </div>
        </div>
      )}

      {/* Feedback Banner */}
      {feedbackBanner && (
        <div
          className={`rounded-xl border p-3.5 flex items-start justify-between gap-3 text-xs sm:text-sm ${
            feedbackBanner.type === 'success'
              ? 'bg-emerald-50 border-emerald-200 text-emerald-900'
              : feedbackBanner.type === 'error'
              ? 'bg-rose-50 border-rose-200 text-rose-900'
              : 'bg-slate-50 border-slate-200 text-slate-800'
          }`}
        >
          <div className="flex items-start gap-2.5">
            {feedbackBanner.type === 'success' ? (
              <CheckCircle2 className="w-4 h-4 text-emerald-700 shrink-0 mt-0.5" />
            ) : (
              <AlertCircle
                className={`w-4 h-4 shrink-0 mt-0.5 ${
                  feedbackBanner.type === 'error' ? 'text-rose-700' : 'text-slate-600'
                }`}
              />
            )}
            <span>{feedbackBanner.text}</span>
          </div>
          <button
            type="button"
            onClick={() => setFeedbackBanner(null)}
            className="p-0.5 rounded hover:bg-black/5 text-current cursor-pointer"
            aria-label="Tutup pemberitahuan"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
      )}

      {/* KPI Strip */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3.5">
        <div className="bg-white border border-slate-200 rounded-xl p-4">
          <div className="flex items-center justify-between text-xs font-medium text-slate-500">
            <span>Total Siswa Master</span>
            <Users className="w-4 h-4 text-slate-400" />
          </div>
          <p className="text-2xl font-bold text-slate-900 tabular-nums mt-1.5">{metrics.total}</p>
          <p className="text-[11px] text-slate-500 mt-0.5">Terdaftar di seluruh jenjang</p>
        </div>

        <div className="bg-white border border-slate-200 rounded-xl p-4">
          <div className="flex items-center justify-between text-xs font-medium text-slate-500">
            <span>Siswa Aktif</span>
            <CheckCircle2 className="w-4 h-4 text-emerald-600" />
          </div>
          <p className="text-2xl font-bold text-emerald-700 tabular-nums mt-1.5">{metrics.active}</p>
          <p className="text-[11px] text-slate-500 mt-0.5">Tersedia di formulir laporan</p>
        </div>

        <div className="bg-white border border-slate-200 rounded-xl p-4">
          <div className="flex items-center justify-between text-xs font-medium text-slate-500">
            <span>Siswa Tidak Aktif</span>
            <PowerOff className="w-4 h-4 text-slate-400" />
          </div>
          <p className="text-2xl font-bold text-slate-700 tabular-nums mt-1.5">{metrics.inactive}</p>
          <p className="text-[11px] text-slate-500 mt-0.5">Disembunyikan, snapshot tetap aman</p>
        </div>

        <div className="bg-white border border-slate-200 rounded-xl p-4">
          <div className="flex items-center justify-between text-xs font-medium text-slate-500">
            <span>Sebaran Jenjang</span>
            <GraduationCap className="w-4 h-4 text-indigo-500" />
          </div>
          <div className="flex items-baseline gap-3 mt-1.5 font-mono tabular-nums">
            <span className="text-sm font-bold text-slate-900">
              SRD <span className="text-indigo-700">{metrics.byJenjang.SRD}</span>
            </span>
            <span className="text-slate-300">/</span>
            <span className="text-sm font-bold text-slate-900">
              SRMP <span className="text-indigo-700">{metrics.byJenjang.SRMP}</span>
            </span>
            <span className="text-slate-300">/</span>
            <span className="text-sm font-bold text-slate-900">
              SRMA <span className="text-indigo-700">{metrics.byJenjang.SRMA}</span>
            </span>
          </div>
          <p className="text-[11px] text-slate-500 mt-1">Nonaktifkan atau hapus permanen oleh Admin</p>
        </div>
      </div>

      {/* Main Management Panel */}
      <div className="bg-white border border-slate-200 rounded-xl overflow-hidden">
        {/* Action Header */}
        <div className="p-4 sm:p-5 border-b border-slate-200 flex flex-col lg:flex-row lg:items-center lg:justify-between gap-3.5">
          <div>
            <h2 className="text-base font-bold text-slate-900 flex items-center gap-2">
              <GraduationCap className="w-5 h-5 text-emerald-700" />
              <span>Daftar Master Data Siswa</span>
            </h2>
            <p className="text-xs text-slate-500 mt-0.5">
              Siswa berstatus Tidak Aktif tidak muncul pada formulir laporan baru, namun riwayat laporan lama tetap utuh.
            </p>
          </div>

          <div className="flex flex-wrap items-center gap-2">
            <button
              type="button"
              onClick={handleDownloadTemplate}
              disabled={isDownloadingTemplate}
              className="inline-flex items-center gap-1.5 px-3 py-2 rounded-lg border border-slate-300 bg-white hover:bg-slate-50 text-slate-700 text-xs font-semibold transition cursor-pointer disabled:opacity-60"
            >
              {isDownloadingTemplate ? (
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
              ) : (
                <Download className="w-3.5 h-3.5 text-slate-600" />
              )}
              <span>Unduh Template Excel</span>
            </button>

            <input
              ref={fileInputRef}
              type="file"
              accept=".xlsx"
              onChange={handleExcelFileSelected}
              className="hidden"
            />
            <button
              type="button"
              onClick={() => fileInputRef.current?.click()}
              disabled={isParsingExcel || tableMissing}
              className="inline-flex items-center gap-1.5 px-3 py-2 rounded-lg border border-emerald-300 bg-emerald-50 hover:bg-emerald-100 text-emerald-800 text-xs font-semibold transition cursor-pointer disabled:opacity-60"
            >
              {isParsingExcel ? (
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
              ) : (
                <Upload className="w-3.5 h-3.5" />
              )}
              <span>Upload Excel (.xlsx)</span>
            </button>

            <button
              type="button"
              onClick={openAddModal}
              disabled={tableMissing}
              className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-lg bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-semibold transition cursor-pointer disabled:opacity-60"
            >
              <Plus className="w-3.5 h-3.5" />
              <span>Tambah Siswa</span>
            </button>
          </div>
        </div>

        {/* Search, Filter & Sort Controls */}
        <div className="p-4 bg-slate-50/70 border-b border-slate-200 grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-12 gap-2.5">
          <div className="lg:col-span-4 relative">
            <Search className="w-4 h-4 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2" />
            <input
              type="text"
              value={searchQuery}
              onChange={(e) => {
                setSearchQuery(e.target.value);
                setCurrentPage(1);
              }}
              placeholder="Cari nama lengkap atau kelas siswa..."
              className="w-full pl-9 pr-3 py-2 rounded-lg border border-slate-300 bg-white text-xs sm:text-sm text-slate-800 focus:outline-hidden focus:ring-2 focus:ring-emerald-500"
            />
          </div>

          <div className="lg:col-span-2">
            <select
              value={jenjangFilter}
              onChange={(e) => {
                setJenjangFilter(e.target.value as 'ALL' | JenjangType);
                setKelasFilter('ALL');
                setCurrentPage(1);
              }}
              className="w-full px-3 py-2 rounded-lg border border-slate-300 bg-white text-xs sm:text-sm text-slate-800 focus:outline-hidden focus:ring-2 focus:ring-emerald-500"
              aria-label="Filter Jenjang"
            >
              <option value="ALL">Semua Jenjang</option>
              {JENJANG_OPTIONS.map((j) => (
                <option key={j} value={j}>
                  {j}
                </option>
              ))}
            </select>
          </div>

          <div className="lg:col-span-2">
            <select
              value={kelasFilter}
              onChange={(e) => {
                setKelasFilter(e.target.value);
                setCurrentPage(1);
              }}
              className="w-full px-3 py-2 rounded-lg border border-slate-300 bg-white text-xs sm:text-sm text-slate-800 focus:outline-hidden focus:ring-2 focus:ring-emerald-500"
              aria-label="Filter Kelas"
            >
              <option value="ALL">Semua Kelas</option>
              {availableKelasOptions.map((kls) => (
                <option key={kls} value={kls}>
                  Kelas {kls}
                </option>
              ))}
            </select>
          </div>

          <div className="lg:col-span-2">
            <select
              value={statusFilter}
              onChange={(e) => {
                setStatusFilter(e.target.value as StatusFilter);
                setCurrentPage(1);
              }}
              className="w-full px-3 py-2 rounded-lg border border-slate-300 bg-white text-xs sm:text-sm text-slate-800 focus:outline-hidden focus:ring-2 focus:ring-emerald-500"
              aria-label="Filter Status"
            >
              <option value="ALL">Semua Status</option>
              <option value="active">Aktif</option>
              <option value="inactive">Tidak Aktif</option>
            </select>
          </div>

          <div className="lg:col-span-2">
            <select
              value={sortMode}
              onChange={(e) => setSortMode(e.target.value as SortMode)}
              className="w-full px-3 py-2 rounded-lg border border-slate-300 bg-white text-xs sm:text-sm text-slate-800 focus:outline-hidden focus:ring-2 focus:ring-emerald-500"
              aria-label="Urutkan Siswa"
            >
              <option value="jenjang_kelas">Urut: Jenjang & Kelas</option>
              <option value="name_asc">Urut: Nama A–Z</option>
              <option value="name_desc">Urut: Nama Z–A</option>
              <option value="newest">Urut: Terbaru Ditambahkan</option>
            </select>
          </div>
        </div>

        {/* Data Table */}
        <div className="overflow-x-auto">
          <table className="w-full text-left border-collapse">
            <thead>
              <tr className="border-b border-slate-200 bg-slate-50 text-[11px] font-semibold uppercase tracking-wider text-slate-500">
                <th className="py-3 px-4 w-12 text-center">No</th>
                <th className="py-3 px-4">Nama Lengkap</th>
                <th className="py-3 px-4">Jenis Kelamin</th>
                <th className="py-3 px-4">Jenjang</th>
                <th className="py-3 px-4">Kelas</th>
                <th className="py-3 px-4">Status</th>
                <th className="py-3 px-4 text-right">Aksi</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 text-xs sm:text-sm">
              {paginatedStudents.length === 0 ? (
                <tr>
                  <td colSpan={7} className="py-10 px-4 text-center text-slate-500">
                    <div className="flex flex-col items-center gap-2">
                      <Filter className="w-6 h-6 text-slate-300" />
                      <p className="font-medium text-slate-700">
                        {students.length === 0
                          ? 'Belum ada data siswa terdaftar.'
                          : 'Tidak ada siswa yang sesuai dengan filter pencarian.'}
                      </p>
                      <p className="text-xs text-slate-500">
                        {students.length === 0
                          ? 'Gunakan tombol Tambah Siswa atau Upload Excel untuk mengisi master data siswa.'
                          : 'Coba ubah kata kunci pencarian atau reset filter jenjang, kelas, dan status.'}
                      </p>
                    </div>
                  </td>
                </tr>
              ) : (
                paginatedStudents.map((student, idx) => {
                  const rowNum = (safePage - 1) * PAGE_SIZE + idx + 1;
                  return (
                    <tr
                      key={student.id}
                      className={`hover:bg-slate-50/80 transition ${
                        !student.isActive ? 'bg-slate-50/40 text-slate-500' : 'text-slate-800'
                      }`}
                    >
                      <td className="py-3 px-4 text-center font-mono text-xs text-slate-400 tabular-nums">
                        {rowNum}
                      </td>
                      <td className="py-3 px-4 font-semibold text-slate-900">
                        {student.fullName}
                      </td>
                      <td className="py-3 px-4 text-slate-600">{student.gender}</td>
                      <td className="py-3 px-4 font-mono text-xs font-semibold text-slate-700">
                        {student.jenjang}
                      </td>
                      <td className="py-3 px-4 font-medium text-slate-700">{student.kelas}</td>
                      <td className="py-3 px-4">
                        <span
                          className={`inline-flex items-center px-2 py-0.5 rounded-md text-[11px] font-semibold border ${
                            student.isActive
                              ? 'bg-emerald-50 text-emerald-800 border-emerald-200'
                              : 'bg-slate-100 text-slate-600 border-slate-200'
                          }`}
                        >
                          {student.isActive ? 'Aktif' : 'Tidak Aktif'}
                        </span>
                      </td>
                      <td className="py-3 px-4">
                        <div className="flex items-center justify-end gap-1.5">
                          <button
                            type="button"
                            onClick={() => openEditModal(student)}
                            className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg border border-slate-200 bg-white hover:bg-slate-50 text-slate-700 text-xs font-medium transition cursor-pointer"
                            title="Edit data siswa"
                          >
                            <Edit3 className="w-3.5 h-3.5" />
                            <span>Edit</span>
                          </button>
                          <button
                            type="button"
                            onClick={() => setStatusTarget(student)}
                            className={`inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg border text-xs font-medium transition cursor-pointer ${
                              student.isActive
                                ? 'border-amber-200 bg-amber-50 hover:bg-amber-100 text-amber-800'
                                : 'border-emerald-200 bg-emerald-50 hover:bg-emerald-100 text-emerald-800'
                            }`}
                            title={
                              student.isActive
                                ? 'Nonaktifkan siswa (riwayat laporan tetap tersimpan)'
                                : 'Aktifkan kembali siswa'
                            }
                          >
                            {student.isActive ? (
                              <>
                                <PowerOff className="w-3.5 h-3.5" />
                                <span>Nonaktifkan</span>
                              </>
                            ) : (
                              <>
                                <Power className="w-3.5 h-3.5" />
                                <span>Aktifkan</span>
                              </>
                            )}
                          </button>
                          <button
                            type="button"
                            onClick={() => {
                              setDeleteError('');
                              setDeleteTarget(student);
                            }}
                            className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg border border-rose-200 bg-rose-50 hover:bg-rose-100 text-rose-700 text-xs font-medium transition cursor-pointer"
                            title="Hapus permanen siswa beserta seluruh riwayat kejadiannya"
                          >
                            <Trash2 className="w-3.5 h-3.5" />
                            <span>Hapus Permanen</span>
                          </button>
                        </div>
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>

        {/* Pagination Footer */}
        <div className="px-4 py-3 border-t border-slate-200 bg-slate-50/50 flex flex-col sm:flex-row sm:items-center sm:justify-between gap-2 text-xs text-slate-600">
          <span className="tabular-nums">
            {filteredStudents.length === 0
              ? 'Menampilkan 0 siswa'
              : `Menampilkan ${(safePage - 1) * PAGE_SIZE + 1}–${Math.min(
                  safePage * PAGE_SIZE,
                  filteredStudents.length
                )} dari ${filteredStudents.length} siswa`}
          </span>

          {totalPages > 1 && (
            <div className="flex items-center gap-1.5">
              <button
                type="button"
                onClick={() => setCurrentPage((p) => Math.max(1, p - 1))}
                disabled={safePage <= 1}
                className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg border border-slate-200 bg-white hover:bg-slate-50 disabled:opacity-40 cursor-pointer"
              >
                <ChevronLeft className="w-3.5 h-3.5" />
                <span>Sebelumnya</span>
              </button>
              <span className="px-2 font-mono tabular-nums text-slate-700">
                {safePage} / {totalPages}
              </span>
              <button
                type="button"
                onClick={() => setCurrentPage((p) => Math.min(totalPages, p + 1))}
                disabled={safePage >= totalPages}
                className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg border border-slate-200 bg-white hover:bg-slate-50 disabled:opacity-40 cursor-pointer"
              >
                <span>Berikutnya</span>
                <ChevronRight className="w-3.5 h-3.5" />
              </button>
            </div>
          )}
        </div>
      </div>

      {/* Modal Add / Edit Siswa */}
      {isFormModalOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-slate-900/50 backdrop-blur-xs">
          <div className="w-full max-w-md bg-white rounded-xl border border-slate-200 shadow-xl overflow-hidden">
            <div className="px-5 py-4 border-b border-slate-200 flex items-center justify-between">
              <h3 className="text-sm font-bold text-slate-900">
                {editingStudent ? 'Edit Data Master Siswa' : 'Tambah Siswa Baru'}
              </h3>
              <button
                type="button"
                onClick={() => !isSavingForm && setIsFormModalOpen(false)}
                className="p-1 rounded-lg hover:bg-slate-100 text-slate-500 cursor-pointer"
                aria-label="Tutup modal"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            <form onSubmit={handleSaveStudent} className="p-5 space-y-4">
              {formError && (
                <div className="p-3 rounded-lg bg-rose-50 border border-rose-200 text-xs text-rose-800 flex items-start gap-2">
                  <AlertCircle className="w-4 h-4 shrink-0 mt-0.5 text-rose-600" />
                  <span>{formError}</span>
                </div>
              )}

              <div>
                <label className="block text-xs font-semibold text-slate-700 mb-1.5">
                  Nama Lengkap <span className="text-rose-600">*</span>
                </label>
                <input
                  type="text"
                  value={formFullName}
                  onChange={(e) => setFormFullName(e.target.value)}
                  placeholder="Contoh: Ahmad Fauzan"
                  className="w-full px-3 py-2 rounded-lg border border-slate-300 text-sm text-slate-900 focus:outline-hidden focus:ring-2 focus:ring-emerald-500"
                  required
                />
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div>
                  <label className="block text-xs font-semibold text-slate-700 mb-1.5">
                    Jenis Kelamin <span className="text-rose-600">*</span>
                  </label>
                  <select
                    value={formGender}
                    onChange={(e) => setFormGender(e.target.value as StudentGender | '')}
                    className="w-full px-3 py-2 rounded-lg border border-slate-300 text-sm text-slate-900 bg-white focus:outline-hidden focus:ring-2 focus:ring-emerald-500"
                    required
                  >
                    <option value="">-- Pilih --</option>
                    {STUDENT_GENDER_OPTIONS.map((g) => (
                      <option key={g} value={g}>
                        {g}
                      </option>
                    ))}
                  </select>
                </div>

                <div>
                  <label className="block text-xs font-semibold text-slate-700 mb-1.5">
                    Jenjang <span className="text-rose-600">*</span>
                  </label>
                  <select
                    value={formJenjang}
                    onChange={(e) => setFormJenjang(e.target.value as JenjangType | '')}
                    className="w-full px-3 py-2 rounded-lg border border-slate-300 text-sm text-slate-900 bg-white focus:outline-hidden focus:ring-2 focus:ring-emerald-500"
                    required
                  >
                    <option value="">-- Pilih --</option>
                    {JENJANG_OPTIONS.map((j) => (
                      <option key={j} value={j}>
                        {j}
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div>
                <label className="block text-xs font-semibold text-slate-700 mb-1.5">
                  Kelas <span className="text-rose-600">*</span>
                </label>
                <input
                  type="text"
                  value={formKelas}
                  onChange={(e) => setFormKelas(e.target.value)}
                  placeholder="Contoh: 1A, 4B, 7A, X-1, XII IPS 2"
                  className="w-full px-3 py-2 rounded-lg border border-slate-300 text-sm text-slate-900 focus:outline-hidden focus:ring-2 focus:ring-emerald-500"
                  required
                />
                <p className="text-[11px] text-slate-500 mt-1">
                  Format kelas fleksibel sesuai rombel yang berlaku (tidak dikunci hardcode).
                </p>
              </div>

              {editingStudent && (
                <p className="text-[11px] text-slate-500 bg-slate-50 border border-slate-200 rounded-lg p-2.5">
                  Perubahan nama/kelas pada master data hanya berlaku untuk laporan mendatang dan tidak mengubah snapshot laporan yang sudah tercatat sebelumnya.
                </p>
              )}

              <div className="pt-2 flex items-center justify-end gap-2">
                <button
                  type="button"
                  onClick={() => setIsFormModalOpen(false)}
                  disabled={isSavingForm}
                  className="px-3.5 py-2 rounded-lg border border-slate-300 text-xs font-semibold text-slate-700 hover:bg-slate-50 cursor-pointer"
                >
                  Batal
                </button>
                <button
                  type="submit"
                  disabled={isSavingForm}
                  className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-semibold transition cursor-pointer disabled:opacity-60"
                >
                  {isSavingForm && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                  <span>{editingStudent ? 'Simpan Perubahan' : 'Simpan Siswa'}</span>
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Modal Confirm Nonaktifkan / Aktifkan */}
      {statusTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-slate-900/50 backdrop-blur-xs">
          <div className="w-full max-w-md bg-white rounded-xl border border-slate-200 shadow-xl overflow-hidden">
            <div className="px-5 py-4 border-b border-slate-200">
              <h3 className="text-sm font-bold text-slate-900">
                {statusTarget.isActive ? 'Nonaktifkan Siswa?' : 'Aktifkan Kembali Siswa?'}
              </h3>
            </div>
            <div className="p-5 space-y-3 text-xs sm:text-sm text-slate-700">
              <p>
                Anda akan mengubah status{' '}
                <strong className="text-slate-900">{statusTarget.fullName}</strong> ({statusTarget.jenjang} · Kelas{' '}
                {statusTarget.kelas}) menjadi{' '}
                <strong>{statusTarget.isActive ? 'Tidak Aktif' : 'Aktif'}</strong>.
              </p>
              <p className="text-xs text-slate-500 bg-slate-50 border border-slate-200 rounded-lg p-3">
                {statusTarget.isActive
                  ? 'Siswa yang dinonaktifkan tidak akan muncul pada pilihan siswa di formulir laporan baru, tetapi seluruh riwayat kejadian pada laporan terdahulu tetap tersimpan aman.'
                  : 'Siswa akan kembali tersedia dalam pilihan dropdown siswa aktif pada formulir Laporan A dan B.'}
              </p>
              <div className="pt-2 flex items-center justify-end gap-2">
                <button
                  type="button"
                  onClick={() => setStatusTarget(null)}
                  disabled={isTogglingStatus}
                  className="px-3.5 py-2 rounded-lg border border-slate-300 text-xs font-semibold text-slate-700 hover:bg-slate-50 cursor-pointer"
                >
                  Batal
                </button>
                <button
                  type="button"
                  onClick={handleConfirmToggleStatus}
                  disabled={isTogglingStatus}
                  className={`inline-flex items-center gap-1.5 px-4 py-2 rounded-lg text-white text-xs font-semibold cursor-pointer disabled:opacity-60 ${
                    statusTarget.isActive
                      ? 'bg-amber-600 hover:bg-amber-700'
                      : 'bg-emerald-600 hover:bg-emerald-700'
                  }`}
                >
                  {isTogglingStatus && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                  <span>{statusTarget.isActive ? 'Ya, Nonaktifkan' : 'Ya, Aktifkan'}</span>
                </button>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Modal Confirm Hapus Permanen Siswa */}
      {deleteTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-slate-900/60 backdrop-blur-xs">
          <div className="w-full max-w-md bg-white rounded-xl border border-rose-200 shadow-2xl overflow-hidden">
            <div className="px-5 py-4 border-b border-rose-100 bg-rose-50/70 flex items-center justify-between">
              <div className="flex items-center gap-2 text-rose-800">
                <Trash2 className="w-4 h-4 shrink-0" />
                <h3 className="text-sm font-bold">Hapus Permanen Data Siswa?</h3>
              </div>
              <button
                type="button"
                disabled={isDeletingStudent}
                onClick={() => {
                  setDeleteTarget(null);
                  setDeleteError('');
                }}
                className="p-1 rounded-lg hover:bg-rose-100 text-rose-700 cursor-pointer disabled:opacity-50"
                aria-label="Tutup konfirmasi hapus permanen"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            <div className="p-5 space-y-3.5 text-xs sm:text-sm text-slate-700">
              <p>
                Anda akan menghapus permanen data siswa{' '}
                <strong className="text-slate-900">{deleteTarget.fullName}</strong> (
                {deleteTarget.jenjang} · Kelas {deleteTarget.kelas} · {deleteTarget.gender}).
              </p>

              <div className="p-3 rounded-lg bg-rose-50 border border-rose-200 text-xs text-rose-900 space-y-1.5 leading-relaxed">
                <p className="font-bold">Peringatan Penting (Tidak Dapat Dibatalkan):</p>
                <p>
                  Menghapus permanen siswa ini akan <strong>otomatis menghapus seluruh riwayat kejadian siswa</strong> atas nama siswa tersebut dari database dan tidak lagi tampil di Data Siswa maupun Rekapitulasi Kejadian Siswa.
                </p>
                <p className="text-rose-800">
                  Jika siswa sudah lulus/pindah dan Anda tetap ingin menyimpan riwayat kejadiannya, pilih <strong>Batal</strong> lalu gunakan tombol <strong>Nonaktifkan</strong>.
                </p>
              </div>

              {deleteError && (
                <div className="p-3 rounded-lg bg-rose-50 border border-rose-300 text-xs text-rose-800 flex items-start gap-2">
                  <AlertCircle className="w-4 h-4 shrink-0 mt-0.5 text-rose-600" />
                  <span>{deleteError}</span>
                </div>
              )}

              <div className="pt-2 flex items-center justify-end gap-2">
                <button
                  type="button"
                  onClick={() => {
                    setDeleteTarget(null);
                    setDeleteError('');
                  }}
                  disabled={isDeletingStudent}
                  className="px-3.5 py-2 rounded-lg border border-slate-300 text-xs font-semibold text-slate-700 hover:bg-slate-50 cursor-pointer disabled:opacity-50"
                >
                  Batal
                </button>
                <button
                  type="button"
                  onClick={handleConfirmPermanentDelete}
                  disabled={isDeletingStudent}
                  className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg bg-rose-600 hover:bg-rose-700 text-white text-xs font-semibold cursor-pointer disabled:opacity-60"
                >
                  {isDeletingStudent && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                  <span>{isDeletingStudent ? 'Menghapus...' : 'Ya, Hapus Permanen'}</span>
                </button>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Modal Preview Import Excel */}
      {excelParseResult && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-slate-900/50 backdrop-blur-xs">
          <div className="w-full max-w-4xl max-h-[90vh] bg-white rounded-xl border border-slate-200 shadow-2xl flex flex-col overflow-hidden">
            <div className="px-5 py-4 border-b border-slate-200 flex items-center justify-between">
              <div className="flex items-center gap-2.5">
                <FileSpreadsheet className="w-5 h-5 text-emerald-700" />
                <div>
                  <h3 className="text-sm font-bold text-slate-900">
                    Pratinjau Impor Data Siswa Excel
                  </h3>
                  <p className="text-[11px] text-slate-500">
                    File: <span className="font-medium text-slate-700">{excelFileName}</span>
                  </p>
                </div>
              </div>
              <button
                type="button"
                onClick={() => !isImportingExcel && setExcelParseResult(null)}
                className="p-1 rounded-lg hover:bg-slate-100 text-slate-500 cursor-pointer"
                aria-label="Tutup pratinjau"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            <div className="p-5 overflow-y-auto space-y-4 flex-1">
              {excelParseResult.headerError ? (
                <div className="p-4 rounded-xl bg-rose-50 border border-rose-200 text-xs sm:text-sm text-rose-900 flex items-start gap-3">
                  <AlertCircle className="w-5 h-5 text-rose-700 shrink-0 mt-0.5" />
                  <div>
                    <p className="font-semibold">Format Header / File Tidak Sesuai</p>
                    <p className="mt-1">{excelParseResult.headerError}</p>
                  </div>
                </div>
              ) : (
                <>
                  {/* Summary Cards */}
                  <div className="grid grid-cols-3 gap-3">
                    <div className="p-3 rounded-lg border border-slate-200 bg-slate-50">
                      <span className="text-[11px] font-medium text-slate-500">Total Baris Dibaca</span>
                      <p className="text-lg font-bold text-slate-900 tabular-nums mt-0.5">
                        {excelParseResult.totalRowsRead}
                      </p>
                    </div>
                    <div className="p-3 rounded-lg border border-emerald-200 bg-emerald-50">
                      <span className="text-[11px] font-medium text-emerald-800">Valid & Siap Disimpan</span>
                      <p className="text-lg font-bold text-emerald-800 tabular-nums mt-0.5">
                        {excelParseResult.validRows.length}
                      </p>
                    </div>
                    <div className="p-3 rounded-lg border border-rose-200 bg-rose-50">
                      <span className="text-[11px] font-medium text-rose-800">Bermasalah / Duplikat</span>
                      <p className="text-lg font-bold text-rose-800 tabular-nums mt-0.5">
                        {excelParseResult.invalidRows.length}
                      </p>
                    </div>
                  </div>

                  {/* Filter tabs */}
                  <div className="flex items-center gap-2 border-b border-slate-200 pb-2.5 text-xs">
                    {(
                      [
                        { id: 'all', label: `Semua Baris (${excelParseResult.allRows.length})` },
                        { id: 'valid', label: `Valid (${excelParseResult.validRows.length})` },
                        { id: 'invalid', label: `Bermasalah (${excelParseResult.invalidRows.length})` },
                      ] as const
                    ).map((tab) => (
                      <button
                        key={tab.id}
                        type="button"
                        onClick={() => setPreviewTab(tab.id)}
                        className={`px-3 py-1.5 rounded-lg font-semibold transition cursor-pointer ${
                          previewTab === tab.id
                            ? 'bg-slate-900 text-white'
                            : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
                        }`}
                      >
                        {tab.label}
                      </button>
                    ))}
                  </div>

                  {/* Preview table */}
                  <div className="border border-slate-200 rounded-xl overflow-x-auto max-h-80">
                    <table className="w-full text-left border-collapse text-xs">
                      <thead className="bg-slate-50 border-b border-slate-200 text-slate-500 uppercase text-[10.5px] font-semibold sticky top-0">
                        <tr>
                          <th className="py-2.5 px-3">Baris</th>
                          <th className="py-2.5 px-3">Nama Lengkap</th>
                          <th className="py-2.5 px-3">Jenis Kelamin</th>
                          <th className="py-2.5 px-3">Jenjang</th>
                          <th className="py-2.5 px-3">Kelas</th>
                          <th className="py-2.5 px-3">Status</th>
                          <th className="py-2.5 px-3">Keterangan Validasi</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-slate-100">
                        {previewRows.length === 0 ? (
                          <tr>
                            <td colSpan={7} className="py-6 text-center text-slate-500">
                              Tidak ada baris pada kategori ini.
                            </td>
                          </tr>
                        ) : (
                          previewRows.map((row) => (
                            <tr
                              key={row.rowNumber}
                              className={row.valid ? 'bg-white' : 'bg-rose-50/40'}
                            >
                              <td className="py-2 px-3 font-mono tabular-nums text-slate-500">
                                #{row.rowNumber}
                              </td>
                              <td className="py-2 px-3 font-medium text-slate-900">
                                {row.rawNamaLengkap || <span className="text-rose-500 italic">(kosong)</span>}
                              </td>
                              <td className="py-2 px-3 text-slate-700">
                                {row.rawJenisKelamin || <span className="text-rose-500 italic">(kosong)</span>}
                              </td>
                              <td className="py-2 px-3 font-mono text-slate-700">
                                {row.rawJenjang || <span className="text-rose-500 italic">(kosong)</span>}
                              </td>
                              <td className="py-2 px-3 text-slate-700">
                                {row.rawKelas || <span className="text-rose-500 italic">(kosong)</span>}
                              </td>
                              <td className="py-2 px-3">
                                <span
                                  className={`inline-flex px-2 py-0.5 rounded border text-[10.5px] font-semibold ${
                                    row.valid
                                      ? 'bg-emerald-50 text-emerald-800 border-emerald-200'
                                      : 'bg-rose-50 text-rose-800 border-rose-200'
                                  }`}
                                >
                                  {row.valid ? 'Valid' : 'Ditolak'}
                                </span>
                              </td>
                              <td className="py-2 px-3 text-slate-600">
                                {row.valid ? 'Siap diimpor sebagai siswa aktif' : row.reasons.join('; ')}
                              </td>
                            </tr>
                          ))
                        )}
                      </tbody>
                    </table>
                  </div>
                </>
              )}
            </div>

            <div className="px-5 py-3.5 border-t border-slate-200 bg-slate-50 flex flex-col sm:flex-row sm:items-center sm:justify-between gap-2.5">
              <p className="text-[11px] text-slate-600">
                Hanya baris berstatus <strong>Valid</strong> yang akan disimpan ke database. Baris bermasalah/duplikat otomatis dilewati.
              </p>
              <div className="flex items-center justify-end gap-2">
                <button
                  type="button"
                  onClick={() => setExcelParseResult(null)}
                  disabled={isImportingExcel}
                  className="px-3.5 py-2 rounded-lg border border-slate-300 bg-white text-xs font-semibold text-slate-700 hover:bg-slate-50 cursor-pointer"
                >
                  Batal
                </button>
                {!excelParseResult.headerError && (
                  <button
                    type="button"
                    onClick={handleConfirmExcelImport}
                    disabled={isImportingExcel || excelParseResult.validRows.length === 0}
                    className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-semibold transition cursor-pointer disabled:opacity-50"
                  >
                    {isImportingExcel && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                    <span>Konfirmasi & Simpan {excelParseResult.validRows.length} Siswa Valid</span>
                  </button>
                )}
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
