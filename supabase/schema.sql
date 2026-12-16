-- ==============================================================================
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

REVOKE ALL ON public.profiles FROM anon, public;
REVOKE ALL ON public.report_categories FROM anon, public;
REVOKE ALL ON public.reports FROM anon, public;
REVOKE ALL ON public.notifications FROM anon, public;
REVOKE ALL ON public.audit_logs FROM anon, public;

GRANT SELECT, INSERT, UPDATE ON public.profiles TO authenticated;
REVOKE DELETE ON public.profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.report_categories TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.reports TO authenticated;
GRANT SELECT, UPDATE ON public.notifications TO authenticated;
REVOKE INSERT, DELETE ON public.notifications FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.audit_logs TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.audit_logs FROM PUBLIC, anon, authenticated;

-- Helper function: cek apakah user saat ini aktif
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

-- Helper function: cek apakah user saat ini adalah Kepala Sekolah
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

-- Helper function: cek apakah user saat ini adalah Admin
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

-- Bersihkan kebijakan RLS lama/liar pada 5 tabel inti sebelum membuat kebijakan kanonik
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
              'audit_logs'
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

-- --- A. KEBIJAKAN RLS PROFILES ---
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

-- Mencegah pembuatan profil mandiri, eskalasi role/is_active/email pada INSERT & UPDATE,
-- serta hilangnya Admin aktif terakhir (role = 'admin', is_active = true) akibat UPDATE atau DELETE.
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

-- --- B. KEBIJAKAN RLS REPORT CATEGORIES ---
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

-- --- C. KEBIJAKAN RLS REPORTS (KETAT) ---
-- 1. SELECT: Staff HANYA melihat miliknya sendiri. Kepala Sekolah membaca SELURUH laporan non-draft.
-- Admin TIDAK otomatis membaca laporan orang lain.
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

-- 2. INSERT: Hanya pengguna aktif untuk user_id miliknya sendiri, user_role sesuai role aktif di profiles,
-- dan status awal laporan hanya diperbolehkan 'draft' atau 'menunggu'.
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

-- 3. UPDATE: Pemilik laporan sendiri atau Kepala Sekolah aktif untuk laporan non-draft (hanya kolom tindak lanjut).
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

-- Proteksi tingkat kolom saat UPDATE public.reports:
-- Kepala Sekolah non-pemilik HANYA boleh mengubah status (non-draft), logs, assigned_to, dan updated_at.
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

-- 4. DELETE: Hanya pengguna aktif, dan hanya laporan berstatus Selesai yang dapat dihapus oleh pemilik laporan sendiri atau Kepala Sekolah aktif.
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

-- --- D. KEBIJAKAN RLS NOTIFICATIONS ---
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

-- Blokir INSERT langsung oleh klien pada public.notifications.
-- Notifikasi resmi dihasilkan oleh trigger SECURITY DEFINER (notify_kepala_sekolah_on_report) atau backend tepercaya.
DROP POLICY IF EXISTS "Notifications INSERT" ON public.notifications;
CREATE POLICY "Notifications INSERT"
    ON public.notifications FOR INSERT
    TO authenticated
    WITH CHECK (false);

-- --- E. KEBIJAKAN RLS AUDIT_LOGS ---
-- Trigger pengamanan INSERT pada public.audit_logs (defense-in-depth):
-- Hanya penulis internal/backend tepercaya (trigger database berpemilik postgres,
-- delete_user_profile() berpemilik postgres, atau sesi service_role) yang boleh menulis ke public.audit_logs.
-- Klien authenticated langsung ditolak pada ACL, RLS, dan trigger ini.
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

-- ==============================================================================
-- 9. TRIGGERS & OTOMASI NOTIFIKASI KEPALA SEKOLAH
-- ==============================================================================

-- A. Trigger: Notifikasi otomatis ke Kepala Sekolah saat laporan non-draft diajukan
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

-- B. Trigger: Pencatatan audit laporan tepercaya berbasis kejadian nyata di public.reports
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

    -- TG_OP = 'UPDATE': hitung perubahan aktual dan abaikan pembaruan no-op atau cascade ON DELETE SET NULL pada user_id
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
-- 11. SUPABASE STORAGE (BUCKET PRIVATE: report-attachments)
-- ==============================================================================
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

-- Upload hanya oleh pengguna aktif terautentikasi ke path terstruktur reports/<folder>/<file> milik sendiri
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

-- Baca lampiran HANYA untuk pemilik objek/laporan atau Kepala Sekolah aktif (laporan non-draft).
-- Admin tidak otomatis mendapatkan akses membaca lampiran laporan milik pengguna lain.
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

-- ==============================================================================
-- 12. RPC FUNCTION: Hapus Pengguna oleh Admin (Aman dengan Verifikasi Hak Admin)
-- ==============================================================================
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
    -- 1. Validasi format UUID atau cari berdasarkan email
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

    -- 2. Cek autentikasi penyeru
    IF auth.uid() IS NULL THEN
        RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Tidak terotentikasi. Silakan login terlebih dahulu.');
    END IF;

    -- 3. Cegah menghapus akun yang sedang digunakan
    IF auth.uid() = target_uuid THEN
        RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Tidak dapat menghapus akun Administrator yang sedang aktif digunakan.');
    END IF;

    -- 4. Pemeriksaan awal hak penyeru sebelum mengambil row lock dan advisory lock
    SELECT role INTO caller_role FROM public.profiles WHERE id = auth.uid() AND is_active = true;
    IF caller_role IS NULL OR caller_role::text <> 'admin' THEN
        RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Akses ditolak: Hanya akun Administrator yang berwenang menghapus pengguna.');
    END IF;

    -- 5. Kunci baris target terlebih dahulu (Row Lock -> Advisory Lock, selaras dengan trigger
    -- UPDATE/DELETE pada public.profiles). Jika profil belum ada (hanya ada di auth.users),
    -- SELECT ... FOR UPDATE tanpa STRICT mengembalikan NULL tanpa error.
    SELECT id, role, is_active
    INTO locked_target_id, target_role, target_is_active
    FROM public.profiles
    WHERE id = target_uuid
    FOR UPDATE;

    -- 6. Setelah row lock diperoleh, ambil advisory transaction lock yang sama dengan protect_profile_fields()
    PERFORM pg_catalog.pg_advisory_xact_lock(8842091736451201::BIGINT);

    -- 7. Verifikasi ulang hak penyeru setelah kedua lock diperoleh (hanya role admin aktif)
    caller_role := NULL;
    SELECT role INTO caller_role FROM public.profiles WHERE id = auth.uid() AND is_active = true;
    IF caller_role IS NULL OR caller_role::text <> 'admin' THEN
        RETURN pg_catalog.jsonb_build_object('success', false, 'error', 'Akses ditolak: Hanya akun Administrator yang berwenang menghapus pengguna.');
    END IF;

    -- 8. Baca ulang role dan status aktif target setelah kedua lock diperoleh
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

    -- 9. Hitung ulang Admin aktif selain target dan tolak bila target adalah Admin aktif terakhir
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

    -- 10. Hapus dari public.profiles dan auth.users dengan konteks internal terikat target & aktor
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

    -- 11. Catat ke audit_logs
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

-- Alias untuk penanganan parameter tipe UUID langsung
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
    follow_up TEXT,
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
    ADD COLUMN IF NOT EXISTS custom_category TEXT,
    ADD COLUMN IF NOT EXISTS follow_up TEXT,
    ADD COLUMN IF NOT EXISTS shift TEXT,
    ADD COLUMN IF NOT EXISTS question_index INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS question_entry_id TEXT;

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

-- Penghapusan laporan selesai TIDAK boleh menghapus snapshot riwayat siswa.
ALTER TABLE public.report_students
    DROP CONSTRAINT IF EXISTS report_students_report_id_fkey;

-- Penghapusan permanen siswa oleh Admin aktif menghapus riwayat kejadian siswa terkait (Opsi B).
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

DO $$
DECLARE
    v_dup_group_count BIGINT := 0;
BEGIN
    SELECT COUNT(*)
    INTO v_dup_group_count
    FROM (
        SELECT report_id, entry_id, question_index, student_id
        FROM public.report_students
        GROUP BY report_id, entry_id, question_index, student_id
        HAVING COUNT(*) > 1
    ) d;

    IF v_dup_group_count > 0 THEN
        RAISE EXCEPTION 'Ditemukan % kelompok duplikat pada public.report_students untuk (report_id, entry_id, question_index, student_id). Selesaikan duplikasi terlebih dahulu sebelum memperbarui unique index.', v_dup_group_count
            USING ERRCODE = 'P0001';
    END IF;
END $$;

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

-- Hapus trigger pemblokir DELETE siswa versi lama (kini Admin aktif boleh menghapus permanen sesuai Opsi B).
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
        AND NEW.follow_up IS NOT DISTINCT FROM OLD.follow_up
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
        AND NEW.follow_up IS NOT DISTINCT FROM OLD.follow_up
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

    NEW.follow_up := NULLIF(pg_catalog.btrim(COALESCE(NEW.follow_up, '')), '');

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

-- RPC tepercaya untuk menyinkronkan seluruh baris keterlibatan siswa per laporan
-- (termasuk promosi aman q0 -> qN dan penghapusan baris yang sudah dicabut saat edit)
-- tanpa memberikan izin DELETE langsung pada public.report_students ke klien.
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

    -- Validasi ketat setiap item target sebelum melakukan mutasi apa pun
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

    -- Tolak duplikasi target (entry_id, question_index, student_id) di dalam payload p_items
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

    -- Kunci seluruh baris eksisting untuk report_id ini sebelum rekonsiliasi
    PERFORM 1
    FROM public.report_students
    WHERE report_id = clean_report_id
    FOR UPDATE;

    PERFORM pg_catalog.set_config('sibahar.internal_student_reconcile', '1', true);
    PERFORM pg_catalog.set_config('sibahar.internal_student_reconcile_report_id', clean_report_id, true);

    BEGIN
        -- 1. Perbarui baris eksisting yang pasangan kuncinya tetap ada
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
                pg_catalog.btrim(COALESCE(el->>'incident_description', el->>'description', '')) AS incident_description,
                NULLIF(pg_catalog.btrim(COALESCE(el->>'follow_up', el->>'followUp', '')), '') AS follow_up
            FROM pg_catalog.jsonb_array_elements(effective_items) AS el
        )
        UPDATE public.report_students rs
        SET
            incident_category = ti.incident_category,
            custom_category = ti.custom_category,
            incident_description = ti.incident_description,
            follow_up = ti.follow_up,
            updated_at = pg_catalog.now()
        FROM target_items ti
        WHERE rs.report_id = clean_report_id
          AND rs.entry_id = ti.entry_id
          AND rs.question_index = ti.question_index
          AND rs.student_id = ti.student_id;

        GET DIAGNOSTICS v_updated_count = ROW_COUNT;

        -- 2. Promosi aman q0 -> qN jika q0 lama tidak lagi ada di target dan hanya ada 1 target qN baru untuk (entry_id, student_id)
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
                pg_catalog.btrim(COALESCE(el->>'incident_description', el->>'description', '')) AS incident_description,
                NULLIF(pg_catalog.btrim(COALESCE(el->>'follow_up', el->>'followUp', '')), '') AS follow_up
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
                nqt.incident_description,
                nqt.follow_up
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
            follow_up = pp.follow_up,
            updated_at = pg_catalog.now()
        FROM promo_pairs pp
        WHERE rs.id = pp.q0_row_id;

        GET DIAGNOSTICS v_promoted_count = ROW_COUNT;

        -- 3. Sisipkan target baru yang belum ada setelah update & promosi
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
                pg_catalog.btrim(COALESCE(el->>'incident_description', el->>'description', '')) AS incident_description,
                NULLIF(pg_catalog.btrim(COALESCE(el->>'follow_up', el->>'followUp', '')), '') AS follow_up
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
            follow_up,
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
            ti.follow_up,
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

        -- 4. Hapus baris usang pada report_id ini yang tidak lagi ada di target_items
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

DO $$
DECLARE
    v_validate_owner NAME;
    v_validate_secdef BOOLEAN;
    v_sync_owner NAME;
    v_sync_secdef BOOLEAN;
    v_reconcile_owner NAME;
    v_reconcile_secdef BOOLEAN;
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

    SELECT r.rolname, p.prosecdef
    INTO v_reconcile_owner, v_reconcile_secdef
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    JOIN pg_catalog.pg_roles r ON r.oid = p.proowner
    WHERE n.nspname = 'public'
      AND p.proname = 'sync_report_students_for_report'
      AND p.pronargs = 2;

    IF v_reconcile_owner IS DISTINCT FROM 'postgres' OR v_reconcile_secdef IS NOT TRUE THEN
        RAISE EXCEPTION 'Verifikasi kepemilikan gagal: public.sync_report_students_for_report(TEXT, JSONB) wajib dimiliki role postgres (aktual: %) dan SECURITY DEFINER (aktual: %).',
            COALESCE(v_reconcile_owner::TEXT, '<tidak ditemukan>'),
            COALESCE(v_reconcile_secdef::TEXT, '<null>');
    END IF;
END $$;

ALTER TABLE public.students ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_students ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.students FROM anon, public;
REVOKE ALL ON public.report_students FROM anon, public;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.students TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.report_students TO authenticated;
REVOKE DELETE ON public.report_students FROM PUBLIC, anon, authenticated;

-- Bersihkan kebijakan RLS lama/liar pada students & report_students sebelum membuat kebijakan kanonik
DO $$
DECLARE
    pol RECORD;
BEGIN
    FOR pol IN
        SELECT schemaname, tablename, policyname
        FROM pg_catalog.pg_policies
        WHERE schemaname = 'public'
          AND tablename IN ('students', 'report_students')
    LOOP
        EXECUTE pg_catalog.format(
            'DROP POLICY IF EXISTS %I ON %I.%I',
            pol.policyname,
            pol.schemaname,
            pol.tablename
        );
    END LOOP;
END $$;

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

-- Catatan arsitektur: schema ini sudah selaras dengan Kebijakan Opsi B (penghapusan siswa oleh Admin aktif
-- dengan ON DELETE CASCADE ke report_students, penghapusan laporan selesai tetap menjaga snapshot report_students),
-- mekanisme aman FK ON DELETE SET NULL saat penghapusan profil staf, serta mendukung question_index & question_entry_id
-- (setara pasca-migrasi 20261212).

NOTIFY pgrst, 'reload schema';

