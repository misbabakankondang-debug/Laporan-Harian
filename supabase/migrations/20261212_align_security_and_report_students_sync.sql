-- ==============================================================================
-- MIGRASI INKREMENTAL SIBAHAR: PENYELARASAN KEAMANAN PENUH & SINKRONISASI
-- KETERLIBATAN SISWA (TEMUAN 2.1 & TEMUAN 2.2)
-- Tanggal: 2026-12-12
-- Target: Menyelaraskan database yang dibangun dari migrasi bertahap
--         (20261122 .. 20261205) agar 100% identik dengan supabase/schema.sql
--         secara idempoten, forward-only, dan aman tanpa menghapus data historis.
-- ==============================================================================

-- 1. EKSTENSI & ENUM DASAR
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

DO $$ BEGIN
    CREATE TYPE user_role_type AS ENUM (
        'admin',
        'wali_asrama',
        'wali_asuh',
        'guru',
        'tenaga_keamanan',
        'kepala_sekolah'
    );
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

-- 2. PEMERIKSAAN KONDISI AWAL & PRA-PENYELARASAN AMAN
DO $$
DECLARE
    v_dup_students BIGINT := 0;
    v_dup_links BIGINT := 0;
    v_null_qidx BIGINT := 0;
    v_stu_cols_ready BOOLEAN := false;
BEGIN
    IF EXISTS (
        SELECT 1
        FROM information_schema.tables
        WHERE table_schema = 'public'
          AND table_name = 'students'
    ) THEN
        SELECT COUNT(*) = 4
        INTO v_stu_cols_ready
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = 'students'
          AND column_name IN ('full_name', 'gender', 'jenjang', 'kelas');

        IF v_stu_cols_ready THEN
            SELECT COUNT(*)
            INTO v_dup_students
            FROM (
                SELECT
                    LOWER(REGEXP_REPLACE(TRIM(full_name), '\s+', ' ', 'g')),
                    gender,
                    jenjang,
                    LOWER(REGEXP_REPLACE(TRIM(kelas), '\s+', ' ', 'g'))
                FROM public.students
                GROUP BY 1, 2, 3, 4
                HAVING COUNT(*) > 1
            ) dup_s;

            IF v_dup_students > 0 THEN
                RAISE EXCEPTION 'Ditemukan % kelompok duplikat identitas pada public.students. Selesaikan duplikasi secara aman terlebih dahulu sebelum menjalankan migrasi.', v_dup_students
                    USING ERRCODE = 'P0001';
            END IF;
        END IF;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM information_schema.tables
        WHERE table_schema = 'public'
          AND table_name = 'report_students'
    ) THEN
        IF EXISTS (
            SELECT 1
            FROM information_schema.columns
            WHERE table_schema = 'public'
              AND table_name = 'report_students'
              AND column_name = 'question_index'
        ) THEN
            SELECT COUNT(*)
            INTO v_dup_links
            FROM (
                SELECT report_id, entry_id, COALESCE(question_index, 0), student_id
                FROM public.report_students
                GROUP BY 1, 2, 3, 4
                HAVING COUNT(*) > 1
            ) dup_rs;

            IF v_dup_links > 0 THEN
                RAISE EXCEPTION 'Ditemukan % kelompok duplikat pada public.report_students untuk (report_id, entry_id, question_index, student_id).', v_dup_links
                    USING ERRCODE = 'P0001';
            END IF;

            SELECT COUNT(*)
            INTO v_null_qidx
            FROM public.report_students
            WHERE question_index IS NULL;

            IF v_null_qidx > 0 THEN
                RAISE NOTICE '[SIBAHAR 20261212] Menemukan % baris report_students dengan question_index NULL; akan dinormalisasi ke 0.', v_null_qidx;
            END IF;
        ELSE
            SELECT COUNT(*)
            INTO v_dup_links
            FROM (
                SELECT report_id, entry_id, student_id
                FROM public.report_students
                GROUP BY 1, 2, 3
                HAVING COUNT(*) > 1
            ) dup_rs_legacy;

            IF v_dup_links > 0 THEN
                RAISE EXCEPTION 'Ditemukan % kelompok duplikat pada public.report_students untuk (report_id, entry_id, student_id).', v_dup_links
                    USING ERRCODE = 'P0001';
            END IF;
        END IF;
    END IF;
END $$;

-- 3. PENYELARASAN STRUKTUR TABEL INTI
-- A. public.profiles
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    full_name TEXT NOT NULL,
    email TEXT NOT NULL UNIQUE,
    role user_role_type NOT NULL DEFAULT 'guru',
    jabatan TEXT,
    nip TEXT,
    phone TEXT,
    department TEXT DEFAULT 'Sekolah Rakyat Terintegerasi 1 Sumedang',
    avatar_initials TEXT DEFAULT 'SR',
    avatar_url TEXT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS full_name TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS email TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS role user_role_type NOT NULL DEFAULT 'guru';
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS jabatan TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS nip TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS phone TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS department TEXT DEFAULT 'Sekolah Rakyat Terintegerasi 1 Sumedang';
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS avatar_initials TEXT DEFAULT 'SR';
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS avatar_url TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS is_active BOOLEAN NOT NULL DEFAULT true;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now());
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now());

UPDATE public.profiles SET is_active = true WHERE is_active IS NULL;
ALTER TABLE public.profiles ALTER COLUMN is_active SET DEFAULT true;
ALTER TABLE public.profiles ALTER COLUMN is_active SET NOT NULL;

CREATE INDEX IF NOT EXISTS idx_profiles_role ON public.profiles(role);
CREATE INDEX IF NOT EXISTS idx_profiles_email ON public.profiles(email);
CREATE INDEX IF NOT EXISTS idx_profiles_active ON public.profiles(is_active);

-- B. public.report_categories
CREATE TABLE IF NOT EXISTS public.report_categories (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    category_name TEXT NOT NULL UNIQUE,
    code TEXT NOT NULL UNIQUE,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

INSERT INTO public.report_categories (code, category_name, description)
VALUES
    ('kategori_1', 'Tata Tertib, Relasi & Prilaku, Adaptasi dan Motivasi, Kedisiplinan', 'Pembinaan kedisiplinan dan hubungan antar santri/siswa'),
    ('kategori_2', 'Tata Tertib & Perundungan, Kekerasan & Relasi, Kesehatan dan Psikologis, Pendikan & Kehadiran', 'Penanganan kasus relasi dan kesehatan mental'),
    ('kategori_3', 'Keselamatan & Kekerasan, Hukum & Perlindungan, Kesehatan & Keselamatan Diri, Ruang Digital & Nilai', 'Keamanan dan keselamatan darurat'),
    ('kegiatan_asrama', 'Kegiatan Asrama & Kebersihan Kamar', 'Piket kamar dan ketertiban asrama'),
    ('pengasuhan', 'Pengasuhan & Bimbingan Karakter', 'Pendampingan wali asuh'),
    ('pembelajaran', 'Kegiatan Pembelajaran & Kelas', 'Akademik dan presensi sekolah'),
    ('keamanan_lingkungan', 'Keamanan & Ketertiban Lingkungan', 'Patroli dan pos jaga sekolah'),
    ('nihil', 'Nihil', 'Laporan nihil tanpa kejadian khusus / situasi kondusif')
ON CONFLICT (code) DO NOTHING;

-- C. public.reports
CREATE TABLE IF NOT EXISTS public.reports (
    id TEXT PRIMARY KEY,
    user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    user_role user_role_type NOT NULL,
    title TEXT NOT NULL,
    category TEXT NOT NULL,
    custom_category TEXT,
    priority TEXT NOT NULL DEFAULT 'sedang',
    description TEXT NOT NULL,
    incident_date DATE NOT NULL DEFAULT CURRENT_DATE,
    shift TEXT,
    location TEXT,
    status TEXT NOT NULL DEFAULT 'menunggu',
    reporter_name TEXT NOT NULL,
    reporter_email TEXT,
    reporter_dept TEXT,
    reporter_nip TEXT,
    pic_name TEXT,
    pic_role TEXT,
    pic_nip TEXT,
    assigned_to TEXT,
    attachment_url TEXT,
    attachments JSONB DEFAULT '[]'::jsonb,
    logs JSONB DEFAULT '[]'::jsonb,
    reporter_signature TEXT,
    jenjang TEXT,
    entries JSONB DEFAULT '[]'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

ALTER TABLE public.reports ADD COLUMN IF NOT EXISTS reporter_signature TEXT;
ALTER TABLE public.reports ADD COLUMN IF NOT EXISTS jenjang TEXT;
ALTER TABLE public.reports ADD COLUMN IF NOT EXISTS entries JSONB DEFAULT '[]'::jsonb;
ALTER TABLE public.reports ADD COLUMN IF NOT EXISTS custom_category TEXT;
ALTER TABLE public.reports ADD COLUMN IF NOT EXISTS shift TEXT;

ALTER TABLE public.reports ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.reports DROP CONSTRAINT IF EXISTS reports_user_id_fkey;
ALTER TABLE public.reports
    ADD CONSTRAINT reports_user_id_fkey
    FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_reports_user_id ON public.reports(user_id);
CREATE INDEX IF NOT EXISTS idx_reports_jenjang ON public.reports(jenjang);
CREATE INDEX IF NOT EXISTS idx_reports_incident_date ON public.reports(incident_date DESC);
CREATE INDEX IF NOT EXISTS idx_reports_shift ON public.reports(shift);
CREATE INDEX IF NOT EXISTS idx_reports_category ON public.reports(category);
CREATE INDEX IF NOT EXISTS idx_reports_status ON public.reports(status);
CREATE INDEX IF NOT EXISTS idx_reports_priority ON public.reports(priority);
CREATE INDEX IF NOT EXISTS idx_reports_created_at ON public.reports(created_at DESC);

-- D. public.notifications
CREATE TABLE IF NOT EXISTS public.notifications (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    recipient_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
    recipient_role user_role_type,
    report_id TEXT REFERENCES public.reports(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    is_read BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_notifications_recipient ON public.notifications(recipient_id);
CREATE INDEX IF NOT EXISTS idx_notifications_role ON public.notifications(recipient_role);
CREATE INDEX IF NOT EXISTS idx_notifications_read ON public.notifications(is_read);

-- E. public.audit_logs
CREATE TABLE IF NOT EXISTS public.audit_logs (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    user_role TEXT,
    user_name TEXT,
    action TEXT NOT NULL,
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    details JSONB,
    ip_address TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_audit_logs_user ON public.audit_logs(user_id);
CREATE INDEX IF NOT EXISTS idx_audit_logs_action ON public.audit_logs(action);
CREATE INDEX IF NOT EXISTS idx_audit_logs_created ON public.audit_logs(created_at DESC);

-- F. public.students & public.report_students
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

ALTER TABLE public.students ADD COLUMN IF NOT EXISTS full_name TEXT;
ALTER TABLE public.students ADD COLUMN IF NOT EXISTS gender TEXT;
ALTER TABLE public.students ADD COLUMN IF NOT EXISTS jenjang TEXT;
ALTER TABLE public.students ADD COLUMN IF NOT EXISTS kelas TEXT;
ALTER TABLE public.students ADD COLUMN IF NOT EXISTS is_active BOOLEAN DEFAULT true;
ALTER TABLE public.students ADD COLUMN IF NOT EXISTS created_by UUID;
ALTER TABLE public.students ADD COLUMN IF NOT EXISTS updated_by UUID;
ALTER TABLE public.students ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT timezone('utc'::text, now());
ALTER TABLE public.students ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT timezone('utc'::text, now());
ALTER TABLE public.students ADD COLUMN IF NOT EXISTS normalized_name TEXT GENERATED ALWAYS AS (LOWER(REGEXP_REPLACE(TRIM(full_name), '\s+', ' ', 'g'))) STORED;
ALTER TABLE public.students ADD COLUMN IF NOT EXISTS normalized_kelas TEXT GENERATED ALWAYS AS (LOWER(REGEXP_REPLACE(TRIM(kelas), '\s+', ' ', 'g'))) STORED;

UPDATE public.students SET is_active = true WHERE is_active IS NULL;
UPDATE public.students SET created_at = timezone('utc'::text, now()) WHERE created_at IS NULL;
UPDATE public.students SET updated_at = timezone('utc'::text, now()) WHERE updated_at IS NULL;

ALTER TABLE public.students ALTER COLUMN full_name SET NOT NULL;
ALTER TABLE public.students ALTER COLUMN gender SET NOT NULL;
ALTER TABLE public.students ALTER COLUMN jenjang SET NOT NULL;
ALTER TABLE public.students ALTER COLUMN kelas SET NOT NULL;
ALTER TABLE public.students ALTER COLUMN is_active SET DEFAULT true;
ALTER TABLE public.students ALTER COLUMN is_active SET NOT NULL;
ALTER TABLE public.students ALTER COLUMN created_at SET DEFAULT timezone('utc'::text, now());
ALTER TABLE public.students ALTER COLUMN created_at SET NOT NULL;
ALTER TABLE public.students ALTER COLUMN updated_at SET DEFAULT timezone('utc'::text, now());
ALTER TABLE public.students ALTER COLUMN updated_at SET NOT NULL;

ALTER TABLE public.students DROP CONSTRAINT IF EXISTS students_full_name_check;
ALTER TABLE public.students ADD CONSTRAINT students_full_name_check CHECK (NULLIF(TRIM(full_name), '') IS NOT NULL);
ALTER TABLE public.students DROP CONSTRAINT IF EXISTS students_gender_check;
ALTER TABLE public.students ADD CONSTRAINT students_gender_check CHECK (gender IN ('Laki-laki', 'Perempuan'));
ALTER TABLE public.students DROP CONSTRAINT IF EXISTS students_jenjang_check;
ALTER TABLE public.students ADD CONSTRAINT students_jenjang_check CHECK (jenjang IN ('SRD', 'SRMP', 'SRMA'));
ALTER TABLE public.students DROP CONSTRAINT IF EXISTS students_kelas_check;
ALTER TABLE public.students ADD CONSTRAINT students_kelas_check CHECK (NULLIF(TRIM(kelas), '') IS NOT NULL);

ALTER TABLE public.students DROP CONSTRAINT IF EXISTS students_created_by_fkey;
ALTER TABLE public.students
    ADD CONSTRAINT students_created_by_fkey
    FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE public.students DROP CONSTRAINT IF EXISTS students_updated_by_fkey;
ALTER TABLE public.students
    ADD CONSTRAINT students_updated_by_fkey
    FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

DO $$
DECLARE
    v_dup_students_post BIGINT := 0;
BEGIN
    SELECT COUNT(*)
    INTO v_dup_students_post
    FROM (
        SELECT normalized_name, gender, jenjang, normalized_kelas
        FROM public.students
        GROUP BY 1, 2, 3, 4
        HAVING COUNT(*) > 1
    ) dup_sp;

    IF v_dup_students_post > 0 THEN
        RAISE EXCEPTION 'Ditemukan % kelompok duplikat identitas pada public.students sebelum pembuatan idx_students_unique_identity.', v_dup_students_post
            USING ERRCODE = 'P0001';
    END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS idx_students_unique_identity
    ON public.students(normalized_name, gender, jenjang, normalized_kelas);
CREATE INDEX IF NOT EXISTS idx_students_jenjang_active
    ON public.students(jenjang, is_active);
CREATE INDEX IF NOT EXISTS idx_students_active_name
    ON public.students(is_active, full_name);

CREATE TABLE IF NOT EXISTS public.report_students (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    report_id TEXT NOT NULL CHECK (NULLIF(TRIM(report_id), '') IS NOT NULL),
    report_number_snapshot TEXT,
    report_title_snapshot TEXT,
    report_status_snapshot TEXT NOT NULL DEFAULT 'menunggu',
    entry_id TEXT NOT NULL CHECK (NULLIF(TRIM(entry_id), '') IS NOT NULL),
    question_index INTEGER NOT NULL DEFAULT 0,
    question_entry_id TEXT,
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
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    CONSTRAINT chk_report_students_custom_category CHECK (
        incident_category <> 'Lainnya'
        OR NULLIF(TRIM(COALESCE(custom_category, '')), '') IS NOT NULL
    ),
    CONSTRAINT chk_report_students_question_index_range CHECK (
        question_index BETWEEN 0 AND 10
    ),
    CONSTRAINT chk_report_students_question_entry_id_consistency CHECK (
        (question_index = 0 AND question_entry_id IS NULL)
        OR (
            question_index BETWEEN 1 AND 10
            AND question_entry_id = (entry_id || '::q' || question_index::TEXT)
        )
    )
);

ALTER TABLE public.report_students
    ADD COLUMN IF NOT EXISTS report_number_snapshot TEXT,
    ADD COLUMN IF NOT EXISTS report_title_snapshot TEXT,
    ADD COLUMN IF NOT EXISTS report_status_snapshot TEXT NOT NULL DEFAULT 'menunggu',
    ADD COLUMN IF NOT EXISTS question_index INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS question_entry_id TEXT,
    ADD COLUMN IF NOT EXISTS custom_category TEXT,
    ADD COLUMN IF NOT EXISTS shift TEXT;

DO $$
DECLARE
    v_is_nullable TEXT;
    v_has_nulls BOOLEAN;
BEGIN
    SELECT is_nullable
    INTO v_is_nullable
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'report_students'
      AND column_name = 'question_index';

    IF v_is_nullable = 'YES' THEN
        SELECT EXISTS (
            SELECT 1
            FROM public.report_students
            WHERE question_index IS NULL
        ) INTO v_has_nulls;

        IF v_has_nulls THEN
            PERFORM pg_catalog.set_config('sibahar.internal_backfill', '1', true);
            BEGIN
                UPDATE public.report_students
                SET question_index = 0
                WHERE question_index IS NULL;
            EXCEPTION WHEN OTHERS THEN
                PERFORM pg_catalog.set_config('sibahar.internal_backfill', '0', true);
                RAISE;
            END;
            PERFORM pg_catalog.set_config('sibahar.internal_backfill', '0', true);
        END IF;

        ALTER TABLE public.report_students
            ALTER COLUMN question_index SET DEFAULT 0,
            ALTER COLUMN question_index SET NOT NULL;
    END IF;
END $$;

ALTER TABLE public.report_students
    ALTER COLUMN reporter_id DROP NOT NULL,
    ALTER COLUMN created_at SET DEFAULT pg_catalog.now(),
    ALTER COLUMN updated_at SET DEFAULT pg_catalog.now();

ALTER TABLE public.report_students
    DROP CONSTRAINT IF EXISTS chk_report_students_question_index_range;
ALTER TABLE public.report_students
    ADD CONSTRAINT chk_report_students_question_index_range CHECK (
        question_index BETWEEN 0 AND 10
    );

ALTER TABLE public.report_students
    DROP CONSTRAINT IF EXISTS chk_report_students_question_entry_id_consistency;
ALTER TABLE public.report_students
    ADD CONSTRAINT chk_report_students_question_entry_id_consistency CHECK (
        (question_index = 0 AND question_entry_id IS NULL)
        OR (
            question_index BETWEEN 1 AND 10
            AND question_entry_id = (entry_id || '::q' || question_index::TEXT)
        )
    );

-- Kebijakan Opsi B: penghapusan laporan selesai tidak boleh menghapus snapshot riwayat siswa,
-- sedangkan penghapusan siswa oleh Admin aktif menghapus riwayat siswa terkait secara cascade.
ALTER TABLE public.report_students
    DROP CONSTRAINT IF EXISTS report_students_report_id_fkey;

ALTER TABLE public.report_students
    DROP CONSTRAINT IF EXISTS report_students_student_id_fkey;
ALTER TABLE public.report_students
    ADD CONSTRAINT report_students_student_id_fkey
    FOREIGN KEY (student_id) REFERENCES public.students(id) ON DELETE CASCADE;

ALTER TABLE public.report_students
    DROP CONSTRAINT IF EXISTS report_students_reporter_id_fkey;
ALTER TABLE public.report_students
    ADD CONSTRAINT report_students_reporter_id_fkey
    FOREIGN KEY (reporter_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

DROP INDEX IF EXISTS public.idx_report_students_unique_link;
CREATE UNIQUE INDEX IF NOT EXISTS idx_report_students_unique_link
    ON public.report_students(report_id, entry_id, question_index, student_id);
CREATE INDEX IF NOT EXISTS idx_report_students_question_entry_id
    ON public.report_students(question_entry_id)
    WHERE question_entry_id IS NOT NULL;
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

-- 4. RLS & HAK AKSES TABEL (GRANT / REVOKE KETAT)
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.students ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_students ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.profiles FROM anon, public;
REVOKE ALL ON public.report_categories FROM anon, public;
REVOKE ALL ON public.reports FROM anon, public;
REVOKE ALL ON public.notifications FROM anon, public;
REVOKE ALL ON public.audit_logs FROM anon, public;
REVOKE ALL ON public.students FROM anon, public;
REVOKE ALL ON public.report_students FROM anon, public;

GRANT SELECT, INSERT, UPDATE ON public.profiles TO authenticated;
REVOKE DELETE ON public.profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.report_categories TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.reports TO authenticated;
GRANT SELECT, UPDATE ON public.notifications TO authenticated;
REVOKE INSERT, DELETE ON public.notifications FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.audit_logs TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.audit_logs FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.students TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.report_students TO authenticated;
REVOKE DELETE ON public.report_students FROM PUBLIC, anon, authenticated;

-- 5. FUNGSI HELPER, KEAMANAN, TRIGGER & RPC (OWNER TO postgres, SET search_path = '')
CREATE OR REPLACE FUNCTION public.is_user_active()
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    RETURN EXISTS (
        SELECT 1 FROM public.profiles
        WHERE id = auth.uid() AND is_active = true
    );
END;
$$;

ALTER FUNCTION public.is_user_active() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.is_user_active() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_user_active() TO authenticated;

CREATE OR REPLACE FUNCTION public.is_kepala_sekolah()
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    RETURN EXISTS (
        SELECT 1 FROM public.profiles
        WHERE id = auth.uid()
          AND role = 'kepala_sekolah'::public.user_role_type
          AND is_active = true
    );
END;
$$;

ALTER FUNCTION public.is_kepala_sekolah() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.is_kepala_sekolah() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_kepala_sekolah() TO authenticated;

CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    RETURN EXISTS (
        SELECT 1 FROM public.profiles
        WHERE id = auth.uid()
          AND role = 'admin'::public.user_role_type
          AND is_active = true
    );
END;
$$;

ALTER FUNCTION public.is_admin() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;

CREATE OR REPLACE FUNCTION public.protect_profile_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    was_active_admin BOOLEAN;
    will_be_active_admin BOOLEAN;
    remaining_active_admins BIGINT;
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NOT (
            COALESCE(auth.role(), '') = 'service_role'
            OR (auth.uid() IS NULL AND session_user IN ('postgres', 'supabase_admin', 'service_role', 'supabase_auth_admin'))
            OR public.is_admin()
        ) THEN
            RAISE EXCEPTION 'Akses ditolak: pembuatan profil hanya diperbolehkan melalui Administrator atau mekanisme backend tepercaya.'
                USING ERRCODE = '42501';
        END IF;
        NEW.created_at := COALESCE(NEW.created_at, pg_catalog.timezone('utc'::text, pg_catalog.now()));
        NEW.updated_at := pg_catalog.timezone('utc'::text, pg_catalog.now());
        RETURN NEW;
    END IF;

    IF TG_OP = 'DELETE' THEN
        IF OLD.role::text = 'admin' AND OLD.is_active IS TRUE THEN
            PERFORM pg_catalog.pg_advisory_xact_lock(8842091736451201::BIGINT);

            SELECT COUNT(*)
            INTO remaining_active_admins
            FROM public.profiles
            WHERE role = 'admin'::public.user_role_type
              AND is_active = true
              AND id <> OLD.id;

            IF remaining_active_admins < 1 THEN
                RAISE EXCEPTION 'Operasi ditolak: sistem harus memiliki minimal satu akun Administrator aktif.'
                    USING ERRCODE = 'P0001';
            END IF;
        END IF;
        RETURN OLD;
    END IF;

    IF NOT (
        COALESCE(auth.role(), '') = 'service_role'
        OR (auth.uid() IS NULL AND session_user IN ('postgres', 'supabase_admin', 'service_role'))
        OR public.is_admin()
    ) THEN
        NEW.role := OLD.role;
        NEW.is_active := OLD.is_active;
        NEW.email := OLD.email;
    END IF;

    NEW.id := OLD.id;
    NEW.created_at := OLD.created_at;

    was_active_admin := (OLD.role::text = 'admin' AND OLD.is_active IS TRUE);
    will_be_active_admin := (NEW.role::text = 'admin' AND NEW.is_active IS TRUE);

    IF was_active_admin AND NOT will_be_active_admin THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(8842091736451201::BIGINT);

        SELECT COUNT(*)
        INTO remaining_active_admins
        FROM public.profiles
        WHERE role = 'admin'::public.user_role_type
          AND is_active = true
          AND id <> OLD.id;

        IF remaining_active_admins < 1 THEN
            RAISE EXCEPTION 'Operasi ditolak: sistem harus memiliki minimal satu akun Administrator aktif.'
                USING ERRCODE = 'P0001';
        END IF;
    END IF;

    NEW.updated_at := pg_catalog.timezone('utc'::text, pg_catalog.now());
    RETURN NEW;
END;
$$;

ALTER FUNCTION public.protect_profile_fields() OWNER TO postgres;

DROP TRIGGER IF EXISTS trg_protect_profile_fields ON public.profiles;
CREATE TRIGGER trg_protect_profile_fields
    BEFORE INSERT OR UPDATE OR DELETE ON public.profiles
    FOR EACH ROW EXECUTE FUNCTION public.protect_profile_fields();

REVOKE ALL ON FUNCTION public.protect_profile_fields() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.protect_reports_followup_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    actor_profile RECORD;
    is_privileged_backend BOOLEAN;
    is_trusted_fk_set_null BOOLEAN;
    old_status TEXT;
    new_status TEXT;
BEGIN
    IF TG_TABLE_SCHEMA <> 'public' OR TG_TABLE_NAME <> 'reports' OR TG_OP <> 'UPDATE' THEN
        RAISE EXCEPTION 'Fungsi proteksi pembaruan laporan hanya boleh dipanggil dari trigger UPDATE public.reports.';
    END IF;

    is_privileged_backend := (
        COALESCE(auth.role(), '') = 'service_role'
        OR (auth.uid() IS NULL AND session_user IN ('postgres', 'supabase_admin', 'service_role'))
    );

    -- Kenali secara ketat pembaruan FK ON DELETE SET NULL saat profil pemilik dihapus:
    -- 1. Terjadi dalam trigger bersarang (pg_trigger_depth() > 1, berasal dari RI FK trigger profiles).
    -- 2. Hanya user_id yang berubah dari non-NULL menjadi NULL; seluruh kolom lain tidak berubah.
    -- 3. Baris profil OLD.user_id benar-benar sudah terhapus di public.profiles dalam transaksi ini.
    -- 4. Berasal dari backend tepercaya atau penghapusan profil oleh Admin aktif tervalidasi.
    is_trusted_fk_set_null := (
        pg_catalog.pg_trigger_depth() > 1
        AND OLD.user_id IS NOT NULL
        AND NEW.user_id IS NULL
        AND NOT EXISTS (
            SELECT 1
            FROM public.profiles p_del
            WHERE p_del.id = OLD.user_id
        )
        AND (
            is_privileged_backend
            OR (auth.uid() IS NULL AND session_user = 'supabase_auth_admin')
            OR (
                auth.uid() IS NOT NULL
                AND auth.uid() IS DISTINCT FROM OLD.user_id
                AND pg_catalog.current_setting('sibahar.internal_profile_delete', true) = '1'
                AND pg_catalog.current_setting('sibahar.internal_profile_delete_target_id', true) = OLD.user_id::TEXT
                AND pg_catalog.current_setting('sibahar.internal_profile_delete_actor_id', true) = auth.uid()::TEXT
                AND EXISTS (
                    SELECT 1
                    FROM public.profiles adm
                    WHERE adm.id = auth.uid()
                      AND adm.role = 'admin'::public.user_role_type
                      AND adm.is_active = true
                )
            )
        )
        AND NEW.id IS NOT DISTINCT FROM OLD.id
        AND NEW.user_role IS NOT DISTINCT FROM OLD.user_role
        AND NEW.title IS NOT DISTINCT FROM OLD.title
        AND NEW.category IS NOT DISTINCT FROM OLD.category
        AND NEW.custom_category IS NOT DISTINCT FROM OLD.custom_category
        AND NEW.priority IS NOT DISTINCT FROM OLD.priority
        AND NEW.description IS NOT DISTINCT FROM OLD.description
        AND NEW.incident_date IS NOT DISTINCT FROM OLD.incident_date
        AND NEW.shift IS NOT DISTINCT FROM OLD.shift
        AND NEW.location IS NOT DISTINCT FROM OLD.location
        AND NEW.status IS NOT DISTINCT FROM OLD.status
        AND NEW.reporter_name IS NOT DISTINCT FROM OLD.reporter_name
        AND NEW.reporter_email IS NOT DISTINCT FROM OLD.reporter_email
        AND NEW.reporter_dept IS NOT DISTINCT FROM OLD.reporter_dept
        AND NEW.reporter_nip IS NOT DISTINCT FROM OLD.reporter_nip
        AND NEW.pic_name IS NOT DISTINCT FROM OLD.pic_name
        AND NEW.pic_role IS NOT DISTINCT FROM OLD.pic_role
        AND NEW.pic_nip IS NOT DISTINCT FROM OLD.pic_nip
        AND NEW.assigned_to IS NOT DISTINCT FROM OLD.assigned_to
        AND NEW.attachment_url IS NOT DISTINCT FROM OLD.attachment_url
        AND NEW.attachments IS NOT DISTINCT FROM OLD.attachments
        AND NEW.logs IS NOT DISTINCT FROM OLD.logs
        AND NEW.reporter_signature IS NOT DISTINCT FROM OLD.reporter_signature
        AND NEW.jenjang IS NOT DISTINCT FROM OLD.jenjang
        AND NEW.entries IS NOT DISTINCT FROM OLD.entries
        AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
        AND NEW.updated_at IS NOT DISTINCT FROM OLD.updated_at
    );

    IF is_trusted_fk_set_null THEN
        RETURN NEW;
    END IF;

    IF is_privileged_backend THEN
        NEW.updated_at := COALESCE(NEW.updated_at, pg_catalog.timezone('utc'::text, pg_catalog.now()));
        RETURN NEW;
    END IF;

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Akses ditolak: sesi autentikasi tidak ditemukan.'
            USING ERRCODE = '42501';
    END IF;

    SELECT id, role, is_active
    INTO actor_profile
    FROM public.profiles
    WHERE id = auth.uid();

    IF actor_profile.id IS NULL OR actor_profile.is_active IS NOT TRUE THEN
        RAISE EXCEPTION 'Akses ditolak: akun pengguna tidak aktif atau profil tidak ditemukan.'
            USING ERRCODE = '42501';
    END IF;

    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
        RAISE EXCEPTION 'Identitas dasar laporan (id, user_id, created_at) bersifat permanen dan tidak dapat diubah.'
            USING ERRCODE = '42501';
    END IF;

    IF OLD.user_id = auth.uid() THEN
        NEW.updated_at := COALESCE(NEW.updated_at, pg_catalog.timezone('utc'::text, pg_catalog.now()));
        RETURN NEW;
    END IF;

    IF actor_profile.role::text <> 'kepala_sekolah' THEN
        RAISE EXCEPTION 'Akses ditolak: Anda hanya dapat mengubah laporan milik Anda sendiri.'
            USING ERRCODE = '42501';
    END IF;

    old_status := COALESCE(NULLIF(pg_catalog.btrim(COALESCE(OLD.status, '')), ''), 'menunggu');
    new_status := COALESCE(NULLIF(pg_catalog.btrim(COALESCE(NEW.status, '')), ''), 'menunggu');

    IF old_status = 'draft' OR new_status = 'draft' THEN
        RAISE EXCEPTION 'Akses ditolak: Kepala Sekolah tidak dapat mengakses atau mengubah status draft laporan milik pengguna lain.'
            USING ERRCODE = '42501';
    END IF;

    IF NEW.status IS NULL OR NEW.status NOT IN ('menunggu', 'diproses', 'selesai', 'ditolak') THEN
        RAISE EXCEPTION 'Status tindak lanjut laporan tidak valid.'
            USING ERRCODE = 'P0001';
    END IF;

    IF NEW.user_role IS DISTINCT FROM OLD.user_role
       OR NEW.title IS DISTINCT FROM OLD.title
       OR NEW.category IS DISTINCT FROM OLD.category
       OR NEW.custom_category IS DISTINCT FROM OLD.custom_category
       OR NEW.priority IS DISTINCT FROM OLD.priority
       OR NEW.description IS DISTINCT FROM OLD.description
       OR NEW.incident_date IS DISTINCT FROM OLD.incident_date
       OR NEW.shift IS DISTINCT FROM OLD.shift
       OR NEW.location IS DISTINCT FROM OLD.location
       OR NEW.reporter_name IS DISTINCT FROM OLD.reporter_name
       OR NEW.reporter_email IS DISTINCT FROM OLD.reporter_email
       OR NEW.reporter_dept IS DISTINCT FROM OLD.reporter_dept
       OR NEW.reporter_nip IS DISTINCT FROM OLD.reporter_nip
       OR NEW.pic_name IS DISTINCT FROM OLD.pic_name
       OR NEW.pic_role IS DISTINCT FROM OLD.pic_role
       OR NEW.pic_nip IS DISTINCT FROM OLD.pic_nip
       OR NEW.attachment_url IS DISTINCT FROM OLD.attachment_url
       OR NEW.attachments IS DISTINCT FROM OLD.attachments
       OR NEW.reporter_signature IS DISTINCT FROM OLD.reporter_signature
       OR NEW.jenjang IS DISTINCT FROM OLD.jenjang
       OR NEW.entries IS DISTINCT FROM OLD.entries THEN
        RAISE EXCEPTION 'Akses ditolak: Kepala Sekolah hanya dapat memperbarui kolom tindak lanjut (status, logs, assigned_to, updated_at) pada laporan milik pengguna lain.'
            USING ERRCODE = '42501';
    END IF;

    NEW.updated_at := COALESCE(NEW.updated_at, pg_catalog.timezone('utc'::text, pg_catalog.now()));
    RETURN NEW;
END;
$$;

ALTER FUNCTION public.protect_reports_followup_fields() OWNER TO postgres;

DROP TRIGGER IF EXISTS trg_protect_reports_followup_fields ON public.reports;
CREATE TRIGGER trg_protect_reports_followup_fields
    BEFORE UPDATE ON public.reports
    FOR EACH ROW EXECUTE FUNCTION public.protect_reports_followup_fields();

REVOKE ALL ON FUNCTION public.protect_reports_followup_fields() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.protect_audit_logs_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    is_trusted_writer BOOLEAN;
BEGIN
    IF TG_TABLE_SCHEMA <> 'public' OR TG_TABLE_NAME <> 'audit_logs' OR TG_OP <> 'INSERT' THEN
        RAISE EXCEPTION 'Fungsi proteksi audit_logs hanya boleh dipanggil dari trigger INSERT public.audit_logs.';
    END IF;

    is_trusted_writer := (
        COALESCE(auth.role(), '') = 'service_role'
        OR current_user IN ('postgres', 'supabase_admin', 'service_role')
        OR (auth.uid() IS NULL AND session_user IN ('postgres', 'supabase_admin', 'service_role'))
    );

    IF NOT is_trusted_writer THEN
        RAISE EXCEPTION 'Akses ditolak: pencatatan audit_logs hanya diperbolehkan melalui trigger database atau layanan backend tepercaya.'
            USING ERRCODE = '42501';
    END IF;

    NEW.created_at := COALESCE(NEW.created_at, pg_catalog.timezone('utc'::text, pg_catalog.now()));
    RETURN NEW;
END;
$$;

ALTER FUNCTION public.protect_audit_logs_insert() OWNER TO postgres;

DROP TRIGGER IF EXISTS trg_protect_audit_logs_insert ON public.audit_logs;
CREATE TRIGGER trg_protect_audit_logs_insert
    BEFORE INSERT ON public.audit_logs
    FOR EACH ROW EXECUTE FUNCTION public.protect_audit_logs_insert();

REVOKE ALL ON FUNCTION public.protect_audit_logs_insert() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.notify_kepala_sekolah_on_report()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF NEW.status <> 'draft' THEN
        INSERT INTO public.notifications (
            recipient_role,
            report_id,
            title,
            message,
            is_read
        )
        VALUES (
            'kepala_sekolah'::public.user_role_type,
            NEW.id,
            'Laporan Baru: ' || NEW.reporter_name || ' (' || NEW.user_role::text || ')',
            'Tiket #' || NEW.id || ' - "' || pg_catalog.substring(NEW.title, 1, 60) || '" telah diajukan dan masuk ke antrean verifikasi.',
            false
        );
    END IF;
    RETURN NEW;
END;
$$;

ALTER FUNCTION public.notify_kepala_sekolah_on_report() OWNER TO postgres;

DROP TRIGGER IF EXISTS on_report_inserted ON public.reports;
CREATE TRIGGER on_report_inserted
    AFTER INSERT ON public.reports
    FOR EACH ROW EXECUTE FUNCTION public.notify_kepala_sekolah_on_report();

REVOKE ALL ON FUNCTION public.notify_kepala_sekolah_on_report() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.audit_report_lifecycle()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    actor_profile RECORD;
    actor_user_id UUID;
    actor_user_role TEXT;
    actor_user_name TEXT;
    changed_fields TEXT[] := ARRAY[]::TEXT[];
    status_changed BOOLEAN := FALSE;
    old_logs_len INTEGER := 0;
    new_logs_len INTEGER := 0;
    logs_prefix_preserved BOOLEAN := FALSE;
    latest_log JSONB := NULL;
    latest_note TEXT := NULL;
    latest_log_action TEXT := '';
    status_details JSONB;
BEGIN
    IF TG_TABLE_SCHEMA <> 'public' OR TG_TABLE_NAME <> 'reports' OR TG_OP NOT IN ('INSERT', 'UPDATE', 'DELETE') THEN
        RAISE EXCEPTION 'Fungsi audit laporan hanya boleh dipanggil dari trigger AFTER INSERT/UPDATE/DELETE public.reports.';
    END IF;

    IF auth.uid() IS NOT NULL THEN
        SELECT id, full_name, email, role, is_active
        INTO actor_profile
        FROM public.profiles
        WHERE id = auth.uid();

        IF actor_profile.id IS NULL
           OR actor_profile.id IS DISTINCT FROM auth.uid()
           OR actor_profile.is_active IS NOT TRUE THEN
            RAISE EXCEPTION 'Akses ditolak: profil pelaku tidak ditemukan atau tidak aktif untuk pencatatan audit laporan.'
                USING ERRCODE = '42501';
        END IF;

        actor_user_id := actor_profile.id;
        actor_user_role := actor_profile.role::text;
        actor_user_name := COALESCE(
            NULLIF(pg_catalog.btrim(actor_profile.full_name), ''),
            NULLIF(pg_catalog.btrim(actor_profile.email), ''),
            'Pengguna'
        );
    ELSE
        actor_user_id := NULL;
        actor_user_role := CASE
            WHEN COALESCE(auth.role(), '') = 'service_role' THEN 'service_role'
            ELSE current_user
        END;
        actor_user_name := CASE
            WHEN COALESCE(auth.role(), '') = 'service_role' THEN 'Supabase Service Role'
            ELSE 'System (' || current_user || ')'
        END;
    END IF;

    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.audit_logs (
            user_id,
            user_role,
            user_name,
            action,
            entity_type,
            entity_id,
            details,
            created_at
        )
        VALUES (
            actor_user_id,
            actor_user_role,
            actor_user_name,
            'CREATE_REPORT',
            'reports',
            NEW.id,
            pg_catalog.jsonb_build_object(
                'title', NEW.title,
                'category', NEW.category,
                'priority', NEW.priority,
                'status', NEW.status
            ),
            pg_catalog.timezone('utc'::text, pg_catalog.now())
        );
        RETURN NEW;
    END IF;

    IF TG_OP = 'DELETE' THEN
        INSERT INTO public.audit_logs (
            user_id,
            user_role,
            user_name,
            action,
            entity_type,
            entity_id,
            details,
            created_at
        )
        VALUES (
            actor_user_id,
            actor_user_role,
            actor_user_name,
            'DELETE_REPORT',
            'reports',
            OLD.id,
            pg_catalog.jsonb_build_object(
                'title', OLD.title,
                'status', OLD.status,
                'ownerId', OLD.user_id,
                'incidentDate', OLD.incident_date
            ),
            pg_catalog.timezone('utc'::text, pg_catalog.now())
        );
        RETURN OLD;
    END IF;

    IF NEW.user_id IS DISTINCT FROM OLD.user_id AND NEW.user_id IS NOT NULL THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'user_id');
    END IF;
    IF NEW.user_role IS DISTINCT FROM OLD.user_role THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'user_role');
    END IF;
    IF NEW.title IS DISTINCT FROM OLD.title THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'title');
    END IF;
    IF NEW.category IS DISTINCT FROM OLD.category THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'category');
    END IF;
    IF NEW.custom_category IS DISTINCT FROM OLD.custom_category THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'custom_category');
    END IF;
    IF NEW.priority IS DISTINCT FROM OLD.priority THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'priority');
    END IF;
    IF NEW.description IS DISTINCT FROM OLD.description THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'description');
    END IF;
    IF NEW.incident_date IS DISTINCT FROM OLD.incident_date THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'incident_date');
    END IF;
    IF NEW.shift IS DISTINCT FROM OLD.shift THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'shift');
    END IF;
    IF NEW.location IS DISTINCT FROM OLD.location THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'location');
    END IF;
    IF NEW.reporter_name IS DISTINCT FROM OLD.reporter_name THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'reporter_name');
    END IF;
    IF NEW.reporter_email IS DISTINCT FROM OLD.reporter_email THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'reporter_email');
    END IF;
    IF NEW.reporter_dept IS DISTINCT FROM OLD.reporter_dept THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'reporter_dept');
    END IF;
    IF NEW.reporter_nip IS DISTINCT FROM OLD.reporter_nip THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'reporter_nip');
    END IF;
    IF NEW.pic_name IS DISTINCT FROM OLD.pic_name THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'pic_name');
    END IF;
    IF NEW.pic_role IS DISTINCT FROM OLD.pic_role THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'pic_role');
    END IF;
    IF NEW.pic_nip IS DISTINCT FROM OLD.pic_nip THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'pic_nip');
    END IF;
    IF NEW.attachment_url IS DISTINCT FROM OLD.attachment_url THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'attachment_url');
    END IF;
    IF NEW.attachments IS DISTINCT FROM OLD.attachments THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'attachments');
    END IF;
    IF NEW.reporter_signature IS DISTINCT FROM OLD.reporter_signature THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'reporter_signature');
    END IF;
    IF NEW.jenjang IS DISTINCT FROM OLD.jenjang THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'jenjang');
    END IF;
    IF NEW.entries IS DISTINCT FROM OLD.entries THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'entries');
    END IF;
    IF NEW.assigned_to IS DISTINCT FROM OLD.assigned_to THEN
        changed_fields := pg_catalog.array_append(changed_fields, 'assigned_to');
    END IF;

    status_changed := (NEW.status IS DISTINCT FROM OLD.status);

    old_logs_len := CASE
        WHEN pg_catalog.jsonb_typeof(OLD.logs) = 'array' THEN pg_catalog.jsonb_array_length(OLD.logs)
        ELSE 0
    END;
    new_logs_len := CASE
        WHEN pg_catalog.jsonb_typeof(NEW.logs) = 'array' THEN pg_catalog.jsonb_array_length(NEW.logs)
        ELSE 0
    END;

    IF new_logs_len > old_logs_len THEN
        logs_prefix_preserved := (
            old_logs_len = 0
            OR (
                pg_catalog.jsonb_typeof(OLD.logs) = 'array'
                AND (
                    SELECT pg_catalog.jsonb_agg(elem ORDER BY ord)
                    FROM pg_catalog.jsonb_array_elements(NEW.logs) WITH ORDINALITY AS t(elem, ord)
                    WHERE ord <= old_logs_len
                ) = OLD.logs
            )
        );

        IF logs_prefix_preserved THEN
            latest_log := NEW.logs -> (new_logs_len - 1);
            IF pg_catalog.jsonb_typeof(latest_log) = 'object' THEN
                latest_note := NULLIF(pg_catalog.btrim(COALESCE(latest_log->>'note', '')), '');
                latest_log_action := COALESCE(pg_catalog.btrim(COALESCE(latest_log->>'action', '')), '');
            END IF;
        END IF;
    END IF;

    IF pg_catalog.cardinality(changed_fields) > 0 THEN
        INSERT INTO public.audit_logs (
            user_id,
            user_role,
            user_name,
            action,
            entity_type,
            entity_id,
            details,
            created_at
        )
        VALUES (
            actor_user_id,
            actor_user_role,
            actor_user_name,
            'UPDATE_REPORT',
            'reports',
            NEW.id,
            pg_catalog.jsonb_build_object(
                'title', NEW.title,
                'status', NEW.status,
                'changedFields', pg_catalog.to_jsonb(changed_fields)
            ),
            pg_catalog.timezone('utc'::text, pg_catalog.now())
        );
    END IF;

    IF status_changed THEN
        status_details := pg_catalog.jsonb_build_object(
            'oldStatus', OLD.status,
            'newStatus', NEW.status,
            'title', NEW.title
        );
        IF latest_note IS NOT NULL AND latest_log_action <> 'Catatan Tindak Lanjut' THEN
            status_details := status_details || pg_catalog.jsonb_build_object('note', latest_note);
        END IF;

        INSERT INTO public.audit_logs (
            user_id,
            user_role,
            user_name,
            action,
            entity_type,
            entity_id,
            details,
            created_at
        )
        VALUES (
            actor_user_id,
            actor_user_role,
            actor_user_name,
            'UPDATE_STATUS',
            'reports',
            NEW.id,
            status_details,
            pg_catalog.timezone('utc'::text, pg_catalog.now())
        );
    END IF;

    IF logs_prefix_preserved
       AND new_logs_len > old_logs_len
       AND latest_note IS NOT NULL
       AND latest_log_action = 'Catatan Tindak Lanjut' THEN
        INSERT INTO public.audit_logs (
            user_id,
            user_role,
            user_name,
            action,
            entity_type,
            entity_id,
            details,
            created_at
        )
        VALUES (
            actor_user_id,
            actor_user_role,
            actor_user_name,
            'ADD_REPORT_NOTE',
            'reports',
            NEW.id,
            pg_catalog.jsonb_build_object(
                'note', latest_note,
                'status', NEW.status,
                'title', NEW.title
            ),
            pg_catalog.timezone('utc'::text, pg_catalog.now())
        );
    END IF;

    RETURN NEW;
END;
$$;

ALTER FUNCTION public.audit_report_lifecycle() OWNER TO postgres;

DROP TRIGGER IF EXISTS trg_audit_report_lifecycle ON public.reports;
CREATE TRIGGER trg_audit_report_lifecycle
    AFTER INSERT OR UPDATE OR DELETE ON public.reports
    FOR EACH ROW EXECUTE FUNCTION public.audit_report_lifecycle();

REVOKE ALL ON FUNCTION public.audit_report_lifecycle() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.delete_user_profile(target_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    target_uuid UUID;
    locked_target_id UUID;
    caller_role public.user_role_type;
    target_role public.user_role_type;
    target_is_active BOOLEAN;
    remaining_active_admins BIGINT;
BEGIN
    IF target_id LIKE '%@%' THEN
        SELECT id INTO target_uuid FROM auth.users WHERE pg_catalog.lower(email) = pg_catalog.lower(target_id) LIMIT 1;
        IF target_uuid IS NULL THEN
            SELECT id INTO target_uuid FROM public.profiles WHERE pg_catalog.lower(email) = pg_catalog.lower(target_id) LIMIT 1;
        END IF;
        IF target_uuid IS NULL THEN
            RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Pengguna dengan email tersebut tidak ditemukan di database Supabase.');
        END IF;
    ELSE
        BEGIN
            target_uuid := target_id::UUID;
        EXCEPTION WHEN OTHERS THEN
            RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Format ID target tidak valid (harus berupa UUID atau email).');
        END;
    END IF;

    IF auth.uid() IS NULL THEN
        RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Tidak terotentikasi. Silakan login terlebih dahulu.');
    END IF;

    IF auth.uid() = target_uuid THEN
        RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Tidak dapat menghapus akun Administrator yang sedang aktif digunakan.');
    END IF;

    SELECT role INTO caller_role FROM public.profiles WHERE id = auth.uid() AND is_active = true;
    IF caller_role IS NULL OR caller_role::text <> 'admin' THEN
        RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Akses ditolak: Hanya akun Administrator yang berwenang menghapus pengguna.');
    END IF;

    SELECT id, role, is_active
    INTO locked_target_id, target_role, target_is_active
    FROM public.profiles
    WHERE id = target_uuid
    FOR UPDATE;

    PERFORM pg_catalog.pg_advisory_xact_lock(8842091736451201::BIGINT);

    caller_role := NULL;
    SELECT role INTO caller_role FROM public.profiles WHERE id = auth.uid() AND is_active = true;
    IF caller_role IS NULL OR caller_role::text <> 'admin' THEN
        RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Akses ditolak: Hanya akun Administrator yang berwenang menghapus pengguna.');
    END IF;

    SELECT id, role, is_active
    INTO locked_target_id, target_role, target_is_active
    FROM public.profiles
    WHERE id = target_uuid
    FOR UPDATE;

    IF locked_target_id IS NULL THEN
        IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = target_uuid) THEN
            RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Pengguna target tidak ditemukan di sistem.');
        END IF;
    END IF;

    IF locked_target_id IS NOT NULL AND target_role::text = 'admin' AND target_is_active IS TRUE THEN
        SELECT COUNT(*)
        INTO remaining_active_admins
        FROM public.profiles
        WHERE role = 'admin'::public.user_role_type
          AND is_active = true
          AND id <> target_uuid;

        IF remaining_active_admins < 1 THEN
            RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Sistem harus memiliki minimal satu akun Administrator aktif.');
        END IF;
    END IF;

    PERFORM pg_catalog.set_config('sibahar.internal_profile_delete', '1', true);
    PERFORM pg_catalog.set_config('sibahar.internal_profile_delete_target_id', target_uuid::TEXT, true);
    PERFORM pg_catalog.set_config('sibahar.internal_profile_delete_actor_id', auth.uid()::TEXT, true);

    BEGIN
        DELETE FROM public.profiles WHERE id = target_uuid;
    EXCEPTION
        WHEN OTHERS THEN
            PERFORM pg_catalog.set_config('sibahar.internal_profile_delete', '0', true);
            PERFORM pg_catalog.set_config('sibahar.internal_profile_delete_target_id', '', true);
            PERFORM pg_catalog.set_config('sibahar.internal_profile_delete_actor_id', '', true);
            RAISE;
    END;

    PERFORM pg_catalog.set_config('sibahar.internal_profile_delete', '0', true);
    PERFORM pg_catalog.set_config('sibahar.internal_profile_delete_target_id', '', true);
    PERFORM pg_catalog.set_config('sibahar.internal_profile_delete_actor_id', '', true);

    DELETE FROM auth.users WHERE id = target_uuid;

    INSERT INTO public.audit_logs (user_id, user_role, action, entity_type, entity_id, details)
    VALUES (
        auth.uid(),
        'admin',
        'ADMIN_DELETE_USER',
        'profiles',
        target_id,
        pg_catalog.jsonb_build_object('deleted_user_id', target_id, 'deleted_at', pg_catalog.now())
    );

    RETURN pg_catalog.jsonb_build_object('success', true, 'message', 'Pengguna berhasil dihapus secara permanen dari database Supabase.');
EXCEPTION
    WHEN OTHERS THEN
        PERFORM pg_catalog.set_config('sibahar.internal_profile_delete', '0', true);
        PERFORM pg_catalog.set_config('sibahar.internal_profile_delete_target_id', '', true);
        PERFORM pg_catalog.set_config('sibahar.internal_profile_delete_actor_id', '', true);
        RETURN pg_catalog.jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

ALTER FUNCTION public.delete_user_profile(TEXT) OWNER TO postgres;

CREATE OR REPLACE FUNCTION public.delete_user_profile(target_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    RETURN public.delete_user_profile(target_id::TEXT);
END;
$$;

ALTER FUNCTION public.delete_user_profile(UUID) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.delete_user_profile(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_user_profile(TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.delete_user_profile(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_user_profile(UUID) TO authenticated;

-- Hapus trigger pemblokir DELETE siswa versi lama (Opsi B mengizinkan DELETE siswa hanya oleh Admin aktif).
DROP TRIGGER IF EXISTS trg_prevent_student_delete ON public.students;
DROP FUNCTION IF EXISTS public.prevent_student_delete();

CREATE OR REPLACE FUNCTION public.touch_students_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    is_privileged_backend BOOLEAN;
    is_trusted_fk_set_null BOOLEAN;
BEGIN
    IF TG_OP = 'UPDATE' THEN
        is_privileged_backend := (
            COALESCE(auth.role(), '') = 'service_role'
            OR (auth.uid() IS NULL AND session_user IN ('postgres', 'supabase_admin', 'service_role', 'supabase_auth_admin'))
        );

        is_trusted_fk_set_null := (
            pg_catalog.pg_trigger_depth() > 1
            AND NEW.id IS NOT DISTINCT FROM OLD.id
            AND NEW.full_name IS NOT DISTINCT FROM OLD.full_name
            AND NEW.gender IS NOT DISTINCT FROM OLD.gender
            AND NEW.jenjang IS NOT DISTINCT FROM OLD.jenjang
            AND NEW.kelas IS NOT DISTINCT FROM OLD.kelas
            AND NEW.is_active IS NOT DISTINCT FROM OLD.is_active
            AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
            AND NEW.updated_at IS NOT DISTINCT FROM OLD.updated_at
            AND (
                (OLD.created_by IS NOT NULL AND NEW.created_by IS NULL)
                OR (OLD.updated_by IS NOT NULL AND NEW.updated_by IS NULL)
            )
            AND (
                NEW.created_by IS NOT DISTINCT FROM OLD.created_by
                OR (
                    OLD.created_by IS NOT NULL
                    AND NEW.created_by IS NULL
                    AND NOT EXISTS (
                        SELECT 1
                        FROM public.profiles p_del
                        WHERE p_del.id = OLD.created_by
                    )
                    AND (
                        is_privileged_backend
                        OR (
                            auth.uid() IS NOT NULL
                            AND auth.uid() IS DISTINCT FROM OLD.created_by
                            AND pg_catalog.current_setting('sibahar.internal_profile_delete', true) = '1'
                            AND pg_catalog.current_setting('sibahar.internal_profile_delete_target_id', true) = OLD.created_by::TEXT
                            AND pg_catalog.current_setting('sibahar.internal_profile_delete_actor_id', true) = auth.uid()::TEXT
                            AND EXISTS (
                                SELECT 1
                                FROM public.profiles adm
                                WHERE adm.id = auth.uid()
                                  AND adm.role = 'admin'::public.user_role_type
                                  AND adm.is_active = true
                            )
                        )
                    )
                )
            )
            AND (
                NEW.updated_by IS NOT DISTINCT FROM OLD.updated_by
                OR (
                    OLD.updated_by IS NOT NULL
                    AND NEW.updated_by IS NULL
                    AND NOT EXISTS (
                        SELECT 1
                        FROM public.profiles p_del
                        WHERE p_del.id = OLD.updated_by
                    )
                    AND (
                        is_privileged_backend
                        OR (
                            auth.uid() IS NOT NULL
                            AND auth.uid() IS DISTINCT FROM OLD.updated_by
                            AND pg_catalog.current_setting('sibahar.internal_profile_delete', true) = '1'
                            AND pg_catalog.current_setting('sibahar.internal_profile_delete_target_id', true) = OLD.updated_by::TEXT
                            AND pg_catalog.current_setting('sibahar.internal_profile_delete_actor_id', true) = auth.uid()::TEXT
                            AND EXISTS (
                                SELECT 1
                                FROM public.profiles adm
                                WHERE adm.id = auth.uid()
                                  AND adm.role = 'admin'::public.user_role_type
                                  AND adm.is_active = true
                            )
                        )
                    )
                )
            )
        );

        IF is_trusted_fk_set_null THEN
            RETURN NEW;
        END IF;
    END IF;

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

ALTER FUNCTION public.touch_students_updated_at() OWNER TO postgres;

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
    is_trusted_fk_set_null BOOLEAN;
    is_internal_backfill BOOLEAN;
    is_internal_reconcile BOOLEAN;
    is_snapshot_sync_context BOOLEAN;
    is_privileged_internal_sync BOOLEAN;
    is_kepala_sekolah_internal_sync BOOLEAN;
    is_internal_report_sync BOOLEAN;
    is_promotion_update BOOLEAN;
    computed_report_number TEXT;
BEGIN
    is_privileged_backend := (
        COALESCE(auth.role(), '') = 'service_role'
        OR (auth.uid() IS NULL AND session_user IN ('postgres', 'supabase_admin', 'service_role'))
    );

    -- Kenali secara ketat pembaruan FK ON DELETE SET NULL pada reporter_id ketika profil pelapor dihapus
    -- (termasuk untuk snapshot riwayat siswa yang laporan selesainya sudah dihapus sesuai Opsi B).
    is_trusted_fk_set_null := (
        TG_TABLE_SCHEMA = 'public'
        AND TG_TABLE_NAME = 'report_students'
        AND TG_OP = 'UPDATE'
        AND pg_catalog.pg_trigger_depth() > 1
        AND OLD.reporter_id IS NOT NULL
        AND NEW.reporter_id IS NULL
        AND NOT EXISTS (
            SELECT 1
            FROM public.profiles p_del
            WHERE p_del.id = OLD.reporter_id
        )
        AND (
            is_privileged_backend
            OR (auth.uid() IS NULL AND session_user = 'supabase_auth_admin')
            OR (
                auth.uid() IS NOT NULL
                AND auth.uid() IS DISTINCT FROM OLD.reporter_id
                AND pg_catalog.current_setting('sibahar.internal_profile_delete', true) = '1'
                AND pg_catalog.current_setting('sibahar.internal_profile_delete_target_id', true) = OLD.reporter_id::TEXT
                AND pg_catalog.current_setting('sibahar.internal_profile_delete_actor_id', true) = auth.uid()::TEXT
                AND EXISTS (
                    SELECT 1
                    FROM public.profiles adm
                    WHERE adm.id = auth.uid()
                      AND adm.role = 'admin'::public.user_role_type
                      AND adm.is_active = true
                )
            )
        )
        AND NEW.id IS NOT DISTINCT FROM OLD.id
        AND NEW.report_id IS NOT DISTINCT FROM OLD.report_id
        AND NEW.report_number_snapshot IS NOT DISTINCT FROM OLD.report_number_snapshot
        AND NEW.report_title_snapshot IS NOT DISTINCT FROM OLD.report_title_snapshot
        AND NEW.report_status_snapshot IS NOT DISTINCT FROM OLD.report_status_snapshot
        AND NEW.entry_id IS NOT DISTINCT FROM OLD.entry_id
        AND NEW.question_index IS NOT DISTINCT FROM OLD.question_index
        AND NEW.question_entry_id IS NOT DISTINCT FROM OLD.question_entry_id
        AND NEW.student_id IS NOT DISTINCT FROM OLD.student_id
        AND NEW.jenjang IS NOT DISTINCT FROM OLD.jenjang
        AND NEW.student_name_snapshot IS NOT DISTINCT FROM OLD.student_name_snapshot
        AND NEW.student_gender_snapshot IS NOT DISTINCT FROM OLD.student_gender_snapshot
        AND NEW.kelas_snapshot IS NOT DISTINCT FROM OLD.kelas_snapshot
        AND NEW.incident_category IS NOT DISTINCT FROM OLD.incident_category
        AND NEW.custom_category IS NOT DISTINCT FROM OLD.custom_category
        AND NEW.incident_description IS NOT DISTINCT FROM OLD.incident_description
        AND NEW.incident_date IS NOT DISTINCT FROM OLD.incident_date
        AND NEW.shift IS NOT DISTINCT FROM OLD.shift
        AND NEW.reporter_name IS NOT DISTINCT FROM OLD.reporter_name
        AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
        AND NEW.updated_at IS NOT DISTINCT FROM OLD.updated_at
    );

    IF is_trusted_fk_set_null THEN
        RETURN NEW;
    END IF;

    is_internal_backfill := (
        is_privileged_backend
        AND pg_catalog.current_setting('sibahar.internal_backfill', true) = '1'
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
        AND NEW.question_index = OLD.question_index
        AND NEW.question_entry_id IS NOT DISTINCT FROM OLD.question_entry_id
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

    is_internal_reconcile := (
        pg_catalog.current_setting('sibahar.internal_student_reconcile', true) = '1'
        AND pg_catalog.current_setting('sibahar.internal_student_reconcile_report_id', true) = target_report.id
        AND auth.uid() IS NOT NULL
        AND actor_profile.id IS NOT NULL
        AND actor_profile.is_active IS TRUE
        AND target_report.user_id = auth.uid()
    );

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

    IF TG_OP = 'INSERT' THEN
        NEW.question_index := COALESCE(NEW.question_index, 0);
        IF NEW.question_index < 0 OR NEW.question_index > 10 THEN
            RAISE EXCEPTION 'Nomor pertanyaan (question_index) harus berada di antara 0 dan 10.';
        END IF;

        IF NEW.question_index = 0 THEN
            NEW.question_entry_id := NULL;
        ELSE
            NEW.question_entry_id := NEW.entry_id || '::q' || NEW.question_index::TEXT;
        END IF;

        SELECT id, full_name, gender, jenjang, kelas, is_active
        INTO target_student
        FROM public.students
        WHERE id = NEW.student_id;

        IF target_student.id IS NULL THEN
            RAISE EXCEPTION 'Data siswa tidak ditemukan di master siswa.';
        END IF;

        IF NOT is_internal_backfill AND target_student.is_active IS NOT TRUE THEN
            RAISE EXCEPTION 'Siswa berstatus Tidak Aktif tidak dapat dipilih pada penambahan laporan baru.';
        END IF;

        IF target_student.jenjang <> NEW.jenjang THEN
            RAISE EXCEPTION 'Jenjang siswa (%) tidak sesuai dengan jenjang entri laporan (%).', target_student.jenjang, NEW.jenjang;
        END IF;

        IF NEW.question_index = 0 THEN
            IF NOT is_internal_backfill THEN
                IF NOT EXISTS (
                    SELECT 1
                    FROM pg_catalog.jsonb_array_elements(
                        CASE
                            WHEN pg_catalog.jsonb_typeof(target_report.entries) = 'array'
                            THEN target_report.entries
                            ELSE '[]'::jsonb
                        END
                    ) AS elem
                    WHERE pg_catalog.jsonb_typeof(elem) = 'object'
                      AND elem->>'id' = NEW.entry_id
                      AND elem->>'jenjang' = target_student.jenjang
                      AND elem->>'mode' = 'other'
                ) THEN
                    RAISE EXCEPTION 'Entri laporan (%) dengan mode Laporan Kejadian Lainnya (question_index = 0) tidak ditemukan pada laporan induk.', NEW.entry_id;
                END IF;
            ELSE
                IF NOT EXISTS (
                    SELECT 1
                    FROM pg_catalog.jsonb_array_elements(
                        CASE
                            WHEN pg_catalog.jsonb_typeof(target_report.entries) = 'array'
                            THEN target_report.entries
                            ELSE '[]'::jsonb
                        END
                    ) AS elem
                    WHERE pg_catalog.jsonb_typeof(elem) = 'object'
                      AND elem->>'id' = NEW.entry_id
                      AND elem->>'jenjang' = target_student.jenjang
                ) THEN
                    RAISE EXCEPTION 'Entri laporan (%) dengan jenjang (%) tidak ditemukan pada laporan induk.', NEW.entry_id, target_student.jenjang;
                END IF;
            END IF;
        ELSE
            IF NOT EXISTS (
                SELECT 1
                FROM pg_catalog.jsonb_array_elements(
                    CASE
                        WHEN pg_catalog.jsonb_typeof(target_report.entries) = 'array'
                        THEN target_report.entries
                        ELSE '[]'::jsonb
                    END
                ) AS elem
                CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
                    CASE
                        WHEN pg_catalog.jsonb_typeof(elem) = 'object'
                         AND pg_catalog.jsonb_typeof(elem->'checklistAnswers') = 'array'
                        THEN elem->'checklistAnswers'
                        ELSE '[]'::jsonb
                    END
                ) WITH ORDINALITY AS ca(elem, ord)
                WHERE pg_catalog.jsonb_typeof(elem) = 'object'
                  AND elem->>'id' = NEW.entry_id
                  AND elem->>'jenjang' = target_student.jenjang
                  AND COALESCE(NULLIF(pg_catalog.btrim(elem->>'mode'), ''), 'checklist') = 'checklist'
                  AND pg_catalog.jsonb_typeof(ca.elem) = 'object'
                  AND LOWER(pg_catalog.btrim(COALESCE(ca.elem->>'answer', ''))) = 'ya'
                  AND (
                      CASE
                          WHEN pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')) ~ '^[0-9]+$'
                           AND pg_catalog.length(pg_catalog.btrim(ca.elem->>'questionIndex')) <= 9
                          THEN pg_catalog.btrim(ca.elem->>'questionIndex')::INTEGER
                          WHEN NULLIF(pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')), '') IS NULL
                          THEN ca.ord::INTEGER
                          ELSE NULL
                      END
                  ) = NEW.question_index
            ) THEN
                RAISE EXCEPTION 'Pertanyaan checklist No.% berstatus YA untuk entri (%) tidak ditemukan pada laporan induk.', NEW.question_index, NEW.entry_id;
            END IF;
        END IF;

        NEW.jenjang := target_student.jenjang;
        NEW.student_name_snapshot := pg_catalog.regexp_replace(pg_catalog.btrim(target_student.full_name), '\s+', ' ', 'g');
        NEW.student_gender_snapshot := target_student.gender;
        NEW.kelas_snapshot := pg_catalog.regexp_replace(pg_catalog.btrim(target_student.kelas), '\s+', ' ', 'g');
        NEW.created_at := pg_catalog.now();
    ELSE
        IF NEW.id IS DISTINCT FROM OLD.id
           OR NEW.report_id IS DISTINCT FROM OLD.report_id
           OR NEW.entry_id IS DISTINCT FROM OLD.entry_id
           OR NEW.student_id IS DISTINCT FROM OLD.student_id THEN
            RAISE EXCEPTION 'Identitas baris, relasi laporan, entri, dan siswa pada riwayat kejadian bersifat permanen dan tidak dapat diubah.';
        END IF;

        NEW.question_index := COALESCE(NEW.question_index, OLD.question_index);
        IF NEW.question_index < 0 OR NEW.question_index > 10 THEN
            RAISE EXCEPTION 'Nomor pertanyaan (question_index) harus berada di antara 0 dan 10.';
        END IF;

        is_promotion_update := (
            OLD.question_index = 0
            AND NEW.question_index BETWEEN 1 AND 10
        );

        IF NEW.question_index IS DISTINCT FROM OLD.question_index THEN
            IF NOT ((is_internal_backfill OR is_internal_reconcile) AND is_promotion_update) THEN
                RAISE EXCEPTION 'Atribut question_index pada riwayat kejadian bersifat permanen dan hanya dapat dipromosikan dari 0 ke 1..10 saat sinkronisasi/backfill internal.';
            END IF;

            IF NOT EXISTS (
                SELECT 1
                FROM pg_catalog.jsonb_array_elements(
                    CASE
                        WHEN pg_catalog.jsonb_typeof(target_report.entries) = 'array'
                        THEN target_report.entries
                        ELSE '[]'::jsonb
                    END
                ) AS elem
                CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
                    CASE
                        WHEN pg_catalog.jsonb_typeof(elem) = 'object'
                         AND pg_catalog.jsonb_typeof(elem->'checklistAnswers') = 'array'
                        THEN elem->'checklistAnswers'
                        ELSE '[]'::jsonb
                    END
                ) WITH ORDINALITY AS ca(elem, ord)
                WHERE pg_catalog.jsonb_typeof(elem) = 'object'
                  AND elem->>'id' = OLD.entry_id
                  AND elem->>'jenjang' = OLD.jenjang
                  AND COALESCE(NULLIF(pg_catalog.btrim(elem->>'mode'), ''), 'checklist') = 'checklist'
                  AND pg_catalog.jsonb_typeof(ca.elem) = 'object'
                  AND LOWER(pg_catalog.btrim(COALESCE(ca.elem->>'answer', ''))) = 'ya'
                  AND (
                      CASE
                          WHEN pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')) ~ '^[0-9]+$'
                           AND pg_catalog.length(pg_catalog.btrim(ca.elem->>'questionIndex')) <= 9
                          THEN pg_catalog.btrim(ca.elem->>'questionIndex')::INTEGER
                          WHEN NULLIF(pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')), '') IS NULL
                          THEN ca.ord::INTEGER
                          ELSE NULL
                      END
                  ) = NEW.question_index
            ) THEN
                RAISE EXCEPTION 'Promosi question_index ke No.% gagal: pertanyaan checklist berstatus YA untuk entri (%) tidak ditemukan pada laporan induk.', NEW.question_index, OLD.entry_id;
            END IF;
        END IF;

        IF NEW.question_index = 0 THEN
            NEW.question_entry_id := NULL;
        ELSE
            NEW.question_entry_id := OLD.entry_id || '::q' || NEW.question_index::TEXT;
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

CREATE OR REPLACE FUNCTION public.sync_report_students_for_report(
    p_report_id TEXT,
    p_items JSONB DEFAULT '[]'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    clean_report_id TEXT;
    effective_items JSONB;
    actor_profile RECORD;
    target_report RECORD;
    elem JSONB;
    raw_entry_id TEXT;
    raw_q_idx_text TEXT;
    parsed_q_idx INTEGER;
    raw_student_id TEXT;
    parsed_student_id UUID;
    raw_jenjang TEXT;
    raw_cat TEXT;
    raw_custom_cat TEXT;
    raw_desc TEXT;
    student_rec RECORD;
    dup_check_count INTEGER;
    entry_exists BOOLEAN;
    existing_q0_exists BOOLEAN;
    v_updated_count INTEGER := 0;
    v_promoted_count INTEGER := 0;
    v_inserted_count INTEGER := 0;
    v_deleted_count INTEGER := 0;
BEGIN
    clean_report_id := NULLIF(pg_catalog.btrim(COALESCE(p_report_id, '')), '');
    IF clean_report_id IS NULL THEN
        RAISE EXCEPTION 'ID laporan tidak valid untuk sinkronisasi keterlibatan siswa.'
            USING ERRCODE = 'P0001';
    END IF;

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Akses ditolak: sesi autentikasi tidak ditemukan.'
            USING ERRCODE = '42501';
    END IF;

    SELECT id, role, is_active
    INTO actor_profile
    FROM public.profiles
    WHERE id = auth.uid();

    IF actor_profile.id IS NULL OR actor_profile.is_active IS NOT TRUE THEN
        RAISE EXCEPTION 'Akses ditolak: akun pengguna tidak aktif atau profil tidak ditemukan.'
            USING ERRCODE = '42501';
    END IF;

    SELECT id, user_id, title, status, incident_date, shift, reporter_name, created_at, entries
    INTO target_report
    FROM public.reports
    WHERE id = clean_report_id
    FOR UPDATE;

    IF target_report.id IS NULL THEN
        RAISE EXCEPTION 'Laporan induk tidak ditemukan atau sudah dihapus.'
            USING ERRCODE = 'P0001';
    END IF;

    IF target_report.user_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'Akses ditolak: hanya pemilik laporan yang dapat menyinkronkan data siswa pada laporan ini.'
            USING ERRCODE = '42501';
    END IF;

    IF target_report.incident_date IS NULL THEN
        RAISE EXCEPTION 'Tanggal kejadian laporan induk tidak valid.'
            USING ERRCODE = 'P0001';
    END IF;

    effective_items := COALESCE(p_items, '[]'::jsonb);
    IF pg_catalog.jsonb_typeof(effective_items) <> 'array' THEN
        RAISE EXCEPTION 'Format daftar siswa terlibat tidak valid (harus berupa array JSON).'
            USING ERRCODE = 'P0001';
    END IF;

    FOR elem IN
        SELECT value
        FROM pg_catalog.jsonb_array_elements(effective_items)
    LOOP
        IF pg_catalog.jsonb_typeof(elem) <> 'object' THEN
            RAISE EXCEPTION 'Setiap item keterlibatan siswa harus berupa objek JSON.'
                USING ERRCODE = 'P0001';
        END IF;

        raw_entry_id := NULLIF(pg_catalog.btrim(COALESCE(elem->>'entry_id', elem->>'entryId', '')), '');
        IF raw_entry_id IS NULL THEN
            RAISE EXCEPTION 'Setiap item keterlibatan siswa wajib memiliki entry_id yang valid.'
                USING ERRCODE = 'P0001';
        END IF;

        raw_q_idx_text := pg_catalog.btrim(COALESCE(elem->>'question_index', elem->>'questionIndex', '0'));
        IF raw_q_idx_text = '' THEN
            parsed_q_idx := 0;
        ELSIF raw_q_idx_text ~ '^[0-9]+$' AND pg_catalog.length(raw_q_idx_text) <= 9 THEN
            parsed_q_idx := raw_q_idx_text::INTEGER;
        ELSE
            RAISE EXCEPTION 'Nomor pertanyaan (question_index) tidak valid untuk entri (%).', raw_entry_id
                USING ERRCODE = 'P0001';
        END IF;

        IF parsed_q_idx < 0 OR parsed_q_idx > 10 THEN
            RAISE EXCEPTION 'Nomor pertanyaan (question_index) harus berada di antara 0 dan 10.'
                USING ERRCODE = 'P0001';
        END IF;

        raw_student_id := NULLIF(pg_catalog.btrim(COALESCE(elem->>'student_id', elem->>'studentId', '')), '');
        IF raw_student_id IS NULL OR raw_student_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
            RAISE EXCEPTION 'Identitas siswa (student_id) tidak valid.'
                USING ERRCODE = 'P0001';
        END IF;
        parsed_student_id := raw_student_id::UUID;

        SELECT id, full_name, gender, jenjang, kelas, is_active
        INTO student_rec
        FROM public.students
        WHERE id = parsed_student_id;

        IF student_rec.id IS NULL THEN
            RAISE EXCEPTION 'Data siswa tidak ditemukan di master siswa.'
                USING ERRCODE = 'P0001';
        END IF;

        raw_jenjang := NULLIF(pg_catalog.btrim(COALESCE(elem->>'jenjang', '')), '');
        IF raw_jenjang IS NOT NULL AND raw_jenjang <> student_rec.jenjang THEN
            RAISE EXCEPTION 'Jenjang siswa (%) tidak sesuai dengan jenjang entri (%).', student_rec.jenjang, raw_jenjang
                USING ERRCODE = 'P0001';
        END IF;

        raw_cat := NULLIF(pg_catalog.btrim(COALESCE(elem->>'incident_category', elem->>'incidentCategory', '')), '');
        IF raw_cat IS NULL OR raw_cat NOT IN ('Pelanggaran', 'Sakit', 'Lainnya') THEN
            RAISE EXCEPTION 'Kategori kejadian siswa tidak valid (harus Pelanggaran, Sakit, atau Lainnya).'
                USING ERRCODE = 'P0001';
        END IF;

        raw_custom_cat := NULLIF(
            pg_catalog.regexp_replace(
                pg_catalog.btrim(COALESCE(elem->>'custom_category', elem->>'customCategory', '')),
                '\s+',
                ' ',
                'g'
            ),
            ''
        );
        IF raw_cat = 'Lainnya' AND raw_custom_cat IS NULL THEN
            RAISE EXCEPTION 'Kategori manual siswa wajib diisi saat memilih kategori Lainnya.'
                USING ERRCODE = 'P0001';
        END IF;

        raw_desc := NULLIF(
            pg_catalog.btrim(COALESCE(elem->>'incident_description', elem->>'description', '')),
            ''
        );
        IF raw_desc IS NULL THEN
            RAISE EXCEPTION 'Keterangan kejadian siswa wajib diisi.'
                USING ERRCODE = 'P0001';
        END IF;

        IF parsed_q_idx = 0 THEN
            SELECT EXISTS (
                SELECT 1
                FROM pg_catalog.jsonb_array_elements(
                    CASE
                        WHEN pg_catalog.jsonb_typeof(target_report.entries) = 'array'
                        THEN target_report.entries
                        ELSE '[]'::jsonb
                    END
                ) AS e(ent)
                WHERE pg_catalog.jsonb_typeof(e.ent) = 'object'
                  AND e.ent->>'id' = raw_entry_id
                  AND e.ent->>'jenjang' = student_rec.jenjang
                  AND e.ent->>'mode' = 'other'
            ) INTO entry_exists;

            IF NOT entry_exists THEN
                SELECT EXISTS (
                    SELECT 1
                    FROM public.report_students rs_legacy
                    WHERE rs_legacy.report_id = clean_report_id
                      AND rs_legacy.entry_id = raw_entry_id
                      AND rs_legacy.question_index = 0
                      AND rs_legacy.student_id = parsed_student_id
                ) INTO existing_q0_exists;

                IF NOT existing_q0_exists THEN
                    RAISE EXCEPTION 'Entri laporan (%) dengan mode Laporan Kejadian Lainnya (question_index = 0) tidak ditemukan pada laporan induk.', raw_entry_id
                        USING ERRCODE = 'P0001';
                END IF;
            END IF;
        ELSE
            SELECT EXISTS (
                SELECT 1
                FROM pg_catalog.jsonb_array_elements(
                    CASE
                        WHEN pg_catalog.jsonb_typeof(target_report.entries) = 'array'
                        THEN target_report.entries
                        ELSE '[]'::jsonb
                    END
                ) AS e(ent)
                CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
                    CASE
                        WHEN pg_catalog.jsonb_typeof(e.ent) = 'object'
                         AND pg_catalog.jsonb_typeof(e.ent->'checklistAnswers') = 'array'
                        THEN e.ent->'checklistAnswers'
                        ELSE '[]'::jsonb
                    END
                ) WITH ORDINALITY AS ca(ans, ord)
                WHERE pg_catalog.jsonb_typeof(e.ent) = 'object'
                  AND e.ent->>'id' = raw_entry_id
                  AND e.ent->>'jenjang' = student_rec.jenjang
                  AND COALESCE(NULLIF(pg_catalog.btrim(e.ent->>'mode'), ''), 'checklist') = 'checklist'
                  AND pg_catalog.jsonb_typeof(ca.ans) = 'object'
                  AND LOWER(pg_catalog.btrim(COALESCE(ca.ans->>'answer', ''))) = 'ya'
                  AND (
                      CASE
                          WHEN pg_catalog.btrim(COALESCE(ca.ans->>'questionIndex', '')) ~ '^[0-9]+$'
                           AND pg_catalog.length(pg_catalog.btrim(ca.ans->>'questionIndex')) <= 9
                          THEN pg_catalog.btrim(ca.ans->>'questionIndex')::INTEGER
                          WHEN NULLIF(pg_catalog.btrim(COALESCE(ca.ans->>'questionIndex', '')), '') IS NULL
                          THEN ca.ord::INTEGER
                          ELSE NULL
                      END
                  ) = parsed_q_idx
            ) INTO entry_exists;

            IF NOT entry_exists THEN
                RAISE EXCEPTION 'Pertanyaan checklist No.% berstatus YA untuk entri (%) tidak ditemukan pada laporan induk.', parsed_q_idx, raw_entry_id
                    USING ERRCODE = 'P0001';
            END IF;
        END IF;
    END LOOP;

    SELECT COUNT(*)
    INTO dup_check_count
    FROM (
        SELECT
            pg_catalog.btrim(COALESCE(el->>'entry_id', el->>'entryId', '')) AS entry_id,
            COALESCE(NULLIF(pg_catalog.btrim(COALESCE(el->>'question_index', el->>'questionIndex', '')), ''), '0')::INTEGER AS question_index,
            pg_catalog.btrim(COALESCE(el->>'student_id', el->>'studentId', ''))::UUID AS student_id
        FROM pg_catalog.jsonb_array_elements(effective_items) AS el
        GROUP BY 1, 2, 3
        HAVING COUNT(*) > 1
    ) d;

    IF dup_check_count > 0 THEN
        RAISE EXCEPTION 'Terdapat duplikasi pasangan siswa dan pertanyaan pada payload sinkronisasi laporan.'
            USING ERRCODE = 'P0001';
    END IF;

    PERFORM 1
    FROM public.report_students
    WHERE report_id = clean_report_id
    FOR UPDATE;

    PERFORM pg_catalog.set_config('sibahar.internal_student_reconcile', '1', true);
    PERFORM pg_catalog.set_config('sibahar.internal_student_reconcile_report_id', clean_report_id, true);

    BEGIN
        WITH target_items AS (
            SELECT
                pg_catalog.btrim(COALESCE(el->>'entry_id', el->>'entryId', '')) AS entry_id,
                COALESCE(NULLIF(pg_catalog.btrim(COALESCE(el->>'question_index', el->>'questionIndex', '')), ''), '0')::INTEGER AS question_index,
                pg_catalog.btrim(COALESCE(el->>'student_id', el->>'studentId', ''))::UUID AS student_id,
                pg_catalog.btrim(COALESCE(el->>'incident_category', el->>'incidentCategory', '')) AS incident_category,
                CASE
                    WHEN pg_catalog.btrim(COALESCE(el->>'incident_category', el->>'incidentCategory', '')) = 'Lainnya'
                    THEN NULLIF(
                        pg_catalog.regexp_replace(
                            pg_catalog.btrim(COALESCE(el->>'custom_category', el->>'customCategory', '')),
                            '\s+',
                            ' ',
                            'g'
                        ),
                        ''
                    )
                    ELSE NULL
                END AS custom_category,
                pg_catalog.btrim(COALESCE(el->>'incident_description', el->>'description', '')) AS incident_description
            FROM pg_catalog.jsonb_array_elements(effective_items) AS el
        )
        UPDATE public.report_students rs
        SET
            incident_category = ti.incident_category,
            custom_category = ti.custom_category,
            incident_description = ti.incident_description,
            updated_at = pg_catalog.now()
        FROM target_items ti
        WHERE rs.report_id = clean_report_id
          AND rs.entry_id = ti.entry_id
          AND rs.question_index = ti.question_index
          AND rs.student_id = ti.student_id;

        GET DIAGNOSTICS v_updated_count = ROW_COUNT;

        WITH target_items AS (
            SELECT
                pg_catalog.btrim(COALESCE(el->>'entry_id', el->>'entryId', '')) AS entry_id,
                COALESCE(NULLIF(pg_catalog.btrim(COALESCE(el->>'question_index', el->>'questionIndex', '')), ''), '0')::INTEGER AS question_index,
                pg_catalog.btrim(COALESCE(el->>'student_id', el->>'studentId', ''))::UUID AS student_id,
                pg_catalog.btrim(COALESCE(el->>'incident_category', el->>'incidentCategory', '')) AS incident_category,
                CASE
                    WHEN pg_catalog.btrim(COALESCE(el->>'incident_category', el->>'incidentCategory', '')) = 'Lainnya'
                    THEN NULLIF(
                        pg_catalog.regexp_replace(
                            pg_catalog.btrim(COALESCE(el->>'custom_category', el->>'customCategory', '')),
                            '\s+',
                            ' ',
                            'g'
                        ),
                        ''
                    )
                    ELSE NULL
                END AS custom_category,
                pg_catalog.btrim(COALESCE(el->>'incident_description', el->>'description', '')) AS incident_description
            FROM pg_catalog.jsonb_array_elements(effective_items) AS el
        ),
        new_qn_targets AS (
            SELECT ti.*
            FROM target_items ti
            WHERE ti.question_index BETWEEN 1 AND 10
              AND NOT EXISTS (
                  SELECT 1
                  FROM public.report_students rs_ex
                  WHERE rs_ex.report_id = clean_report_id
                    AND rs_ex.entry_id = ti.entry_id
                    AND rs_ex.question_index = ti.question_index
                    AND rs_ex.student_id = ti.student_id
              )
        ),
        new_qn_counts AS (
            SELECT entry_id, student_id, COUNT(*) AS cnt
            FROM new_qn_targets
            GROUP BY entry_id, student_id
        ),
        promo_pairs AS (
            SELECT
                rs0.id AS q0_row_id,
                nqt.entry_id,
                nqt.question_index,
                nqt.incident_category,
                nqt.custom_category,
                nqt.incident_description
            FROM public.report_students rs0
            JOIN new_qn_counts nqc
              ON nqc.entry_id = rs0.entry_id
             AND nqc.student_id = rs0.student_id
             AND nqc.cnt = 1
            JOIN new_qn_targets nqt
              ON nqt.entry_id = rs0.entry_id
             AND nqt.student_id = rs0.student_id
            WHERE rs0.report_id = clean_report_id
              AND rs0.question_index = 0
              AND NOT EXISTS (
                  SELECT 1
                  FROM target_items ti0
                  WHERE ti0.entry_id = rs0.entry_id
                    AND ti0.question_index = 0
                    AND ti0.student_id = rs0.student_id
              )
        )
        UPDATE public.report_students rs
        SET
            question_index = pp.question_index,
            question_entry_id = pp.entry_id || '::q' || pp.question_index::TEXT,
            incident_category = pp.incident_category,
            custom_category = pp.custom_category,
            incident_description = pp.incident_description,
            updated_at = pg_catalog.now()
        FROM promo_pairs pp
        WHERE rs.id = pp.q0_row_id;

        GET DIAGNOSTICS v_promoted_count = ROW_COUNT;

        WITH target_items AS (
            SELECT
                pg_catalog.btrim(COALESCE(el->>'entry_id', el->>'entryId', '')) AS entry_id,
                COALESCE(NULLIF(pg_catalog.btrim(COALESCE(el->>'question_index', el->>'questionIndex', '')), ''), '0')::INTEGER AS question_index,
                pg_catalog.btrim(COALESCE(el->>'student_id', el->>'studentId', ''))::UUID AS student_id,
                pg_catalog.btrim(COALESCE(el->>'incident_category', el->>'incidentCategory', '')) AS incident_category,
                CASE
                    WHEN pg_catalog.btrim(COALESCE(el->>'incident_category', el->>'incidentCategory', '')) = 'Lainnya'
                    THEN NULLIF(
                        pg_catalog.regexp_replace(
                            pg_catalog.btrim(COALESCE(el->>'custom_category', el->>'customCategory', '')),
                            '\s+',
                            ' ',
                            'g'
                        ),
                        ''
                    )
                    ELSE NULL
                END AS custom_category,
                pg_catalog.btrim(COALESCE(el->>'incident_description', el->>'description', '')) AS incident_description
            FROM pg_catalog.jsonb_array_elements(effective_items) AS el
        )
        INSERT INTO public.report_students (
            report_id,
            entry_id,
            question_index,
            question_entry_id,
            student_id,
            jenjang,
            student_name_snapshot,
            student_gender_snapshot,
            kelas_snapshot,
            incident_category,
            custom_category,
            incident_description,
            incident_date,
            shift,
            reporter_id,
            reporter_name
        )
        SELECT
            clean_report_id,
            ti.entry_id,
            ti.question_index,
            CASE WHEN ti.question_index = 0 THEN NULL ELSE ti.entry_id || '::q' || ti.question_index::TEXT END,
            ti.student_id,
            s.jenjang,
            s.full_name,
            s.gender,
            s.kelas,
            ti.incident_category,
            ti.custom_category,
            ti.incident_description,
            target_report.incident_date,
            target_report.shift,
            target_report.user_id,
            COALESCE(NULLIF(pg_catalog.btrim(target_report.reporter_name), ''), 'Petugas')
        FROM target_items ti
        JOIN public.students s
          ON s.id = ti.student_id
        WHERE NOT EXISTS (
            SELECT 1
            FROM public.report_students rs_ex
            WHERE rs_ex.report_id = clean_report_id
              AND rs_ex.entry_id = ti.entry_id
              AND rs_ex.question_index = ti.question_index
              AND rs_ex.student_id = ti.student_id
        );

        GET DIAGNOSTICS v_inserted_count = ROW_COUNT;

        WITH target_items AS (
            SELECT
                pg_catalog.btrim(COALESCE(el->>'entry_id', el->>'entryId', '')) AS entry_id,
                COALESCE(NULLIF(pg_catalog.btrim(COALESCE(el->>'question_index', el->>'questionIndex', '')), ''), '0')::INTEGER AS question_index,
                pg_catalog.btrim(COALESCE(el->>'student_id', el->>'studentId', ''))::UUID AS student_id
            FROM pg_catalog.jsonb_array_elements(effective_items) AS el
        )
        DELETE FROM public.report_students rs
        WHERE rs.report_id = clean_report_id
          AND NOT EXISTS (
              SELECT 1
              FROM target_items ti
              WHERE ti.entry_id = rs.entry_id
                AND ti.question_index = rs.question_index
                AND ti.student_id = rs.student_id
          );

        GET DIAGNOSTICS v_deleted_count = ROW_COUNT;
    EXCEPTION WHEN OTHERS THEN
        PERFORM pg_catalog.set_config('sibahar.internal_student_reconcile', '0', true);
        PERFORM pg_catalog.set_config('sibahar.internal_student_reconcile_report_id', '', true);
        RAISE;
    END;

    PERFORM pg_catalog.set_config('sibahar.internal_student_reconcile', '0', true);
    PERFORM pg_catalog.set_config('sibahar.internal_student_reconcile_report_id', '', true);

    RETURN pg_catalog.jsonb_build_object(
        'success', true,
        'report_id', clean_report_id,
        'updated', v_updated_count,
        'promoted', v_promoted_count,
        'inserted', v_inserted_count,
        'deleted', v_deleted_count
    );
END;
$$;

ALTER FUNCTION public.sync_report_students_for_report(TEXT, JSONB) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.sync_report_students_for_report(TEXT, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_report_students_for_report(TEXT, JSONB) TO authenticated;

-- 6. BACKFILL HISTORIS IDEMPOTEN question_index 1-10 & PENYELAMATAN LEGACY q0
DO $$
DECLARE
    v_promoted_count INTEGER := 0;
    v_inserted_count INTEGER := 0;
    v_rescued_q0_count INTEGER := 0;
    v_already_qn_count INTEGER := 0;
    v_already_legacy_q0_count INTEGER := 0;
    v_info_legacy_fallback_count INTEGER := 0;
    v_info_q0_fallback_count INTEGER := 0;
    v_diag_rec RECORD;
    v_residual_rec RECORD;
BEGIN
    IF pg_catalog.pg_my_temp_schema() <> 0::oid THEN
        DROP TABLE IF EXISTS pg_temp.tmp_backfill_no_yes_entries;
        DROP TABLE IF EXISTS pg_temp.tmp_backfill_legacy_q0_stage;
        DROP TABLE IF EXISTS pg_temp.tmp_backfill_stage;
        DROP TABLE IF EXISTS pg_temp.tmp_backfill_candidates;
        DROP TABLE IF EXISTS pg_temp.tmp_backfill_diagnostics;
    END IF;

    CREATE TEMP TABLE tmp_backfill_diagnostics (
        report_id TEXT,
        entry_id TEXT,
        question_index INTEGER,
        student_id_raw TEXT,
        source_type TEXT,
        severity TEXT NOT NULL,
        diag_code TEXT NOT NULL,
        detail TEXT
    ) ON COMMIT DROP;

    CREATE TEMP TABLE tmp_backfill_candidates (
        report_id TEXT NOT NULL,
        entry_id TEXT NOT NULL,
        entry_jenjang TEXT,
        target_question_index INTEGER NOT NULL,
        source_type TEXT NOT NULL,
        source_priority INTEGER NOT NULL,
        item_ord INTEGER NOT NULL,
        raw_student_id TEXT,
        student_uuid UUID,
        raw_category TEXT,
        raw_custom_category TEXT,
        raw_description TEXT,
        q0_description TEXT,
        final_description TEXT,
        used_q0_fallback BOOLEAN NOT NULL DEFAULT false,
        used_legacy_fallback BOOLEAN NOT NULL DEFAULT false,
        already_has_q0 BOOLEAN NOT NULL DEFAULT false,
        is_valid BOOLEAN NOT NULL DEFAULT false,
        skip_reason TEXT
    ) ON COMMIT DROP;

    CREATE TEMP TABLE tmp_backfill_stage (
        report_id TEXT NOT NULL,
        entry_id TEXT NOT NULL,
        target_question_index INTEGER NOT NULL,
        student_id UUID NOT NULL,
        jenjang TEXT NOT NULL,
        incident_category TEXT NOT NULL,
        custom_category TEXT,
        final_description TEXT NOT NULL,
        source_type TEXT NOT NULL,
        source_priority INTEGER NOT NULL,
        item_ord INTEGER NOT NULL,
        used_q0_fallback BOOLEAN NOT NULL DEFAULT false,
        used_legacy_fallback BOOLEAN NOT NULL DEFAULT false
    ) ON COMMIT DROP;

    CREATE TEMP TABLE tmp_backfill_legacy_q0_stage (
        report_id TEXT NOT NULL,
        entry_id TEXT NOT NULL,
        student_id UUID NOT NULL,
        jenjang TEXT NOT NULL,
        incident_category TEXT NOT NULL,
        custom_category TEXT,
        final_description TEXT NOT NULL,
        source_type TEXT NOT NULL,
        item_ord INTEGER NOT NULL
    ) ON COMMIT DROP;

    CREATE TEMP TABLE tmp_backfill_no_yes_entries (
        report_id TEXT NOT NULL,
        entry_id TEXT NOT NULL,
        no_yes_condition TEXT NOT NULL,
        qa_json_type TEXT NOT NULL,
        raw_qa_array_len INTEGER NOT NULL,
        tidak_valid_count BIGINT NOT NULL,
        non_object_qa_count BIGINT NOT NULL,
        invalid_qidx_qa_count BIGINT NOT NULL,
        raw_yes_count BIGINT NOT NULL,
        other_or_empty_answer_count BIGINT NOT NULL
    ) ON COMMIT DROP;

    -- TAHAP 0: Diagnostik struktur JSONB cacat sebelum ekstraksi kandidat
    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        r.id,
        NULL,
        NULL,
        NULL,
        'reports.entries',
        'SKIP',
        'REPORTS_ENTRIES_NOT_ARRAY',
        'Tipe JSONB reports.entries bukan array: ' || pg_catalog.jsonb_typeof(r.entries)
    FROM public.reports r
    WHERE r.entries IS NOT NULL
      AND pg_catalog.jsonb_typeof(r.entries) <> 'array';

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        r.id,
        NULL,
        NULL,
        NULL,
        'entries[]',
        'SKIP',
        'ENTRY_NOT_OBJECT',
        'Elemen entries ke-' || e.ord::TEXT || ' bukan object JSONB: ' || pg_catalog.jsonb_typeof(e.elem)
    FROM public.reports r
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
            ELSE '[]'::jsonb
        END
    ) WITH ORDINALITY AS e(elem, ord)
    WHERE pg_catalog.jsonb_typeof(e.elem) <> 'object';

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        r.id,
        NULL,
        NULL,
        NULL,
        'entries[]',
        'SKIP',
        'EMPTY_ENTRY_ID',
        'Elemen entries ke-' || e.ord::TEXT || ' memiliki id kosong/null.'
    FROM public.reports r
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
            ELSE '[]'::jsonb
        END
    ) WITH ORDINALITY AS e(elem, ord)
    WHERE pg_catalog.jsonb_typeof(e.elem) = 'object'
      AND NULLIF(pg_catalog.btrim(COALESCE(e.elem->>'id', '')), '') IS NULL;

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        r.id,
        NULLIF(pg_catalog.btrim(e.elem->>'id'), ''),
        NULL,
        NULL,
        'checklistAnswers',
        'SKIP',
        'CHECKLIST_ANSWERS_NOT_ARRAY',
        'checklistAnswers pada entri checklist bukan array: ' || pg_catalog.jsonb_typeof(e.elem->'checklistAnswers')
    FROM public.reports r
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
            ELSE '[]'::jsonb
        END
    ) AS e(elem)
    WHERE pg_catalog.jsonb_typeof(e.elem) = 'object'
      AND NULLIF(pg_catalog.btrim(COALESCE(e.elem->>'id', '')), '') IS NOT NULL
      AND COALESCE(NULLIF(pg_catalog.btrim(e.elem->>'mode'), ''), 'checklist') = 'checklist'
      AND e.elem->'checklistAnswers' IS NOT NULL
      AND pg_catalog.jsonb_typeof(e.elem->'checklistAnswers') NOT IN ('array', 'null');

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        r.id,
        NULLIF(pg_catalog.btrim(e.elem->>'id'), ''),
        ca.ord::INTEGER,
        NULL,
        'checklistAnswers[]',
        'SKIP',
        'CHECKLIST_ITEM_NOT_OBJECT',
        'Elemen checklistAnswers ke-' || ca.ord::TEXT || ' bukan object JSONB: ' || pg_catalog.jsonb_typeof(ca.elem)
    FROM public.reports r
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
            ELSE '[]'::jsonb
        END
    ) AS e(elem)
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(e.elem) = 'object'
             AND pg_catalog.jsonb_typeof(e.elem->'checklistAnswers') = 'array'
            THEN e.elem->'checklistAnswers'
            ELSE '[]'::jsonb
        END
    ) WITH ORDINALITY AS ca(elem, ord)
    WHERE pg_catalog.jsonb_typeof(e.elem) = 'object'
      AND NULLIF(pg_catalog.btrim(COALESCE(e.elem->>'id', '')), '') IS NOT NULL
      AND COALESCE(NULLIF(pg_catalog.btrim(e.elem->>'mode'), ''), 'checklist') = 'checklist'
      AND pg_catalog.jsonb_typeof(ca.elem) <> 'object';

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        r.id,
        NULLIF(pg_catalog.btrim(e.elem->>'id'), ''),
        ca.ord::INTEGER,
        NULL,
        'checklistAnswers[]',
        'SKIP',
        'INVALID_QUESTION_INDEX',
        'Nilai questionIndex cacat atau di luar 1..10: ' || COALESCE(ca.elem->>'questionIndex', '<null>')
    FROM public.reports r
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
            ELSE '[]'::jsonb
        END
    ) AS e(elem)
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(e.elem) = 'object'
             AND pg_catalog.jsonb_typeof(e.elem->'checklistAnswers') = 'array'
            THEN e.elem->'checklistAnswers'
            ELSE '[]'::jsonb
        END
    ) WITH ORDINALITY AS ca(elem, ord)
    WHERE pg_catalog.jsonb_typeof(e.elem) = 'object'
      AND NULLIF(pg_catalog.btrim(COALESCE(e.elem->>'id', '')), '') IS NOT NULL
      AND COALESCE(NULLIF(pg_catalog.btrim(e.elem->>'mode'), ''), 'checklist') = 'checklist'
      AND pg_catalog.jsonb_typeof(ca.elem) = 'object'
      AND NULLIF(pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')), '') IS NOT NULL
      AND (
          CASE
              WHEN pg_catalog.btrim(ca.elem->>'questionIndex') ~ '^[0-9]+$'
               AND pg_catalog.length(pg_catalog.btrim(ca.elem->>'questionIndex')) <= 9
              THEN CASE
                  WHEN pg_catalog.btrim(ca.elem->>'questionIndex')::INTEGER BETWEEN 1 AND 10 THEN false
                  ELSE true
              END
              ELSE true
          END
      );

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        r.id,
        NULLIF(pg_catalog.btrim(e.elem->>'id'), ''),
        (
            CASE
                WHEN pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')) ~ '^[0-9]+$'
                 AND pg_catalog.length(pg_catalog.btrim(ca.elem->>'questionIndex')) <= 9
                THEN pg_catalog.btrim(ca.elem->>'questionIndex')::INTEGER
                WHEN NULLIF(pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')), '') IS NULL
                THEN ca.ord::INTEGER
                ELSE NULL
            END
        ),
        NULL,
        'checklist.involvedStudents',
        'SKIP',
        'CHECKLIST_INVOLVED_NOT_ARRAY',
        'checklistAnswers[].involvedStudents bukan array: ' || pg_catalog.jsonb_typeof(ca.elem->'involvedStudents')
    FROM public.reports r
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
            ELSE '[]'::jsonb
        END
    ) AS e(elem)
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(e.elem) = 'object'
             AND pg_catalog.jsonb_typeof(e.elem->'checklistAnswers') = 'array'
            THEN e.elem->'checklistAnswers'
            ELSE '[]'::jsonb
        END
    ) WITH ORDINALITY AS ca(elem, ord)
    WHERE pg_catalog.jsonb_typeof(e.elem) = 'object'
      AND NULLIF(pg_catalog.btrim(COALESCE(e.elem->>'id', '')), '') IS NOT NULL
      AND COALESCE(NULLIF(pg_catalog.btrim(e.elem->>'mode'), ''), 'checklist') = 'checklist'
      AND pg_catalog.jsonb_typeof(ca.elem) = 'object'
      AND ca.elem->'involvedStudents' IS NOT NULL
      AND pg_catalog.jsonb_typeof(ca.elem->'involvedStudents') NOT IN ('array', 'null');

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        r.id,
        NULLIF(pg_catalog.btrim(e.elem->>'id'), ''),
        (
            CASE
                WHEN pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')) ~ '^[0-9]+$'
                 AND pg_catalog.length(pg_catalog.btrim(ca.elem->>'questionIndex')) <= 9
                THEN pg_catalog.btrim(ca.elem->>'questionIndex')::INTEGER
                WHEN NULLIF(pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')), '') IS NULL
                THEN ca.ord::INTEGER
                ELSE NULL
            END
        ),
        NULL,
        'checklist.involvedStudents[]',
        'SKIP',
        'CHECKLIST_STUDENT_NOT_OBJECT',
        'Elemen checklist.involvedStudents ke-' || st.ord::TEXT || ' bukan object JSONB: ' || pg_catalog.jsonb_typeof(st.elem)
    FROM public.reports r
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
            ELSE '[]'::jsonb
        END
    ) AS e(elem)
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(e.elem) = 'object'
             AND pg_catalog.jsonb_typeof(e.elem->'checklistAnswers') = 'array'
            THEN e.elem->'checklistAnswers'
            ELSE '[]'::jsonb
        END
    ) WITH ORDINALITY AS ca(elem, ord)
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(ca.elem) = 'object'
             AND pg_catalog.jsonb_typeof(ca.elem->'involvedStudents') = 'array'
            THEN ca.elem->'involvedStudents'
            ELSE '[]'::jsonb
        END
    ) WITH ORDINALITY AS st(elem, ord)
    WHERE pg_catalog.jsonb_typeof(e.elem) = 'object'
      AND NULLIF(pg_catalog.btrim(COALESCE(e.elem->>'id', '')), '') IS NOT NULL
      AND COALESCE(NULLIF(pg_catalog.btrim(e.elem->>'mode'), ''), 'checklist') = 'checklist'
      AND pg_catalog.jsonb_typeof(ca.elem) = 'object'
      AND pg_catalog.jsonb_typeof(st.elem) <> 'object';

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        r.id,
        NULLIF(pg_catalog.btrim(e.elem->>'id'), ''),
        NULL,
        NULL,
        'entry.involvedStudents',
        'SKIP',
        'LEGACY_INVOLVED_NOT_ARRAY',
        'entry.involvedStudents pada entri checklist bukan array: ' || pg_catalog.jsonb_typeof(e.elem->'involvedStudents')
    FROM public.reports r
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
            ELSE '[]'::jsonb
        END
    ) AS e(elem)
    WHERE pg_catalog.jsonb_typeof(e.elem) = 'object'
      AND NULLIF(pg_catalog.btrim(COALESCE(e.elem->>'id', '')), '') IS NOT NULL
      AND COALESCE(NULLIF(pg_catalog.btrim(e.elem->>'mode'), ''), 'checklist') = 'checklist'
      AND e.elem->'involvedStudents' IS NOT NULL
      AND pg_catalog.jsonb_typeof(e.elem->'involvedStudents') NOT IN ('array', 'null');

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        r.id,
        NULLIF(pg_catalog.btrim(e.elem->>'id'), ''),
        NULL,
        NULL,
        'entry.involvedStudents[]',
        'SKIP',
        'LEGACY_STUDENT_NOT_OBJECT',
        'Elemen entry.involvedStudents ke-' || st.ord::TEXT || ' bukan object JSONB: ' || pg_catalog.jsonb_typeof(st.elem)
    FROM public.reports r
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
            ELSE '[]'::jsonb
        END
    ) AS e(elem)
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
        CASE
            WHEN pg_catalog.jsonb_typeof(e.elem) = 'object'
             AND pg_catalog.jsonb_typeof(e.elem->'involvedStudents') = 'array'
            THEN e.elem->'involvedStudents'
            ELSE '[]'::jsonb
        END
    ) WITH ORDINALITY AS st(elem, ord)
    WHERE pg_catalog.jsonb_typeof(e.elem) = 'object'
      AND NULLIF(pg_catalog.btrim(COALESCE(e.elem->>'id', '')), '') IS NOT NULL
      AND COALESCE(NULLIF(pg_catalog.btrim(e.elem->>'mode'), ''), 'checklist') = 'checklist'
      AND pg_catalog.jsonb_typeof(st.elem) <> 'object';

    -- TAHAP 1: Ekstraksi & evaluasi dua sumber (checklist per pertanyaan + legacy entry)
    WITH report_entries_valid AS (
        SELECT
            r.id AS report_id,
            r.incident_date,
            NULLIF(pg_catalog.btrim(e.elem->>'id'), '') AS entry_id,
            NULLIF(pg_catalog.btrim(e.elem->>'jenjang'), '') AS entry_jenjang,
            e.elem AS entry_elem,
            CASE
                WHEN e.elem ? 'checklistAnswers'
                THEN pg_catalog.jsonb_typeof(e.elem->'checklistAnswers')
                ELSE 'missing'
            END AS qa_json_type,
            CASE
                WHEN pg_catalog.jsonb_typeof(e.elem->'checklistAnswers') = 'array'
                THEN pg_catalog.jsonb_array_length(e.elem->'checklistAnswers')
                ELSE 0
            END AS raw_qa_array_len
        FROM public.reports r
        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE
                WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
                ELSE '[]'::jsonb
            END
        ) AS e(elem)
        WHERE r.incident_date IS NOT NULL
          AND pg_catalog.jsonb_typeof(e.elem) = 'object'
          AND NULLIF(pg_catalog.btrim(COALESCE(e.elem->>'id', '')), '') IS NOT NULL
          AND COALESCE(NULLIF(pg_catalog.btrim(e.elem->>'mode'), ''), 'checklist') = 'checklist'
    ),
    checklist_items_raw AS (
        SELECT
            rev.report_id,
            rev.entry_id,
            rev.entry_jenjang,
            ca.elem AS qa_elem,
            (pg_catalog.jsonb_typeof(ca.elem) = 'object') AS is_object,
            CASE
                WHEN pg_catalog.jsonb_typeof(ca.elem) = 'object'
                THEN LOWER(pg_catalog.btrim(COALESCE(ca.elem->>'answer', '')))
                ELSE ''
            END AS answer_norm,
            (
                CASE
                    WHEN pg_catalog.jsonb_typeof(ca.elem) <> 'object' THEN NULL
                    WHEN pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')) ~ '^[0-9]+$'
                     AND pg_catalog.length(pg_catalog.btrim(ca.elem->>'questionIndex')) <= 9
                    THEN CASE
                        WHEN pg_catalog.btrim(ca.elem->>'questionIndex')::INTEGER BETWEEN 1 AND 10
                        THEN pg_catalog.btrim(ca.elem->>'questionIndex')::INTEGER
                        ELSE NULL
                    END
                    WHEN NULLIF(pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')), '') IS NULL
                     AND ca.ord BETWEEN 1 AND 10
                    THEN ca.ord::INTEGER
                    ELSE NULL
                END
            ) AS resolved_q_idx
        FROM report_entries_valid rev
        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE
                WHEN rev.qa_json_type = 'array'
                THEN rev.entry_elem->'checklistAnswers'
                ELSE '[]'::jsonb
            END
        ) WITH ORDINALITY AS ca(elem, ord)
    ),
    entry_checklist_summary AS (
        SELECT
            rev.report_id,
            rev.entry_id,
            rev.qa_json_type,
            rev.raw_qa_array_len,
            MIN(cir.resolved_q_idx) FILTER (WHERE cir.is_object AND cir.answer_norm = 'ya' AND cir.resolved_q_idx BETWEEN 1 AND 10) AS first_yes_q_idx,
            COUNT(*) FILTER (WHERE cir.is_object AND cir.answer_norm = 'ya' AND cir.resolved_q_idx BETWEEN 1 AND 10) AS yes_count,
            COUNT(*) FILTER (WHERE cir.is_object AND cir.answer_norm = 'ya') AS raw_yes_count,
            COUNT(*) FILTER (WHERE cir.is_object AND cir.answer_norm = 'tidak' AND cir.resolved_q_idx BETWEEN 1 AND 10) AS tidak_valid_count,
            COUNT(*) FILTER (WHERE cir.qa_elem IS NOT NULL AND NOT cir.is_object) AS non_object_qa_count,
            COUNT(*) FILTER (WHERE cir.is_object AND (cir.resolved_q_idx IS NULL OR cir.resolved_q_idx NOT BETWEEN 1 AND 10)) AS invalid_qidx_qa_count,
            COUNT(*) FILTER (WHERE cir.is_object AND cir.answer_norm NOT IN ('ya', 'tidak')) AS other_or_empty_answer_count
        FROM report_entries_valid rev
        LEFT JOIN checklist_items_raw cir
          ON cir.report_id = rev.report_id
         AND cir.entry_id = rev.entry_id
        GROUP BY rev.report_id, rev.entry_id, rev.qa_json_type, rev.raw_qa_array_len
    ),
    entry_no_yes_classified AS (
        SELECT
            report_id,
            entry_id,
            qa_json_type,
            raw_qa_array_len,
            tidak_valid_count,
            non_object_qa_count,
            invalid_qidx_qa_count,
            raw_yes_count,
            other_or_empty_answer_count,
            CASE
                WHEN qa_json_type NOT IN ('missing', 'null', 'array')
                  OR non_object_qa_count > 0
                  OR invalid_qidx_qa_count > 0
                  OR raw_yes_count > 0
                THEN 'legacy_corrupt_checklist'
                WHEN qa_json_type IN ('missing', 'null')
                  OR (qa_json_type = 'array' AND raw_qa_array_len = 0)
                THEN 'legacy_empty_checklist'
                WHEN qa_json_type = 'array'
                 AND raw_qa_array_len > 0
                 AND non_object_qa_count = 0
                 AND invalid_qidx_qa_count = 0
                 AND raw_yes_count = 0
                 AND other_or_empty_answer_count = 0
                 AND tidak_valid_count = raw_qa_array_len
                THEN 'legacy_all_tidak'
                ELSE 'legacy_no_yes_incomplete'
            END AS no_yes_condition
        FROM entry_checklist_summary
        WHERE yes_count = 0
    )
    INSERT INTO pg_temp.tmp_backfill_no_yes_entries (
        report_id, entry_id, no_yes_condition, qa_json_type, raw_qa_array_len,
        tidak_valid_count, non_object_qa_count, invalid_qidx_qa_count,
        raw_yes_count, other_or_empty_answer_count
    )
    SELECT
        report_id, entry_id, no_yes_condition, qa_json_type, raw_qa_array_len,
        tidak_valid_count, non_object_qa_count, invalid_qidx_qa_count,
        raw_yes_count, other_or_empty_answer_count
    FROM entry_no_yes_classified;

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        nye.report_id,
        nye.entry_id,
        0,
        NULL,
        nye.no_yes_condition,
        'INFO',
        CASE nye.no_yes_condition
            WHEN 'legacy_all_tidak' THEN 'ENTRY_NO_YES_ALL_TIDAK'
            WHEN 'legacy_no_yes_incomplete' THEN 'ENTRY_NO_YES_INCOMPLETE'
            WHEN 'legacy_empty_checklist' THEN 'ENTRY_NO_YES_EMPTY_CHECKLIST'
            ELSE 'ENTRY_NO_YES_CORRUPT_CHECKLIST'
        END,
        CASE nye.no_yes_condition
            WHEN 'legacy_all_tidak' THEN
                'Entri Mode A dengan seluruh ' || nye.tidak_valid_count::TEXT || ' item checklist valid bernilai TIDAK; tidak membuat pemetaan fiktif q1..q10.'
            WHEN 'legacy_no_yes_incomplete' THEN
                'Entri Mode A tanpa jawaban YA dengan checklist belum lengkap (' || nye.tidak_valid_count::TEXT || ' TIDAK, ' || nye.other_or_empty_answer_count::TEXT || ' kosong/selain Ya-Tidak); tidak membuat pemetaan fiktif q1..q10.'
            WHEN 'legacy_empty_checklist' THEN
                'Entri Mode A dengan checklistAnswers kosong/null/tidak ada (type=' || nye.qa_json_type || ', len=' || nye.raw_qa_array_len::TEXT || '); tidak membuat pemetaan fiktif q1..q10.'
            ELSE
                'Entri Mode A dengan checklistAnswers/elemen/questionIndex cacat (type=' || nye.qa_json_type || ', non_obj=' || nye.non_object_qa_count::TEXT || ', invalid_qidx=' || nye.invalid_qidx_qa_count::TEXT || ', raw_yes_invalid_qidx=' || nye.raw_yes_count::TEXT || '); tidak membuat pemetaan fiktif q1..q10.'
        END
    FROM pg_temp.tmp_backfill_no_yes_entries nye;

    WITH report_entries_valid AS (
        SELECT
            r.id AS report_id,
            r.incident_date,
            NULLIF(pg_catalog.btrim(e.elem->>'id'), '') AS entry_id,
            NULLIF(pg_catalog.btrim(e.elem->>'jenjang'), '') AS entry_jenjang,
            e.elem AS entry_elem
        FROM public.reports r
        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE
                WHEN pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
                ELSE '[]'::jsonb
            END
        ) AS e(elem)
        WHERE r.incident_date IS NOT NULL
          AND pg_catalog.jsonb_typeof(e.elem) = 'object'
          AND NULLIF(pg_catalog.btrim(COALESCE(e.elem->>'id', '')), '') IS NOT NULL
          AND COALESCE(NULLIF(pg_catalog.btrim(e.elem->>'mode'), ''), 'checklist') = 'checklist'
    ),
    checklist_questions AS (
        SELECT
            rev.report_id,
            rev.entry_id,
            rev.entry_jenjang,
            ca.elem AS qa_elem,
            LOWER(pg_catalog.btrim(COALESCE(ca.elem->>'answer', ''))) AS answer_norm,
            (
                CASE
                    WHEN pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')) ~ '^[0-9]+$'
                     AND pg_catalog.length(pg_catalog.btrim(ca.elem->>'questionIndex')) <= 9
                    THEN CASE
                        WHEN pg_catalog.btrim(ca.elem->>'questionIndex')::INTEGER BETWEEN 1 AND 10
                        THEN pg_catalog.btrim(ca.elem->>'questionIndex')::INTEGER
                        ELSE NULL
                    END
                    WHEN NULLIF(pg_catalog.btrim(COALESCE(ca.elem->>'questionIndex', '')), '') IS NULL
                     AND ca.ord BETWEEN 1 AND 10
                    THEN ca.ord::INTEGER
                    ELSE NULL
                END
            ) AS resolved_q_idx
        FROM report_entries_valid rev
        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE
                WHEN pg_catalog.jsonb_typeof(rev.entry_elem->'checklistAnswers') = 'array'
                THEN rev.entry_elem->'checklistAnswers'
                ELSE '[]'::jsonb
            END
        ) WITH ORDINALITY AS ca(elem, ord)
        WHERE pg_catalog.jsonb_typeof(ca.elem) = 'object'
    ),
    entry_first_yes AS (
        SELECT
            rev.report_id,
            rev.entry_id,
            MIN(cq.resolved_q_idx) FILTER (WHERE cq.answer_norm = 'ya' AND cq.resolved_q_idx BETWEEN 1 AND 10) AS first_yes_q_idx
        FROM report_entries_valid rev
        JOIN checklist_questions cq
          ON cq.report_id = rev.report_id
         AND cq.entry_id = rev.entry_id
        GROUP BY rev.report_id, rev.entry_id
        HAVING MIN(cq.resolved_q_idx) FILTER (WHERE cq.answer_norm = 'ya' AND cq.resolved_q_idx BETWEEN 1 AND 10) BETWEEN 1 AND 10
    ),
    entry_no_yes AS (
        SELECT
            nye.report_id,
            nye.entry_id,
            nye.no_yes_condition
        FROM pg_temp.tmp_backfill_no_yes_entries nye
    ),
    source_question_raw AS (
        SELECT
            cq.report_id,
            cq.entry_id,
            cq.entry_jenjang,
            cq.resolved_q_idx AS target_question_index,
            'checklist'::TEXT AS source_type,
            1 AS source_priority,
            st.ord::INTEGER AS item_ord,
            NULLIF(pg_catalog.btrim(st.elem->>'studentId'), '') AS raw_student_id,
            CASE
                WHEN NULLIF(pg_catalog.btrim(st.elem->>'studentId'), '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                THEN pg_catalog.btrim(st.elem->>'studentId')::UUID
                ELSE NULL
            END AS student_uuid,
            COALESCE(
                NULLIF(pg_catalog.btrim(st.elem->>'incidentCategory'), ''),
                NULLIF(pg_catalog.btrim(st.elem->>'category'), '')
            ) AS raw_category,
            COALESCE(
                NULLIF(pg_catalog.regexp_replace(pg_catalog.btrim(st.elem->>'customCategory'), '\s+', ' ', 'g'), ''),
                NULLIF(pg_catalog.regexp_replace(pg_catalog.btrim(st.elem->>'custom_category'), '\s+', ' ', 'g'), '')
            ) AS raw_custom_category,
            COALESCE(
                NULLIF(pg_catalog.btrim(st.elem->>'description'), ''),
                NULLIF(pg_catalog.btrim(st.elem->>'incident_description'), '')
            ) AS raw_description
        FROM checklist_questions cq
        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE
                WHEN pg_catalog.jsonb_typeof(cq.qa_elem->'involvedStudents') = 'array'
                THEN cq.qa_elem->'involvedStudents'
                ELSE '[]'::jsonb
            END
        ) WITH ORDINALITY AS st(elem, ord)
        WHERE cq.answer_norm = 'ya'
          AND cq.resolved_q_idx BETWEEN 1 AND 10
          AND pg_catalog.jsonb_typeof(st.elem) = 'object'
    ),
    source_question_explicit_complete_at_target AS (
        SELECT DISTINCT
            sq.report_id,
            sq.entry_id,
            sq.target_question_index,
            sq.student_uuid
        FROM source_question_raw sq
        JOIN public.students s
          ON s.id = sq.student_uuid
        WHERE sq.student_uuid IS NOT NULL
          AND sq.entry_jenjang IN ('SRD', 'SRMP', 'SRMA')
          AND s.jenjang = sq.entry_jenjang
          AND sq.raw_category IN ('Pelanggaran', 'Sakit', 'Lainnya')
          AND (sq.raw_category <> 'Lainnya' OR sq.raw_custom_category IS NOT NULL)
          AND sq.raw_description IS NOT NULL
    ),
    source_question_incomplete_at_target AS (
        SELECT DISTINCT
            sq.report_id,
            sq.entry_id,
            sq.target_question_index,
            sq.student_uuid
        FROM source_question_raw sq
        LEFT JOIN public.students s
          ON s.id = sq.student_uuid
        WHERE sq.student_uuid IS NOT NULL
          AND NOT (
              s.id IS NOT NULL
              AND sq.entry_jenjang IN ('SRD', 'SRMP', 'SRMA')
              AND s.jenjang = sq.entry_jenjang
              AND sq.raw_category IN ('Pelanggaran', 'Sakit', 'Lainnya')
              AND (sq.raw_category <> 'Lainnya' OR sq.raw_custom_category IS NOT NULL)
              AND sq.raw_description IS NOT NULL
          )
    ),
    source_entry_legacy_raw AS (
        SELECT
            rev.report_id,
            rev.entry_id,
            rev.entry_jenjang,
            efy.first_yes_q_idx AS target_question_index,
            'legacy'::TEXT AS source_type,
            2 AS source_priority,
            st.ord::INTEGER AS item_ord,
            NULLIF(pg_catalog.btrim(st.elem->>'studentId'), '') AS raw_student_id,
            CASE
                WHEN NULLIF(pg_catalog.btrim(st.elem->>'studentId'), '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                THEN pg_catalog.btrim(st.elem->>'studentId')::UUID
                ELSE NULL
            END AS student_uuid,
            COALESCE(
                NULLIF(pg_catalog.btrim(st.elem->>'incidentCategory'), ''),
                NULLIF(pg_catalog.btrim(st.elem->>'category'), '')
            ) AS raw_category,
            COALESCE(
                NULLIF(pg_catalog.regexp_replace(pg_catalog.btrim(st.elem->>'customCategory'), '\s+', ' ', 'g'), ''),
                NULLIF(pg_catalog.regexp_replace(pg_catalog.btrim(st.elem->>'custom_category'), '\s+', ' ', 'g'), '')
            ) AS raw_custom_category,
            COALESCE(
                NULLIF(pg_catalog.btrim(st.elem->>'description'), ''),
                NULLIF(pg_catalog.btrim(st.elem->>'incident_description'), '')
            ) AS raw_description
        FROM report_entries_valid rev
        JOIN entry_first_yes efy
          ON efy.report_id = rev.report_id
         AND efy.entry_id = rev.entry_id
        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE
                WHEN pg_catalog.jsonb_typeof(rev.entry_elem->'involvedStudents') = 'array'
                THEN rev.entry_elem->'involvedStudents'
                ELSE '[]'::jsonb
            END
        ) WITH ORDINALITY AS st(elem, ord)
        WHERE pg_catalog.jsonb_typeof(st.elem) = 'object'
          AND NOT EXISTS (
              SELECT 1
              FROM source_question_explicit_complete_at_target sqc
              WHERE sqc.report_id = rev.report_id
                AND sqc.entry_id = rev.entry_id
                AND sqc.target_question_index = efy.first_yes_q_idx
                AND sqc.student_uuid = (
                    CASE
                        WHEN NULLIF(pg_catalog.btrim(st.elem->>'studentId'), '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                        THEN pg_catalog.btrim(st.elem->>'studentId')::UUID
                        ELSE NULL
                    END
                )
          )
    ),
    student_entry_target_questions AS (
        SELECT
            t.report_id,
            t.entry_id,
            t.student_uuid,
            COUNT(DISTINCT t.target_question_index) AS distinct_target_q_count
        FROM (
            SELECT report_id, entry_id, student_uuid, target_question_index
            FROM source_question_raw
            WHERE student_uuid IS NOT NULL
            UNION ALL
            SELECT report_id, entry_id, student_uuid, target_question_index
            FROM source_entry_legacy_raw
            WHERE student_uuid IS NOT NULL
        ) AS t
        GROUP BY t.report_id, t.entry_id, t.student_uuid
    ),
    source_question_evaluated AS (
        SELECT
            sq.report_id,
            sq.entry_id,
            sq.entry_jenjang,
            sq.target_question_index,
            sq.source_type,
            CASE
                WHEN sq.raw_description IS NOT NULL THEN 1
                ELSE 3
            END AS source_priority,
            sq.item_ord,
            sq.raw_student_id,
            sq.student_uuid,
            sq.raw_category,
            sq.raw_custom_category,
            sq.raw_description,
            NULLIF(pg_catalog.btrim(rs0.incident_description), '') AS q0_description,
            CASE
                WHEN sq.raw_description IS NOT NULL THEN sq.raw_description
                WHEN NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NOT NULL
                     AND COALESCE(setq.distinct_target_q_count, 0) = 1
                THEN NULLIF(pg_catalog.btrim(rs0.incident_description), '')
                ELSE NULL
            END AS final_description,
            (
                sq.raw_description IS NULL
                AND NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NOT NULL
                AND COALESCE(setq.distinct_target_q_count, 0) = 1
            ) AS used_q0_fallback,
            false AS used_legacy_fallback,
            (rs0.id IS NOT NULL) AS already_has_q0,
            (
                sq.student_uuid IS NOT NULL
                AND s.id IS NOT NULL
                AND sq.entry_jenjang IN ('SRD', 'SRMP', 'SRMA')
                AND s.jenjang = sq.entry_jenjang
                AND sq.raw_category IN ('Pelanggaran', 'Sakit', 'Lainnya')
                AND (sq.raw_category <> 'Lainnya' OR sq.raw_custom_category IS NOT NULL)
                AND (
                    sq.raw_description IS NOT NULL
                    OR (
                        NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NOT NULL
                        AND COALESCE(setq.distinct_target_q_count, 0) = 1
                    )
                )
            ) AS is_valid,
            CASE
                WHEN sq.student_uuid IS NULL THEN 'INVALID_STUDENT_UUID'
                WHEN s.id IS NULL THEN 'STUDENT_NOT_FOUND'
                WHEN sq.entry_jenjang IS NULL OR sq.entry_jenjang NOT IN ('SRD', 'SRMP', 'SRMA') OR s.jenjang <> sq.entry_jenjang THEN 'JENJANG_MISMATCH'
                WHEN sq.raw_category IS NULL OR sq.raw_category NOT IN ('Pelanggaran', 'Sakit', 'Lainnya') THEN 'INVALID_CATEGORY'
                WHEN sq.raw_category = 'Lainnya' AND sq.raw_custom_category IS NULL THEN 'EMPTY_CUSTOM_CATEGORY'
                WHEN sq.raw_description IS NULL
                     AND NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NOT NULL
                     AND COALESCE(setq.distinct_target_q_count, 0) > 1
                THEN 'AMBIGUOUS_Q0_DESCRIPTION_FALLBACK'
                WHEN sq.raw_description IS NULL
                     AND NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NULL
                THEN 'EMPTY_DESCRIPTION_NO_FALLBACK'
                ELSE NULL
            END AS skip_reason
        FROM source_question_raw sq
        LEFT JOIN public.students s
          ON s.id = sq.student_uuid
        LEFT JOIN public.report_students rs0
          ON rs0.report_id = sq.report_id
         AND rs0.entry_id = sq.entry_id
         AND rs0.student_id = sq.student_uuid
         AND rs0.question_index = 0
        LEFT JOIN student_entry_target_questions setq
          ON setq.report_id = sq.report_id
         AND setq.entry_id = sq.entry_id
         AND setq.student_uuid = sq.student_uuid
    ),
    source_entry_legacy_evaluated AS (
        SELECT
            sl.report_id,
            sl.entry_id,
            sl.entry_jenjang,
            sl.target_question_index,
            sl.source_type,
            CASE
                WHEN sl.raw_description IS NOT NULL THEN 2
                ELSE 4
            END AS source_priority,
            sl.item_ord,
            sl.raw_student_id,
            sl.student_uuid,
            sl.raw_category,
            sl.raw_custom_category,
            sl.raw_description,
            NULLIF(pg_catalog.btrim(rs0.incident_description), '') AS q0_description,
            CASE
                WHEN sl.raw_description IS NOT NULL THEN sl.raw_description
                WHEN NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NOT NULL
                     AND COALESCE(setq.distinct_target_q_count, 0) = 1
                THEN NULLIF(pg_catalog.btrim(rs0.incident_description), '')
                ELSE NULL
            END AS final_description,
            (
                sl.raw_description IS NULL
                AND NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NOT NULL
                AND COALESCE(setq.distinct_target_q_count, 0) = 1
            ) AS used_q0_fallback,
            EXISTS (
                SELECT 1
                FROM source_question_incomplete_at_target sqi
                WHERE sqi.report_id = sl.report_id
                  AND sqi.entry_id = sl.entry_id
                  AND sqi.target_question_index = sl.target_question_index
                  AND sqi.student_uuid = sl.student_uuid
            ) AS used_legacy_fallback,
            (rs0.id IS NOT NULL) AS already_has_q0,
            (
                sl.student_uuid IS NOT NULL
                AND s.id IS NOT NULL
                AND sl.entry_jenjang IN ('SRD', 'SRMP', 'SRMA')
                AND s.jenjang = sl.entry_jenjang
                AND sl.raw_category IN ('Pelanggaran', 'Sakit', 'Lainnya')
                AND (sl.raw_category <> 'Lainnya' OR sl.raw_custom_category IS NOT NULL)
                AND (
                    sl.raw_description IS NOT NULL
                    OR (
                        NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NOT NULL
                        AND COALESCE(setq.distinct_target_q_count, 0) = 1
                    )
                )
            ) AS is_valid,
            CASE
                WHEN sl.student_uuid IS NULL THEN 'INVALID_STUDENT_UUID'
                WHEN s.id IS NULL THEN 'STUDENT_NOT_FOUND'
                WHEN sl.entry_jenjang IS NULL OR sl.entry_jenjang NOT IN ('SRD', 'SRMP', 'SRMA') OR s.jenjang <> sl.entry_jenjang THEN 'JENJANG_MISMATCH'
                WHEN sl.raw_category IS NULL OR sl.raw_category NOT IN ('Pelanggaran', 'Sakit', 'Lainnya') THEN 'INVALID_CATEGORY'
                WHEN sl.raw_category = 'Lainnya' AND sl.raw_custom_category IS NULL THEN 'EMPTY_CUSTOM_CATEGORY'
                WHEN sl.raw_description IS NULL
                     AND NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NOT NULL
                     AND COALESCE(setq.distinct_target_q_count, 0) > 1
                THEN 'AMBIGUOUS_Q0_DESCRIPTION_FALLBACK'
                WHEN sl.raw_description IS NULL
                     AND NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NULL
                THEN 'EMPTY_DESCRIPTION_NO_FALLBACK'
                ELSE NULL
            END AS skip_reason
        FROM source_entry_legacy_raw sl
        LEFT JOIN public.students s
          ON s.id = sl.student_uuid
        LEFT JOIN public.report_students rs0
          ON rs0.report_id = sl.report_id
         AND rs0.entry_id = sl.entry_id
         AND rs0.student_id = sl.student_uuid
         AND rs0.question_index = 0
        LEFT JOIN student_entry_target_questions setq
          ON setq.report_id = sl.report_id
         AND setq.entry_id = sl.entry_id
         AND setq.student_uuid = sl.student_uuid
    ),
    source_entry_legacy_no_yes_raw AS (
        SELECT
            rev.report_id,
            rev.entry_id,
            rev.entry_jenjang,
            0 AS target_question_index,
            eny.no_yes_condition AS source_type,
            5 AS source_priority,
            st.ord::INTEGER AS item_ord,
            NULLIF(pg_catalog.btrim(st.elem->>'studentId'), '') AS raw_student_id,
            CASE
                WHEN NULLIF(pg_catalog.btrim(st.elem->>'studentId'), '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                THEN pg_catalog.btrim(st.elem->>'studentId')::UUID
                ELSE NULL
            END AS student_uuid,
            COALESCE(
                NULLIF(pg_catalog.btrim(st.elem->>'incidentCategory'), ''),
                NULLIF(pg_catalog.btrim(st.elem->>'category'), '')
            ) AS raw_category,
            COALESCE(
                NULLIF(pg_catalog.regexp_replace(pg_catalog.btrim(st.elem->>'customCategory'), '\s+', ' ', 'g'), ''),
                NULLIF(pg_catalog.regexp_replace(pg_catalog.btrim(st.elem->>'custom_category'), '\s+', ' ', 'g'), '')
            ) AS raw_custom_category,
            COALESCE(
                NULLIF(pg_catalog.btrim(st.elem->>'description'), ''),
                NULLIF(pg_catalog.btrim(st.elem->>'incident_description'), '')
            ) AS raw_description
        FROM report_entries_valid rev
        JOIN entry_no_yes eny
          ON eny.report_id = rev.report_id
         AND eny.entry_id = rev.entry_id
        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE
                WHEN pg_catalog.jsonb_typeof(rev.entry_elem->'involvedStudents') = 'array'
                THEN rev.entry_elem->'involvedStudents'
                ELSE '[]'::jsonb
            END
        ) WITH ORDINALITY AS st(elem, ord)
        WHERE pg_catalog.jsonb_typeof(st.elem) = 'object'
    ),
    source_entry_legacy_no_yes_evaluated AS (
        SELECT
            sny.report_id,
            sny.entry_id,
            sny.entry_jenjang,
            sny.target_question_index,
            sny.source_type,
            sny.source_priority,
            sny.item_ord,
            sny.raw_student_id,
            sny.student_uuid,
            sny.raw_category,
            sny.raw_custom_category,
            sny.raw_description,
            NULLIF(pg_catalog.btrim(rs0.incident_description), '') AS q0_description,
            COALESCE(sny.raw_description, NULLIF(pg_catalog.btrim(rs0.incident_description), '')) AS final_description,
            (sny.raw_description IS NULL AND NULLIF(pg_catalog.btrim(rs0.incident_description), '') IS NOT NULL) AS used_q0_fallback,
            false AS used_legacy_fallback,
            (rs0.id IS NOT NULL) AS already_has_q0,
            (
                sny.student_uuid IS NOT NULL
                AND s.id IS NOT NULL
                AND sny.entry_jenjang IN ('SRD', 'SRMP', 'SRMA')
                AND s.jenjang = sny.entry_jenjang
                AND sny.raw_category IN ('Pelanggaran', 'Sakit', 'Lainnya')
                AND (sny.raw_category <> 'Lainnya' OR sny.raw_custom_category IS NOT NULL)
                AND COALESCE(sny.raw_description, NULLIF(pg_catalog.btrim(rs0.incident_description), '')) IS NOT NULL
            ) AS is_valid,
            CASE
                WHEN sny.student_uuid IS NULL THEN 'INVALID_STUDENT_UUID'
                WHEN s.id IS NULL THEN 'STUDENT_NOT_FOUND'
                WHEN sny.entry_jenjang IS NULL OR sny.entry_jenjang NOT IN ('SRD', 'SRMP', 'SRMA') OR s.jenjang <> sny.entry_jenjang THEN 'JENJANG_MISMATCH'
                WHEN sny.raw_category IS NULL OR sny.raw_category NOT IN ('Pelanggaran', 'Sakit', 'Lainnya') THEN 'INVALID_CATEGORY'
                WHEN sny.raw_category = 'Lainnya' AND sny.raw_custom_category IS NULL THEN 'EMPTY_CUSTOM_CATEGORY'
                WHEN COALESCE(sny.raw_description, NULLIF(pg_catalog.btrim(rs0.incident_description), '')) IS NULL THEN 'EMPTY_DESCRIPTION_NO_FALLBACK'
                ELSE NULL
            END AS skip_reason
        FROM source_entry_legacy_no_yes_raw sny
        LEFT JOIN public.students s
          ON s.id = sny.student_uuid
        LEFT JOIN public.report_students rs0
          ON rs0.report_id = sny.report_id
         AND rs0.entry_id = sny.entry_id
         AND rs0.student_id = sny.student_uuid
         AND rs0.question_index = 0
    )
    INSERT INTO pg_temp.tmp_backfill_candidates (
        report_id, entry_id, entry_jenjang, target_question_index, source_type, source_priority,
        item_ord, raw_student_id, student_uuid, raw_category, raw_custom_category, raw_description,
        q0_description, final_description, used_q0_fallback, used_legacy_fallback, already_has_q0, is_valid, skip_reason
    )
    SELECT * FROM source_question_evaluated
    UNION ALL
    SELECT * FROM source_entry_legacy_evaluated
    UNION ALL
    SELECT * FROM source_entry_legacy_no_yes_evaluated;

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        c.report_id,
        c.entry_id,
        c.target_question_index,
        c.raw_student_id,
        c.source_type,
        'SKIP',
        c.skip_reason,
        CASE
            WHEN c.skip_reason = 'AMBIGUOUS_Q0_DESCRIPTION_FALLBACK' THEN
                'Fallback deskripsi q0 bersifat ambigu karena siswa terlibat pada lebih dari satu pertanyaan target di entri yang sama; tidak digandakan dan baris q0 dipertahankan.'
            WHEN c.target_question_index = 0 AND c.source_type = 'legacy_all_tidak' THEN
                'Kandidat legacy Mode A dengan seluruh jawaban checklist valid bernilai TIDAK tidak dapat dipetakan ke q1..q10 dan tidak valid untuk diselamatkan ke q0 (' || c.skip_reason || ').'
            WHEN c.target_question_index = 0 AND c.source_type = 'legacy_no_yes_incomplete' THEN
                'Kandidat legacy Mode A tanpa jawaban YA dengan checklist belum lengkap/kosong sebagian tidak dapat dipetakan ke q1..q10 dan tidak valid untuk diselamatkan ke q0 (' || c.skip_reason || ').'
            WHEN c.target_question_index = 0 AND c.source_type = 'legacy_empty_checklist' THEN
                'Kandidat legacy Mode A dengan checklistAnswers kosong/null/hilang tidak dapat dipetakan ke q1..q10 dan tidak valid untuk diselamatkan ke q0 (' || c.skip_reason || ').'
            WHEN c.target_question_index = 0 AND c.source_type = 'legacy_corrupt_checklist' THEN
                'Kandidat legacy Mode A dengan checklistAnswers/questionIndex cacat tidak dapat dipetakan ke q1..q10 dan tidak valid untuk diselamatkan ke q0 (' || c.skip_reason || ').'
            WHEN c.target_question_index = 0 THEN
                'Kandidat legacy Mode A tanpa jawaban YA tidak cukup data untuk pemetaan q1..q10 dan tidak dapat diselamatkan ke q0 (' || c.skip_reason || ').'
            ELSE
                'Kandidat tidak valid/tidak lengkap (' || c.skip_reason || ').'
        END
    FROM pg_temp.tmp_backfill_candidates c
    WHERE c.is_valid = false
      AND NOT EXISTS (
          SELECT 1
          FROM pg_temp.tmp_backfill_candidates c_ok
          WHERE c_ok.is_valid = true
            AND c_ok.report_id = c.report_id
            AND c_ok.entry_id = c.entry_id
            AND c_ok.target_question_index = c.target_question_index
            AND c_ok.student_uuid = c.student_uuid
      );

    INSERT INTO pg_temp.tmp_backfill_stage (
        report_id, entry_id, target_question_index, student_id, jenjang,
        incident_category, custom_category, final_description,
        source_type, source_priority, item_ord,
        used_q0_fallback, used_legacy_fallback
    )
    SELECT DISTINCT ON (c.report_id, c.entry_id, c.target_question_index, c.student_uuid)
        c.report_id,
        c.entry_id,
        c.target_question_index,
        c.student_uuid,
        c.entry_jenjang,
        c.raw_category,
        CASE WHEN c.raw_category = 'Lainnya' THEN c.raw_custom_category ELSE NULL END,
        c.final_description,
        c.source_type,
        c.source_priority,
        c.item_ord,
        c.used_q0_fallback,
        c.used_legacy_fallback
    FROM pg_temp.tmp_backfill_candidates c
    WHERE c.is_valid = true
      AND c.target_question_index BETWEEN 1 AND 10
      AND c.student_uuid IS NOT NULL
      AND c.entry_jenjang IN ('SRD', 'SRMP', 'SRMA')
    ORDER BY
        c.report_id,
        c.entry_id,
        c.target_question_index,
        c.student_uuid,
        c.source_priority ASC,
        c.item_ord ASC;

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        stg.report_id,
        stg.entry_id,
        stg.target_question_index,
        stg.student_id::TEXT,
        stg.source_type,
        'INFO',
        'FALLBACK_Q0_DESC',
        'Fallback deskripsi dari question_index = 0 valid secara tunggal karena hanya terdapat satu target pertanyaan (q' || stg.target_question_index::TEXT || ') untuk siswa ini pada entri tersebut.'
    FROM pg_temp.tmp_backfill_stage stg
    WHERE stg.used_q0_fallback = true
      AND NOT EXISTS (
          SELECT 1
          FROM public.report_students rs_ex
          WHERE rs_ex.report_id = stg.report_id
            AND rs_ex.entry_id = stg.entry_id
            AND rs_ex.question_index = stg.target_question_index
            AND rs_ex.student_id = stg.student_id
      );

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        stg.report_id,
        stg.entry_id,
        stg.target_question_index,
        stg.student_id::TEXT,
        stg.source_type,
        'INFO',
        'FALLBACK_LEGACY_DESC',
        'Kandidat legacy menyelamatkan keterlibatan siswa pada first_yes_q_idx karena kandidat checklist tidak memiliki deskripsi lengkap.'
    FROM pg_temp.tmp_backfill_stage stg
    WHERE stg.used_legacy_fallback = true
      AND NOT EXISTS (
          SELECT 1
          FROM public.report_students rs_ex
          WHERE rs_ex.report_id = stg.report_id
            AND rs_ex.entry_id = stg.entry_id
            AND rs_ex.question_index = stg.target_question_index
            AND rs_ex.student_id = stg.student_id
      );

    INSERT INTO pg_temp.tmp_backfill_legacy_q0_stage (
        report_id, entry_id, student_id, jenjang,
        incident_category, custom_category, final_description,
        source_type, item_ord
    )
    SELECT DISTINCT ON (c.report_id, c.entry_id, c.student_uuid)
        c.report_id,
        c.entry_id,
        c.student_uuid,
        c.entry_jenjang,
        c.raw_category,
        CASE WHEN c.raw_category = 'Lainnya' THEN c.raw_custom_category ELSE NULL END,
        c.final_description,
        c.source_type,
        c.item_ord
    FROM pg_temp.tmp_backfill_candidates c
    WHERE c.is_valid = true
      AND c.target_question_index = 0
      AND c.already_has_q0 = false
      AND c.student_uuid IS NOT NULL
      AND c.entry_jenjang IN ('SRD', 'SRMP', 'SRMA')
      AND NOT EXISTS (
          SELECT 1
          FROM public.report_students rs_ex
          WHERE rs_ex.report_id = c.report_id
            AND rs_ex.entry_id = c.entry_id
            AND rs_ex.question_index = 0
            AND rs_ex.student_id = c.student_uuid
      )
    ORDER BY
        c.report_id,
        c.entry_id,
        c.student_uuid,
        c.item_ord ASC;

    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        q0s.report_id,
        q0s.entry_id,
        0,
        q0s.student_id::TEXT,
        q0s.source_type,
        'INFO',
        CASE q0s.source_type
            WHEN 'legacy_all_tidak' THEN 'LEGACY_ALL_TIDAK_RESCUED_Q0'
            WHEN 'legacy_no_yes_incomplete' THEN 'LEGACY_NO_YES_INCOMPLETE_RESCUED_Q0'
            WHEN 'legacy_empty_checklist' THEN 'LEGACY_EMPTY_CHECKLIST_RESCUED_Q0'
            WHEN 'legacy_corrupt_checklist' THEN 'LEGACY_CORRUPT_CHECKLIST_RESCUED_Q0'
            ELSE 'LEGACY_NO_YES_RESCUED_Q0'
        END,
        CASE q0s.source_type
            WHEN 'legacy_all_tidak' THEN
                'Data legacy entry.involvedStudents pada Mode A dengan seluruh jawaban checklist valid bernilai TIDAK diselamatkan aman ke question_index = 0 tanpa membuat data fiktif q1..q10.'
            WHEN 'legacy_no_yes_incomplete' THEN
                'Data legacy entry.involvedStudents pada Mode A tanpa jawaban YA (checklist belum lengkap) diselamatkan aman ke question_index = 0 tanpa membuat data fiktif q1..q10.'
            WHEN 'legacy_empty_checklist' THEN
                'Data legacy entry.involvedStudents pada Mode A dengan checklistAnswers kosong/null/hilang diselamatkan aman ke question_index = 0 tanpa membuat data fiktif q1..q10.'
            ELSE
                'Data legacy entry.involvedStudents pada Mode A dengan checklistAnswers/questionIndex cacat diselamatkan aman ke question_index = 0 tanpa membuat data fiktif q1..q10.'
        END
    FROM pg_temp.tmp_backfill_legacy_q0_stage q0s;

    SELECT COUNT(*)
    INTO v_already_qn_count
    FROM pg_temp.tmp_backfill_stage stg
    WHERE EXISTS (
        SELECT 1
        FROM public.report_students rs
        WHERE rs.report_id = stg.report_id
          AND rs.entry_id = stg.entry_id
          AND rs.question_index = stg.target_question_index
          AND rs.student_id = stg.student_id
    );

    SELECT COUNT(*)
    INTO v_already_legacy_q0_count
    FROM (
        SELECT DISTINCT c.report_id, c.entry_id, c.student_uuid
        FROM pg_temp.tmp_backfill_candidates c
        WHERE c.target_question_index = 0
          AND c.is_valid = true
          AND c.already_has_q0 = true
    ) AS legacy_q0_existing;

    -- TAHAP 2 & 3: Promosi baris q0 -> qN (hanya jika tepat 1 target), INSERT qN baru, & penyelamatan q0 legacy Mode A tanpa YA
    PERFORM pg_catalog.set_config('sibahar.internal_backfill', '1', true);
    BEGIN
        WITH student_valid_target_counts AS (
            SELECT
                stg_cnt.report_id,
                stg_cnt.entry_id,
                stg_cnt.student_id,
                COUNT(DISTINCT stg_cnt.target_question_index) AS valid_target_q_count
            FROM pg_temp.tmp_backfill_stage stg_cnt
            WHERE stg_cnt.target_question_index BETWEEN 1 AND 10
            GROUP BY stg_cnt.report_id, stg_cnt.entry_id, stg_cnt.student_id
        ),
        promo_pick AS (
            SELECT DISTINCT ON (rs0.id)
                rs0.id AS q0_row_id,
                stg.target_question_index,
                stg.entry_id,
                stg.incident_category,
                CASE
                    WHEN stg.incident_category = 'Lainnya' THEN stg.custom_category
                    ELSE NULL
                END AS custom_category,
                stg.final_description
            FROM public.report_students rs0
            JOIN pg_temp.tmp_backfill_stage stg
              ON stg.report_id = rs0.report_id
             AND stg.entry_id = rs0.entry_id
             AND stg.student_id = rs0.student_id
            JOIN student_valid_target_counts svtc
              ON svtc.report_id = stg.report_id
             AND svtc.entry_id = stg.entry_id
             AND svtc.student_id = stg.student_id
            WHERE rs0.question_index = 0
              AND rs0.jenjang = stg.jenjang
              AND stg.target_question_index BETWEEN 1 AND 10
              AND svtc.valid_target_q_count = 1
              AND NOT EXISTS (
                  SELECT 1
                  FROM pg_temp.tmp_backfill_candidates c_amb
                  WHERE c_amb.report_id = rs0.report_id
                    AND c_amb.entry_id = rs0.entry_id
                    AND c_amb.student_uuid = rs0.student_id
                    AND c_amb.skip_reason = 'AMBIGUOUS_Q0_DESCRIPTION_FALLBACK'
                    AND NOT EXISTS (
                        SELECT 1
                        FROM pg_temp.tmp_backfill_candidates c_ok
                        WHERE c_ok.is_valid = true
                          AND c_ok.report_id = c_amb.report_id
                          AND c_ok.entry_id = c_amb.entry_id
                          AND c_ok.target_question_index = c_amb.target_question_index
                          AND c_ok.student_uuid = c_amb.student_uuid
                    )
              )
              AND NOT EXISTS (
                  SELECT 1
                  FROM public.report_students rs_qn
                  WHERE rs_qn.report_id = stg.report_id
                    AND rs_qn.entry_id = stg.entry_id
                    AND rs_qn.question_index = stg.target_question_index
                    AND rs_qn.student_id = stg.student_id
              )
            ORDER BY rs0.id, stg.target_question_index ASC
        )
        UPDATE public.report_students rs
        SET
            question_index = pp.target_question_index,
            question_entry_id = pp.entry_id || '::q' || pp.target_question_index::TEXT,
            incident_category = pp.incident_category,
            custom_category = CASE
                WHEN pp.incident_category = 'Lainnya' THEN pp.custom_category
                ELSE NULL
            END,
            incident_description = pp.final_description,
            updated_at = pg_catalog.now()
        FROM promo_pick pp
        WHERE rs.id = pp.q0_row_id;

        GET DIAGNOSTICS v_promoted_count = ROW_COUNT;

        INSERT INTO public.report_students (
            report_id,
            entry_id,
            question_index,
            question_entry_id,
            student_id,
            jenjang,
            student_name_snapshot,
            student_gender_snapshot,
            kelas_snapshot,
            incident_category,
            custom_category,
            incident_description,
            incident_date,
            shift,
            reporter_id,
            reporter_name
        )
        SELECT
            stg.report_id,
            stg.entry_id,
            stg.target_question_index,
            stg.entry_id || '::q' || stg.target_question_index::TEXT,
            stg.student_id,
            stg.jenjang,
            s.full_name,
            s.gender,
            s.kelas,
            stg.incident_category,
            stg.custom_category,
            stg.final_description,
            r.incident_date,
            r.shift,
            r.user_id,
            COALESCE(NULLIF(pg_catalog.btrim(r.reporter_name), ''), 'Petugas')
        FROM pg_temp.tmp_backfill_stage stg
        JOIN public.reports r
          ON r.id = stg.report_id
        JOIN public.students s
          ON s.id = stg.student_id
        WHERE stg.target_question_index BETWEEN 1 AND 10
          AND NOT EXISTS (
              SELECT 1
              FROM public.report_students rs_ex
              WHERE rs_ex.report_id = stg.report_id
                AND rs_ex.entry_id = stg.entry_id
                AND rs_ex.question_index = stg.target_question_index
                AND rs_ex.student_id = stg.student_id
          )
        ON CONFLICT (report_id, entry_id, question_index, student_id) DO NOTHING;

        GET DIAGNOSTICS v_inserted_count = ROW_COUNT;

        INSERT INTO public.report_students (
            report_id,
            entry_id,
            question_index,
            question_entry_id,
            student_id,
            jenjang,
            student_name_snapshot,
            student_gender_snapshot,
            kelas_snapshot,
            incident_category,
            custom_category,
            incident_description,
            incident_date,
            shift,
            reporter_id,
            reporter_name
        )
        SELECT
            q0s.report_id,
            q0s.entry_id,
            0,
            NULL,
            q0s.student_id,
            q0s.jenjang,
            s.full_name,
            s.gender,
            s.kelas,
            q0s.incident_category,
            q0s.custom_category,
            q0s.final_description,
            r.incident_date,
            r.shift,
            r.user_id,
            COALESCE(NULLIF(pg_catalog.btrim(r.reporter_name), ''), 'Petugas')
        FROM pg_temp.tmp_backfill_legacy_q0_stage q0s
        JOIN public.reports r
          ON r.id = q0s.report_id
        JOIN public.students s
          ON s.id = q0s.student_id
        WHERE NOT EXISTS (
            SELECT 1
            FROM public.report_students rs_ex
            WHERE rs_ex.report_id = q0s.report_id
              AND rs_ex.entry_id = q0s.entry_id
              AND rs_ex.question_index = 0
              AND rs_ex.student_id = q0s.student_id
        )
        ON CONFLICT (report_id, entry_id, question_index, student_id) DO NOTHING;

        GET DIAGNOSTICS v_rescued_q0_count = ROW_COUNT;
    EXCEPTION WHEN OTHERS THEN
        PERFORM pg_catalog.set_config('sibahar.internal_backfill', '0', true);
        RAISE;
    END;
    PERFORM pg_catalog.set_config('sibahar.internal_backfill', '0', true);

    -- TAHAP 4: Diagnostik residual baris question_index = 0 (dicocokkan per student_id)
    INSERT INTO pg_temp.tmp_backfill_diagnostics (report_id, entry_id, question_index, student_id_raw, source_type, severity, diag_code, detail)
    SELECT
        rs.report_id,
        rs.entry_id,
        0,
        rs.student_id::TEXT,
        'residual_q0',
        'INFO',
        CASE
            WHEN r.id IS NULL THEN 'RESIDUAL_Q0_ORPHAN_REPORT'
            WHEN e_match.entry_elem IS NULL THEN 'RESIDUAL_Q0_ENTRY_MISSING'
            WHEN e_match.entry_elem->>'mode' = 'other' THEN 'RESIDUAL_Q0_MODE_B'
            WHEN nye_res.no_yes_condition IS NOT NULL THEN
                CASE nye_res.no_yes_condition
                    WHEN 'legacy_corrupt_checklist' THEN 'RESIDUAL_Q0_CORRUPT_CHECKLIST'
                    WHEN 'legacy_empty_checklist' THEN 'RESIDUAL_Q0_EMPTY_CHECKLIST'
                    WHEN 'legacy_all_tidak' THEN 'RESIDUAL_Q0_ALL_TIDAK'
                    ELSE 'RESIDUAL_Q0_NO_YES_INCOMPLETE'
                END
            WHEN EXISTS (
                SELECT 1
                FROM pg_temp.tmp_backfill_candidates c_amb
                WHERE c_amb.report_id = rs.report_id
                  AND c_amb.entry_id = rs.entry_id
                  AND c_amb.student_uuid = rs.student_id
                  AND c_amb.skip_reason = 'AMBIGUOUS_Q0_DESCRIPTION_FALLBACK'
                  AND NOT EXISTS (
                      SELECT 1
                      FROM pg_temp.tmp_backfill_candidates c_ok
                      WHERE c_ok.is_valid = true
                        AND c_ok.report_id = c_amb.report_id
                        AND c_ok.entry_id = c_amb.entry_id
                        AND c_ok.target_question_index = c_amb.target_question_index
                        AND c_ok.student_uuid = c_amb.student_uuid
                  )
            )
            THEN 'RESIDUAL_Q0_AMBIGUOUS_FALLBACK_PRESERVED'
            WHEN EXISTS (
                SELECT 1
                FROM pg_temp.tmp_backfill_stage stg
                WHERE stg.report_id = rs.report_id
                  AND stg.entry_id = rs.entry_id
                  AND stg.student_id = rs.student_id
            )
            THEN 'RESIDUAL_Q0_CONFLICT_EXISTING_QN'
            WHEN EXISTS (
                SELECT 1
                FROM pg_temp.tmp_backfill_candidates c_inv
                WHERE c_inv.report_id = rs.report_id
                  AND c_inv.entry_id = rs.entry_id
                  AND c_inv.student_uuid = rs.student_id
                  AND c_inv.is_valid = false
            )
            THEN 'RESIDUAL_Q0_INVALID_CANDIDATE'
            ELSE 'RESIDUAL_Q0_STUDENT_NOT_IN_JSONB'
        END,
        'Baris question_index = 0 tetap dipertahankan tanpa DELETE.'
    FROM public.report_students rs
    LEFT JOIN public.reports r
      ON r.id = rs.report_id
    LEFT JOIN LATERAL (
        SELECT e.elem AS entry_elem
        FROM pg_catalog.jsonb_array_elements(
            CASE
                WHEN r.id IS NOT NULL AND pg_catalog.jsonb_typeof(r.entries) = 'array' THEN r.entries
                ELSE '[]'::jsonb
            END
        ) AS e(elem)
        WHERE pg_catalog.jsonb_typeof(e.elem) = 'object'
          AND e.elem->>'id' = rs.entry_id
        LIMIT 1
    ) AS e_match ON true
    LEFT JOIN pg_temp.tmp_backfill_no_yes_entries nye_res
      ON nye_res.report_id = rs.report_id
     AND nye_res.entry_id = rs.entry_id
    WHERE rs.question_index = 0;

    SELECT COUNT(*) INTO v_info_q0_fallback_count
    FROM pg_temp.tmp_backfill_diagnostics
    WHERE diag_code = 'FALLBACK_Q0_DESC';

    SELECT COUNT(*) INTO v_info_legacy_fallback_count
    FROM pg_temp.tmp_backfill_diagnostics
    WHERE diag_code = 'FALLBACK_LEGACY_DESC';

    RAISE NOTICE '[SIBAHAR BACKFILL] Selesai: promoted_q0_to_qn=%, inserted_qn=%, rescued_legacy_q0=%, already_exists_qn=%, already_exists_legacy_q0=%, info_fallback_q0=%, info_fallback_legacy=%',
        v_promoted_count,
        v_inserted_count,
        v_rescued_q0_count,
        v_already_qn_count,
        v_already_legacy_q0_count,
        v_info_q0_fallback_count,
        v_info_legacy_fallback_count;

    FOR v_diag_rec IN
        SELECT severity, diag_code, COUNT(*) AS total
        FROM pg_temp.tmp_backfill_diagnostics
        WHERE source_type <> 'residual_q0'
        GROUP BY severity, diag_code
        ORDER BY severity, diag_code
    LOOP
        RAISE NOTICE '[SIBAHAR BACKFILL DIAG %] %: % baris', v_diag_rec.severity, v_diag_rec.diag_code, v_diag_rec.total;
    END LOOP;

    FOR v_residual_rec IN
        SELECT diag_code, COUNT(*) AS total
        FROM pg_temp.tmp_backfill_diagnostics
        WHERE source_type = 'residual_q0'
        GROUP BY diag_code
        ORDER BY diag_code
    LOOP
        RAISE NOTICE '[SIBAHAR BACKFILL RESIDUAL_Q0] %: % baris', v_residual_rec.diag_code, v_residual_rec.total;
    END LOOP;

    IF pg_catalog.pg_my_temp_schema() <> 0::oid THEN
        DROP TABLE IF EXISTS pg_temp.tmp_backfill_no_yes_entries;
        DROP TABLE IF EXISTS pg_temp.tmp_backfill_legacy_q0_stage;
        DROP TABLE IF EXISTS pg_temp.tmp_backfill_stage;
        DROP TABLE IF EXISTS pg_temp.tmp_backfill_candidates;
        DROP TABLE IF EXISTS pg_temp.tmp_backfill_diagnostics;
    END IF;
END $$;

-- 7. PENYELARASAN SELURUH KEBIJAKAN RLS & STORAGE
-- Bersihkan kebijakan RLS lama/liar hanya pada 7 tabel inti public sebelum membuat kebijakan kanonik
DO $$
DECLARE
    pol RECORD;
BEGIN
    FOR pol IN
        SELECT schemaname, tablename, policyname
        FROM pg_catalog.pg_policies
        WHERE schemaname = 'public'
          AND tablename IN (
              'profiles',
              'report_categories',
              'reports',
              'notifications',
              'audit_logs',
              'students',
              'report_students'
          )
    LOOP
        EXECUTE pg_catalog.format(
            'DROP POLICY IF EXISTS %I ON %I.%I',
            pol.policyname,
            pol.schemaname,
            pol.tablename
        );
    END LOOP;
END $$;

-- A. public.profiles
DROP POLICY IF EXISTS "Profiles SELECT" ON public.profiles;
CREATE POLICY "Profiles SELECT"
    ON public.profiles FOR SELECT
    TO authenticated
    USING (auth.uid() = id OR public.is_kepala_sekolah() OR public.is_admin());

DROP POLICY IF EXISTS "Profiles UPDATE" ON public.profiles;
CREATE POLICY "Profiles UPDATE"
    ON public.profiles FOR UPDATE
    TO authenticated
    USING (auth.uid() = id OR public.is_admin())
    WITH CHECK (auth.uid() = id OR public.is_admin());

DROP POLICY IF EXISTS "Profiles INSERT by Admin or Self" ON public.profiles;
DROP POLICY IF EXISTS "Profiles INSERT by Admin" ON public.profiles;
CREATE POLICY "Profiles INSERT by Admin"
    ON public.profiles FOR INSERT
    TO authenticated
    WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Profiles DELETE by Admin" ON public.profiles;
DROP POLICY IF EXISTS "Profiles DELETE Block Policy" ON public.profiles;
CREATE POLICY "Profiles DELETE Block Policy"
    ON public.profiles FOR DELETE
    TO authenticated
    USING (false);

-- B. public.report_categories
DROP POLICY IF EXISTS "Categories SELECT" ON public.report_categories;
CREATE POLICY "Categories SELECT"
    ON public.report_categories FOR SELECT
    TO authenticated
    USING (true);

DROP POLICY IF EXISTS "Categories INSERT/UPDATE/DELETE by Admin" ON public.report_categories;
CREATE POLICY "Categories INSERT/UPDATE/DELETE by Admin"
    ON public.report_categories FOR ALL
    TO authenticated
    USING (public.is_admin())
    WITH CHECK (public.is_admin());

-- C. public.reports
DROP POLICY IF EXISTS "Reports SELECT Policy" ON public.reports;
CREATE POLICY "Reports SELECT Policy"
    ON public.reports FOR SELECT
    TO authenticated
    USING (
        public.is_user_active() AND (
            auth.uid() = user_id
            OR (public.is_kepala_sekolah() AND status <> 'draft')
        )
    );

DROP POLICY IF EXISTS "Reports INSERT Policy" ON public.reports;
CREATE POLICY "Reports INSERT Policy"
    ON public.reports FOR INSERT
    TO authenticated
    WITH CHECK (
        public.is_user_active()
        AND auth.uid() = user_id
        AND status IN ('draft', 'menunggu')
        AND EXISTS (
            SELECT 1
            FROM public.profiles p
            WHERE p.id = auth.uid()
              AND p.is_active = true
              AND p.role = user_role
        )
    );

DROP POLICY IF EXISTS "Reports UPDATE Policy" ON public.reports;
CREATE POLICY "Reports UPDATE Policy"
    ON public.reports FOR UPDATE
    TO authenticated
    USING (
        public.is_user_active() AND (
            auth.uid() = user_id
            OR (public.is_kepala_sekolah() AND status <> 'draft')
        )
    )
    WITH CHECK (
        public.is_user_active() AND (
            auth.uid() = user_id
            OR (public.is_kepala_sekolah() AND status <> 'draft')
        )
    );

DROP POLICY IF EXISTS "Reports DELETE Policy" ON public.reports;
CREATE POLICY "Reports DELETE Policy"
    ON public.reports FOR DELETE
    TO authenticated
    USING (
        auth.uid() IS NOT NULL
        AND public.is_user_active()
        AND status = 'selesai'
        AND (
            auth.uid() = user_id
            OR public.is_kepala_sekolah()
        )
    );

-- D. public.notifications
DROP POLICY IF EXISTS "Notifications SELECT" ON public.notifications;
CREATE POLICY "Notifications SELECT"
    ON public.notifications FOR SELECT
    TO authenticated
    USING (
        public.is_user_active() AND (
            auth.uid() = recipient_id
            OR (recipient_role = 'kepala_sekolah' AND public.is_kepala_sekolah())
            OR (recipient_role = 'admin' AND public.is_admin())
        )
    );

DROP POLICY IF EXISTS "Notifications UPDATE" ON public.notifications;
CREATE POLICY "Notifications UPDATE"
    ON public.notifications FOR UPDATE
    TO authenticated
    USING (
        public.is_user_active() AND (
            auth.uid() = recipient_id
            OR (recipient_role = 'kepala_sekolah' AND public.is_kepala_sekolah())
        )
    )
    WITH CHECK (
        public.is_user_active() AND (
            auth.uid() = recipient_id
            OR (recipient_role = 'kepala_sekolah' AND public.is_kepala_sekolah())
        )
    );

DROP POLICY IF EXISTS "Notifications INSERT" ON public.notifications;
CREATE POLICY "Notifications INSERT"
    ON public.notifications FOR INSERT
    TO authenticated
    WITH CHECK (false);

-- E. public.audit_logs
DROP POLICY IF EXISTS "Audit Logs INSERT" ON public.audit_logs;
CREATE POLICY "Audit Logs INSERT"
    ON public.audit_logs FOR INSERT
    TO authenticated
    WITH CHECK (false);

DROP POLICY IF EXISTS "Audit Logs SELECT" ON public.audit_logs;
CREATE POLICY "Audit Logs SELECT"
    ON public.audit_logs FOR SELECT
    TO authenticated
    USING (public.is_admin() OR public.is_kepala_sekolah());

-- F. public.students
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

-- G. public.report_students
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

-- H. Supabase Storage (report-attachments)
INSERT INTO storage.buckets (id, name, public)
VALUES ('report-attachments', 'report-attachments', false)
ON CONFLICT (id) DO UPDATE SET public = false;

DO $$
DECLARE
    pol RECORD;
BEGIN
    FOR pol IN
        SELECT policyname
        FROM pg_catalog.pg_policies
        WHERE schemaname = 'storage'
          AND tablename = 'objects'
          AND (
              policyname IN (
                  'Allow authenticated upload attachments',
                  'Allow public read attachments',
                  'Report attachments INSERT by active owner',
                  'Report attachments SELECT by owner or active kepala sekolah',
                  'Report attachments UPDATE by owner',
                  'Report attachments DELETE by owner'
              )
              OR COALESCE(qual, '') ~* 'report-attachments'
              OR COALESCE(with_check, '') ~* 'report-attachments'
          )
    LOOP
        EXECUTE pg_catalog.format(
            'DROP POLICY IF EXISTS %I ON storage.objects',
            pol.policyname
        );
    END LOOP;
END $$;

DROP POLICY IF EXISTS "Allow authenticated upload attachments" ON storage.objects;
DROP POLICY IF EXISTS "Allow public read attachments" ON storage.objects;
DROP POLICY IF EXISTS "Report attachments INSERT by active owner" ON storage.objects;
DROP POLICY IF EXISTS "Report attachments SELECT by owner or active kepala sekolah" ON storage.objects;

CREATE POLICY "Report attachments INSERT by active owner"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
    bucket_id = 'report-attachments'
    AND auth.uid() IS NOT NULL
    AND public.is_user_active()
    AND (storage.objects.owner_id IS NULL OR storage.objects.owner_id = auth.uid()::text)
    AND (storage.objects.owner IS NULL OR storage.objects.owner = auth.uid())
    AND (storage.objects.owner_id = auth.uid()::text OR storage.objects.owner = auth.uid())
    AND (storage.foldername(storage.objects.name))[1] = 'reports'
    AND pg_catalog.array_length(storage.foldername(storage.objects.name), 1) = 2
    AND COALESCE(NULLIF(pg_catalog.btrim(storage.filename(storage.objects.name)), ''), '') <> ''
    AND storage.objects.name NOT LIKE '%..%'
);

CREATE POLICY "Report attachments SELECT by owner or active kepala sekolah"
ON storage.objects FOR SELECT TO authenticated
USING (
    bucket_id = 'report-attachments'
    AND auth.uid() IS NOT NULL
    AND public.is_user_active()
    AND (
        (
            (storage.objects.owner_id IS NULL OR storage.objects.owner_id = auth.uid()::text)
            AND (storage.objects.owner IS NULL OR storage.objects.owner = auth.uid())
            AND (storage.objects.owner_id = auth.uid()::text OR storage.objects.owner = auth.uid())
        )
        OR EXISTS (
            SELECT 1
            FROM public.reports r
            WHERE (
                r.user_id = auth.uid()
                OR (
                    r.status <> 'draft'
                    AND public.is_kepala_sekolah()
                )
            )
            AND (
                r.attachment_url = storage.objects.name
                OR (
                    pg_catalog.jsonb_typeof(r.attachments) = 'array'
                    AND EXISTS (
                        SELECT 1
                        FROM pg_catalog.jsonb_array_elements(r.attachments) AS att
                        WHERE pg_catalog.jsonb_typeof(att) = 'object'
                          AND pg_catalog.btrim(COALESCE(att->>'storagePath', '')) = storage.objects.name
                    )
                )
                OR (
                    pg_catalog.jsonb_typeof(r.entries) = 'array'
                    AND EXISTS (
                        SELECT 1
                        FROM pg_catalog.jsonb_array_elements(r.entries) AS ent
                        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
                            CASE
                                WHEN pg_catalog.jsonb_typeof(ent) = 'object'
                                 AND pg_catalog.jsonb_typeof(ent->'checklistAnswers') = 'array'
                                THEN ent->'checklistAnswers'
                                ELSE '[]'::jsonb
                            END
                        ) AS ca
                        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
                            CASE
                                WHEN pg_catalog.jsonb_typeof(ca) = 'object'
                                 AND pg_catalog.jsonb_typeof(ca->'attachments') = 'array'
                                THEN ca->'attachments'
                                ELSE '[]'::jsonb
                            END
                        ) AS att
                        WHERE pg_catalog.jsonb_typeof(att) = 'object'
                          AND pg_catalog.btrim(COALESCE(att->>'storagePath', '')) = storage.objects.name
                    )
                )
            )
        )
    )
);

-- 8. PUBLIKASI REALTIME
DO $$ BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.reports;
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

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

-- 9. VERIFIKASI AKHIR KESELARASAN OBJEK KEAMANAN, TRIGGER, CONSTRAINT, KEBIJAKAN RLS & INDEKS
DO $$
DECLARE
    v_fn_check RECORD;
    v_missing_rls BIGINT := 0;
    v_missing_trg BIGINT := 0;
    v_missing_pol BIGINT := 0;
    v_extra_pol BIGINT := 0;
    v_rep_fk_cnt BIGINT := 0;
    v_stu_fk_del CHAR(1);
    v_uniq_idx_cnt BIGINT := 0;
BEGIN
    SELECT COUNT(*)
    INTO v_missing_rls
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname IN ('profiles', 'report_categories', 'reports', 'notifications', 'audit_logs', 'students', 'report_students')
      AND c.relrowsecurity IS NOT TRUE;

    IF v_missing_rls > 0 THEN
        RAISE EXCEPTION 'Verifikasi RLS gagal: terdapat % tabel inti public tanpa Row Level Security aktif.', v_missing_rls;
    END IF;

    SELECT COUNT(*)
    INTO v_missing_pol
    FROM (
        VALUES
            ('profiles', 'Profiles SELECT'),
            ('profiles', 'Profiles UPDATE'),
            ('profiles', 'Profiles INSERT by Admin'),
            ('profiles', 'Profiles DELETE Block Policy'),
            ('report_categories', 'Categories SELECT'),
            ('report_categories', 'Categories INSERT/UPDATE/DELETE by Admin'),
            ('reports', 'Reports SELECT Policy'),
            ('reports', 'Reports INSERT Policy'),
            ('reports', 'Reports UPDATE Policy'),
            ('reports', 'Reports DELETE Policy'),
            ('notifications', 'Notifications SELECT'),
            ('notifications', 'Notifications UPDATE'),
            ('notifications', 'Notifications INSERT'),
            ('audit_logs', 'Audit Logs INSERT'),
            ('audit_logs', 'Audit Logs SELECT'),
            ('students', 'Students SELECT Policy'),
            ('students', 'Students INSERT Admin Policy'),
            ('students', 'Students UPDATE Admin Policy'),
            ('students', 'Students DELETE Admin Policy'),
            ('report_students', 'Report Students SELECT Policy'),
            ('report_students', 'Report Students INSERT Policy'),
            ('report_students', 'Report Students UPDATE Policy')
    ) AS req_pol(tbl, pol)
    WHERE NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_policies p
        WHERE p.schemaname = 'public'
          AND p.tablename = req_pol.tbl
          AND p.policyname = req_pol.pol
    );

    IF v_missing_pol > 0 THEN
        RAISE EXCEPTION 'Verifikasi RLS gagal: terdapat % kebijakan RLS kanonik yang belum terbentuk.', v_missing_pol;
    END IF;

    SELECT COUNT(*)
    INTO v_extra_pol
    FROM pg_catalog.pg_policies p
    WHERE p.schemaname = 'public'
      AND p.tablename IN ('profiles', 'report_categories', 'reports', 'notifications', 'audit_logs', 'students', 'report_students')
      AND (p.tablename, p.policyname) NOT IN (
            ('profiles', 'Profiles SELECT'),
            ('profiles', 'Profiles UPDATE'),
            ('profiles', 'Profiles INSERT by Admin'),
            ('profiles', 'Profiles DELETE Block Policy'),
            ('report_categories', 'Categories SELECT'),
            ('report_categories', 'Categories INSERT/UPDATE/DELETE by Admin'),
            ('reports', 'Reports SELECT Policy'),
            ('reports', 'Reports INSERT Policy'),
            ('reports', 'Reports UPDATE Policy'),
            ('reports', 'Reports DELETE Policy'),
            ('notifications', 'Notifications SELECT'),
            ('notifications', 'Notifications UPDATE'),
            ('notifications', 'Notifications INSERT'),
            ('audit_logs', 'Audit Logs INSERT'),
            ('audit_logs', 'Audit Logs SELECT'),
            ('students', 'Students SELECT Policy'),
            ('students', 'Students INSERT Admin Policy'),
            ('students', 'Students UPDATE Admin Policy'),
            ('students', 'Students DELETE Admin Policy'),
            ('report_students', 'Report Students SELECT Policy'),
            ('report_students', 'Report Students INSERT Policy'),
            ('report_students', 'Report Students UPDATE Policy')
      );

    IF v_extra_pol > 0 THEN
        RAISE EXCEPTION 'Verifikasi RLS gagal: masih ditemukan % kebijakan RLS non-kanonik pada 7 tabel inti public.', v_extra_pol;
    END IF;

    FOR v_fn_check IN
        SELECT
            expected.proname,
            expected.pronargs,
            expected.need_secdef,
            p.oid,
            r.rolname AS owner_name,
            p.prosecdef,
            p.proconfig
        FROM (
            VALUES
                ('is_user_active', 0, true),
                ('is_kepala_sekolah', 0, true),
                ('is_admin', 0, true),
                ('protect_profile_fields', 0, true),
                ('protect_reports_followup_fields', 0, true),
                ('protect_audit_logs_insert', 0, false),
                ('notify_kepala_sekolah_on_report', 0, true),
                ('audit_report_lifecycle', 0, true),
                ('delete_user_profile', 1, true),
                ('touch_students_updated_at', 0, true),
                ('validate_report_student_write', 0, true),
                ('sync_report_snapshot_to_report_students', 0, true),
                ('sync_report_students_for_report', 2, true)
        ) AS expected(proname, pronargs, need_secdef)
        LEFT JOIN pg_catalog.pg_namespace n ON n.nspname = 'public'
        LEFT JOIN pg_catalog.pg_proc p
          ON p.pronamespace = n.oid
         AND p.proname = expected.proname
         AND p.pronargs = expected.pronargs
        LEFT JOIN pg_catalog.pg_roles r ON r.oid = p.proowner
    LOOP
        IF v_fn_check.oid IS NULL THEN
            RAISE EXCEPTION 'Verifikasi fungsi gagal: public.%(% args) tidak ditemukan.', v_fn_check.proname, v_fn_check.pronargs;
        END IF;
        IF v_fn_check.owner_name IS DISTINCT FROM 'postgres' THEN
            RAISE EXCEPTION 'Verifikasi fungsi gagal: public.% wajib dimiliki postgres (aktual: %).', v_fn_check.proname, v_fn_check.owner_name;
        END IF;
        IF v_fn_check.need_secdef AND v_fn_check.prosecdef IS NOT TRUE THEN
            RAISE EXCEPTION 'Verifikasi fungsi gagal: public.% wajib SECURITY DEFINER.', v_fn_check.proname;
        END IF;
        IF v_fn_check.proconfig IS NULL OR NOT ('search_path=' = ANY(v_fn_check.proconfig)) THEN
            RAISE EXCEPTION 'Verifikasi fungsi gagal: public.% wajib menetapkan SET search_path = ''''.', v_fn_check.proname;
        END IF;
    END LOOP;

    SELECT COUNT(*)
    INTO v_missing_trg
    FROM (
        VALUES
            ('profiles', 'trg_protect_profile_fields'),
            ('reports', 'trg_protect_reports_followup_fields'),
            ('audit_logs', 'trg_protect_audit_logs_insert'),
            ('reports', 'on_report_inserted'),
            ('reports', 'trg_audit_report_lifecycle'),
            ('students', 'trg_students_updated_at'),
            ('report_students', 'trg_validate_report_student_write'),
            ('reports', 'trg_sync_report_snapshot_to_report_students')
    ) AS req(tbl, trg)
    WHERE NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_trigger t
        JOIN pg_catalog.pg_class c ON c.oid = t.tgrelid
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = req.tbl
          AND t.tgname = req.trg
          AND NOT t.tgisinternal
          AND t.tgenabled = 'O'
    );

    IF v_missing_trg > 0 THEN
        RAISE EXCEPTION 'Verifikasi trigger gagal: terdapat % trigger keamanan/sinkronisasi yang belum aktif.', v_missing_trg;
    END IF;

    SELECT COUNT(*)
    INTO v_rep_fk_cnt
    FROM pg_catalog.pg_constraint con
    JOIN pg_catalog.pg_class c ON c.oid = con.conrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'report_students'
      AND con.contype = 'f'
      AND con.confrelid = 'public.reports'::regclass;

    IF v_rep_fk_cnt > 0 THEN
        RAISE EXCEPTION 'Verifikasi Opsi B gagal: report_students tidak boleh memiliki foreign key ke public.reports.';
    END IF;

    SELECT con.confdeltype
    INTO v_stu_fk_del
    FROM pg_catalog.pg_constraint con
    JOIN pg_catalog.pg_class c ON c.oid = con.conrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'report_students'
      AND con.conname = 'report_students_student_id_fkey'
      AND con.contype = 'f';

    IF v_stu_fk_del IS DISTINCT FROM 'c' THEN
        RAISE EXCEPTION 'Verifikasi Opsi B gagal: report_students_student_id_fkey wajib ON DELETE CASCADE (aktual: %).', COALESCE(v_stu_fk_del::TEXT, '<null>');
    END IF;

    SELECT COUNT(*)
    INTO v_uniq_idx_cnt
    FROM pg_catalog.pg_indexes
    WHERE schemaname = 'public'
      AND tablename = 'report_students'
      AND indexname = 'idx_report_students_unique_link'
      AND indexdef ~* 'UNIQUE INDEX.*\(report_id, entry_id, question_index, student_id\)';

    IF v_uniq_idx_cnt <> 1 THEN
        RAISE EXCEPTION 'Verifikasi indeks gagal: idx_report_students_unique_link belum sesuai.';
    END IF;

    IF pg_catalog.has_table_privilege('authenticated', 'public.report_students', 'DELETE')
       OR pg_catalog.has_table_privilege('authenticated', 'public.audit_logs', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.notifications', 'INSERT')
       OR pg_catalog.has_table_privilege('authenticated', 'public.profiles', 'DELETE') THEN
        RAISE EXCEPTION 'Verifikasi ACL gagal: hak tulis terlarang masih terbuka bagi role authenticated.';
    END IF;
END $$;

-- 10. MUAT ULANG SCHEMA CACHE POSTGREST
NOTIFY pgrst, 'reload schema';
