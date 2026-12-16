-- ==============================================================================
-- MIGRASI SIBAHAR: Penambahan kolom follow_up (Tindak Lanjut) per siswa
-- Tanggal: 2026-12-16
-- Target: PostgreSQL Staging / Production (Inkremental setelah 20261212_align_security_and_report_students_sync.sql)
--
-- Cakupan Perubahan:
--   1. Menambahkan kolom nullable follow_up TEXT pada public.report_students
--      (opsional, aman untuk seluruh baris historis tanpa mengubah data lama).
--   2. Memperbarui public.validate_report_student_write() agar:
--      - Menormalisasi NEW.follow_up secara opsional (NULL jika kosong).
--      - Menjaga keutuhan cek is_trusted_fk_set_null (penghapusan akun staf oleh Admin)
--        dan is_snapshot_sync_context (pembaruan snapshot laporan induk) terhadap kolom follow_up.
--   3. Memperbarui public.sync_report_students_for_report(TEXT, JSONB) agar menyinkronkan
--      follow_up pada langkah UPDATE, promosi q0->qN, dan INSERT.
--   4. Memverifikasi kepemilikan postgres, SECURITY DEFINER, SET search_path = '', dan ACL.
--   5. Memuat ulang schema cache PostgREST (NOTIFY pgrst, 'reload schema').
-- ==============================================================================

-- ==============================================================================
-- 1. PENAMBAHAN KOLOM follow_up PADA public.report_students (NULLABLE, IDEMPOTEN)
-- ==============================================================================
ALTER TABLE public.report_students
    ADD COLUMN IF NOT EXISTS follow_up TEXT;

-- ==============================================================================
-- 2. PEMBARUAN TRIGGER VALIDASI WRITE public.validate_report_student_write()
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
REVOKE ALL ON FUNCTION public.validate_report_student_write() FROM PUBLIC, anon, authenticated;

-- ==============================================================================
-- 3. PEMBARUAN RPC public.sync_report_students_for_report(TEXT, JSONB)
-- ==============================================================================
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

-- ==============================================================================
-- 4. VERIFIKASI KOLOM, KEPEMILIKAN FUNGSI, SECURITY DEFINER, SEARCH_PATH & ACL
-- ==============================================================================
DO $$
DECLARE
    v_col_nullable TEXT;
    v_fn_check RECORD;
BEGIN
    SELECT is_nullable
    INTO v_col_nullable
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'report_students'
      AND column_name = 'follow_up';

    IF v_col_nullable IS DISTINCT FROM 'YES' THEN
        RAISE EXCEPTION 'Verifikasi kolom gagal: public.report_students.follow_up belum tersedia atau tidak nullable (aktual: %).',
            COALESCE(v_col_nullable, '<tidak ditemukan>');
    END IF;

    FOR v_fn_check IN
        SELECT
            expected.proname,
            expected.pronargs,
            p.oid,
            r.rolname AS owner_name,
            p.prosecdef,
            p.proconfig
        FROM (
            VALUES
                ('validate_report_student_write', 0),
                ('sync_report_students_for_report', 2)
        ) AS expected(proname, pronargs)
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
            RAISE EXCEPTION 'Verifikasi kepemilikan gagal: public.% wajib dimiliki postgres (aktual: %).', v_fn_check.proname, v_fn_check.owner_name;
        END IF;
        IF v_fn_check.prosecdef IS NOT TRUE THEN
            RAISE EXCEPTION 'Verifikasi keamanan gagal: public.% wajib SECURITY DEFINER.', v_fn_check.proname;
        END IF;
        IF v_fn_check.proconfig IS NULL
           OR NOT (
               'search_path=""' = ANY(v_fn_check.proconfig)
               OR 'search_path=' = ANY(v_fn_check.proconfig)
           ) THEN
            RAISE EXCEPTION 'Verifikasi keamanan gagal: public.% wajib menetapkan SET search_path = ''''.', v_fn_check.proname;
        END IF;
    END LOOP;
END $$;

-- ==============================================================================
-- 5. MUAT ULANG SCHEMA CACHE POSTGREST
-- ==============================================================================
NOTIFY pgrst, 'reload schema';
