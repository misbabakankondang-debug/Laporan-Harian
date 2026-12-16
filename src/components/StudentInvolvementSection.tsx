import React, { useMemo, useState } from 'react';
import { AlertCircle, Plus, Search, Trash2, UserCheck, Users } from 'lucide-react';
import {
  JenjangType,
  ReportStudentIncident,
  STUDENT_INCIDENT_CATEGORY_OPTIONS,
  StudentIncidentCategory,
  StudentRecord,
} from '../types/report';
import { EntryValidationErrors } from '../utils/formatters';

interface StudentInvolvementSectionProps {
  entryJenjang: JenjangType | '';
  entryId?: string;
  questionIndex?: number;
  legacyNotice?: string;
  involvedStudents: ReportStudentIncident[];
  students: StudentRecord[];
  errors?: EntryValidationErrors;
  onChange: (nextList: ReportStudentIncident[]) => void;
}

const createBlankInvolvedStudent = (
  jenjang: JenjangType,
  questionIndex?: number,
  entryId?: string
): ReportStudentIncident => ({
  id: `rs-${Date.now().toString(36)}-${Math.random().toString(36).substring(2, 7)}`,
  studentId: '',
  studentName: '',
  gender: 'Laki-laki',
  jenjang,
  kelas: '',
  incidentCategory: '',
  customCategory: '',
  description: '',
  followUp: '',
  isStudentActiveAtSelection: true,
  ...(questionIndex ? { questionIndex } : {}),
  ...(questionIndex && entryId ? { questionEntryId: `${entryId}::q${questionIndex}` } : {}),
});

export const StudentInvolvementSection: React.FC<StudentInvolvementSectionProps> = ({
  entryJenjang,
  entryId,
  questionIndex,
  legacyNotice,
  involvedStudents,
  students,
  errors,
  onChange,
}) => {
  const [studentSearchByRow, setStudentSearchByRow] = useState<Record<string, string>>({});

  // Hanya siswa berstatus Aktif & sesuai jenjang entri yang dapat dipilih baru
  const activeStudentsForJenjang = useMemo(() => {
    if (!entryJenjang) return [];
    return students
      .filter((s) => s.isActive && s.jenjang === entryJenjang)
      .sort((a, b) => {
        const kDiff = a.kelas.localeCompare(b.kelas, 'id-ID', { numeric: true });
        if (kDiff !== 0) return kDiff;
        return a.fullName.localeCompare(b.fullName, 'id-ID');
      });
  }, [students, entryJenjang]);

  const masterById = useMemo(() => {
    const map = new Map<string, StudentRecord>();
    students.forEach((s) => map.set(s.id, s));
    return map;
  }, [students]);

  const handleAddRow = () => {
    if (!entryJenjang) return;
    onChange([
      ...involvedStudents,
      createBlankInvolvedStudent(entryJenjang, questionIndex, entryId),
    ]);
  };

  const getRowKey = (st: ReportStudentIncident, idx: number) => st.id || `row-${idx}`;

  const handleRemoveRow = (idx: number, rowKey: string) => {
    onChange(involvedStudents.filter((_, itemIdx) => itemIdx !== idx));
    setStudentSearchByRow((prev) => {
      if (!(rowKey in prev)) return prev;
      const next = { ...prev };
      delete next[rowKey];
      return next;
    });
  };

  const handleSelectStudent = (idx: number, selectedStudentId: string) => {
    if (!selectedStudentId) {
      onChange(
        involvedStudents.map((item, itemIdx) =>
          itemIdx === idx
            ? {
                ...item,
                studentId: '',
                studentName: '',
                kelas: '',
                jenjang: entryJenjang || item.jenjang,
                isStudentActiveAtSelection: true,
              }
            : item
        )
      );
      return;
    }

    const picked = activeStudentsForJenjang.find((s) => s.id === selectedStudentId);
    if (!picked) return;

    onChange(
      involvedStudents.map((item, itemIdx) =>
        itemIdx === idx
          ? {
              ...item,
              studentId: picked.id,
              studentName: picked.fullName,
              gender: picked.gender,
              jenjang: picked.jenjang,
              kelas: picked.kelas,
              isStudentActiveAtSelection: picked.isActive,
            }
          : item
      )
    );
  };

  const handleRowFieldChange = (
    idx: number,
    patch: Partial<ReportStudentIncident>
  ) => {
    onChange(
      involvedStudents.map((item, itemIdx) =>
        itemIdx === idx ? { ...item, ...patch } : item
      )
    );
  };

  const isRequiredQuestion =
    questionIndex === 4 || questionIndex === 5 || questionIndex === 9;

  return (
    <div
      className={`bg-white rounded-xl border space-y-3 ${
        questionIndex ? 'border-amber-200/90 p-3' : 'border-slate-200 p-4'
      }`}
    >
      <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-2 pb-2.5 border-b border-slate-100">
        <div>
          <h4 className="text-xs sm:text-sm font-bold text-slate-900 flex items-center gap-2 flex-wrap">
            <Users className="w-4 h-4 text-indigo-600 shrink-0" />
            <span>
              Data Peserta Didik yang Terlibat {isRequiredQuestion ? '(Wajib)' : '(Opsional)'}
            </span>
            {questionIndex && (
              <span className="font-mono text-[10.5px] bg-amber-50 text-amber-900 border border-amber-200 px-1.5 py-0.5 rounded">
                Pertanyaan No. {questionIndex}
              </span>
            )}
            {!questionIndex && legacyNotice && (
              <span className="font-mono text-[10.5px] bg-slate-100 text-slate-700 border border-slate-300 px-1.5 py-0.5 rounded">
                Riwayat Tingkat Entri Lama
              </span>
            )}
            {involvedStudents.length > 0 && (
              <span className="font-mono text-[11px] bg-indigo-50 text-indigo-800 border border-indigo-200 px-2 py-0.5 rounded">
                {involvedStudents.length} Siswa
              </span>
            )}
          </h4>
          <p className="text-[11px] text-slate-500 mt-0.5">
            {isRequiredQuestion ? (
              <>
                Wajib memilih minimal satu siswa aktif jenjang{' '}
                <strong className="text-slate-700">{entryJenjang || 'terpilih'}</strong> apabila Pertanyaan No. {questionIndex} dijawab Ya.
              </>
            ) : questionIndex ? (
              <>
                Tambahkan apabila temuan pada Pertanyaan No. {questionIndex} melibatkan satu atau lebih siswa aktif jenjang{' '}
                <strong className="text-slate-700">{entryJenjang || 'terpilih'}</strong>. Kosongkan jika berkaitan dengan fasilitas atau kondisi lingkungan.
              </>
            ) : legacyNotice ? (
              <span>{legacyNotice}</span>
            ) : (
              <>
                Tambahkan apabila laporan ini melibatkan satu atau lebih siswa aktif pada jenjang{' '}
                <strong className="text-slate-700">{entryJenjang || 'terpilih'}</strong>. Kosongkan jika tidak ada siswa terlibat.
              </>
            )}
          </p>
        </div>

        <button
          type="button"
          onClick={handleAddRow}
          disabled={!entryJenjang}
          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg border border-indigo-300 bg-indigo-50 hover:bg-indigo-100 text-indigo-800 text-xs font-semibold transition cursor-pointer disabled:opacity-50 disabled:cursor-not-allowed self-start sm:self-center shrink-0"
          title={
            entryJenjang
              ? `Tambah siswa aktif jenjang ${entryJenjang}`
              : 'Pilih jenjang terlebih dahulu sebelum menambah siswa'
          }
        >
          <Plus className="w-3.5 h-3.5" />
          <span>Tambah Siswa</span>
        </button>
      </div>

      {!entryJenjang && (
        <div className="p-3 rounded-lg bg-slate-50 border border-slate-200 text-xs text-slate-600">
          Pilih jenjang terlebih dahulu di bagian atas formulir untuk menampilkan daftar siswa aktif yang sesuai.
        </div>
      )}

      {entryJenjang && activeStudentsForJenjang.length === 0 && involvedStudents.length === 0 && (
        <div className="p-3 rounded-lg bg-slate-50 border border-slate-200 text-xs text-slate-600">
          Belum ada siswa aktif terdaftar pada jenjang <strong>{entryJenjang}</strong>.{' '}
          {isRequiredQuestion
            ? `Wajib memilih minimal satu siswa untuk mengirim laporan saat Pertanyaan No. ${questionIndex} dijawab Ya.`
            : 'Anda tetap dapat mengirim laporan tanpa memilih siswa.'}
        </div>
      )}

      {errors?.involvedStudentsSummary && (
        <div className="p-2.5 rounded-lg bg-rose-50 border border-rose-200 text-xs text-rose-800 flex items-start gap-2">
          <AlertCircle className="w-4 h-4 text-rose-600 shrink-0 mt-0.5" />
          <span>{errors.involvedStudentsSummary}</span>
        </div>
      )}

      {involvedStudents.length > 0 && (
        <div className="space-y-3">
          {involvedStudents.map((st, idx) => {
            const rowKey = getRowKey(st, idx);
            const rowErr = errors?.involvedStudentErrors?.[idx];
            const searchKey = (studentSearchByRow[rowKey] || '').trim().toLowerCase();

            // Kecualikan siswa yang sudah dipilih pada baris lain di entri ini
            const usedIdsElsewhere = new Set(
              involvedStudents
                .filter((_, otherIdx) => otherIdx !== idx)
                .filter((other) => Boolean(other.studentId))
                .map((other) => other.studentId)
            );

            const selectableOptions = activeStudentsForJenjang.filter((cand) => {
              if (usedIdsElsewhere.has(cand.id)) return false;
              if (!searchKey) return true;
              const hay = `${cand.fullName} ${cand.kelas} ${cand.gender}`.toLowerCase();
              return hay.includes(searchKey);
            });

            const currentMaster = st.studentId ? masterById.get(st.studentId) : undefined;
            const isLegacyOrInactiveSelection = Boolean(
              st.studentId &&
                (!currentMaster || !currentMaster.isActive || currentMaster.jenjang !== entryJenjang)
            );

            const hasRowErr = Boolean(
              rowErr?.studentId ||
                rowErr?.incidentCategory ||
                rowErr?.customCategory ||
                rowErr?.description ||
                rowErr?.followUp
            );

            return (
              <div
                key={rowKey}
                className={`rounded-xl border p-3.5 space-y-3 ${
                  hasRowErr
                    ? 'border-rose-300 bg-rose-50/30'
                    : 'border-slate-200 bg-slate-50/60'
                }`}
              >
                <div className="flex items-center justify-between gap-2 pb-2 border-b border-slate-200/80">
                  <div className="flex items-center gap-2">
                    <UserCheck className="w-4 h-4 text-indigo-600 shrink-0" />
                    <span className="text-xs font-bold text-slate-900">
                      Siswa Terlibat #{idx + 1}
                    </span>
                    {st.studentId && st.studentName && (
                      <span className="text-[11px] text-slate-600">
                        · {st.gender} · {st.jenjang} · Kelas {st.kelas}
                        {isLegacyOrInactiveSelection ? ' (Snapshot Tersimpan)' : ''}
                      </span>
                    )}
                  </div>
                  <button
                    type="button"
                    onClick={() => handleRemoveRow(idx, rowKey)}
                    className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg border border-rose-200 bg-rose-50 hover:bg-rose-100 text-rose-700 text-[11px] font-semibold transition cursor-pointer"
                  >
                    <Trash2 className="w-3 h-3" />
                    <span>Hapus Siswa</span>
                  </button>
                </div>

                <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
                  {/* Picker Siswa */}
                  <div className="space-y-1.5">
                    <label className="block text-xs font-semibold text-slate-700">
                      Pilih Siswa ({entryJenjang}) <span className="text-rose-500">*</span>
                    </label>
                    <div className="relative">
                      <Search className="w-3.5 h-3.5 text-slate-400 absolute left-2.5 top-1/2 -translate-y-1/2" />
                      <input
                        type="text"
                        value={studentSearchByRow[rowKey] || ''}
                        onChange={(e) =>
                          setStudentSearchByRow((prev) => ({
                            ...prev,
                            [rowKey]: e.target.value,
                          }))
                        }
                        placeholder="Ketik untuk menyaring nama / kelas..."
                        className="w-full pl-8 pr-3 py-1.5 rounded-lg border border-slate-300 bg-white text-xs text-slate-800 focus:outline-hidden focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-500"
                      />
                    </div>
                    <select
                      value={st.studentId}
                      onChange={(e) => handleSelectStudent(idx, e.target.value)}
                      className={`w-full px-3 py-2 rounded-lg border text-xs bg-white focus:outline-hidden ${
                        rowErr?.studentId
                          ? 'border-rose-400 focus:ring-2 focus:ring-rose-500/20'
                          : 'border-slate-300 focus:border-indigo-500 focus:ring-2 focus:ring-indigo-500/20'
                      }`}
                    >
                      <option value="">
                        {activeStudentsForJenjang.length === 0
                          ? `-- Tidak ada siswa aktif di ${entryJenjang} --`
                          : `-- Pilih Siswa Aktif (${selectableOptions.length} tersedia) --`}
                      </option>
                      {isLegacyOrInactiveSelection && st.studentId && (
                        <option value={st.studentId}>
                          {st.studentName} — Kelas {st.kelas} (Tidak Aktif · Snapshot Terjaga)
                        </option>
                      )}
                      {selectableOptions.map((cand) => (
                        <option key={cand.id} value={cand.id}>
                          {cand.fullName} — Kelas {cand.kelas} ({cand.gender})
                        </option>
                      ))}
                    </select>
                    {rowErr?.studentId && (
                      <p className="text-xs text-rose-600 flex items-center gap-1">
                        <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                        <span>{rowErr.studentId}</span>
                      </p>
                    )}
                  </div>

                  {/* Kategori Kejadian Siswa */}
                  <div className="space-y-1.5">
                    <label className="block text-xs font-semibold text-slate-700">
                      Kategori Kejadian Siswa <span className="text-rose-500">*</span>
                    </label>
                    <select
                      value={st.incidentCategory}
                      onChange={(e) => {
                        const nextCat = e.target.value as StudentIncidentCategory | '';
                        handleRowFieldChange(idx, {
                          incidentCategory: nextCat,
                          customCategory: nextCat === 'Lainnya' ? st.customCategory || '' : '',
                        });
                      }}
                      className={`w-full px-3 py-2 rounded-lg border text-xs bg-white focus:outline-hidden ${
                        rowErr?.incidentCategory
                          ? 'border-rose-400 focus:ring-2 focus:ring-rose-500/20'
                          : 'border-slate-300 focus:border-indigo-500 focus:ring-2 focus:ring-indigo-500/20'
                      }`}
                    >
                      <option value="">-- Pilih Kategori Kejadian --</option>
                      {STUDENT_INCIDENT_CATEGORY_OPTIONS.map((opt) => (
                        <option key={opt} value={opt}>
                          {opt}
                        </option>
                      ))}
                    </select>
                    {rowErr?.incidentCategory && (
                      <p className="text-xs text-rose-600 flex items-center gap-1">
                        <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                        <span>{rowErr.incidentCategory}</span>
                      </p>
                    )}

                    {st.incidentCategory === 'Lainnya' && (
                      <div className="pt-1 space-y-1">
                        <label className="block text-[11px] font-semibold text-slate-700">
                          Sebutkan Kategori Kejadian <span className="text-rose-500">*</span>
                        </label>
                        <input
                          type="text"
                          value={st.customCategory || ''}
                          onChange={(e) =>
                            handleRowFieldChange(idx, { customCategory: e.target.value })
                          }
                          placeholder="Contoh: Prestasi, Izin Pulang, Konseling Khusus"
                          className={`w-full px-3 py-2 rounded-lg border text-xs bg-white focus:outline-hidden ${
                            rowErr?.customCategory
                              ? 'border-rose-400 focus:ring-2 focus:ring-rose-500/20'
                              : 'border-slate-300 focus:border-indigo-500 focus:ring-2 focus:ring-indigo-500/20'
                          }`}
                        />
                        {rowErr?.customCategory && (
                          <p className="text-xs text-rose-600 flex items-center gap-1">
                            <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                            <span>{rowErr.customCategory}</span>
                          </p>
                        )}
                      </div>
                    )}
                  </div>
                </div>

                {/* Keterangan Kejadian (Siswa) & Tindak Lanjut Independen per Siswa */}
                <div className="grid grid-cols-1 md:grid-cols-2 gap-3 items-start">
                  <div className="space-y-1">
                    <div className="flex items-center justify-between gap-2">
                      <label className="block text-xs font-semibold text-slate-700">
                        Keterangan Kejadian (Siswa) <span className="text-rose-500">*</span>
                      </label>
                      <span className="text-[11px] text-slate-400 font-mono tabular-nums shrink-0">
                        {(st.description || '').length} karakter
                      </span>
                    </div>
                    <textarea
                      rows={2}
                      value={st.description || ''}
                      onChange={(e) =>
                        handleRowFieldChange(idx, { description: e.target.value })
                      }
                      placeholder={`Jelaskan kronologi atau kondisi ${st.studentName || `siswa #${idx + 1}`}...`}
                      className={`w-full px-3 py-2 rounded-lg border text-xs bg-white focus:outline-hidden ${
                        rowErr?.description
                          ? 'border-rose-400 focus:ring-2 focus:ring-rose-500/20'
                          : 'border-slate-300 focus:border-indigo-500 focus:ring-2 focus:ring-indigo-500/20'
                      }`}
                    />
                    {rowErr?.description && (
                      <p className="text-xs text-rose-600 flex items-center gap-1">
                        <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                        <span>{rowErr.description}</span>
                      </p>
                    )}
                  </div>

                  <div className="space-y-1">
                    <div className="flex items-center justify-between gap-2">
                      <label className="block text-xs font-semibold text-slate-700">
                        Tindak Lanjut <span className="text-rose-500">*</span>
                      </label>
                      <span className="text-[11px] text-slate-400 font-mono tabular-nums shrink-0">
                        {(st.followUp || '').length} karakter
                      </span>
                    </div>
                    <textarea
                      rows={2}
                      value={st.followUp || ''}
                      onChange={(e) =>
                        handleRowFieldChange(idx, { followUp: e.target.value })
                      }
                      placeholder={`Catat tindak lanjut atau penanganan untuk ${st.studentName || `siswa #${idx + 1}`}...`}
                      className={`w-full px-3 py-2 rounded-lg border text-xs bg-white focus:outline-hidden ${
                        rowErr?.followUp
                          ? 'border-rose-400 focus:ring-2 focus:ring-rose-500/20'
                          : 'border-slate-300 focus:border-indigo-500 focus:ring-2 focus:ring-indigo-500/20'
                      }`}
                    />
                    {rowErr?.followUp && (
                      <p className="text-xs text-rose-600 flex items-center gap-1">
                        <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                        <span>{rowErr.followUp}</span>
                      </p>
                    )}
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
};
