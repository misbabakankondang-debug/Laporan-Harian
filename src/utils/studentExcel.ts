import writeXlsxFile, { SheetData } from 'write-excel-file/universal';
import { readSheet, CellValue, SheetData as ReadSheetData } from 'read-excel-file/universal';
import { JenjangType, StudentGender, StudentRecord } from '../types/report';
import {
  findDuplicateStudent,
  normalizeJenjangType,
  normalizeStudentGender,
  normalizeStudentIdentityKey,
  normalizeTextWhitespace,
} from './formatters';

export const STUDENT_TEMPLATE_HEADERS = [
  'Nama Lengkap',
  'Jenis Kelamin',
  'Jenjang',
  'Kelas',
] as const;

export const STUDENT_EXCEL_TEMPLATE_FILENAME = 'Template_Data_Siswa_SIBAHAR.xlsx';

export interface ParsedStudentExcelRow {
  rowNumber: number;
  rawNamaLengkap: string;
  rawJenisKelamin: string;
  rawJenjang: string;
  rawKelas: string;
  fullName: string;
  gender: StudentGender | '';
  jenjang: JenjangType | '';
  kelas: string;
  valid: boolean;
  reasons: string[];
  isDuplicateInFile?: boolean;
  isDuplicateInDatabase?: boolean;
}

export interface StudentExcelImportParseResult {
  totalRowsRead: number;
  validRows: ParsedStudentExcelRow[];
  invalidRows: ParsedStudentExcelRow[];
  allRows: ParsedStudentExcelRow[];
  headerError?: string;
}

const cellToCleanString = (val: CellValue | null | undefined): string => {
  if (val === null || val === undefined) return '';
  if (val instanceof Date) {
    return Number.isNaN(val.getTime()) ? '' : val.toISOString().slice(0, 10);
  }
  return normalizeTextWhitespace(String(val));
};

export async function generateStudentTemplateBlob(): Promise<Blob> {
  const sheetData: SheetData = [
    STUDENT_TEMPLATE_HEADERS.map((header) => ({
      value: header,
      type: String,
      fontWeight: 'bold' as const,
      backgroundColor: '#ECFDF5',
      color: '#064E3B',
      borderColor: '#A7F3D0',
      borderStyle: 'thin' as const,
    })),
    [
      { value: 'Ahmad Fauzan', type: String },
      { value: 'Laki-laki', type: String },
      { value: 'SRD', type: String },
      { value: '4A', type: String },
    ],
    [
      { value: 'Siti Aisyah Putri', type: String },
      { value: 'Perempuan', type: String },
      { value: 'SRMP', type: String },
      { value: '7B', type: String },
    ],
    [
      { value: 'Muhammad Rizky Pratama', type: String },
      { value: 'Laki-laki', type: String },
      { value: 'SRMA', type: String },
      { value: 'X-1', type: String },
    ],
  ];

  const xlsxFile = writeXlsxFile(sheetData, {
    sheet: 'Data Siswa',
    columns: [
      { width: 30 },
      { width: 18 },
      { width: 14 },
      { width: 16 },
    ],
    stickyRowsCount: 1,
  });

  return xlsxFile.toBlob();
}

export async function downloadStudentExcelTemplate(): Promise<void> {
  const blob = await generateStudentTemplateBlob();
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement('a');
  anchor.href = url;
  anchor.download = STUDENT_EXCEL_TEMPLATE_FILENAME;
  document.body.appendChild(anchor);
  anchor.click();
  document.body.removeChild(anchor);
  setTimeout(() => URL.revokeObjectURL(url), 1500);
}

const normalizeHeaderName = (val: CellValue | null | undefined): string =>
  cellToCleanString(val).toLowerCase().replace(/[_-]+/g, ' ');

export async function parseAndValidateStudentExcel(
  input: Blob | ArrayBuffer | ArrayBufferView,
  existingStudents: StudentRecord[]
): Promise<StudentExcelImportParseResult> {
  let rawRows: ReadSheetData;
  try {
    rawRows = await readSheet(input);
  } catch (err: any) {
    return {
      totalRowsRead: 0,
      validRows: [],
      invalidRows: [],
      allRows: [],
      headerError:
        err?.message ||
        'File Excel tidak dapat dibaca. Pastikan file berformat .xlsx yang valid sesuai template.',
    };
  }

  if (!Array.isArray(rawRows) || rawRows.length === 0) {
    return {
      totalRowsRead: 0,
      validRows: [],
      invalidRows: [],
      allRows: [],
      headerError: 'File Excel kosong. Gunakan template resmi SIBAHAR yang memiliki 4 kolom wajib.',
    };
  }

  const headerRow = rawRows[0] || [];
  const normalizedHeaders = headerRow.map(normalizeHeaderName);

  const colIndex = {
    fullName: normalizedHeaders.findIndex((h) => h === 'nama lengkap' || h === 'nama'),
    gender: normalizedHeaders.findIndex((h) => h === 'jenis kelamin' || h === 'gender' || h === 'jk'),
    jenjang: normalizedHeaders.findIndex((h) => h === 'jenjang'),
    kelas: normalizedHeaders.findIndex((h) => h === 'kelas'),
  };

  if (
    colIndex.fullName === -1 ||
    colIndex.gender === -1 ||
    colIndex.jenjang === -1 ||
    colIndex.kelas === -1
  ) {
    return {
      totalRowsRead: 0,
      validRows: [],
      invalidRows: [],
      allRows: [],
      headerError:
        'Header kolom Excel tidak sesuai template. Kolom wajib: "Nama Lengkap", "Jenis Kelamin", "Jenjang", dan "Kelas".',
    };
  }

  const allRows: ParsedStudentExcelRow[] = [];
  const validRows: ParsedStudentExcelRow[] = [];
  const invalidRows: ParsedStudentExcelRow[] = [];

  // Map key identitas -> nomor baris Excel pertama yang memakai identitas tsb di dalam file
  const seenInFile = new Map<string, number>();

  for (let i = 1; i < rawRows.length; i++) {
    const row = rawRows[i] || [];
    const excelRowNumber = i + 1;

    const rawNamaLengkap = cellToCleanString(row[colIndex.fullName]);
    const rawJenisKelamin = cellToCleanString(row[colIndex.gender]);
    const rawJenjang = cellToCleanString(row[colIndex.jenjang]);
    const rawKelas = cellToCleanString(row[colIndex.kelas]);

    // Lewati baris yang benar-benar kosong seluruhnya
    if (!rawNamaLengkap && !rawJenisKelamin && !rawJenjang && !rawKelas) {
      continue;
    }

    const reasons: string[] = [];

    if (!rawNamaLengkap) {
      reasons.push('Nama Lengkap kosong');
    } else if (rawNamaLengkap.length < 2) {
      reasons.push('Nama Lengkap terlalu pendek');
    }

    const parsedGender = normalizeStudentGender(rawJenisKelamin);
    if (!rawJenisKelamin) {
      reasons.push('Jenis Kelamin kosong');
    } else if (!parsedGender) {
      reasons.push('Jenis Kelamin harus "Laki-laki" atau "Perempuan"');
    }

    const parsedJenjang = normalizeJenjangType(rawJenjang);
    if (!rawJenjang) {
      reasons.push('Jenjang kosong');
    } else if (!parsedJenjang) {
      reasons.push('Jenjang harus SRD, SRMP, atau SRMA');
    }

    if (!rawKelas) {
      reasons.push('Kelas kosong');
    }

    let isDuplicateInFile = false;
    let isDuplicateInDatabase = false;

    if (rawNamaLengkap && parsedGender && parsedJenjang && rawKelas) {
      const candidate = {
        fullName: rawNamaLengkap,
        gender: parsedGender,
        jenjang: parsedJenjang,
        kelas: rawKelas,
      };

      const identityKey = normalizeStudentIdentityKey(candidate);
      const firstRowInFile = seenInFile.get(identityKey);
      if (firstRowInFile !== undefined) {
        isDuplicateInFile = true;
        reasons.push(`Duplikat dengan baris ${firstRowInFile} di dalam file Excel`);
      } else {
        seenInFile.set(identityKey, excelRowNumber);
      }

      const existingMatch = findDuplicateStudent(candidate, existingStudents);
      if (existingMatch) {
        isDuplicateInDatabase = true;
        reasons.push(
          `Sudah terdaftar di database (Status: ${existingMatch.isActive ? 'Aktif' : 'Tidak Aktif'})`
        );
      }
    }

    const parsedRow: ParsedStudentExcelRow = {
      rowNumber: excelRowNumber,
      rawNamaLengkap,
      rawJenisKelamin,
      rawJenjang,
      rawKelas,
      fullName: rawNamaLengkap,
      gender: parsedGender,
      jenjang: parsedJenjang,
      kelas: rawKelas,
      valid: reasons.length === 0,
      reasons,
      isDuplicateInFile,
      isDuplicateInDatabase,
    };

    allRows.push(parsedRow);
    if (parsedRow.valid) {
      validRows.push(parsedRow);
    } else {
      invalidRows.push(parsedRow);
    }
  }

  return {
    totalRowsRead: allRows.length,
    validRows,
    invalidRows,
    allRows,
  };
}
