-- ==============================================================================
-- MIGRASI SIBAHAR: Data Siswa & Riwayat Kejadian Siswa (REVISI ATURAN PENGHAPUSAN)
-- Tanggal: 2026-12-03
-- Aturan Utama:
--   1. Penghapusan laporan berstatus 'selesai' pada public.reports TIDAK BOLEH
--      menghapus data riwayat di public.report_students (tanpa ON DELETE CASCADE).
--      Snapshot laporan asal (report_id, report_number_snapshot, report_title_snapshot,
--      report_status_snapshot, incident_date, shift, reporter_name) dan snapshot siswa
--      disimpan secara mandiri di public.report_students.
--   2. Penghapusan permanen data siswa pada public.students HANYA boleh dilakukan
--      oleh Admin aktif dan otomatis menghapus seluruh riwayat di public.report_students
--      melalui ON DELETE CASCADE pada kolom student_id.
--   3. Seluruh policy RLS tetap mengevaluasi auth.uid() dan public.profiles langsung
--      (tanpa bergantung pada public.is_user_active()), dan Admin tetap TIDAK dapat
--      melihat isi laporan maupun riwayat kejadian milik staf lain.
-- ==============================================================================

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- 1. TABEL MASTER DATA SISWA
CREATE TABLE IF NOT EXISTS public.students (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    full_name TEXT NOT NULL CHECK (NULLIF(TRIM(full_name), '') IS NOT NULL),
    normalized_name TEXT GENERATED ALWAYS AS (LOWER(REGEXP_REPLACE(TRIM(full_name), '\s+', ' ', 'g'))) STORED,
    gender TEXT NOT NULL CHECK (gender IN ('Laki-laki', 'Perempuan')),
    jenjang TEXT NOT NULL CHECK (jenjang IN ('SRD', 'SRMP', 'SRMA')),
    kelas TEXT NOT NULL CHECK (NULLIF(TRIM(kelas), '') IS NOT NULL),
    normalized_kelas TEXT GENERATED ALWAYS AS (LOWER(REGEXP_REPLACE(TRIM(kelas), '\s+', ' ', 'g'))) STORED,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_students_unique_identity
    ON public.students(normalized_name, gender, jenjang, normalized_kelas);
CREATE INDEX IF NOT EXISTS idx_students_jenjang_active
    ON public.students(jenjang, is_active);
CREATE INDEX IF NOT EXISTS idx_students_active_name
    ON public.students(is_active, full_name);

-- 2. TABEL RELASI RIWAYAT KEJADIAN SISWA (INDEPENDEN TERHADAP HAPUS LAPORAN, CASCADE SAAT HAPUS SISWA)
CREATE TABLE IF NOT EXISTS public.report_students (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    report_id TEXT NOT NULL CHECK (NULLIF(TRIM(report_id), '') IS NOT NULL),
    report_number_snapshot TEXT,
    report_title_snapshot TEXT,
    report_status_snapshot TEXT NOT NULL DEFAULT 'menunggu',
    entry_id TEXT NOT NULL CHECK (NULLIF(TRIM(entry_id), '') IS NOT NULL),
    student_id UUID NOT NULL REFERENCES public.students(id) ON DELETE CASCADE,
    jenjang TEXT NOT NULL CHECK (jenjang IN ('SRD', 'SRMP', 'SRMA')),
    student_name_snapshot TEXT NOT NULL CHECK (NULLIF(TRIM(student_name_snapshot), '') IS NOT NULL),
    student_gender_snapshot TEXT NOT NULL CHECK (student_gender_snapshot IN ('Laki-laki', 'Perempuan')),
    kelas_snapshot TEXT NOT NULL CHECK (NULLIF(TRIM(kelas_snapshot), '') IS NOT NULL),
    incident_category TEXT NOT NULL CHECK (incident_category IN ('Pelanggaran', 'Sakit', 'Lainnya')),
    custom_category TEXT,
    incident_description TEXT NOT NULL CHECK (NULLIF(TRIM(incident_description), '') IS NOT NULL),
    incident_date DATE NOT NULL,
    shift TEXT,
    reporter_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    reporter_name TEXT NOT NULL CHECK (NULLIF(TRIM(reporter_name), '') IS NOT NULL),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    CONSTRAINT chk_report_students_custom_category CHECK (
        incident_category <> 'Lainnya'
        OR NULLIF(TRIM(COALESCE(custom_category, '')), '') IS NOT NULL
    )
);

-- Pastikan idempoten jika tabel report_students sebelumnya sudah dibuat versi lama:
ALTER TABLE public.report_students
    ADD COLUMN IF NOT EXISTS report_number_snapshot TEXT,
    ADD COLUMN IF NOT EXISTS report_title_snapshot TEXT,
    ADD COLUMN IF NOT EXISTS report_status_snapshot TEXT NOT NULL DEFAULT 'menunggu';

ALTER TABLE public.report_students
    ALTER COLUMN reporter_id DROP NOT NULL;

-- Hapus FK report_id -> reports(id) agar penghapusan laporan selesai TIDAK menghapus riwayat siswa
ALTER TABLE public.report_students
    DROP CONSTRAINT IF EXISTS report_students_report_id_fkey;

-- Pastikan FK student_id -> students(id) memakai ON DELETE CASCADE
ALTER TABLE public.report_students
    DROP CONSTRAINT IF EXISTS report_students_student_id_fkey;
ALTER TABLE public.report_students
    ADD CONSTRAINT report_students_student_id_fkey
    FOREIGN KEY (student_id) REFERENCES public.students(id) ON DELETE CASCADE;

-- Pastikan FK reporter_id -> profiles(id) menggunakan ON DELETE SET NULL
ALTER TABLE public.report_students
    DROP CONSTRAINT IF EXISTS report_students_reporter_id_fkey;
ALTER TABLE public.report_students
    ADD CONSTRAINT report_students_reporter_id_fkey
    FOREIGN KEY (reporter_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_report_students_unique_link
    ON public.report_students(report_id, entry_id, student_id);
CREATE INDEX IF NOT EXISTS idx_report_students_report_id
    ON public.report_students(report_id);
CREATE INDEX IF NOT EXISTS idx_report_students_student_id
    ON public.report_students(student_id);
CREATE INDEX IF NOT EXISTS idx_report_students_incident_date
    ON public.report_students(incident_date DESC);
CREATE INDEX IF NOT EXISTS idx_report_students_jenjang
    ON public.report_students(jenjang);
CREATE INDEX IF NOT EXISTS idx_report_students_category
    ON public.report_students(incident_category);
CREATE INDEX IF NOT EXISTS idx_report_students_reporter_id
    ON public.report_students(reporter_id);

-- 3. TRIGGERS INTEGRITAS & PROTEKSI DATA (DENGAN SEARCH_PATH TERKUNCI)
-- Hapus trigger pemblokir DELETE siswa versi lama (kini Admin aktif boleh menghapus permanen)
DROP TRIGGER IF EXISTS trg_prevent_student_delete ON public.students;
DROP FUNCTION IF EXISTS public.prevent_student_delete();

CREATE OR REPLACE FUNCTION public.touch_students_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    NEW.full_name := pg_catalog.regexp_replace(pg_catalog.btrim(COALESCE(NEW.full_name, '')), '\s+', ' ', 'g');
    NEW.kelas := pg_catalog.regexp_replace(pg_catalog.btrim(COALESCE(NEW.kelas, '')), '\s+', ' ', 'g');

    IF TG_OP = 'INSERT' THEN
        IF auth.uid() IS NOT NULL THEN
            NEW.created_by := auth.uid();
            NEW.updated_by := auth.uid();
        END IF;
        NEW.created_at := pg_catalog.timezone('utc'::text, pg_catalog.now());
    ELSE
        NEW.created_by := OLD.created_by;
        NEW.created_at := OLD.created_at;
        IF auth.uid() IS NOT NULL THEN
            NEW.updated_by := auth.uid();
        END IF;
    END IF;

    NEW.updated_at := pg_catalog.timezone('utc'::text, pg_catalog.now());
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_students_updated_at ON public.students;
CREATE TRIGGER trg_students_updated_at
    BEFORE INSERT OR UPDATE ON public.students
    FOR EACH ROW EXECUTE FUNCTION public.touch_students_updated_at();

REVOKE ALL ON FUNCTION public.touch_students_updated_at() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.validate_report_student_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    target_student RECORD;
    target_report RECORD;
    actor_profile RECORD;
    is_privileged_backend BOOLEAN;
    is_snapshot_sync_context BOOLEAN;
    is_privileged_internal_sync BOOLEAN;
    is_kepala_sekolah_internal_sync BOOLEAN;
    is_internal_report_sync BOOLEAN;
    computed_report_number TEXT;
BEGIN
    is_privileged_backend := (
        COALESCE(auth.role(), '') = 'service_role'
        OR (auth.uid() IS NULL AND session_user IN ('postgres', 'supabase_admin', 'service_role'))
    );

    is_snapshot_sync_context := (
        TG_OP = 'UPDATE'
        AND pg_catalog.pg_trigger_depth() > 1
        AND pg_catalog.current_setting('sibahar.internal_report_sync', true) = '1'
        AND pg_catalog.current_setting('sibahar.internal_report_sync_report_id', true) = OLD.report_id
        AND NEW.id IS NOT DISTINCT FROM OLD.id
        AND NEW.report_id = OLD.report_id
        AND NEW.entry_id = OLD.entry_id
        AND NEW.student_id = OLD.student_id
        AND NEW.jenjang = OLD.jenjang
        AND NEW.student_name_snapshot = OLD.student_name_snapshot
        AND NEW.student_gender_snapshot = OLD.student_gender_snapshot
        AND NEW.kelas_snapshot = OLD.kelas_snapshot
        AND NEW.incident_category = OLD.incident_category
        AND NEW.custom_category IS NOT DISTINCT FROM OLD.custom_category
        AND NEW.incident_description = OLD.incident_description
        AND NEW.reporter_id IS NOT DISTINCT FROM OLD.reporter_id
        AND NEW.created_at = OLD.created_at
    );

    is_privileged_internal_sync := (
        is_privileged_backend
        AND is_snapshot_sync_context
    );

    -- 1. Validasi pengguna terautentikasi & berstatus aktif bila dipanggil dari API klien
    IF NOT is_privileged_backend THEN
        IF auth.uid() IS NULL THEN
            RAISE EXCEPTION 'Akses ditolak: sesi autentikasi tidak ditemukan.';
        END IF;

        SELECT id, role, is_active
        INTO actor_profile
        FROM public.profiles
        WHERE id = auth.uid();

        IF actor_profile.id IS NULL OR actor_profile.is_active IS NOT TRUE THEN
            RAISE EXCEPTION 'Akses ditolak: akun pengguna tidak aktif atau profil tidak ditemukan.';
        END IF;
    END IF;

    -- 2. Validasi keberadaan dan kepemilikan laporan induk pada saat penulisan/perubahan entri
    SELECT id, user_id, title, status, incident_date, shift, reporter_name, created_at, entries
    INTO target_report
    FROM public.reports
    WHERE id = COALESCE(
        CASE WHEN TG_OP = 'UPDATE' THEN OLD.report_id ELSE NEW.report_id END,
        NEW.report_id
    );

    IF target_report.id IS NULL THEN
        RAISE EXCEPTION 'Laporan induk tidak ditemukan atau sudah dihapus.';
    END IF;

    is_kepala_sekolah_internal_sync := (
        NOT is_privileged_backend
        AND is_snapshot_sync_context
        AND actor_profile.id IS NOT NULL
        AND actor_profile.is_active IS TRUE
        AND actor_profile.role::text = 'kepala_sekolah'
        AND COALESCE(NULLIF(pg_catalog.btrim(COALESCE(target_report.status::text, '')), ''), 'menunggu') <> 'draft'
    );

    is_internal_report_sync := (
        is_privileged_internal_sync
        OR is_kepala_sekolah_internal_sync
    );

    IF NOT is_privileged_backend AND NOT is_internal_report_sync AND target_report.user_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'Akses ditolak: Anda hanya dapat mengelola data siswa pada laporan milik Anda sendiri.';
    END IF;

    IF target_report.incident_date IS NULL THEN
        RAISE EXCEPTION 'Tanggal kejadian laporan induk tidak valid.';
    END IF;

    -- 3. Validasi keberadaan data master siswa & kunci snapshot identitas
    IF TG_OP = 'INSERT' THEN
        SELECT id, full_name, gender, jenjang, kelas, is_active
        INTO target_student
        FROM public.students
        WHERE id = NEW.student_id;

        IF target_student.id IS NULL THEN
            RAISE EXCEPTION 'Data siswa tidak ditemukan di master siswa.';
        END IF;

        IF target_student.is_active IS NOT TRUE THEN
            RAISE EXCEPTION 'Siswa berstatus Tidak Aktif tidak dapat dipilih pada penambahan laporan baru.';
        END IF;

        IF target_student.jenjang <> NEW.jenjang THEN
            RAISE EXCEPTION 'Jenjang siswa (%) tidak sesuai dengan jenjang entri laporan (%).', target_student.jenjang, NEW.jenjang;
        END IF;

        IF target_report.entries IS NULL
           OR pg_catalog.jsonb_typeof(target_report.entries) <> 'array'
           OR NOT EXISTS (
                SELECT 1
                FROM pg_catalog.jsonb_array_elements(target_report.entries) AS elem
                WHERE pg_catalog.jsonb_typeof(elem) = 'object'
                  AND elem->>'id' = NEW.entry_id
                  AND elem->>'jenjang' = target_student.jenjang
           ) THEN
            RAISE EXCEPTION 'Entri laporan (%) dengan jenjang (%) tidak ditemukan pada laporan induk.', NEW.entry_id, target_student.jenjang;
        END IF;

        -- Salin paksa snapshot identitas langsung dari master siswa agar tidak dapat dimanipulasi klien
        NEW.jenjang := target_student.jenjang;
        NEW.student_name_snapshot := pg_catalog.regexp_replace(pg_catalog.btrim(target_student.full_name), '\s+', ' ', 'g');
        NEW.student_gender_snapshot := target_student.gender;
        NEW.kelas_snapshot := pg_catalog.regexp_replace(pg_catalog.btrim(target_student.kelas), '\s+', ' ', 'g');
        NEW.created_at := pg_catalog.now();
    ELSE
        -- UPDATE: kunci seluruh relasi & snapshot identitas siswa agar bersifat immutable
        IF NEW.id IS DISTINCT FROM OLD.id
           OR NEW.report_id IS DISTINCT FROM OLD.report_id
           OR NEW.entry_id IS DISTINCT FROM OLD.entry_id
           OR NEW.student_id IS DISTINCT FROM OLD.student_id THEN
            RAISE EXCEPTION 'Identitas baris, relasi laporan, entri, dan siswa pada riwayat kejadian bersifat permanen dan tidak dapat diubah.';
        END IF;

        NEW.id := OLD.id;
        NEW.report_id := OLD.report_id;
        NEW.entry_id := OLD.entry_id;
        NEW.student_id := OLD.student_id;
        NEW.jenjang := OLD.jenjang;
        NEW.student_name_snapshot := OLD.student_name_snapshot;
        NEW.student_gender_snapshot := OLD.student_gender_snapshot;
        NEW.kelas_snapshot := OLD.kelas_snapshot;
        NEW.created_at := OLD.created_at;
    END IF;

    -- 4. Validasi kategori & keterangan kejadian siswa serta hitung snapshot laporan asal secara otoritatif di server
    IF NEW.incident_category IS NULL OR NEW.incident_category NOT IN ('Pelanggaran', 'Sakit', 'Lainnya') THEN
        RAISE EXCEPTION 'Kategori kejadian siswa tidak valid (harus Pelanggaran, Sakit, atau Lainnya).';
    END IF;

    NEW.incident_description := pg_catalog.btrim(COALESCE(NEW.incident_description, ''));
    IF NEW.incident_description = '' THEN
        RAISE EXCEPTION 'Keterangan kejadian siswa wajib diisi.';
    END IF;

    IF NEW.incident_category = 'Lainnya' THEN
        NEW.custom_category := pg_catalog.regexp_replace(pg_catalog.btrim(COALESCE(NEW.custom_category, '')), '\s+', ' ', 'g');
        IF NEW.custom_category = '' THEN
            RAISE EXCEPTION 'Kategori manual siswa wajib diisi saat memilih kategori Lainnya.';
        END IF;
    ELSE
        NEW.custom_category := NULL;
    END IF;

    IF target_report.id ~ '^[0-9]{8}/' OR target_report.id ILIKE '%DRAFT-%' THEN
        computed_report_number := target_report.id;
    ELSE
        computed_report_number :=
            pg_catalog.to_char(
                COALESCE(
                    pg_catalog.timezone('Asia/Jakarta', target_report.created_at),
                    target_report.incident_date::timestamp
                ),
                'DDMMYYYY'
            )
            || '/'
            || pg_catalog.upper(
                pg_catalog.left(
                    pg_catalog.replace(pg_catalog.regexp_replace(target_report.id, '^draft-', '', 'i'), '-', ''),
                    8
                )
            );
    END IF;

    NEW.reporter_id := CASE
        WHEN TG_OP = 'UPDATE' THEN OLD.reporter_id
        ELSE target_report.user_id
    END;
    NEW.incident_date := target_report.incident_date;
    NEW.shift := target_report.shift;
    NEW.reporter_name := COALESCE(NULLIF(pg_catalog.btrim(target_report.reporter_name), ''), 'Petugas');
    NEW.report_number_snapshot := computed_report_number;
    NEW.report_title_snapshot := NULLIF(pg_catalog.btrim(COALESCE(target_report.title, '')), '');
    NEW.report_status_snapshot := COALESCE(NULLIF(pg_catalog.btrim(COALESCE(target_report.status::text, '')), ''), 'menunggu');
    NEW.updated_at := pg_catalog.now();

    RETURN NEW;
END;
$$;

ALTER FUNCTION public.validate_report_student_write() OWNER TO postgres;

DROP TRIGGER IF EXISTS trg_validate_report_student_write ON public.report_students;
CREATE TRIGGER trg_validate_report_student_write
    BEFORE INSERT OR UPDATE ON public.report_students
    FOR EACH ROW EXECUTE FUNCTION public.validate_report_student_write();

REVOKE ALL ON FUNCTION public.validate_report_student_write() FROM PUBLIC, anon, authenticated;

-- Sinkronisasi snapshot judul, nomor, status, tanggal, shift, pelapor saat laporan induk diperbarui
-- (misalnya saat Kepala Sekolah mengubah status laporan menjadi 'selesai' sebelum laporan dihapus).
CREATE OR REPLACE FUNCTION public.sync_report_snapshot_to_report_students()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    computed_report_number TEXT;
BEGIN
    IF TG_TABLE_SCHEMA <> 'public' OR TG_TABLE_NAME <> 'reports' OR TG_OP <> 'UPDATE' THEN
        RAISE EXCEPTION 'Fungsi sinkronisasi snapshot hanya boleh dipanggil dari trigger UPDATE public.reports.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.report_students
        WHERE report_id = NEW.id
    ) THEN
        RETURN NEW;
    END IF;

    IF NEW.id ~ '^[0-9]{8}/' OR NEW.id ILIKE '%DRAFT-%' THEN
        computed_report_number := NEW.id;
    ELSE
        computed_report_number :=
            pg_catalog.to_char(
                COALESCE(
                    pg_catalog.timezone('Asia/Jakarta', NEW.created_at),
                    NEW.incident_date::timestamp
                ),
                'DDMMYYYY'
            )
            || '/'
            || pg_catalog.upper(
                pg_catalog.left(
                    pg_catalog.replace(pg_catalog.regexp_replace(NEW.id, '^draft-', '', 'i'), '-', ''),
                    8
                )
            );
    END IF;

    PERFORM pg_catalog.set_config('sibahar.internal_report_sync', '1', true);
    PERFORM pg_catalog.set_config('sibahar.internal_report_sync_report_id', NEW.id, true);
    BEGIN
        UPDATE public.report_students
        SET
            report_number_snapshot = computed_report_number,
            report_title_snapshot = NULLIF(pg_catalog.btrim(COALESCE(NEW.title, '')), ''),
            report_status_snapshot = COALESCE(NULLIF(pg_catalog.btrim(COALESCE(NEW.status::text, '')), ''), 'menunggu'),
            incident_date = COALESCE(NEW.incident_date, incident_date),
            shift = NEW.shift,
            reporter_name = COALESCE(NULLIF(pg_catalog.btrim(NEW.reporter_name), ''), reporter_name),
            updated_at = pg_catalog.now()
        WHERE report_id = NEW.id;
    EXCEPTION WHEN OTHERS THEN
        PERFORM pg_catalog.set_config('sibahar.internal_report_sync', '0', true);
        PERFORM pg_catalog.set_config('sibahar.internal_report_sync_report_id', '', true);
        RAISE;
    END;
    PERFORM pg_catalog.set_config('sibahar.internal_report_sync', '0', true);
    PERFORM pg_catalog.set_config('sibahar.internal_report_sync_report_id', '', true);

    RETURN NEW;
END;
$$;

ALTER FUNCTION public.sync_report_snapshot_to_report_students() OWNER TO postgres;

DROP TRIGGER IF EXISTS trg_sync_report_snapshot_to_report_students ON public.reports;
CREATE TRIGGER trg_sync_report_snapshot_to_report_students
    AFTER UPDATE OF status, title, incident_date, shift, reporter_name ON public.reports
    FOR EACH ROW EXECUTE FUNCTION public.sync_report_snapshot_to_report_students();

REVOKE ALL ON FUNCTION public.sync_report_snapshot_to_report_students() FROM PUBLIC, anon, authenticated;

DO $$
DECLARE
    v_validate_owner NAME;
    v_validate_secdef BOOLEAN;
    v_sync_owner NAME;
    v_sync_secdef BOOLEAN;
BEGIN
    SELECT r.rolname, p.prosecdef
    INTO v_validate_owner, v_validate_secdef
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    JOIN pg_catalog.pg_roles r ON r.oid = p.proowner
    WHERE n.nspname = 'public'
      AND p.proname = 'validate_report_student_write'
      AND p.pronargs = 0;

    IF v_validate_owner IS DISTINCT FROM 'postgres' OR v_validate_secdef IS NOT TRUE THEN
        RAISE EXCEPTION 'Verifikasi kepemilikan gagal: public.validate_report_student_write() wajib dimiliki role postgres (aktual: %) dan SECURITY DEFINER (aktual: %).',
            COALESCE(v_validate_owner::TEXT, '<tidak ditemukan>'),
            COALESCE(v_validate_secdef::TEXT, '<null>');
    END IF;

    SELECT r.rolname, p.prosecdef
    INTO v_sync_owner, v_sync_secdef
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    JOIN pg_catalog.pg_roles r ON r.oid = p.proowner
    WHERE n.nspname = 'public'
      AND p.proname = 'sync_report_snapshot_to_report_students'
      AND p.pronargs = 0;

    IF v_sync_owner IS DISTINCT FROM 'postgres' OR v_sync_secdef IS NOT TRUE THEN
        RAISE EXCEPTION 'Verifikasi kepemilikan gagal: public.sync_report_snapshot_to_report_students() wajib dimiliki role postgres (aktual: %) dan SECURITY DEFINER (aktual: %).',
            COALESCE(v_sync_owner::TEXT, '<tidak ditemukan>'),
            COALESCE(v_sync_secdef::TEXT, '<null>');
    END IF;
END $$;

-- 4. ROW LEVEL SECURITY (RLS) KETAT TANPA FUNGSI is_user_active()
ALTER TABLE public.students ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_students ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.students FROM anon, public;
REVOKE ALL ON public.report_students FROM anon, public;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.students TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.report_students TO authenticated;
REVOKE DELETE ON public.report_students FROM PUBLIC, anon, authenticated;

-- Policies: public.students
DROP POLICY IF EXISTS "Students SELECT Policy" ON public.students;
CREATE POLICY "Students SELECT Policy"
    ON public.students FOR SELECT
    TO authenticated
    USING (
        auth.uid() IS NOT NULL
        AND EXISTS (
            SELECT 1
            FROM public.profiles p
            WHERE p.id = auth.uid()
              AND p.is_active = true
              AND (p.role = 'admin' OR public.students.is_active = true)
        )
    );

DROP POLICY IF EXISTS "Students INSERT Admin Policy" ON public.students;
CREATE POLICY "Students INSERT Admin Policy"
    ON public.students FOR INSERT
    TO authenticated
    WITH CHECK (
        auth.uid() IS NOT NULL
        AND EXISTS (
            SELECT 1
            FROM public.profiles p
            WHERE p.id = auth.uid()
              AND p.role = 'admin'
              AND p.is_active = true
        )
    );

DROP POLICY IF EXISTS "Students UPDATE Admin Policy" ON public.students;
CREATE POLICY "Students UPDATE Admin Policy"
    ON public.students FOR UPDATE
    TO authenticated
    USING (
        auth.uid() IS NOT NULL
        AND EXISTS (
            SELECT 1
            FROM public.profiles p
            WHERE p.id = auth.uid()
              AND p.role = 'admin'
              AND p.is_active = true
        )
    )
    WITH CHECK (
        auth.uid() IS NOT NULL
        AND EXISTS (
            SELECT 1
            FROM public.profiles p
            WHERE p.id = auth.uid()
              AND p.role = 'admin'
              AND p.is_active = true
        )
    );

-- Hapus pemblokiran global lama dan batasi DELETE public.students khusus Admin aktif.
-- Penghapusan siswa oleh Admin otomatis menghapus seluruh riwayatnya via FK ON DELETE CASCADE.
DROP POLICY IF EXISTS "Students DELETE Block Policy" ON public.students;
DROP POLICY IF EXISTS "Students DELETE Admin Policy" ON public.students;
CREATE POLICY "Students DELETE Admin Policy"
    ON public.students FOR DELETE
    TO authenticated
    USING (
        auth.uid() IS NOT NULL
        AND EXISTS (
            SELECT 1
            FROM public.profiles p
            WHERE p.id = auth.uid()
              AND p.role = 'admin'
              AND p.is_active = true
        )
    );

-- Policies: public.report_students
-- Selaras ketat dengan RBAC SIBAHAR dan TIDAK memerlukan baris reports masih ada untuk SELECT:
-- - Staf & Admin aktif hanya melihat riwayat dari laporan yang mereka buat sendiri (reporter_id = auth.uid()),
--   baik ketika laporan masih ada maupun setelah laporan induknya dihapus.
-- - Kepala Sekolah aktif melihat seluruh riwayat dari laporan non-draft, baik ketika laporan masih ada
--   maupun setelah laporan berstatus Selesai dihapus (report_status_snapshot <> 'draft').
-- - Admin tetap TIDAK memperoleh akses melihat isi laporan atau riwayat kejadian milik staf lain.
DROP POLICY IF EXISTS "Report Students SELECT Policy" ON public.report_students;
CREATE POLICY "Report Students SELECT Policy"
    ON public.report_students FOR SELECT
    TO authenticated
    USING (
        auth.uid() IS NOT NULL
        AND EXISTS (
            SELECT 1
            FROM public.profiles p
            WHERE p.id = auth.uid()
              AND p.is_active = true
        )
        AND (
            reporter_id = auth.uid()
            OR (
                EXISTS (
                    SELECT 1
                    FROM public.profiles ks
                    WHERE ks.id = auth.uid()
                      AND ks.role = 'kepala_sekolah'
                      AND ks.is_active = true
                )
                AND (
                    EXISTS (
                        SELECT 1
                        FROM public.reports r
                        WHERE r.id = report_id
                          AND r.status <> 'draft'
                    )
                    OR (
                        NOT EXISTS (
                            SELECT 1
                            FROM public.reports r
                            WHERE r.id = report_id
                        )
                        AND COALESCE(report_status_snapshot, 'menunggu') <> 'draft'
                    )
                )
            )
        )
    );

DROP POLICY IF EXISTS "Report Students INSERT Policy" ON public.report_students;
CREATE POLICY "Report Students INSERT Policy"
    ON public.report_students FOR INSERT
    TO authenticated
    WITH CHECK (
        auth.uid() IS NOT NULL
        AND reporter_id = auth.uid()
        AND EXISTS (
            SELECT 1
            FROM public.profiles p
            WHERE p.id = auth.uid()
              AND p.is_active = true
        )
        AND EXISTS (
            SELECT 1
            FROM public.reports r
            WHERE r.id = report_id
              AND r.user_id = auth.uid()
        )
    );

DROP POLICY IF EXISTS "Report Students UPDATE Policy" ON public.report_students;
CREATE POLICY "Report Students UPDATE Policy"
    ON public.report_students FOR UPDATE
    TO authenticated
    USING (
        auth.uid() IS NOT NULL
        AND reporter_id = auth.uid()
        AND EXISTS (
            SELECT 1
            FROM public.profiles p
            WHERE p.id = auth.uid()
              AND p.is_active = true
        )
        AND EXISTS (
            SELECT 1
            FROM public.reports r
            WHERE r.id = report_id
              AND r.user_id = auth.uid()
        )
    )
    WITH CHECK (
        auth.uid() IS NOT NULL
        AND reporter_id = auth.uid()
        AND EXISTS (
            SELECT 1
            FROM public.profiles p
            WHERE p.id = auth.uid()
              AND p.is_active = true
        )
        AND EXISTS (
            SELECT 1
            FROM public.reports r
            WHERE r.id = report_id
              AND r.user_id = auth.uid()
        )
    );

DROP POLICY IF EXISTS "Report Students DELETE Policy" ON public.report_students;

-- 5. REALTIME ACTIVATION
DO $$ BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.students;
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.report_students;
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

NOTIFY pgrst, 'reload schema';
