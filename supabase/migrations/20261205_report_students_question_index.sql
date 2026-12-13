-- ==============================================================================
-- MIGRASI SIBAHAR: Dukungan question_index & question_entry_id pada report_students
-- Tanggal: 2026-12-05
-- Target: PostgreSQL Staging (Inkremental setelah 20261203_students_and_report_students.sql)
--
-- Cakupan Perubahan:
--   1. Menambahkan kolom question_index (INTEGER NOT NULL DEFAULT 0) &
--      question_entry_id (TEXT) beserta CHECK constraints ke public.report_students.
--   2. Memperbarui unique index idx_report_students_unique_link menjadi
--      (report_id, entry_id, question_index, student_id) + indeks pendukung.
--   3. Memperbarui public.validate_report_student_write() &
--      public.sync_report_snapshot_to_report_students() dengan search_path terkunci,
--      kepemilikan postgres wajib (tanpa menelan error) + verifikasi eksplisit pg_proc,
--      proteksi identitas baris (NEW.id IS NOT DISTINCT FROM OLD.id),
--      jalur sinkronisasi Kepala Sekolah tervalidasi, serta proteksi JSONB/cast aman.
--   4. Backfill historis idempoten (tanpa DELETE, tanpa menimpa qN/q0 yang sudah ada,
--      tanpa menyentuh data orphan / Mode B, penyelamatan aman Mode A all-TIDAK ke q0,
--      serta tabel sementara terisolasi di pg_temp) + diagnostik lengkap.
--   5. Memuat ulang schema cache PostgREST (NOTIFY pgrst, 'reload schema').
-- ==============================================================================

-- ==============================================================================
-- 1. PENAMBAHAN KOLOM & CONSTRAINT PADA public.report_students
-- ==============================================================================
ALTER TABLE public.report_students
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

-- ==============================================================================
-- 2. PEMBARUAN UNIQUE INDEX & INDEKS PENDUKUNG
-- ==============================================================================
DO $$
DECLARE
    v_dup_group_count BIGINT := 0;
    v_dup_total_rows BIGINT := 0;
    v_dup_excess_rows BIGINT := 0;
    v_dup_sample TEXT := '';
BEGIN
    WITH dup_groups AS (
        SELECT
            rs.report_id,
            rs.entry_id,
            rs.question_index,
            rs.student_id,
            COUNT(*) AS row_count,
            pg_catalog.array_agg(rs.id::TEXT ORDER BY rs.created_at ASC NULLS LAST, rs.id ASC) AS row_ids
        FROM public.report_students rs
        GROUP BY rs.report_id, rs.entry_id, rs.question_index, rs.student_id
        HAVING COUNT(*) > 1
    ),
    dup_stats AS (
        SELECT
            COUNT(*) AS group_count,
            COALESCE(SUM(row_count), 0) AS total_rows,
            COALESCE(SUM(row_count - 1), 0) AS excess_rows
        FROM dup_groups
    ),
    dup_sample AS (
        SELECT
            pg_catalog.string_agg(
                '('
                || 'report_id=' || COALESCE(dg.report_id, '<null>')
                || ', entry_id=' || COALESCE(dg.entry_id, '<null>')
                || ', question_index=' || COALESCE(dg.question_index::TEXT, '<null>')
                || ', student_id=' || COALESCE(dg.student_id::TEXT, '<null>')
                || ', count=' || dg.row_count::TEXT
                || ', ids=[' || pg_catalog.array_to_string(dg.row_ids, ',') || ']'
                || ')',
                '; '
                ORDER BY dg.report_id, dg.entry_id, dg.question_index, dg.student_id
            ) AS sample_text
        FROM (
            SELECT *
            FROM dup_groups
            ORDER BY row_count DESC, report_id, entry_id, question_index, student_id
            LIMIT 25
        ) dg
    )
    SELECT
        ds.group_count,
        ds.total_rows,
        ds.excess_rows,
        COALESCE(smp.sample_text, '')
    INTO
        v_dup_group_count,
        v_dup_total_rows,
        v_dup_excess_rows,
        v_dup_sample
    FROM dup_stats ds
    CROSS JOIN dup_sample smp;

    IF v_dup_group_count > 0 THEN
        RAISE EXCEPTION USING
            ERRCODE = 'P0001',
            MESSAGE = pg_catalog.format(
                '[SIBAHAR MIGRATION ABORTED] Ditemukan %s kelompok duplikat (%s total baris, %s baris berlebih) pada public.report_students untuk kunci unik (report_id, entry_id, question_index, student_id) sebelum pembuatan unique index idx_report_students_unique_link. Tidak ada data yang dihapus, digabung, dipilih otomatis, atau diubah snapshot-nya. Daftar kelompok duplikat (maks 25): %s',
                v_dup_group_count,
                v_dup_total_rows,
                v_dup_excess_rows,
                v_dup_sample
            ),
            HINT = 'Audit dan selesaikan duplikasi public.report_students secara manual sebelum menjalankan ulang migrasi 20261205_report_students_question_index.sql.';
    END IF;
END $$;

DROP INDEX IF EXISTS public.idx_report_students_unique_link;
CREATE UNIQUE INDEX IF NOT EXISTS idx_report_students_unique_link
    ON public.report_students(report_id, entry_id, question_index, student_id);

CREATE INDEX IF NOT EXISTS idx_report_students_question_entry_id
    ON public.report_students(question_entry_id)
    WHERE question_entry_id IS NOT NULL;

-- ==============================================================================
-- 3. FUNGSI VALIDASI WRITE & SINKRONISASI SNAPSHOT + TRIGGER
-- ==============================================================================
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
    is_internal_backfill BOOLEAN;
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

    -- 1. Validasi pengguna terautentikasi & berstatus aktif bila dipanggil dari sesi klien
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

    -- 3. Validasi identitas siswa, entri laporan, dan question_index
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

        -- Salin paksa snapshot identitas langsung dari master siswa agar tidak dapat dimanipulasi klien
        NEW.jenjang := target_student.jenjang;
        NEW.student_name_snapshot := pg_catalog.regexp_replace(pg_catalog.btrim(target_student.full_name), '\s+', ' ', 'g');
        NEW.student_gender_snapshot := target_student.gender;
        NEW.kelas_snapshot := pg_catalog.regexp_replace(pg_catalog.btrim(target_student.kelas), '\s+', ' ', 'g');
        NEW.created_at := pg_catalog.now();
    ELSE
        -- UPDATE: identitas baris & relasi utama bersifat immutable; question_index hanya boleh dipromosikan 0 -> 1..10 saat backfill internal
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
            IF NOT (is_internal_backfill AND is_promotion_update) THEN
                RAISE EXCEPTION 'Atribut question_index pada riwayat kejadian bersifat permanen dan hanya dapat dipromosikan dari 0 ke 1..10 saat backfill internal.';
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

        -- Kunci identitas baris, seluruh relasi & snapshot identitas siswa agar bersifat immutable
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
-- (termasuk saat Kepala Sekolah mengubah status laporan staf non-draft).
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

-- ==============================================================================
-- 4. BACKFILL HISTORIS IDEMPOTEN & DIAGNOSTIK JSONB (TANPA DELETE)
-- ==============================================================================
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

    -- --------------------------------------------------------------------------
    -- TAHAP 0: Diagnostik struktur JSONB cacat sebelum ekstraksi kandidat
    -- --------------------------------------------------------------------------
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

    -- --------------------------------------------------------------------------
    -- TAHAP 1: Ekstraksi & evaluasi dua sumber (checklist per pertanyaan + legacy entry)
    -- --------------------------------------------------------------------------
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
    checklist_questions AS (
        SELECT
            cir.report_id,
            cir.entry_id,
            cir.entry_jenjang,
            cir.qa_elem,
            cir.answer_norm,
            cir.resolved_q_idx
        FROM checklist_items_raw cir
        WHERE cir.is_object = true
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
    entry_first_yes AS (
        SELECT
            report_id,
            entry_id,
            first_yes_q_idx
        FROM entry_checklist_summary
        WHERE first_yes_q_idx BETWEEN 1 AND 10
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

    -- Catat SKIP hanya untuk kandidat yang benar-benar tidak dapat diselamatkan oleh kandidat valid lain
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

    -- Deduplikasi kandidat valid q1..q10 ke pg_temp.tmp_backfill_stage
    -- Prioritas sumber: 1=checklist eksplisit, 2=legacy eksplisit, 3=checklist fallback q0 tunggal, 4=legacy fallback q0 tunggal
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

    -- Catat INFO hanya untuk fallback pemenang pada kandidat yang belum ada di q1..q10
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

    -- Deduplikasi kandidat valid legacy Mode A tanpa jawaban YA yang belum memiliki baris q0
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

    -- --------------------------------------------------------------------------
    -- TAHAP 2 & 3: Promosi baris q0 -> qN, INSERT qN baru, & penyelamatan q0 legacy Mode A tanpa YA
    -- --------------------------------------------------------------------------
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

        -- Penyelamatan aman baris legacy Mode A dengan entry.involvedStudents & tanpa jawaban YA ke question_index = 0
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

    -- --------------------------------------------------------------------------
    -- TAHAP 4: Diagnostik residual baris question_index = 0 (dicocokkan per student_id)
    -- --------------------------------------------------------------------------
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

-- ==============================================================================
-- 5. MUAT ULANG SCHEMA CACHE POSTGREST
-- ==============================================================================
NOTIFY pgrst, 'reload schema';
