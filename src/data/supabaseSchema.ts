// Skrip SQL Schema Lengkap SIBAHAR untuk Supabase SQL Editor
export const FULL_SUPABASE_SCHEMA_SQL = String.raw`-- ==============================================================================
-- SIBAHAR (Sistem Informasi Berita Aktual Harian) - Supabase Database Schema
-- Sekolah Rakyat Terintegerasi 1 Sumedang, Kementerian Sosial Republik Indonesia
-- ==============================================================================

-- 1. EXTENSIONS
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- 2. ENUM TIPE ROLE PENGGUNA (6 Role Resmi)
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

-- 3. TABEL PROFILES (Terhubung ke auth.users)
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

-- 4. TABEL REPORT_CATEGORIES
CREATE TABLE IF NOT EXISTS public.report_categories (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    category_name TEXT NOT NULL UNIQUE,
    code TEXT NOT NULL UNIQUE,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- Seed Categories Bawaan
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

-- 5. TABEL REPORTS
CREATE TABLE IF NOT EXISTS public.reports (
    id TEXT PRIMARY KEY, -- Format: Tanggal Input Laporan / Nomor Urut (contoh: 20261107/001)
    user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    user_role user_role_type NOT NULL,
    title TEXT NOT NULL,
    category TEXT NOT NULL,
    custom_category TEXT,
    priority TEXT NOT NULL DEFAULT 'sedang',
    description TEXT NOT NULL,
    incident_date DATE NOT NULL DEFAULT CURRENT_DATE,
    shift TEXT,
    location TEXT,
    status TEXT NOT NULL DEFAULT 'menunggu', -- draft, menunggu, diproses, selesai, ditolak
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

CREATE INDEX IF NOT EXISTS idx_reports_user_id ON public.reports(user_id);
CREATE INDEX IF NOT EXISTS idx_reports_jenjang ON public.reports(jenjang);
CREATE INDEX IF NOT EXISTS idx_reports_incident_date ON public.reports(incident_date DESC);
CREATE INDEX IF NOT EXISTS idx_reports_shift ON public.reports(shift);
CREATE INDEX IF NOT EXISTS idx_reports_category ON public.reports(category);
CREATE INDEX IF NOT EXISTS idx_reports_status ON public.reports(status);
CREATE INDEX IF NOT EXISTS idx_reports_priority ON public.reports(priority);
CREATE INDEX IF NOT EXISTS idx_reports_created_at ON public.reports(created_at DESC);

-- 6. TABEL NOTIFICATIONS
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

-- 7. TABEL AUDIT_LOGS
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

-- ==============================================================================
-- 8. ROW LEVEL SECURITY (RLS) WAJIB
-- ==============================================================================

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- Helper function: cek apakah user saat ini aktif
CREATE OR REPLACE FUNCTION public.is_user_active()
RETURNS BOOLEAN AS $$
BEGIN
    RETURN EXISTS (
        SELECT 1 FROM public.profiles
        WHERE id = auth.uid() AND is_active = true
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Helper function: cek apakah user saat ini adalah Kepala Sekolah
CREATE OR REPLACE FUNCTION public.is_kepala_sekolah()
RETURNS BOOLEAN AS $$
BEGIN
    RETURN EXISTS (
        SELECT 1 FROM public.profiles
        WHERE id = auth.uid() AND role = 'kepala_sekolah' AND is_active = true
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Helper function: cek apakah user saat ini adalah Admin
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN AS $$
BEGIN
    RETURN EXISTS (
        SELECT 1 FROM public.profiles
        WHERE id = auth.uid() AND role = 'admin' AND is_active = true
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- --- A. KEBIJAKAN RLS PROFILES ---
DROP POLICY IF EXISTS "Profiles SELECT" ON public.profiles;
CREATE POLICY "Profiles SELECT"
    ON public.profiles FOR SELECT
    USING (auth.uid() = id OR public.is_kepala_sekolah() OR public.is_admin());

DROP POLICY IF EXISTS "Profiles UPDATE" ON public.profiles;
CREATE POLICY "Profiles UPDATE"
    ON public.profiles FOR UPDATE
    USING (auth.uid() = id OR public.is_admin())
    WITH CHECK (auth.uid() = id OR public.is_admin());

DROP POLICY IF EXISTS "Profiles INSERT by Admin or Self" ON public.profiles;
CREATE POLICY "Profiles INSERT by Admin or Self"
    ON public.profiles FOR INSERT
    WITH CHECK (auth.uid() = id OR public.is_admin());

DROP POLICY IF EXISTS "Profiles DELETE by Admin" ON public.profiles;
CREATE POLICY "Profiles DELETE by Admin"
    ON public.profiles FOR DELETE
    USING (public.is_admin());

-- Mencegah non-admin mengubah role atau status aktif sendiri (tetap izinkan Admin & service_role)
CREATE OR REPLACE FUNCTION public.protect_profile_fields()
RETURNS TRIGGER AS $$
BEGIN
    IF current_user NOT IN ('postgres', 'supabase_admin', 'service_role')
       AND COALESCE(auth.role(), '') <> 'service_role'
       AND NOT public.is_admin() THEN
        NEW.role := OLD.role;
        NEW.is_active := OLD.is_active;
        NEW.email := OLD.email;
    END IF;
    NEW.updated_at := timezone('utc'::text, now());
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS trg_protect_profile_fields ON public.profiles;
CREATE TRIGGER trg_protect_profile_fields
    BEFORE UPDATE ON public.profiles
    FOR EACH ROW EXECUTE FUNCTION public.protect_profile_fields();

-- --- B. KEBIJAKAN RLS REPORT CATEGORIES ---
CREATE POLICY "Categories SELECT"
    ON public.report_categories FOR SELECT
    TO authenticated
    USING (true);

CREATE POLICY "Categories INSERT/UPDATE/DELETE by Admin"
    ON public.report_categories FOR ALL
    USING (public.is_admin());

-- --- C. KEBIJAKAN RLS REPORTS (KETAT) ---
-- 1. SELECT: Staff HANYA melihat miliknya sendiri. Kepala Sekolah membaca SELURUH laporan.
-- Admin TIDAK otomatis membaca laporan orang lain.
CREATE POLICY "Reports SELECT Policy"
    ON public.reports FOR SELECT
    USING (
        public.is_user_active() AND (
            auth.uid() = user_id 
            OR (public.is_kepala_sekolah() AND status <> 'draft')
        )
    );

-- 2. INSERT: Hanya pengguna aktif untuk user_id miliknya sendiri
CREATE POLICY "Reports INSERT Policy"
    ON public.reports FOR INSERT
    WITH CHECK (
        public.is_user_active() AND auth.uid() = user_id
    );

-- 3. UPDATE: Pemilik laporan sendiri atau Kepala Sekolah (untuk pembaruan status).
CREATE POLICY "Reports UPDATE Policy"
    ON public.reports FOR UPDATE
    USING (
        public.is_user_active() AND (auth.uid() = user_id OR public.is_kepala_sekolah())
    )
    WITH CHECK (
        public.is_user_active() AND (auth.uid() = user_id OR public.is_kepala_sekolah())
    );

-- 4. DELETE: Hanya laporan berstatus Selesai yang dapat dihapus oleh pemilik laporan sendiri atau Kepala Sekolah.
CREATE POLICY "Reports DELETE Policy"
    ON public.reports FOR DELETE
    USING (
        auth.uid() IS NOT NULL
        AND status = 'selesai'
        AND (
            auth.uid() = user_id
            OR public.is_kepala_sekolah()
        )
    );

-- --- D. KEBIJAKAN RLS NOTIFICATIONS ---
CREATE POLICY "Notifications SELECT"
    ON public.notifications FOR SELECT
    USING (
        public.is_user_active() AND (
            auth.uid() = recipient_id
            OR (recipient_role = 'kepala_sekolah' AND public.is_kepala_sekolah())
            OR (recipient_role = 'admin' AND public.is_admin())
        )
    );

CREATE POLICY "Notifications UPDATE"
    ON public.notifications FOR UPDATE
    USING (
        public.is_user_active() AND (
            auth.uid() = recipient_id
            OR (recipient_role = 'kepala_sekolah' AND public.is_kepala_sekolah())
        )
    );

CREATE POLICY "Notifications INSERT"
    ON public.notifications FOR INSERT
    WITH CHECK (true);

-- --- E. KEBIJAKAN RLS AUDIT_LOGS ---
CREATE POLICY "Audit Logs INSERT"
    ON public.audit_logs FOR INSERT
    WITH CHECK (auth.uid() IS NOT NULL);

CREATE POLICY "Audit Logs SELECT"
    ON public.audit_logs FOR SELECT
    USING (public.is_admin() OR public.is_kepala_sekolah());

-- ==============================================================================
-- 9. TRIGGERS & OTOMASI NOTIFIKASI KEPALA SEKOLAH
-- ==============================================================================

-- A. Trigger: Notifikasi otomatis ke Kepala Sekolah saat laporan non-draft diajukan
CREATE OR REPLACE FUNCTION public.notify_kepala_sekolah_on_report()
RETURNS TRIGGER AS $$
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
            'kepala_sekolah',
            NEW.id,
            'Laporan Baru: ' || NEW.reporter_name || ' (' || NEW.user_role || ')',
            'Tiket #' || NEW.id || ' - "' || SUBSTRING(NEW.title, 1, 60) || '" telah diajukan dan masuk ke antrean verifikasi.',
            false
        );
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_report_inserted ON public.reports;
CREATE TRIGGER on_report_inserted
    AFTER INSERT ON public.reports
    FOR EACH ROW EXECUTE FUNCTION public.notify_kepala_sekolah_on_report();

-- ==============================================================================
-- 10. REALTIME ACTIVATION
-- ==============================================================================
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

-- ==============================================================================
-- 11. SUPABASE STORAGE (BUCKET: report-attachments)
-- ==============================================================================
INSERT INTO storage.buckets (id, name, public)
VALUES ('report-attachments', 'report-attachments', true)
ON CONFLICT (id) DO NOTHING;

CREATE POLICY "Allow authenticated upload attachments"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (bucket_id = 'report-attachments');

CREATE POLICY "Allow public read attachments"
ON storage.objects FOR SELECT TO authenticated
USING (bucket_id = 'report-attachments');

-- ==============================================================================
-- 12. RPC FUNCTION: Hapus Pengguna oleh Admin (Aman dengan Verifikasi Hak Admin)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.delete_user_profile(target_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
    target_uuid UUID;
    caller_role user_role_type;
    target_role user_role_type;
    admin_count INT;
BEGIN
    -- 1. Validasi format UUID atau cari berdasarkan email
    IF target_id LIKE '%@%' THEN
        SELECT id INTO target_uuid FROM auth.users WHERE LOWER(email) = LOWER(target_id) LIMIT 1;
        IF target_uuid IS NULL THEN
            SELECT id INTO target_uuid FROM public.profiles WHERE LOWER(email) = LOWER(target_id) LIMIT 1;
        END IF;
        IF target_uuid IS NULL THEN
            RETURN jsonb_build_object('success', false, 'error', 'Pengguna dengan email tersebut tidak ditemukan di database Supabase.');
        END IF;
    ELSE
        BEGIN
            target_uuid := target_id::UUID;
        EXCEPTION WHEN OTHERS THEN
            RETURN jsonb_build_object('success', false, 'error', 'Format ID target tidak valid (harus berupa UUID atau email).');
        END;
    END IF;

    -- 2. Cek autentikasi penyeru
    IF auth.uid() IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tidak terotentikasi. Silakan login terlebih dahulu.');
    END IF;

    -- 3. Verifikasi hak penyeru (hanya role admin)
    SELECT role INTO caller_role FROM public.profiles WHERE id = auth.uid() AND is_active = true;
    IF caller_role IS NULL OR caller_role <> 'admin' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Akses ditolak: Hanya akun Administrator yang berwenang menghapus pengguna.');
    END IF;

    -- 4. Cegah menghapus akun yang sedang digunakan
    IF auth.uid() = target_uuid THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tidak dapat menghapus akun Administrator yang sedang aktif digunakan.');
    END IF;

    -- 5. Ambil data role target
    SELECT role INTO target_role FROM public.profiles WHERE id = target_uuid;
    IF target_role IS NULL THEN
        IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = target_uuid) THEN
            RETURN jsonb_build_object('success', false, 'error', 'Pengguna target tidak ditemukan di sistem.');
        END IF;
    END IF;

    -- 6. Cegah menghapus akun Admin terakhir
    IF target_role = 'admin' THEN
        SELECT COUNT(*) INTO admin_count FROM public.profiles WHERE role = 'admin' AND is_active = true;
        IF admin_count <= 1 THEN
            RETURN jsonb_build_object('success', false, 'error', 'Sistem harus memiliki minimal satu akun Administrator aktif.');
        END IF;
    END IF;

    -- 7. Hapus dari public.profiles dan auth.users
    DELETE FROM public.profiles WHERE id = target_uuid;
    DELETE FROM auth.users WHERE id = target_uuid;

    -- 8. Catat ke audit_logs
    INSERT INTO public.audit_logs (user_id, user_role, action, entity_type, entity_id, details)
    VALUES (
        auth.uid(),
        'admin',
        'ADMIN_DELETE_USER',
        'profiles',
        target_id,
        jsonb_build_object('deleted_user_id', target_id, 'deleted_at', now())
    );

    RETURN jsonb_build_object('success', true, 'message', 'Pengguna berhasil dihapus secara permanen dari database Supabase.');
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- Alias untuk penanganan parameter tipe UUID langsung
CREATE OR REPLACE FUNCTION public.delete_user_profile(target_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
BEGIN
    RETURN public.delete_user_profile(target_id::TEXT);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.delete_user_profile(TEXT) FROM public;
REVOKE EXECUTE ON FUNCTION public.delete_user_profile(TEXT) FROM anon;
GRANT EXECUTE ON FUNCTION public.delete_user_profile(TEXT) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.delete_user_profile(UUID) FROM public;
REVOKE EXECUTE ON FUNCTION public.delete_user_profile(UUID) FROM anon;
GRANT EXECUTE ON FUNCTION public.delete_user_profile(UUID) TO authenticated;

-- ==============================================================================
-- 13. DATA SISWA & RIWAYAT KEJADIAN SISWA (Master Siswa + Snapshot Kejadian)
-- ==============================================================================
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

ALTER TABLE public.report_students
    ADD COLUMN IF NOT EXISTS report_number_snapshot TEXT,
    ADD COLUMN IF NOT EXISTS report_title_snapshot TEXT,
    ADD COLUMN IF NOT EXISTS report_status_snapshot TEXT NOT NULL DEFAULT 'menunggu';

ALTER TABLE public.report_students
    ALTER COLUMN reporter_id DROP NOT NULL;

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
    is_internal_report_sync BOOLEAN;
    computed_report_number TEXT;
BEGIN
    is_privileged_backend := (
        COALESCE(auth.role(), '') = 'service_role'
        OR (auth.uid() IS NULL AND session_user IN ('postgres', 'supabase_admin', 'service_role'))
    );

    is_internal_report_sync := (
        TG_OP = 'UPDATE'
        AND pg_catalog.pg_trigger_depth() > 1
        AND pg_catalog.current_setting('sibahar.internal_report_sync', true) = '1'
        AND NEW.report_id = OLD.report_id
        AND NEW.entry_id = OLD.entry_id
        AND NEW.student_id = OLD.student_id
        AND NEW.incident_category = OLD.incident_category
        AND NEW.custom_category IS NOT DISTINCT FROM OLD.custom_category
        AND NEW.incident_description = OLD.incident_description
    );

    IF NOT is_privileged_backend AND NOT is_internal_report_sync THEN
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

    IF NOT is_privileged_backend AND NOT is_internal_report_sync AND target_report.user_id <> auth.uid() THEN
        RAISE EXCEPTION 'Akses ditolak: Anda hanya dapat mengelola data siswa pada laporan milik Anda sendiri.';
    END IF;

    IF target_report.incident_date IS NULL THEN
        RAISE EXCEPTION 'Tanggal kejadian laporan induk tidak valid.';
    END IF;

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
                WHERE elem->>'id' = NEW.entry_id
                  AND elem->>'jenjang' = target_student.jenjang
           ) THEN
            RAISE EXCEPTION 'Entri laporan (%) dengan jenjang (%) tidak ditemukan pada laporan induk.', NEW.entry_id, target_student.jenjang;
        END IF;

        NEW.jenjang := target_student.jenjang;
        NEW.student_name_snapshot := pg_catalog.regexp_replace(pg_catalog.btrim(target_student.full_name), '\s+', ' ', 'g');
        NEW.student_gender_snapshot := target_student.gender;
        NEW.kelas_snapshot := pg_catalog.regexp_replace(pg_catalog.btrim(target_student.kelas), '\s+', ' ', 'g');
        NEW.created_at := pg_catalog.timezone('utc'::text, pg_catalog.now());
    ELSE
        NEW.report_id := OLD.report_id;
        NEW.entry_id := OLD.entry_id;
        NEW.student_id := OLD.student_id;
        NEW.jenjang := OLD.jenjang;
        NEW.student_name_snapshot := OLD.student_name_snapshot;
        NEW.student_gender_snapshot := OLD.student_gender_snapshot;
        NEW.kelas_snapshot := OLD.kelas_snapshot;
        NEW.created_at := OLD.created_at;
    END IF;

    IF NEW.incident_category NOT IN ('Pelanggaran', 'Sakit', 'Lainnya') THEN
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

    NEW.reporter_id := target_report.user_id;
    NEW.incident_date := target_report.incident_date;
    NEW.shift := target_report.shift;
    NEW.reporter_name := COALESCE(NULLIF(pg_catalog.btrim(target_report.reporter_name), ''), 'Petugas');
    NEW.report_number_snapshot := computed_report_number;
    NEW.report_title_snapshot := NULLIF(pg_catalog.btrim(COALESCE(target_report.title, '')), '');
    NEW.report_status_snapshot := COALESCE(NULLIF(pg_catalog.btrim(COALESCE(target_report.status::text, '')), ''), 'menunggu');
    NEW.updated_at := pg_catalog.timezone('utc'::text, pg_catalog.now());

    RETURN NEW;
END;
$$;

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
    BEGIN
        UPDATE public.report_students
        SET
            report_number_snapshot = computed_report_number,
            report_title_snapshot = NULLIF(pg_catalog.btrim(COALESCE(NEW.title, '')), ''),
            report_status_snapshot = COALESCE(NULLIF(pg_catalog.btrim(COALESCE(NEW.status::text, '')), ''), 'menunggu'),
            incident_date = COALESCE(NEW.incident_date, incident_date),
            shift = NEW.shift,
            reporter_name = COALESCE(NULLIF(pg_catalog.btrim(NEW.reporter_name), ''), reporter_name),
            updated_at = pg_catalog.timezone('utc'::text, pg_catalog.now())
        WHERE report_id = NEW.id;
    EXCEPTION WHEN OTHERS THEN
        PERFORM pg_catalog.set_config('sibahar.internal_report_sync', '0', true);
        RAISE;
    END;
    PERFORM pg_catalog.set_config('sibahar.internal_report_sync', '0', true);

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_report_snapshot_to_report_students ON public.reports;
CREATE TRIGGER trg_sync_report_snapshot_to_report_students
    AFTER UPDATE OF status, title, incident_date, shift, reporter_name ON public.reports
    FOR EACH ROW EXECUTE FUNCTION public.sync_report_snapshot_to_report_students();

REVOKE ALL ON FUNCTION public.sync_report_snapshot_to_report_students() FROM PUBLIC, anon, authenticated;

ALTER TABLE public.students ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_students ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.students FROM anon, public;
REVOKE ALL ON public.report_students FROM anon, public;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.students TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.report_students TO authenticated;
REVOKE DELETE ON public.report_students FROM PUBLIC, anon, authenticated;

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
`;
