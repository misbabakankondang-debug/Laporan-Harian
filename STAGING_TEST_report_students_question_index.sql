-- ============================================================================
-- PAKET PENGUJIAN POSTGRESQL STAGING FINAL TERINTEGRASI — SIBAHAR
-- Target Migrasi : supabase/migrations/20261205_report_students_question_index.sql
--                  + supabase/migrations/20261212_align_security_and_report_students_sync.sql
-- Catatan        : Hanya untuk database STAGING terisolasi dengan backup aktif.
--                  DILARANG dijalankan di Production.
--
-- Daftar Tepat 44 test_id Wajib (Bagian 0 - Bagian 4.4):
--   1.  0.0_META
--   2.  1.1_SCHEMA_ENUM_AND_AUTH_TRIGGER
--   3.  1.2_FIXTURES_AND_COUNTS_VERIFIED
--   4.  2.1_COLUMNS_TYPES_NULLABILITY_CONSTRAINTS
--   5.  2.2_INDEXES_FUNCTIONS_AND_TRIGGERS
--   6.  2.3_SECURITY_DEFINER_SEARCH_PATH
--   7.  3.1_BACKFILL_AND_ALL_SNAPSHOTS
--   8.  4.0.1_RLS_ENABLED_CORE_TABLES
--   9.  4.0.2_EFFECTIVE_PRIVILEGES_SCHEMA_SEQ_ACL
--   10. 4.0.3_POLICY_USING_WITH_CHECK_INDICATIVE
--   11. 4.1.1_ANON_SELECT_REPORTS
--   12. 4.1.2_ANON_SELECT_RS
--   13. 4.1.3_ANON_INSERT_RS
--   14. 4.1.4_ANON_SELECT_PROFILES
--   15. 4.1.5_ANON_SELECT_STUDENTS
--   16. 4.1.6a_ANON_RPC_DELETE_USER_PROFILE
--   17. 4.1.6b_ANON_TRIGGER_FN_ACL
--   18. 4.2.0_AUTHENTICATED_POSITIVE_CONTROLS
--   19. 4.2.1_ADMIN_RLS_BOUNDARY_RS
--   20. 4.2.2_OWNER_SELECT_RS
--   21. 4.2.3_OUT_OF_RANGE_QIDX
--   22. 4.2.4_INSERT_INACTIVE_STU
--   23. 4.2.5_OWNER_UPDATE_DRAFT
--   24. 4.2.6_INACTIVE_SELECT_RS
--   25. 4.2.7_KS_SELECT_NONDRAFT
--   26. 4.2.8_KS_UPDATE_DRAFT_FORBIDDEN
--   27. 4.2.9a_KS_UPDATE_NONDRAFT_STATUS
--   28. 4.2.9b_OWNER_UPDATE_TITLE_SYNC
--   29. 4.2.10_KS_DELETE_NON_SELESAI
--   30. 4.2.11a_OTHER_SELECT_FOREIGN
--   31. 4.2.11b_OTHER_INSERT_FOREIGN
--   32. 4.2.12_OWNER_DIRECT_DELETE_RS
--   33. 4.2.13_R10_MULTI_ENTRY_QENTRY
--   34. 4.2.14_KS_DIRECT_RS_WRITE_DENIED
--   35. 4.2.15_OWNER_DELETE_NON_SELESAI
--   36. 4.2.16_OPTION_B_STUDENT_DELETE_CASCADE
--   37. 4.3A_DELETE_SELESAI_IMPACT
--   38. 4.3B_UPDATE_SYNC_AND_ROLLBACK
--   39. 4.4.1_PROTECT_REPORTS_FOLLOWUP_FIELDS
--   40. 4.4.2_AUDIT_LOGS_AND_NOTIF_PROTECTION
--   41. 4.4.3_TOUCH_STUDENTS_UPDATED_AT
--   42. 4.4.4_LAST_ACTIVE_ADMIN_PROTECTION
--   43. 4.4.5_RPC_SYNC_REPORT_STUDENTS_OWNER
--   44. 4.4.6_RPC_SYNC_REPORT_STUDENTS_DENIALS
--   (Tambahan pasca-Bagian 5: 6A_CONSERVATIVE_CLEANUP untuk run_tag yang sama)
-- ============================================================================
\set ON_ERROR_STOP on
\pset pager off

-- ============================================================================
-- BAGIAN 0: SAFETY GATE, IDENTITAS STAGING TUNGGAL, ANTI-DROP BUTA & TABEL BANTU
-- Prasyarat: SET sibahar.allow_staging_test = 'YES_I_CONFIRMED_STAGING_AND_BACKUP';
-- ============================================================================
DO $$
DECLARE
  v_confirm TEXT := NULLIF(current_setting('sibahar.allow_staging_test', true), '');
  v_db      TEXT := current_database();
  v_id_cnt  INT;
  v_ident   RECORD;
  v_run_tag TEXT := 'stg20261205_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISS');
  v_coll    TEXT;
BEGIN
  IF v_confirm IS DISTINCT FROM 'YES_I_CONFIRMED_STAGING_AND_BACKUP' THEN
    RAISE EXCEPTION 'ABORT 0: Set sibahar.allow_staging_test = YES_I_CONFIRMED_STAGING_AND_BACKUP setelah konfirmasi Staging & backup.';
  END IF;
  IF v_db ~* '(prod|production|main|live)' THEN
    RAISE EXCEPTION 'ABORT 0: Nama database "%" terindikasi non-staging.', v_db;
  END IF;
  IF to_regclass('public._sibahar_staging_identity') IS NULL THEN
    RAISE EXCEPTION 'ABORT 0: Tabel penanda wajib public._sibahar_staging_identity tidak ada.';
  END IF;

  EXECUTE 'SELECT COUNT(*) FROM public._sibahar_staging_identity' INTO v_id_cnt;
  IF v_id_cnt <> 1 THEN
    RAISE EXCEPTION 'ABORT 0: _sibahar_staging_identity harus tepat 1 baris (ditemukan %).', v_id_cnt;
  END IF;
  EXECUTE 'SELECT environment, is_staging, allow_destructive_test FROM public._sibahar_staging_identity' INTO STRICT v_ident;
  IF COALESCE(v_ident.environment,'') <> 'staging' OR v_ident.is_staging IS DISTINCT FROM TRUE OR v_ident.allow_destructive_test IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'ABORT 0: Identitas _sibahar_staging_identity tidak mengizinkan uji Staging.';
  END IF;

  -- Tolak jika tabel bantu lama masih ada (tidak melakukan DROP otomatis tanpa pemeriksaan)
  IF to_regclass('public._sibahar_stg_results') IS NOT NULL OR to_regclass('public._sibahar_stg_ctx') IS NOT NULL THEN
    RAISE EXCEPTION 'ABORT 0: Tabel _sibahar_stg_results atau _sibahar_stg_ctx sudah ada. Periksa & selesaikan Bagian 6B manual terlebih dahulu.';
  END IF;

  SELECT string_agg(t.typname, ', ') INTO v_coll
  FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace
  WHERE n.nspname='public' AND t.typname IN ('_sibahar_stg_results','_sibahar_stg_ctx') AND t.typrelid=0;
  IF v_coll IS NOT NULL THEN
    RAISE EXCEPTION 'ABORT 0: Benturan pg_type di public: %', v_coll;
  END IF;

  PERFORM pg_catalog.set_config('sibahar.current_run_tag', v_run_tag, false);
END $$;

CREATE TABLE public._sibahar_stg_results (
  seq_no         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  run_tag        TEXT NOT NULL,
  section        TEXT NOT NULL,
  test_id        TEXT NOT NULL,
  actor_role     TEXT NOT NULL,
  target_fixture TEXT NOT NULL,
  initial_cond   TEXT NOT NULL,
  operation      TEXT NOT NULL,
  actual_result  TEXT NOT NULL,
  sqlstate_code  TEXT,
  exception_src  TEXT,
  affected_rows  BIGINT,
  post_state     TEXT NOT NULL,
  status         TEXT NOT NULL CHECK (status IN ('PASS','FAIL','INCONCLUSIVE','LIMITATION','NOT TESTED')),
  reason         TEXT NOT NULL,
  recorded_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
COMMENT ON TABLE public._sibahar_stg_results IS 'SIBAHAR_STG_TEMP_RESULTS_20261205';

CREATE TABLE public._sibahar_stg_ctx (
  run_tag           TEXT PRIMARY KEY,
  results_oid       OID NOT NULL,
  ctx_oid           OID NOT NULL,
  owner_role_name   NAME NOT NULL,
  admin_id          UUID NOT NULL,
  owner_id          UUID NOT NULL,
  other_user_id     UUID NOT NULL,
  ks_id             UUID NOT NULL,
  inactive_id       UUID NOT NULL,
  stu_active_id     UUID NOT NULL,
  stu_inactive_id   UUID NOT NULL,
  r1_id             TEXT NOT NULL,
  r2_id             TEXT NOT NULL,
  r3_id             TEXT NOT NULL,
  r4_id             TEXT NOT NULL,
  r5_id             TEXT NOT NULL,
  r10_id            TEXT NOT NULL,
  all_user_ids      UUID[] NOT NULL,
  all_stu_ids       UUID[] NOT NULL,
  all_report_ids    TEXT[] NOT NULL,
  all_rs_ids        UUID[] NOT NULL,
  created_user_ids  UUID[] NOT NULL,
  trigger_prof_ids  UUID[] NOT NULL,
  manual_prof_ids   UUID[] NOT NULL,
  has_rep_fk        BOOLEAN NOT NULL DEFAULT FALSE,
  rep_fk_confdel    TEXT,
  rep_fk_default    TEXT,
  profile_trg_mode  TEXT NOT NULL DEFAULT 'UNKNOWN'
);
COMMENT ON TABLE public._sibahar_stg_ctx IS 'SIBAHAR_STG_TEMP_CTX_20261205';

CREATE OR REPLACE FUNCTION pg_temp.log_res(
  p_sec TEXT, p_id TEXT, p_actor TEXT, p_target TEXT, p_init TEXT,
  p_op TEXT, p_actual TEXT, p_state TEXT, p_src TEXT,
  p_rows BIGINT, p_post TEXT, p_status TEXT, p_reason TEXT
) RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE
  v_tag TEXT := NULLIF(current_setting('sibahar.current_run_tag', true), '');
BEGIN
  IF v_tag IS NULL THEN RAISE EXCEPTION 'sibahar.current_run_tag belum terset.'; END IF;
  INSERT INTO public._sibahar_stg_results
    (run_tag, section, test_id, actor_role, target_fixture, initial_cond, operation,
     actual_result, sqlstate_code, exception_src, affected_rows, post_state, status, reason)
  VALUES
    (v_tag, p_sec, p_id, p_actor, p_target, p_init, p_op,
     p_actual, p_state, p_src, p_rows, p_post, p_status, p_reason);
END $$;

CREATE OR REPLACE FUNCTION pg_temp.reset_auth_ctx() RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);
END $$;

CREATE OR REPLACE FUNCTION pg_temp.set_auth_ctx(p_role TEXT, p_uid UUID, p_jwt_role TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('request.jwt.claim.sub', COALESCE(p_uid::TEXT, ''), true);
  PERFORM set_config('request.jwt.claim.role', COALESCE(p_jwt_role, ''), true);
  PERFORM set_config('request.jwt.claims',
    CASE WHEN p_uid IS NULL THEN json_build_object('role', p_jwt_role)::TEXT
         ELSE json_build_object('sub', p_uid::TEXT, 'role', p_jwt_role)::TEXT END, true);
  EXECUTE format('SET LOCAL ROLE %I', p_role);
END $$;

DO $$
DECLARE
  v_tag TEXT := current_setting('sibahar.current_run_tag', false);
  v_res_oid OID := 'public._sibahar_stg_results'::regclass::oid;
  v_ctx_oid OID := 'public._sibahar_stg_ctx'::regclass::oid;
  v_res_own NAME; v_ctx_own NAME;
BEGIN
  SELECT pg_get_userbyid(relowner) INTO STRICT v_res_own FROM pg_class WHERE oid=v_res_oid;
  SELECT pg_get_userbyid(relowner) INTO STRICT v_ctx_own FROM pg_class WHERE oid=v_ctx_oid;
  IF v_res_own IS DISTINCT FROM CURRENT_USER::NAME OR v_ctx_own IS DISTINCT FROM CURRENT_USER::NAME THEN
    RAISE EXCEPTION 'ABORT 0: Pemilik tabel bantu bukan sesi aktif (%).', CURRENT_USER;
  END IF;
  PERFORM pg_temp.log_res('0','0.0_META',CURRENT_USER,v_tag,'Identity=1 row; no pre-existing temp tables',
    'Create owned temp tables & bind run_tag',format('run_tag=%s res_oid=%s ctx_oid=%s owner=%s',v_tag,v_res_oid,v_ctx_oid,CURRENT_USER),
    NULL,NULL,1,'Metadata bound','PASS','Tabel bantu milik sesi aktif & run_tag tercatat.');
END $$;

-- ============================================================================
-- BAGIAN 1: AUDIT TIPE ROLE AKTUAL, TRIGGER AUTH & FIXTURE TERISOLASI
-- ============================================================================
DO $$
DECLARE
  v_prof_dt TEXT; v_prof_us TEXT; v_prof_un TEXT; v_prof_cast TEXT; v_prof_typtype CHAR; v_prof_toid OID; v_prof_maxlen INT;
  v_rep_dt  TEXT; v_rep_us  TEXT; v_rep_un  TEXT; v_rep_cast  TEXT; v_rep_typtype  CHAR; v_rep_toid  OID; v_rep_maxlen  INT;
  v_prof_enum_vals TEXT; v_rep_enum_vals TEXT;
  v_prof_chk_defs TEXT;  v_rep_chk_defs TEXT;
  v_prof_roles_ok BOOLEAN := FALSE; v_rep_roles_ok BOOLEAN := FALSE; v_roles_ok BOOLEAN := FALSE;
  v_repl_role TEXT := current_setting('session_replication_role', true);
  v_trg_cnt INT := 0; v_trg_act INT := 0; v_prof_mode TEXT := 'NONE';
  v_has_active BOOLEAN; v_has_admin BOOLEAN; v_has_ks BOOLEAN;
  v_has_rep_fk BOOLEAN; v_fk_del TEXT; v_fk_def TEXT;
  v_role_note TEXT := '';
BEGIN
  -- 1.1 Periksa tipe, constraint, dan nilai aktual kolom profiles.role & reports.user_role secara dinamis
  SELECT ic.data_type, ic.udt_schema, ic.udt_name, ic.character_maximum_length, t.typtype, t.oid
  INTO STRICT v_prof_dt, v_prof_us, v_prof_un, v_prof_maxlen, v_prof_typtype, v_prof_toid
  FROM information_schema.columns ic
  JOIN pg_namespace n ON n.nspname = ic.udt_schema
  JOIN pg_type t ON t.typnamespace = n.oid AND t.typname = ic.udt_name
  WHERE ic.table_schema='public' AND ic.table_name='profiles' AND ic.column_name='role';

  SELECT ic.data_type, ic.udt_schema, ic.udt_name, ic.character_maximum_length, t.typtype, t.oid
  INTO STRICT v_rep_dt, v_rep_us, v_rep_un, v_rep_maxlen, v_rep_typtype, v_rep_toid
  FROM information_schema.columns ic
  JOIN pg_namespace n ON n.nspname = ic.udt_schema
  JOIN pg_type t ON t.typnamespace = n.oid AND t.typname = ic.udt_name
  WHERE ic.table_schema='public' AND ic.table_name='reports' AND ic.column_name='user_role';

  IF v_prof_typtype = 'e' THEN
    SELECT string_agg(e.enumlabel, ',' ORDER BY e.enumsortorder),
           ARRAY['admin','guru','wali_asuh','kepala_sekolah'] <@ array_agg(e.enumlabel::TEXT)
    INTO v_prof_enum_vals, v_prof_roles_ok
    FROM pg_enum e WHERE e.enumtypid = v_prof_toid;
    v_prof_cast := format('%I.%I', v_prof_us, v_prof_un);
  ELSIF v_prof_dt IN ('text','character varying') THEN
    SELECT string_agg(pg_get_constraintdef(con.oid), '; ') INTO v_prof_chk_defs
    FROM pg_constraint con JOIN pg_attribute a ON a.attrelid=con.conrelid AND a.attname='role'
    WHERE con.conrelid='public.profiles'::regclass AND con.contype='c' AND a.attnum = ANY(con.conkey);
    v_prof_enum_vals := v_prof_dt || COALESCE('('||v_prof_maxlen::TEXT||')','');
    v_prof_roles_ok := (v_prof_maxlen IS NULL OR v_prof_maxlen >= 14)
      AND (v_prof_chk_defs IS NULL OR (v_prof_chk_defs ~* 'admin' AND v_prof_chk_defs ~* 'guru' AND v_prof_chk_defs ~* 'wali_asuh' AND v_prof_chk_defs ~* 'kepala_sekolah'));
    v_prof_cast := 'text';
  ELSE
    v_prof_enum_vals := v_prof_dt;
    v_prof_roles_ok := FALSE;
    v_prof_cast := format('%I.%I', v_prof_us, v_prof_un);
  END IF;

  IF v_rep_typtype = 'e' THEN
    SELECT string_agg(e.enumlabel, ',' ORDER BY e.enumsortorder),
           ARRAY['guru','wali_asuh'] <@ array_agg(e.enumlabel::TEXT)
    INTO v_rep_enum_vals, v_rep_roles_ok
    FROM pg_enum e WHERE e.enumtypid = v_rep_toid;
    v_rep_cast := format('%I.%I', v_rep_us, v_rep_un);
  ELSIF v_rep_dt IN ('text','character varying') THEN
    SELECT string_agg(pg_get_constraintdef(con.oid), '; ') INTO v_rep_chk_defs
    FROM pg_constraint con JOIN pg_attribute a ON a.attrelid=con.conrelid AND a.attname='user_role'
    WHERE con.conrelid='public.reports'::regclass AND con.contype='c' AND a.attnum = ANY(con.conkey);
    v_rep_enum_vals := v_rep_dt || COALESCE('('||v_rep_maxlen::TEXT||')','');
    v_rep_roles_ok := (v_rep_maxlen IS NULL OR v_rep_maxlen >= 9)
      AND (v_rep_chk_defs IS NULL OR (v_rep_chk_defs ~* 'guru' AND v_rep_chk_defs ~* 'wali_asuh'));
    v_rep_cast := 'text';
  ELSE
    v_rep_enum_vals := v_rep_dt;
    v_rep_roles_ok := FALSE;
    v_rep_cast := format('%I.%I', v_rep_us, v_rep_un);
  END IF;

  v_roles_ok := (COALESCE(v_prof_roles_ok, FALSE) AND COALESCE(v_rep_roles_ok, FALSE));
  IF NOT COALESCE(v_prof_roles_ok, FALSE) THEN v_role_note := v_role_note || 'profiles.role tidak mendukung 4 role uji; '; END IF;
  IF NOT COALESCE(v_rep_roles_ok, FALSE)  THEN v_role_note := v_role_note || 'reports.user_role tidak mendukung role fixture (guru/wali_asuh); '; END IF;

  v_has_active := to_regprocedure('public.is_user_active()') IS NOT NULL;
  v_has_admin  := to_regprocedure('public.is_admin()') IS NOT NULL;
  v_has_ks     := to_regprocedure('public.is_kepala_sekolah()') IS NOT NULL;

  SELECT EXISTS (
    SELECT 1 FROM pg_constraint con JOIN pg_class c ON c.oid=con.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='report_students' AND con.conname='report_students_report_id_fkey' AND con.contype='f'
  ), COALESCE((
    SELECT CASE con.confdeltype WHEN 'a' THEN 'NO ACTION' WHEN 'r' THEN 'RESTRICT' WHEN 'c' THEN 'CASCADE'
           WHEN 'n' THEN 'SET NULL' WHEN 'd' THEN 'SET DEFAULT' ELSE con.confdeltype::TEXT END
    FROM pg_constraint con JOIN pg_class c ON c.oid=con.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='report_students' AND con.conname='report_students_report_id_fkey' AND con.contype='f' LIMIT 1
  ),'NONE'), (
    SELECT pg_get_expr(ad.adbin, ad.adrelid)
    FROM pg_attribute a LEFT JOIN pg_attrdef ad ON ad.adrelid=a.attrelid AND ad.adnum=a.attnum
    WHERE a.attrelid='public.report_students'::regclass AND a.attname='report_id'
  ) INTO v_has_rep_fk, v_fk_del, v_fk_def;

  SELECT COUNT(*), COUNT(*) FILTER (WHERE (v_repl_role='origin' AND t.tgenabled IN ('O','A')) OR (v_repl_role='replica' AND t.tgenabled IN ('R','A')))
  INTO v_trg_cnt, v_trg_act
  FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_proc p ON p.oid=t.tgfoid
  WHERE n.nspname='auth' AND c.relname='users' AND NOT t.tgisinternal AND (t.tgtype & 4)=4
    AND (p.proname ~* 'handle_new_user|create_profile|sync_profile' OR pg_get_functiondef(p.oid) ~* 'INSERT\s+INTO\s+(public\.)?profiles');
  v_prof_mode := CASE WHEN v_trg_act>0 THEN 'ACTIVE_AUTO_PROFILE' WHEN v_trg_cnt>0 THEN 'PRESENT_INACTIVE' ELSE 'NONE' END;

  -- Catat 1.1 dalam blok DO terpisah agar hasil FAIL prasyarat tersimpan permanen sebelum 1.2 membatalkan proses
  PERFORM pg_temp.log_res('1','1.1_SCHEMA_ENUM_AND_AUTH_TRIGGER',CURRENT_USER,'profiles.role & reports.user_role',
    'repl_role='||v_repl_role,'Inspect role types/enum labels/check constraints, RLS helpers, FK, auth triggers',
    format('prof=%s(%s,ok=%s,vals=[%s],chk=[%s]) rep=%s(%s,ok=%s,vals=[%s],chk=[%s]) helpers=%s/%s/%s fk=%s(%s) auth_trg=%s/%s',
           v_prof_cast,v_prof_dt,v_prof_roles_ok,COALESCE(v_prof_enum_vals,'-'),COALESCE(v_prof_chk_defs,'NONE'),
           v_rep_cast,v_rep_dt,v_rep_roles_ok,COALESCE(v_rep_enum_vals,'-'),COALESCE(v_rep_chk_defs,'NONE'),
           v_has_active,v_has_admin,v_has_ks,v_has_rep_fk,v_fk_del,v_trg_act,v_trg_cnt),
    NULL,NULL,NULL,'Inspected',
    CASE WHEN v_roles_ok AND v_has_active AND v_has_admin AND v_has_ks THEN 'PASS' ELSE 'FAIL' END,
    CASE WHEN v_roles_ok AND v_has_active AND v_has_admin AND v_has_ks THEN 'Tipe/nilai role aktual profiles & reports serta helper RLS terverifikasi; mode trigger profil='||v_prof_mode
         ELSE 'Prasyarat gagal: '||COALESCE(NULLIF(v_role_note,''),'helper RLS tidak lengkap.') END);
END $$;

DO $$
DECLARE
  v_run_tag      TEXT := current_setting('sibahar.current_run_tag', false);
  v_res_oid      OID := 'public._sibahar_stg_results'::regclass::oid;
  v_ctx_oid      OID := 'public._sibahar_stg_ctx'::regclass::oid;
  v_11_status    TEXT;
  v_admin_id     UUID := gen_random_uuid();
  v_owner_id     UUID := gen_random_uuid();
  v_other_id     UUID := gen_random_uuid();
  v_ks_id        UUID := gen_random_uuid();
  v_inact_id     UUID := gen_random_uuid();
  v_stu_act_id   UUID := gen_random_uuid();
  v_stu_inact_id UUID := gen_random_uuid();
  v_r1  TEXT := '20261205/STG-R1-'  || substr(v_run_tag, 12);
  v_r2  TEXT := 'DRAFT-STG-R2-'     || substr(v_run_tag, 12);
  v_r3  TEXT := '20261205/STG-R3-'  || substr(v_run_tag, 12);
  v_r4  TEXT := '20261205/STG-R4-'  || substr(v_run_tag, 12);
  v_r5  TEXT := '20261205/STG-R5-'  || substr(v_run_tag, 12);
  v_r10 TEXT := 'DRAFT-STG-R10-'    || substr(v_run_tag, 12);

  v_prof_cast TEXT; v_rep_cast TEXT;
  v_prof_dt TEXT; v_prof_us TEXT; v_prof_un TEXT; v_prof_typtype CHAR;
  v_rep_dt  TEXT; v_rep_us  TEXT; v_rep_un  TEXT; v_rep_typtype  CHAR;
  v_repl_role TEXT := current_setting('session_replication_role', true);
  v_trg_cnt INT := 0; v_trg_act INT := 0; v_prof_mode TEXT := 'NONE';
  v_has_rep_fk BOOLEAN; v_fk_del TEXT; v_fk_def TEXT;

  v_item JSONB; v_uid UUID; v_role TEXT; v_active BOOLEAN; v_email TEXT; v_name TEXT;
  v_pre_cnt INT; v_post_cnt INT;
  v_created_users UUID[] := ARRAY[]::UUID[];
  v_trg_profs     UUID[] := ARRAY[]::UUID[];
  v_man_profs     UUID[] := ARRAY[]::UUID[];
  v_rs_ids        UUID[] := ARRAY[]::UUID[];
  v_tmp_rs UUID;
  v_shift1 TEXT := 'Shift 1 (07.00 WIB - 15.00 WIB)';
  v_cnt_u INT; v_cnt_p INT; v_cnt_s INT; v_cnt_r INT; v_cnt_rs INT;
BEGIN
  SELECT status INTO v_11_status FROM public._sibahar_stg_results
  WHERE run_tag = v_run_tag AND test_id = '1.1_SCHEMA_ENUM_AND_AUTH_TRIGGER';
  IF v_11_status IS DISTINCT FROM 'PASS' THEN
    RAISE EXCEPTION 'ABORT 1.2: Prasyarat 1.1 gagal (status=%). Tidak ada fixture dibuat.', COALESCE(v_11_status, 'MISSING');
  END IF;

  SELECT ic.data_type, ic.udt_schema, ic.udt_name, t.typtype INTO STRICT v_prof_dt, v_prof_us, v_prof_un, v_prof_typtype
  FROM information_schema.columns ic JOIN pg_namespace n ON n.nspname=ic.udt_schema JOIN pg_type t ON t.typnamespace=n.oid AND t.typname=ic.udt_name
  WHERE ic.table_schema='public' AND ic.table_name='profiles' AND ic.column_name='role';
  v_prof_cast := CASE WHEN v_prof_typtype='e' THEN format('%I.%I', v_prof_us, v_prof_un) ELSE 'text' END;

  SELECT ic.data_type, ic.udt_schema, ic.udt_name, t.typtype INTO STRICT v_rep_dt, v_rep_us, v_rep_un, v_rep_typtype
  FROM information_schema.columns ic JOIN pg_namespace n ON n.nspname=ic.udt_schema JOIN pg_type t ON t.typnamespace=n.oid AND t.typname=ic.udt_name
  WHERE ic.table_schema='public' AND ic.table_name='reports' AND ic.column_name='user_role';
  v_rep_cast := CASE WHEN v_rep_typtype='e' THEN format('%I.%I', v_rep_us, v_rep_un) ELSE 'text' END;

  SELECT EXISTS (
    SELECT 1 FROM pg_constraint con JOIN pg_class c ON c.oid=con.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='report_students' AND con.conname='report_students_report_id_fkey' AND con.contype='f'
  ), COALESCE((
    SELECT CASE con.confdeltype WHEN 'a' THEN 'NO ACTION' WHEN 'r' THEN 'RESTRICT' WHEN 'c' THEN 'CASCADE'
           WHEN 'n' THEN 'SET NULL' WHEN 'd' THEN 'SET DEFAULT' ELSE con.confdeltype::TEXT END
    FROM pg_constraint con JOIN pg_class c ON c.oid=con.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='report_students' AND con.conname='report_students_report_id_fkey' AND con.contype='f' LIMIT 1
  ),'NONE'), (
    SELECT pg_get_expr(ad.adbin, ad.adrelid)
    FROM pg_attribute a LEFT JOIN pg_attrdef ad ON ad.adrelid=a.attrelid AND ad.adnum=a.attnum
    WHERE a.attrelid='public.report_students'::regclass AND a.attname='report_id'
  ) INTO v_has_rep_fk, v_fk_del, v_fk_def;

  SELECT COUNT(*), COUNT(*) FILTER (WHERE (v_repl_role='origin' AND t.tgenabled IN ('O','A')) OR (v_repl_role='replica' AND t.tgenabled IN ('R','A')))
  INTO v_trg_cnt, v_trg_act
  FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_proc p ON p.oid=t.tgfoid
  WHERE n.nspname='auth' AND c.relname='users' AND NOT t.tgisinternal AND (t.tgtype & 4)=4
    AND (p.proname ~* 'handle_new_user|create_profile|sync_profile' OR pg_get_functiondef(p.oid) ~* 'INSERT\s+INTO\s+(public\.)?profiles');
  v_prof_mode := CASE WHEN v_trg_act>0 THEN 'ACTIVE_AUTO_PROFILE' WHEN v_trg_cnt>0 THEN 'PRESENT_INACTIVE' ELSE 'NONE' END;

  -- 1.2 Buat 5 user sintetis & tangani profil dari trigger Auth tanpa menimpa profil yang sudah ada
  FOR v_item IN SELECT * FROM jsonb_array_elements(jsonb_build_array(
    jsonb_build_object('id',v_admin_id,'role','admin','active',true,'email',v_run_tag||'_adm@stg.local','name','STG Admin '||v_run_tag),
    jsonb_build_object('id',v_owner_id,'role','guru','active',true,'email',v_run_tag||'_own@stg.local','name','STG Owner '||v_run_tag),
    jsonb_build_object('id',v_other_id,'role','wali_asuh','active',true,'email',v_run_tag||'_oth@stg.local','name','STG Other '||v_run_tag),
    jsonb_build_object('id',v_ks_id,'role','kepala_sekolah','active',true,'email',v_run_tag||'_ks@stg.local','name','STG KS '||v_run_tag),
    jsonb_build_object('id',v_inact_id,'role','guru','active',false,'email',v_run_tag||'_inact@stg.local','name','STG Inactive '||v_run_tag)
  )) LOOP
    v_uid := (v_item->>'id')::UUID; v_role := v_item->>'role'; v_active := (v_item->>'active')::BOOLEAN;
    v_email := v_item->>'email'; v_name := v_item->>'name';

    SELECT COUNT(*) INTO v_pre_cnt FROM public.profiles WHERE id = v_uid OR email = v_email;
    IF v_pre_cnt > 0 THEN
      RAISE EXCEPTION 'ABORT 1.2: Benturan profil sudah ada untuk id=% / email=%', v_uid, v_email;
    END IF;

    INSERT INTO auth.users (id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    VALUES (v_uid,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',v_email,
            crypt('StgPass#'||v_run_tag, gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}'::jsonb,
            jsonb_build_object('full_name',v_name,'role',v_role),now(),now());
    v_created_users := array_append(v_created_users, v_uid);

    SELECT COUNT(*) INTO v_post_cnt FROM public.profiles WHERE id = v_uid;
    IF v_post_cnt = 1 THEN
      EXECUTE format('UPDATE public.profiles SET full_name=$1, email=$2, role=$3::%s, is_active=$4 WHERE id=$5', v_prof_cast)
        USING v_name, v_email, v_role, v_active, v_uid;
      v_trg_profs := array_append(v_trg_profs, v_uid);
    ELSIF v_post_cnt = 0 THEN
      EXECUTE format('INSERT INTO public.profiles (id,full_name,email,role,is_active) VALUES ($1,$2,$3,$4::%s,$5)', v_prof_cast)
        USING v_uid, v_name, v_email, v_role, v_active;
      v_man_profs := array_append(v_man_profs, v_uid);
    ELSE
      RAISE EXCEPTION 'ABORT 1.2: Duplikasi profil terbentuk untuk %', v_uid;
    END IF;
  END LOOP;

  INSERT INTO public.students (id,full_name,gender,jenjang,kelas,is_active) VALUES
    (v_stu_act_id,   'STG Siswa Aktif '||v_run_tag,    'Laki-laki', 'SRMP', '7A',  true),
    (v_stu_inact_id, 'STG Siswa Nonaktif '||v_run_tag, 'Perempuan', 'SRMA', '10B', false);

  EXECUTE format(
    'INSERT INTO public.reports (id,user_id,user_role,title,category,priority,description,incident_date,shift,status,reporter_name,jenjang,entries) VALUES
     ($1,$7,$13::%s,''STG R1 Selesai'',''pembelajaran'',''sedang'',''STG R1 desc'',DATE ''2026-12-05'',$11,''selesai'',$15,''SRMP'',$17),
     ($2,$7,$13::%s,''STG R2 Draft'',''pembelajaran'',''sedang'',''STG R2 desc'',DATE ''2026-12-05'',$11,''draft'',$15,''SRMP'',$18),
     ($3,$7,$13::%s,''STG R3 Menunggu'',''pembelajaran'',''sedang'',''STG R3 desc'',DATE ''2026-12-05'',$11,''menunggu'',$15,''SRMP'',$19),
     ($4,$8,$14::%s,''STG R4 Diproses Other'',''pengasuhan'',''sedang'',''STG R4 desc'',DATE ''2026-12-05'',$11,''diproses'',$16,''SRMA'',$20),
     ($5,$9,$13::%s,''STG R5 Inactive Owner'',''pembelajaran'',''sedang'',''STG R5 desc'',DATE ''2026-12-05'',$11,''menunggu'',$21,''SRMP'',$22),
     ($6,$7,$13::%s,''STG R10 Sync Test'',''pembelajaran'',''sedang'',''STG R10 desc'',DATE ''2026-12-05'',$11,''draft'',$15,''SRMP'',$23)',
    v_rep_cast,v_rep_cast,v_rep_cast,v_rep_cast,v_rep_cast,v_rep_cast)
  USING v_r1,v_r2,v_r3,v_r4,v_r5,v_r10,
        v_owner_id,v_other_id,v_inact_id,NULL::TEXT,v_shift1,NULL::TEXT,
        'guru','wali_asuh','STG Owner '||v_run_tag,'STG Other '||v_run_tag,
        jsonb_build_array(jsonb_build_object('id','e-r1-1','jenjang','SRMP','mode','other')),
        jsonb_build_array(jsonb_build_object('id','e-r2-1','jenjang','SRMP','mode','checklist','checklistAnswers',jsonb_build_array(jsonb_build_object('questionIndex',1,'answer','ya')))),
        jsonb_build_array(jsonb_build_object('id','e-r3-1','jenjang','SRMP','mode','other')),
        jsonb_build_array(jsonb_build_object('id','e-r4-1','jenjang','SRMA','mode','other')),
        'STG Inactive '||v_run_tag,
        jsonb_build_array(jsonb_build_object('id','e-r5-1','jenjang','SRMP','mode','other')),
        jsonb_build_array(
          jsonb_build_object('id','e-r10-1','jenjang','SRMP','mode','other'),
          jsonb_build_object('id','e-r10-2','jenjang','SRMP','mode','checklist','checklistAnswers',jsonb_build_array(
            jsonb_build_object('questionIndex',1,'answer','tidak'),jsonb_build_object('questionIndex',2,'answer','ya')))
        );

  INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,shift,reporter_id,reporter_name)
  VALUES (gen_random_uuid(),v_r1,'e-r1-1',0,v_stu_act_id,'SRMP','STG Siswa Aktif '||v_run_tag,'Laki-laki','7A','Pelanggaran','STG R1 incident',DATE '2026-12-05',v_shift1,v_owner_id,'STG Owner '||v_run_tag)
  RETURNING id INTO v_tmp_rs; v_rs_ids := array_append(v_rs_ids, v_tmp_rs);

  INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,shift,reporter_id,reporter_name)
  VALUES (gen_random_uuid(),v_r2,'e-r2-1',1,v_stu_act_id,'SRMP','STG Siswa Aktif '||v_run_tag,'Laki-laki','7A','Sakit','STG R2 incident',DATE '2026-12-05',v_shift1,v_owner_id,'STG Owner '||v_run_tag)
  RETURNING id INTO v_tmp_rs; v_rs_ids := array_append(v_rs_ids, v_tmp_rs);

  INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name)
  VALUES (gen_random_uuid(),v_r3,'e-r3-1',0,v_stu_act_id,'SRMP','STG Siswa Aktif '||v_run_tag,'Laki-laki','7A','Lainnya','Prestasi','STG R3 incident',DATE '2026-12-05',v_shift1,v_owner_id,'STG Owner '||v_run_tag)
  RETURNING id INTO v_tmp_rs; v_rs_ids := array_append(v_rs_ids, v_tmp_rs);

  PERFORM pg_catalog.set_config('sibahar.internal_backfill','1',true);
  INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,shift,reporter_id,reporter_name)
  VALUES (gen_random_uuid(),v_r4,'e-r4-1',0,v_stu_inact_id,'SRMA','STG Siswa Nonaktif '||v_run_tag,'Perempuan','10B','Pelanggaran','STG R4 other',DATE '2026-12-05',v_shift1,v_other_id,'STG Other '||v_run_tag)
  RETURNING id INTO v_tmp_rs; v_rs_ids := array_append(v_rs_ids, v_tmp_rs);
  PERFORM pg_catalog.set_config('sibahar.internal_backfill','0',true);

  INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,shift,reporter_id,reporter_name)
  VALUES (gen_random_uuid(),v_r5,'e-r5-1',0,v_stu_act_id,'SRMP','STG Siswa Aktif '||v_run_tag,'Laki-laki','7A','Sakit','STG R5 inactive',DATE '2026-12-05',v_shift1,v_inact_id,'STG Inactive '||v_run_tag)
  RETURNING id INTO v_tmp_rs; v_rs_ids := array_append(v_rs_ids, v_tmp_rs);

  INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,shift,reporter_id,reporter_name)
  VALUES (gen_random_uuid(),v_r10,'e-r10-1',0,v_stu_act_id,'SRMP','STG Siswa Aktif '||v_run_tag,'Laki-laki','7A','Pelanggaran','STG R10 q0',DATE '2026-12-05',v_shift1,v_owner_id,'STG Owner '||v_run_tag)
  RETURNING id INTO v_tmp_rs; v_rs_ids := array_append(v_rs_ids, v_tmp_rs);

  INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,shift,reporter_id,reporter_name)
  VALUES (gen_random_uuid(),v_r10,'e-r10-2',2,v_stu_act_id,'SRMP','STG Siswa Aktif '||v_run_tag,'Laki-laki','7A','Sakit','STG R10 q2',DATE '2026-12-05',v_shift1,v_owner_id,'STG Owner '||v_run_tag)
  RETURNING id INTO v_tmp_rs; v_rs_ids := array_append(v_rs_ids, v_tmp_rs);

  INSERT INTO public._sibahar_stg_ctx VALUES (
    v_run_tag,v_res_oid,v_ctx_oid,CURRENT_USER::NAME,
    v_admin_id,v_owner_id,v_other_id,v_ks_id,v_inact_id,v_stu_act_id,v_stu_inact_id,
    v_r1,v_r2,v_r3,v_r4,v_r5,v_r10,
    ARRAY[v_admin_id,v_owner_id,v_other_id,v_ks_id,v_inact_id],
    ARRAY[v_stu_act_id,v_stu_inact_id],
    ARRAY[v_r1,v_r2,v_r3,v_r4,v_r5,v_r10],
    v_rs_ids, v_created_users, v_trg_profs, v_man_profs,
    v_has_rep_fk, v_fk_del, v_fk_def, v_prof_mode
  );

  SELECT COUNT(*) INTO v_cnt_u FROM auth.users WHERE id = ANY(v_created_users);
  SELECT COUNT(*) INTO v_cnt_p FROM public.profiles WHERE id = ANY(v_created_users);
  SELECT COUNT(*) INTO v_cnt_s FROM public.students WHERE id = ANY(ARRAY[v_stu_act_id,v_stu_inact_id]);
  SELECT COUNT(*) INTO v_cnt_r FROM public.reports WHERE id = ANY(ARRAY[v_r1,v_r2,v_r3,v_r4,v_r5,v_r10]);
  SELECT COUNT(*) INTO v_cnt_rs FROM public.report_students WHERE id = ANY(v_rs_ids);

  PERFORM pg_temp.log_res('1','1.2_FIXTURES_AND_COUNTS_VERIFIED',CURRENT_USER,v_run_tag,'Expected: 5 users, 5 profiles, 2 students, 6 reports, 7 report_students',
    'Create fixtures & verify actual counts',
    format('auth=%s prof=%s(trg=%s,man=%s) stu=%s rep=%s rs=%s',v_cnt_u,v_cnt_p,array_length(v_trg_profs,1),array_length(v_man_profs,1),v_cnt_s,v_cnt_r,v_cnt_rs),
    NULL,NULL,v_cnt_u+v_cnt_p+v_cnt_s+v_cnt_r+v_cnt_rs,'Persisted in _sibahar_stg_ctx',
    CASE WHEN v_cnt_u=5 AND v_cnt_p=5 AND v_cnt_s=2 AND v_cnt_r=6 AND v_cnt_rs=7 THEN 'PASS' ELSE 'FAIL' END,
    CASE WHEN v_cnt_u=5 AND v_cnt_p=5 AND v_cnt_s=2 AND v_cnt_r=6 AND v_cnt_rs=7 THEN 'Seluruh fixture dan jumlah aktual terverifikasi.' ELSE 'Jumlah fixture aktual tidak sesuai.' END);
END $$;

-- ============================================================================
-- BAGIAN 2 & 3: AUDIT KOLOM, CONSTRAINT, INDEKS, TRIGGER, SEARCH_PATH & SNAPSHOT
-- ============================================================================
DO $$
DECLARE
  v_ctx public._sibahar_stg_ctx%ROWTYPE;
  v_col_bad TEXT; v_con_bad TEXT := ''; v_idx_ok BOOLEAN; v_fn_trg_ok BOOLEAN; v_def_bad TEXT;
  v_rs_cnt BIGINT; v_bad_qidx BIGINT; v_bad_qeid BIGINT; v_bad_snap BIGINT;
BEGIN
  SELECT * INTO STRICT v_ctx FROM public._sibahar_stg_ctx WHERE run_tag = current_setting('sibahar.current_run_tag', false);

  SELECT string_agg(req.c, ', ') INTO v_col_bad
  FROM (VALUES
    ('id','uuid','NO'),('report_id','text','NO'),('report_number_snapshot','text','YES'),
    ('report_title_snapshot','text','YES'),('report_status_snapshot','text','NO'),('entry_id','text','NO'),
    ('question_index','int4','NO'),('question_entry_id','text','YES'),('student_id','uuid','NO'),
    ('jenjang','text','NO'),('student_name_snapshot','text','NO'),('student_gender_snapshot','text','NO'),
    ('kelas_snapshot','text','NO'),('incident_category','text','NO'),('custom_category','text','YES'),
    ('incident_description','text','NO'),('incident_date','date','NO'),('shift','text','YES'),
    ('reporter_id','uuid','YES'),('reporter_name','text','NO'),('created_at','timestamptz','NO'),('updated_at','timestamptz','NO')
  ) AS req(c, u, n)
  LEFT JOIN information_schema.columns ic ON ic.table_schema='public' AND ic.table_name='report_students' AND ic.column_name=req.c
  WHERE ic.column_name IS NULL OR ic.udt_name <> req.u OR ic.is_nullable <> req.n;

  IF NOT EXISTS (SELECT 1 FROM pg_constraint con JOIN pg_class c ON c.oid=con.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='report_students' AND con.conname='chk_report_students_question_index_range' AND pg_get_constraintdef(con.oid) ~* 'question_index >= 0.*<= 10|BETWEEN 0 AND 10') THEN
    v_con_bad := v_con_bad || 'chk_question_index_range ';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint con JOIN pg_class c ON c.oid=con.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='report_students' AND con.conname='chk_report_students_question_entry_id_consistency' AND pg_get_constraintdef(con.oid) ~* 'question_entry_id IS NULL.*::q') THEN
    v_con_bad := v_con_bad || 'chk_question_entry_id_consistency ';
  END IF;

  PERFORM pg_temp.log_res('2','2.1_COLUMNS_TYPES_NULLABILITY_CONSTRAINTS',CURRENT_USER,'public.report_students','22 exact types/nullability + CHECK constraints',
    'Inspect information_schema.columns & pg_get_constraintdef',
    format('col_bad=%s con_bad=%s',COALESCE(v_col_bad,'NONE'),COALESCE(NULLIF(v_con_bad,''),'NONE')),
    NULL,NULL,NULL,'Checked',CASE WHEN v_col_bad IS NULL AND v_con_bad='' THEN 'PASS' ELSE 'FAIL' END,
    CASE WHEN v_col_bad IS NULL AND v_con_bad='' THEN 'Tipe, nullability, dan CHECK constraints 20261205 sesuai.' ELSE 'Ketidaksesuaian kolom/constraint.' END);

  SELECT
    EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname='public' AND tablename='report_students' AND indexname='idx_report_students_unique_link' AND indexdef ~* 'UNIQUE INDEX.*\(report_id, entry_id, question_index, student_id\)')
    AND EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname='public' AND tablename='report_students' AND indexname='idx_report_students_question_entry_id' AND indexdef ~* '\(question_entry_id\) WHERE \(question_entry_id IS NOT NULL\)')
  INTO v_idx_ok;

  SELECT
    EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_proc p ON p.oid=t.tgfoid
      WHERE n.nspname='public' AND c.relname='report_students' AND t.tgname='trg_validate_report_student_write' AND p.proname='validate_report_student_write' AND t.tgenabled IN ('O','A') AND p.prosecdef)
    AND EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_proc p ON p.oid=t.tgfoid
      WHERE n.nspname='public' AND c.relname='reports' AND t.tgname='trg_sync_report_snapshot_to_report_students' AND p.proname='sync_report_snapshot_to_report_students' AND t.tgenabled IN ('O','A') AND p.prosecdef)
  INTO v_fn_trg_ok;

  PERFORM pg_temp.log_res('2','2.2_INDEXES_FUNCTIONS_AND_TRIGGERS',CURRENT_USER,'report_students & reports','20261205 indexes & active triggers',
    'Inspect pg_indexes, pg_trigger, pg_proc',format('idx_ok=%s fn_trg_ok=%s',v_idx_ok,v_fn_trg_ok),
    NULL,NULL,NULL,'Checked',CASE WHEN v_idx_ok AND v_fn_trg_ok THEN 'PASS' ELSE 'FAIL' END,
    CASE WHEN v_idx_ok AND v_fn_trg_ok THEN 'Definisi indeks unik, partial index, dan kedua trigger aktif terverifikasi.' ELSE 'Indeks atau trigger 20261205 tidak lengkap/nonaktif.' END);

  SELECT string_agg(p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',', ') INTO v_def_bad
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.prosecdef=TRUE
    AND NOT EXISTS (SELECT 1 FROM pg_catalog.unnest(COALESCE(p.proconfig,ARRAY[]::TEXT[])) cfg WHERE cfg ~* '^search_path=(""|''\s*''|)$');
  PERFORM pg_temp.log_res('2','2.3_SECURITY_DEFINER_SEARCH_PATH',CURRENT_USER,'public.* (prosecdef=true)','Empty search_path required',
    'Inspect pg_proc.proconfig',COALESCE('MISSING: '||v_def_bad,'ALL_LOCKED'),NULL,NULL,NULL,'Checked',
    CASE WHEN v_def_bad IS NULL THEN 'PASS' ELSE 'FAIL' END,COALESCE('Belum mengunci search_path kosong: '||v_def_bad,'Semua fungsi SECURITY DEFINER aman.'));

  -- 3.1 Audit seluruh snapshot penting + question_index & question_entry_id
  SELECT COUNT(*),
    COUNT(*) FILTER (WHERE question_index IS NULL OR question_index<0 OR question_index>10),
    COUNT(*) FILTER (WHERE NOT ((question_index=0 AND question_entry_id IS NULL) OR (question_index BETWEEN 1 AND 10 AND question_entry_id=(entry_id||'::q'||question_index::TEXT))))
  INTO v_rs_cnt, v_bad_qidx, v_bad_qeid FROM public.report_students WHERE id=ANY(v_ctx.all_rs_ids);

  SELECT COUNT(*) INTO v_bad_snap
  FROM public.report_students rs JOIN public.reports r ON r.id=rs.report_id JOIN public.students s ON s.id=rs.student_id
  WHERE rs.id=ANY(v_ctx.all_rs_ids)
    AND (
      rs.report_number_snapshot IS DISTINCT FROM (CASE WHEN r.id ~ '^[0-9]{8}/' OR r.id ILIKE '%DRAFT-%' THEN r.id
        ELSE to_char(COALESCE(timezone('Asia/Jakarta',r.created_at),r.incident_date::timestamp),'DDMMYYYY')||'/'||upper(left(replace(regexp_replace(r.id,'^draft-','','i'),'-',''),8)) END)
      OR rs.report_title_snapshot IS DISTINCT FROM NULLIF(btrim(COALESCE(r.title,'')),'')
      OR rs.report_status_snapshot IS DISTINCT FROM COALESCE(NULLIF(btrim(COALESCE(r.status::text,'')),''),'menunggu')
      OR rs.incident_date IS DISTINCT FROM r.incident_date OR rs.shift IS DISTINCT FROM r.shift
      OR rs.reporter_id IS DISTINCT FROM r.user_id OR rs.reporter_name IS DISTINCT FROM r.reporter_name
      OR rs.jenjang IS DISTINCT FROM s.jenjang
      OR rs.student_name_snapshot IS DISTINCT FROM regexp_replace(btrim(s.full_name),'\s+',' ','g')
      OR rs.student_gender_snapshot IS DISTINCT FROM s.gender
      OR rs.kelas_snapshot IS DISTINCT FROM regexp_replace(btrim(s.kelas),'\s+',' ','g')
    );

  PERFORM pg_temp.log_res('3','3.1_BACKFILL_AND_ALL_SNAPSHOTS',CURRENT_USER,'report_students (7 rows)','All snapshots, number formula & qN/q0 rules',
    'Verify all report & student snapshots + question_entry_id',format('cnt=%s qidx=%s qeid=%s snap=%s',v_rs_cnt,v_bad_qidx,v_bad_qeid,v_bad_snap),
    NULL,NULL,v_rs_cnt,'Verified',CASE WHEN v_rs_cnt=7 AND v_bad_qidx=0 AND v_bad_qeid=0 AND v_bad_snap=0 THEN 'PASS' ELSE 'FAIL' END,
    CASE WHEN v_rs_cnt=7 AND v_bad_qidx=0 AND v_bad_qeid=0 AND v_bad_snap=0 THEN 'Seluruh snapshot laporan/siswa dan question_entry_id akurat.' ELSE 'Anomali snapshot atau format question_entry_id.' END);
END $$;

-- ============================================================================
-- BAGIAN 4.0 & 4.1: PRIVILEGE EFEKTIF, POLICY USING/WITH CHECK & ANON ISOLATION
-- ============================================================================
DO $$
DECLARE
  v_ctx public._sibahar_stg_ctx%ROWTYPE;
  v_rls_off TEXT;
  v_anon_exists BOOLEAN; v_auth_exists BOOLEAN;
  v_sch_anon_usage BOOLEAN; v_sch_anon_create BOOLEAN; v_sch_auth_create BOOLEAN; v_sch_pub_acl TEXT;
  v_members TEXT; v_anon_inh_bad TEXT; v_auth_inh_bad TEXT;
  v_tbl_eff TEXT; v_tbl_dir TEXT; v_tbl_pub TEXT; v_tbl_inh TEXT; v_tbl_miss TEXT := '';
  v_seq_cnt INT := 0; v_seq_eff TEXT; v_seq_dir TEXT; v_seq_pub TEXT; v_seq_inh TEXT;
  v_fn_names TEXT[] := ARRAY['delete_user_profile','protect_profile_fields','protect_reports_followup_fields','protect_audit_logs_insert','audit_report_lifecycle','notify_kepala_sekolah_on_report','touch_students_updated_at','validate_report_student_write','sync_report_snapshot_to_report_students','sync_report_students_for_report','is_admin','is_kepala_sekolah','is_user_active'];
  v_fn_cnt INT := 0; v_fn_eff TEXT; v_fn_dir TEXT; v_fn_pub TEXT; v_fn_inh TEXT; v_fn_miss TEXT := '';
  v_fn_chk TEXT;
  v_402_err TEXT := ''; v_402_status TEXT; v_402_reason TEXT; v_402_priv_fail BOOLEAN := FALSE; v_402_ins_limit BOOLEAN := FALSE;

  v_indikatif TEXT := ''; v_pol RECORD;
  v_pol_cnt INT := 0; v_pol_rep INT := 0; v_pol_rs INT := 0; v_pol_prof INT := 0; v_pol_stu INT := 0;
  v_403_status TEXT; v_403_reason TEXT;

  v_tbl_name TEXT; v_exp_cnt BIGINT; v_rls_on BOOLEAN; v_has_sel BOOLEAN;
  v_cnt BIGINT; v_state TEXT; v_msg TEXT; v_src TEXT; v_con TEXT;
  v_sig TEXT; v_priv BOOLEAN; v_miss TEXT := ''; v_open TEXT := '';
  v_41_status TEXT; v_41_reason TEXT;
BEGIN
  SELECT * INTO STRICT v_ctx FROM public._sibahar_stg_ctx WHERE run_tag = current_setting('sibahar.current_run_tag', false);

  SELECT string_agg(c.relname,', ') INTO v_rls_off FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='public' AND c.relname IN ('profiles','students','reports','report_students') AND NOT c.relrowsecurity;
  PERFORM pg_temp.log_res('4.0','4.0.1_RLS_ENABLED_CORE_TABLES',CURRENT_USER,'public core tables','RLS active',
    'Check pg_class.relrowsecurity',COALESCE('OFF: '||v_rls_off,'ALL_ON'),NULL,NULL,NULL,'Checked',
    CASE WHEN v_rls_off IS NULL THEN 'PASS' ELSE 'FAIL' END,COALESCE('RLS mati: '||v_rls_off,'RLS aktif di 4 tabel inti.'));

  -- 4.0.2 Evaluasi privilege efektif, inherited membership, schema USAGE/CREATE, serta ACL langsung vs PUBLIC vs pewarisan
  SELECT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon'),
         EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated')
  INTO v_anon_exists, v_auth_exists;

  IF NOT (v_anon_exists AND v_auth_exists) THEN
    PERFORM pg_temp.log_res('4.0','4.0.2_EFFECTIVE_PRIVILEGES_SCHEMA_SEQ_ACL',CURRENT_USER,'schema/tables/sequences/functions',
      'Require anon & authenticated roles','Check role existence',
      format('anon=%s authenticated=%s', v_anon_exists, v_auth_exists),NULL,NULL,NULL,'Aborted check','INCONCLUSIVE',
      'Role anon atau authenticated tidak ditemukan di pg_roles.');
  ELSE
    BEGIN
      v_sch_anon_usage  := has_schema_privilege('anon','public','USAGE');
      v_sch_anon_create := has_schema_privilege('anon','public','CREATE');
      v_sch_auth_create := has_schema_privilege('authenticated','public','CREATE');

      SELECT string_agg(format('%s:%s', COALESCE(r.rolname,'PUBLIC'), acl.privilege_type), ', ')
      INTO v_sch_pub_acl
      FROM pg_namespace n
      CROSS JOIN LATERAL aclexplode(COALESCE(n.nspacl, acldefault('n', n.nspowner))) acl
      LEFT JOIN pg_roles r ON r.oid = acl.grantee
      WHERE n.nspname='public' AND ((acl.grantee=0 AND acl.privilege_type='CREATE') OR (r.rolname='anon' AND acl.privilege_type='CREATE'));

      SELECT string_agg(format('%s<-%s(inh=%s)', r.rolname, m.rolname, pg_has_role(m.oid, r.oid, 'USAGE')), ', ')
      INTO v_members
      FROM pg_auth_members am
      JOIN pg_roles r ON r.oid = am.roleid
      JOIN pg_roles m ON m.oid = am.member
      WHERE m.rolname IN ('anon','authenticated');

      SELECT string_agg(r.rolname || CASE WHEN pg_has_role('anon', r.oid, 'USAGE') THEN '(USAGE)' ELSE '(MEMBER)' END, ', ')
      INTO v_anon_inh_bad
      FROM pg_roles r
      WHERE r.rolname <> 'anon' AND (pg_has_role('anon', r.oid, 'MEMBER') OR pg_has_role('anon', r.oid, 'USAGE'));

      SELECT string_agg(r.rolname || CASE WHEN pg_has_role('authenticated', r.oid, 'USAGE') THEN '(USAGE)' ELSE '(MEMBER)' END, ', ')
      INTO v_auth_inh_bad
      FROM pg_roles r
      WHERE r.rolname <> 'authenticated'
        AND r.rolname IN ('postgres','supabase_admin','service_role')
        AND (pg_has_role('authenticated', r.oid, 'MEMBER') OR pg_has_role('authenticated', r.oid, 'USAGE'));

      -- Tabel inti: pisahkan missing, effective, direct ACL, PUBLIC ACL, inherited ACL
      SELECT string_agg(t, ', ') INTO v_tbl_miss
      FROM unnest(ARRAY['public.profiles','public.students','public.reports','public.report_students']) t
      WHERE to_regclass(t) IS NULL;

      SELECT string_agg(t||':'||p, ', ') INTO v_tbl_eff FROM (
        SELECT t, p FROM unnest(ARRAY['public.profiles','public.students','public.reports','public.report_students']) t,
                     unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p
        WHERE to_regclass(t) IS NOT NULL AND has_table_privilege('anon', t, p)
      ) x;

      SELECT
        string_agg(format('%s:%s', c.relname, acl.privilege_type), '; ') FILTER (WHERE r.rolname='anon'),
        string_agg(format('%s:PUBLIC->%s', c.relname, acl.privilege_type), '; ') FILTER (WHERE acl.grantee=0),
        string_agg(format('%s:%s(inh)->%s', c.relname, r.rolname, acl.privilege_type), '; ')
          FILTER (WHERE acl.grantee<>0 AND r.rolname<>'anon' AND pg_has_role('anon', r.oid, 'USAGE'))
      INTO v_tbl_dir, v_tbl_pub, v_tbl_inh
      FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
      CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) acl
      LEFT JOIN pg_roles r ON r.oid = acl.grantee
      WHERE n.nspname='public' AND c.relname IN ('profiles','students','reports','report_students');

      -- Sequences di public (kecuali sequence tabel uji sementara _sibahar_stg_*)
      SELECT COUNT(*) INTO v_seq_cnt FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE n.nspname='public' AND c.relkind='S' AND c.relname NOT LIKE '\_sibahar\_stg\_%';

      SELECT string_agg(s||':'||p, ', ') INTO v_seq_eff FROM (
        SELECT c.relname AS s, p
        FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace,
             unnest(ARRAY['USAGE','SELECT','UPDATE']) p
        WHERE n.nspname='public' AND c.relkind='S' AND c.relname NOT LIKE '\_sibahar\_stg\_%'
          AND has_sequence_privilege('anon', c.oid, p)
      ) x;

      SELECT
        string_agg(format('%s:%s', c.relname, acl.privilege_type), '; ') FILTER (WHERE r.rolname='anon'),
        string_agg(format('%s:PUBLIC->%s', c.relname, acl.privilege_type), '; ') FILTER (WHERE acl.grantee=0),
        string_agg(format('%s:%s(inh)->%s', c.relname, r.rolname, acl.privilege_type), '; ')
          FILTER (WHERE acl.grantee<>0 AND r.rolname<>'anon' AND pg_has_role('anon', r.oid, 'USAGE'))
      INTO v_seq_dir, v_seq_pub, v_seq_inh
      FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
      CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('S', c.relowner))) acl
      LEFT JOIN pg_roles r ON r.oid = acl.grantee
      WHERE n.nspname='public' AND c.relkind='S' AND c.relname NOT LIKE '\_sibahar\_stg\_%';

      -- Functions target (termasuk seluruh overload di public): periksa keberadaan + effective + direct + PUBLIC + inherited
      FOREACH v_fn_chk IN ARRAY v_fn_names LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname=v_fn_chk) THEN
          v_fn_miss := v_fn_miss || v_fn_chk || ' ';
        END IF;
      END LOOP;

      SELECT COUNT(*) INTO v_fn_cnt
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname='public' AND p.proname = ANY(v_fn_names);

      SELECT string_agg(format('%s(%s)', p.proname, pg_get_function_identity_arguments(p.oid)), '; ')
      INTO v_fn_eff
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname='public' AND p.proname = ANY(v_fn_names) AND has_function_privilege('anon', p.oid, 'EXECUTE');

      SELECT
        string_agg(format('%s(%s):%s', p.proname, pg_get_function_identity_arguments(p.oid), acl.privilege_type), '; ') FILTER (WHERE r.rolname='anon'),
        string_agg(format('%s(%s):PUBLIC->%s', p.proname, pg_get_function_identity_arguments(p.oid), acl.privilege_type), '; ') FILTER (WHERE acl.grantee=0),
        string_agg(format('%s(%s):%s(inh)->%s', p.proname, pg_get_function_identity_arguments(p.oid), r.rolname, acl.privilege_type), '; ')
          FILTER (WHERE acl.grantee<>0 AND r.rolname<>'anon' AND pg_has_role('anon', r.oid, 'USAGE'))
      INTO v_fn_dir, v_fn_pub, v_fn_inh
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) acl
      LEFT JOIN pg_roles r ON r.oid = acl.grantee
      WHERE n.nspname='public' AND p.proname = ANY(v_fn_names);
    EXCEPTION WHEN OTHERS THEN
      v_402_err := SQLERRM;
      v_402_ins_limit := TRUE;
    END;

    v_402_priv_fail := (
      COALESCE(v_sch_anon_create, FALSE) OR COALESCE(v_sch_auth_create, FALSE) OR v_sch_pub_acl IS NOT NULL
      OR v_anon_inh_bad IS NOT NULL OR v_auth_inh_bad IS NOT NULL
      OR v_tbl_eff IS NOT NULL OR v_tbl_dir IS NOT NULL OR v_tbl_pub IS NOT NULL OR v_tbl_inh IS NOT NULL
      OR v_seq_eff IS NOT NULL OR v_seq_dir IS NOT NULL OR v_seq_pub IS NOT NULL OR v_seq_inh IS NOT NULL
      OR v_fn_eff  IS NOT NULL OR v_fn_dir  IS NOT NULL OR v_fn_pub  IS NOT NULL OR v_fn_inh  IS NOT NULL
    );

    v_402_ins_limit := (
      v_402_ins_limit
      OR v_sch_anon_usage IS NULL OR v_sch_anon_create IS NULL OR v_sch_auth_create IS NULL
      OR COALESCE(v_tbl_miss,'') <> '' OR COALESCE(v_fn_miss,'') <> '' OR v_fn_cnt = 0
    );

    IF v_402_priv_fail THEN
      v_402_status := 'FAIL';
      v_402_reason := 'Privilege efektif/langsung/pewarisan/PUBLIC atau schema CREATE atau role inheritance berisiko terbuka.';
    ELSIF v_402_ins_limit THEN
      v_402_status := 'LIMITATION';
      v_402_reason := format('Inspeksi privilege tidak lengkap (tbl_miss=[%s] fn_miss=[%s] err=[%s]); tidak boleh dianggap PASS.',
                             COALESCE(NULLIF(btrim(v_tbl_miss),''),'NONE'), COALESCE(NULLIF(btrim(v_fn_miss),''),'NONE'), COALESCE(NULLIF(v_402_err,''),'NONE'));
    ELSE
      v_402_status := 'PASS';
      v_402_reason := format('Least privilege efektif terverifikasi (schema_usage(anon)=%s, create_revoked=true, inherited_escalation=NONE, seq_cnt=%s, fn_cnt=%s, zero direct/PUBLIC/inherited grants).',
                             v_sch_anon_usage, v_seq_cnt, v_fn_cnt);
    END IF;

    PERFORM pg_temp.log_res('4.0','4.0.2_EFFECTIVE_PRIVILEGES_SCHEMA_SEQ_ACL',CURRENT_USER,'schema/tables/sequences/functions',
      'Audit effective privileges, direct vs inherited vs PUBLIC ACL, schema USAGE/CREATE, recursive role membership',
      'Inspect has_schema_privilege, pg_has_role, has_table/sequence/function_privilege, aclexplode',
      format('sch(anon_u=%s,anon_c=%s,auth_c=%s,pub=%s) mem=[%s] esc(anon=[%s],auth=[%s]) tbl(eff=[%s],dir=[%s],pub=[%s],inh=[%s]) seq(%s:eff=[%s],dir=[%s],pub=[%s],inh=[%s]) fn(%s:eff=[%s],dir=[%s],pub=[%s],inh=[%s])',
             v_sch_anon_usage, v_sch_anon_create, v_sch_auth_create, COALESCE(v_sch_pub_acl,'NONE'),
             COALESCE(v_members,'NONE'), COALESCE(v_anon_inh_bad,'NONE'), COALESCE(v_auth_inh_bad,'NONE'),
             COALESCE(v_tbl_eff,'NONE'), COALESCE(v_tbl_dir,'NONE'), COALESCE(v_tbl_pub,'NONE'), COALESCE(v_tbl_inh,'NONE'),
             v_seq_cnt, COALESCE(v_seq_eff,'NONE'), COALESCE(v_seq_dir,'NONE'), COALESCE(v_seq_pub,'NONE'), COALESCE(v_seq_inh,'NONE'),
             v_fn_cnt, COALESCE(v_fn_eff,'NONE'), COALESCE(v_fn_dir,'NONE'), COALESCE(v_fn_pub,'NONE'), COALESCE(v_fn_inh,'NONE')),
      NULL,NULL,NULL,'Checked', v_402_status, v_402_reason);
  END IF;

  -- 4.0.3 Pemeriksaan indikatif policy USING & WITH CHECK (dengan jalur PASS, FAIL, dan INCONCLUSIVE yang jelas)
  FOR v_pol IN
    SELECT tablename, policyname, cmd, permissive, roles,
           COALESCE(qual,'') AS uq, COALESCE(with_check,'') AS wc
    FROM pg_policies
    WHERE schemaname='public' AND tablename IN ('reports','report_students','profiles','students')
  LOOP
    v_pol_cnt := v_pol_cnt + 1;
    IF v_pol.tablename='reports'         THEN v_pol_rep := v_pol_rep + 1;
    ELSIF v_pol.tablename='report_students' THEN v_pol_rs := v_pol_rs + 1;
    ELSIF v_pol.tablename='profiles'     THEN v_pol_prof := v_pol_prof + 1;
    ELSIF v_pol.tablename='students'     THEN v_pol_stu := v_pol_stu + 1;
    END IF;

    IF 'anon' = ANY(v_pol.roles) OR 'public' = ANY(v_pol.roles) THEN
      v_indikatif := v_indikatif || format('[%s.%s diberikan ke anon/public] ', v_pol.tablename, v_pol.policyname);
    END IF;
    IF v_pol.tablename='reports' AND v_pol.cmd IN ('ALL','UPDATE') AND v_pol.uq ~* 'is_kepala_sekolah'
       AND (v_pol.uq !~* 'draft' OR v_pol.wc !~* 'draft') THEN
      v_indikatif := v_indikatif || format('[%s.%s USING/WITH CHECK tanpa draft guard] ', v_pol.tablename, v_pol.policyname);
    END IF;
    IF v_pol.cmd IN ('ALL','INSERT','UPDATE','DELETE') AND v_pol.permissive = 'PERMISSIVE'
       AND (btrim(v_pol.uq) ~* '^true$' OR btrim(v_pol.wc) ~* '^true$') THEN
      v_indikatif := v_indikatif || format('[%s.%s(%s) kondisi permisif true] ', v_pol.tablename, v_pol.policyname, v_pol.cmd);
    END IF;
    IF v_pol.cmd = 'UPDATE' AND NULLIF(btrim(v_pol.wc),'') IS NULL THEN
      v_indikatif := v_indikatif || format('[%s.%s UPDATE tanpa WITH CHECK eksplisit] ', v_pol.tablename, v_pol.policyname);
    END IF;
  END LOOP;

  IF v_indikatif <> '' THEN
    v_403_status := 'FAIL';
    v_403_reason := 'Anomali indikatif USING/WITH CHECK: ' || v_indikatif;
  ELSIF v_pol_rep = 0 OR v_pol_rs = 0 OR v_pol_prof = 0 OR v_pol_stu = 0 THEN
    v_403_status := 'INCONCLUSIVE';
    v_403_reason := format('Cakupan pg_policies tidak lengkap (reports=%s rs=%s profiles=%s students=%s); tidak cukup untuk menyimpulkan.',
                           v_pol_rep, v_pol_rs, v_pol_prof, v_pol_stu);
  ELSE
    v_403_status := 'PASS';
    v_403_reason := format('INDIKATIF PASS: Pemeriksaan heuristik %s policy (reports=%s,rs=%s,profiles=%s,students=%s) tidak menemukan anomali indikatif. Ini bukan bukti semantik RLS penuh; pembuktian perilaku tetap bergantung pada Bagian 4.2 & 4.3A.',
                           v_pol_cnt, v_pol_rep, v_pol_rs, v_pol_prof, v_pol_stu);
  END IF;

  PERFORM pg_temp.log_res('4.0','4.0.3_POLICY_USING_WITH_CHECK_INDICATIVE',CURRENT_USER,'pg_policies (USING & WITH CHECK)',
    'Static heuristic scan only (INDIKATIF)','Inspect pg_policies qual, with_check, cmd & roles',
    CASE WHEN v_indikatif='' THEN format('INDIKATIF_CLEAN(pol=%s:%s/%s/%s/%s)', v_pol_cnt, v_pol_rep, v_pol_rs, v_pol_prof, v_pol_stu)
         ELSE v_indikatif END,
    NULL,NULL,v_pol_cnt,'Logged', v_403_status, v_403_reason);

  -- 4.1 Pengujian isolasi anonim (membedakan RLS 0-baris, penolakan ACL 42501, dan trigger/error lain)
  FOR i IN 1..5 LOOP
    v_tbl_name := CASE i WHEN 1 THEN 'reports' WHEN 2 THEN 'report_students' WHEN 3 THEN 'report_students' WHEN 4 THEN 'profiles' ELSE 'students' END;
    IF i=1 THEN SELECT COUNT(*) INTO v_exp_cnt FROM public.reports WHERE id=ANY(v_ctx.all_report_ids);
    ELSIF i IN (2,3) THEN SELECT COUNT(*) INTO v_exp_cnt FROM public.report_students WHERE id=ANY(v_ctx.all_rs_ids);
    ELSIF i=4 THEN SELECT COUNT(*) INTO v_exp_cnt FROM public.profiles WHERE id=ANY(v_ctx.all_user_ids);
    ELSE SELECT COUNT(*) INTO v_exp_cnt FROM public.students WHERE id=ANY(v_ctx.all_stu_ids);
    END IF;
    SELECT c.relrowsecurity INTO v_rls_on FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname=v_tbl_name;
    v_has_sel := has_table_privilege('anon', 'public.'||v_tbl_name, 'SELECT');

    BEGIN
      PERFORM pg_temp.set_auth_ctx('anon',NULL,'anon');
      IF    i=1 THEN SELECT COUNT(*) INTO v_cnt FROM public.reports WHERE id=ANY(v_ctx.all_report_ids);
      ELSIF i=2 THEN SELECT COUNT(*) INTO v_cnt FROM public.report_students WHERE id=ANY(v_ctx.all_rs_ids);
      ELSIF i=3 THEN
        INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,reporter_id,reporter_name)
        VALUES (gen_random_uuid(),v_ctx.r1_id,'e-anon',0,v_ctx.stu_active_id,'SRMP','Anon','Laki-laki','7A','Sakit','Test',DATE '2026-12-05',v_ctx.owner_id,'Anon');
        RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_413_ALLOWED';
      ELSIF i=4 THEN SELECT COUNT(*) INTO v_cnt FROM public.profiles WHERE id=ANY(v_ctx.all_user_ids);
      ELSIF i=5 THEN SELECT COUNT(*) INTO v_cnt FROM public.students WHERE id=ANY(v_ctx.all_stu_ids);
      END IF;
      PERFORM pg_temp.reset_auth_ctx();

      IF v_cnt > 0 THEN
        v_41_status := 'FAIL';
        v_41_reason := format('CRITICAL: anon membaca %s baris dari public.%s!', v_cnt, v_tbl_name);
      ELSIF v_exp_cnt > 0 AND v_rls_on IS TRUE AND v_has_sel IS TRUE THEN
        v_41_status := 'PASS';
        v_41_reason := format('RLS filtering verified: data fixture ada (%s baris), RLS aktif, anon mendapat 0 baris tanpa kebocoran.', v_exp_cnt);
      ELSE
        v_41_status := 'LIMITATION';
        v_41_reason := format('0 baris bukan bukti isolasi RLS yang memadai (exp=%s, rls=%s, has_sel=%s).', v_exp_cnt, v_rls_on, v_has_sel);
      END IF;

      PERFORM pg_temp.log_res('4.1',
        CASE i WHEN 1 THEN '4.1.1_ANON_SELECT_REPORTS' WHEN 2 THEN '4.1.2_ANON_SELECT_RS' WHEN 4 THEN '4.1.4_ANON_SELECT_PROFILES' ELSE '4.1.5_ANON_SELECT_STUDENTS' END,
        'anon','public.'||v_tbl_name,format('exp_rows=%s rls=%s sel_priv=%s',v_exp_cnt,v_rls_on,v_has_sel),
        'SELECT COUNT(*)',format('rows=%s (rls_on=%s, has_sel=%s)',v_cnt,v_rls_on,v_has_sel),NULL,NULL,v_cnt,'No change',
        v_41_status, v_41_reason);
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT, v_con=CONSTRAINT_NAME;
      PERFORM pg_temp.reset_auth_ctx();
      IF i = 3 THEN
        IF v_state='P0002' AND v_msg='RB_413_ALLOWED' THEN
          v_41_status := 'FAIL'; v_41_reason := 'CRITICAL: anon berhasil INSERT ke report_students!';
        ELSIF v_state='42501' THEN
          v_41_status := 'PASS';
          v_41_reason := CASE WHEN v_msg ~* 'row-level security' THEN 'Ditolak tegas oleh RLS WITH CHECK (42501).'
                              ELSE 'Ditolak tegas pada lapisan ACL table INSERT privilege (42501).' END;
        ELSIF v_state='P0001' AND COALESCE(v_src,'') LIKE '%function validate_report_student_write()%' THEN
          v_41_status := 'LIMITATION';
          v_41_reason := 'Ditolak trigger validate_report_student_write() (P0001) sebelum ACL/RLS memblokir; bukan bukti penolakan ACL/RLS 42501.';
        ELSE
          v_41_status := 'INCONCLUSIVE';
          v_41_reason := format('Error tak terduga saat INSERT anon (state=%s, con=%s): %s', v_state, COALESCE(v_con,'-'), v_msg);
        END IF;
      ELSE
        IF v_state='42501' THEN
          v_41_status := 'PASS';
          v_41_reason := 'Ditolak tegas pada lapisan ACL/RLS (42501): ' || v_msg;
        ELSE
          v_41_status := 'INCONCLUSIVE';
          v_41_reason := format('Error bukan penolakan privilege yang diharapkan (state=%s): %s', v_state, v_msg);
        END IF;
      END IF;

      PERFORM pg_temp.log_res('4.1',
        CASE i WHEN 1 THEN '4.1.1_ANON_SELECT_REPORTS' WHEN 2 THEN '4.1.2_ANON_SELECT_RS' WHEN 3 THEN '4.1.3_ANON_INSERT_RS' WHEN 4 THEN '4.1.4_ANON_SELECT_PROFILES' ELSE '4.1.5_ANON_SELECT_STUDENTS' END,
        'anon','public.'||v_tbl_name,format('exp_rows=%s rls=%s',v_exp_cnt,v_rls_on),
        CASE WHEN i=3 THEN 'INSERT report_students' ELSE 'SELECT COUNT(*)' END,
        v_msg,v_state,v_src,0,CASE WHEN i=3 THEN 'Rolled back' ELSE 'No change' END,
        v_41_status, v_41_reason);
    END;
  END LOOP;

  FOREACH v_sig IN ARRAY ARRAY['public.delete_user_profile(text)','public.delete_user_profile(uuid)'] LOOP
    IF to_regprocedure(v_sig) IS NULL THEN v_miss:=v_miss||v_sig||' ';
    ELSE SELECT has_function_privilege('anon',v_sig,'EXECUTE') INTO v_priv; IF v_priv THEN v_open:=v_open||v_sig||' '; END IF; END IF;
  END LOOP;
  PERFORM pg_temp.log_res('4.1','4.1.6a_ANON_RPC_DELETE_USER_PROFILE','anon','RPC delete_user_profile(text|uuid)','to_regprocedure + EXECUTE',
    'Distinguish RPC function privilege',format('missing=%s open=%s',COALESCE(NULLIF(v_miss,''),'NONE'),COALESCE(NULLIF(v_open,''),'NONE')),NULL,NULL,NULL,'No change',
    CASE WHEN v_open<>'' THEN 'FAIL' WHEN v_miss<>'' THEN 'INCONCLUSIVE' ELSE 'PASS' END,
    CASE WHEN v_open<>'' THEN 'CRITICAL: RPC terbuka ke anon: '||v_open WHEN v_miss<>'' THEN 'Overload tidak lengkap: '||v_miss ELSE 'RPC aman dari anon.' END);

  v_miss:=''; v_open:='';
  FOREACH v_sig IN ARRAY ARRAY['public.protect_profile_fields()','public.notify_kepala_sekolah_on_report()','public.validate_report_student_write()','public.sync_report_snapshot_to_report_students()'] LOOP
    IF to_regprocedure(v_sig) IS NULL THEN v_miss:=v_miss||v_sig||' ';
    ELSE SELECT has_function_privilege('anon',v_sig,'EXECUTE') INTO v_priv; IF v_priv THEN v_open:=v_open||v_sig||' '; END IF; END IF;
  END LOOP;
  PERFORM pg_temp.log_res('4.1','4.1.6b_ANON_TRIGGER_FN_ACL','anon','Trigger functions (ACL only, not RPC)','to_regprocedure + EXECUTE',
    'Distinguish trigger function ACL',format('missing=%s open=%s',COALESCE(NULLIF(v_miss,''),'NONE'),COALESCE(NULLIF(v_open,''),'NONE')),NULL,NULL,NULL,'No change',
    CASE WHEN v_open<>'' OR v_miss<>'' THEN 'LIMITATION' ELSE 'PASS' END,
    format('Audit ACL fungsi trigger selesai (missing=%s, open=%s).',COALESCE(NULLIF(v_miss,''),'NONE'),COALESCE(NULLIF(v_open,''),'NONE')));
END $$;

-- ============================================================================
-- BAGIAN 4.2: POSITIVE CONTROLS & PENGUJIAN RLS / TRIGGER AUTHENTICATED
-- ============================================================================
DO $$
DECLARE
  v_ctx public._sibahar_stg_ctx%ROWTYPE;
  v_bf_ok BOOLEAN; v_420_ok BOOLEAN := FALSE; v_421_ok BOOLEAN := FALSE;
  v_c1 BIGINT; v_c2 BIGINT; v_c3 BIGINT; v_rows BIGINT; v_state TEXT; v_msg TEXT; v_src TEXT; v_con TEXT;
  v_st TEXT; v_rsn TEXT; v_snap_title TEXT; v_snap_status TEXT; v_pre_rs BIGINT; v_post_rs BIGINT;
  v_qneg_ok BOOLEAN := FALSE; v_q11_ok BOOLEAN := FALSE; v_qdet TEXT := '';
  v_inact_prof_ok BIGINT := 0; v_r5_rep_cnt BIGINT := 0; v_r5_rs_cnt BIGINT := 0; v_ks_r5_cnt BIGINT := 0;
  v_oth_own_rep BIGINT := 0; v_oth_own_rs BIGINT := 0; v_has_rs_ins BOOLEAN := FALSE; v_has_rs_del BOOLEAN := FALSE;
  v_ks_ins_mech TEXT := ''; v_ks_upd_mech TEXT := ''; v_ks_det TEXT := '';
  v_ks_ins_state TEXT; v_ks_ins_msg TEXT; v_ks_ins_src TEXT; v_ks_ins_con TEXT;
  v_ks_upd_state TEXT; v_ks_upd_msg TEXT; v_ks_upd_src TEXT; v_ks_upd_con TEXT;
  v_del_state TEXT; v_del_msg TEXT; v_del_src TEXT; v_del_con TEXT; v_has_rs_del_trg BOOLEAN := FALSE;
  v_stu_fk_del TEXT; v_has_legacy_stu_block BOOLEAN := FALSE;
  v_stu_own_ok BOOLEAN := FALSE; v_stu_anon_ok BOOLEAN := FALSE; v_stu_adm_rows BIGINT := 0; v_stu_cas_rs BIGINT := -1;
  v_stu_post_s BIGINT := 0; v_stu_post_rs BIGINT := 0; v_stu_det TEXT := '';
BEGIN
  SELECT * INTO STRICT v_ctx FROM public._sibahar_stg_ctx WHERE run_tag = current_setting('sibahar.current_run_tag', false);
  SELECT EXISTS (SELECT 1 FROM public._sibahar_stg_results WHERE run_tag=v_ctx.run_tag AND test_id='3.1_BACKFILL_AND_ALL_SNAPSHOTS' AND status='PASS') INTO v_bf_ok;

  PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.admin_id,'authenticated');
  SELECT COUNT(*) INTO v_c1 FROM public.students WHERE id=ANY(v_ctx.all_stu_ids);
  PERFORM pg_temp.reset_auth_ctx();

  PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
  SELECT COUNT(*) INTO v_c2 FROM public.reports WHERE id IN (v_ctx.r1_id,v_ctx.r2_id,v_ctx.r3_id,v_ctx.r10_id);
  PERFORM pg_temp.reset_auth_ctx();

  PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.ks_id,'authenticated');
  SELECT COUNT(*) INTO v_c3 FROM public.reports WHERE id IN (v_ctx.r1_id,v_ctx.r3_id,v_ctx.r4_id,v_ctx.r5_id);
  PERFORM pg_temp.reset_auth_ctx();

  v_420_ok := (v_c1=2 AND v_c2=4 AND v_c3=4);
  PERFORM pg_temp.log_res('4.2','4.2.0_AUTHENTICATED_POSITIVE_CONTROLS','admin/owner/ks','students & reports',
    'Verify test actors see their rightful rows','Positive control SELECT',
    format('admin_stu=%s/2 owner_rep=%s/4 ks_nondraft=%s/4',v_c1,v_c2,v_c3),NULL,NULL,v_c1+v_c2+v_c3,'No mutation',
    CASE WHEN v_420_ok THEN 'PASS' ELSE 'FAIL' END,
    CASE WHEN v_420_ok THEN 'Positive control seluruh aktor berhasil.' ELSE 'Akses dasar aktor uji tidak berfungsi; hasil penolakan berisiko bias.' END);

  PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.admin_id,'authenticated');
  SELECT COUNT(*) INTO v_c1 FROM public.report_students WHERE id=ANY(v_ctx.all_rs_ids);
  PERFORM pg_temp.reset_auth_ctx();
  v_421_ok := (v_c1=0);
  PERFORM pg_temp.log_res('4.2','4.2.1_ADMIN_RLS_BOUNDARY_RS','admin',v_ctx.run_tag,'4.2.0='||v_420_ok,
    'SELECT COUNT(*) foreign report_students','rows='||v_c1,NULL,NULL,v_c1,'No mutation',
    CASE WHEN v_420_ok AND v_bf_ok AND v_421_ok THEN 'PASS' ELSE 'FAIL' END,
    CASE WHEN v_421_ok THEN 'Admin terisolasi dari report_students staf lain sesuai schema.sql.' ELSE 'Admin melihat '||v_c1||' baris asing.' END);

  IF NOT (v_bf_ok AND v_420_ok AND v_421_ok) THEN
    PERFORM pg_temp.log_res('4.2','4.2.2_OWNER_SELECT_RS','guru(owner)','all_rs_ids','Prasyarat gagal','SKIP','Blocked',NULL,NULL,0,'No mutation','INCONCLUSIVE','Prasyarat gagal.');
  ELSE
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
    SELECT COUNT(*) INTO v_c1 FROM public.report_students WHERE id=ANY(v_ctx.all_rs_ids);
    SELECT COUNT(*) INTO v_c2 FROM public.report_students WHERE report_id IN (v_ctx.r4_id,v_ctx.r5_id);
    PERFORM pg_temp.reset_auth_ctx();
    PERFORM pg_temp.log_res('4.2','4.2.2_OWNER_SELECT_RS','guru(owner)','5 own vs 2 foreign','Positive control OK',
      'SELECT COUNT(*)','own='||v_c1||' foreign='||v_c2,NULL,NULL,v_c1,'No mutation',
      CASE WHEN v_c1=5 AND v_c2=0 THEN 'PASS' ELSE 'FAIL' END,
      CASE WHEN v_c1=5 AND v_c2=0 THEN 'Owner melihat tepat 5 baris miliknya.' ELSE 'Isolasi owner meleset.' END);
  END IF;

  FOR i IN 1..2 LOOP
    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
      INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,reporter_id,reporter_name)
      VALUES (gen_random_uuid(),v_ctx.r2_id,'e-r2-1',CASE WHEN i=1 THEN -1 ELSE 11 END,v_ctx.stu_active_id,'SRMP','STG','Laki-laki','7A','Sakit','Range',DATE '2026-12-05',v_ctx.owner_id,'Owner');
      RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_423_ALLOWED';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT, v_con=CONSTRAINT_NAME;
      PERFORM pg_temp.reset_auth_ctx();
      IF (v_state='P0001' AND COALESCE(v_src,'') LIKE '%function validate_report_student_write()%' AND v_msg LIKE '%antara 0 dan 10%')
         OR (v_state='23514' AND v_con='chk_report_students_question_index_range') THEN
        IF i=1 THEN v_qneg_ok:=TRUE; ELSE v_q11_ok:=TRUE; END IF;
      END IF;
      v_qdet := v_qdet || format('[q=%s:%s/%s/%s] ',CASE WHEN i=1 THEN -1 ELSE 11 END,v_state,COALESCE(v_con,'-'),v_msg);
    END;
  END LOOP;
  PERFORM pg_temp.log_res('4.2','4.2.3_OUT_OF_RANGE_QIDX','guru(owner)',v_ctx.r2_id,'Valid range 0..10','INSERT q=-1 & q=11',
    v_qdet,NULL,NULL,0,'Rolled back',CASE WHEN v_qneg_ok AND v_q11_ok THEN 'PASS' ELSE 'FAIL' END,
    CASE WHEN v_qneg_ok AND v_q11_ok THEN 'Baik q=-1 maupun q=11 ditolak oleh validate_report_student_write/CHECK range.' ELSE 'Validasi batas question_index gagal atau error tidak sesuai.' END);

  v_st:='FAIL';
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
    INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,reporter_id,reporter_name)
    VALUES (gen_random_uuid(),v_ctx.r1_id,'e-r1-1',0,v_ctx.stu_inactive_id,'SRMA','Inact','Perempuan','10B','Sakit','Inact',DATE '2026-12-05',v_ctx.owner_id,'Owner');
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_424_ALLOWED';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='P0002' AND v_msg='RB_424_ALLOWED' THEN v_st:='FAIL'; v_rsn:='Siswa nonaktif lolos INSERT.';
    ELSIF v_state='P0001' AND COALESCE(v_src,'') LIKE '%function validate_report_student_write()%' AND v_msg LIKE '%Tidak Aktif%' THEN
      v_st:='PASS'; v_rsn:='Ditolak validate_report_student_write(): '||v_msg;
    ELSE v_st:='INCONCLUSIVE'; v_rsn:='Exception tidak cocok guard siswa nonaktif ('||v_state||'): '||v_msg; END IF;
    PERFORM pg_temp.log_res('4.2','4.2.4_INSERT_INACTIVE_STU','guru(owner)',v_ctx.stu_inactive_id::TEXT,'stu_inactive.is_active=false','INSERT report_students',v_msg,v_state,v_src,0,'Rolled back',v_st,v_rsn);
  END;

  v_st:='FAIL'; v_rows:=0;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
    UPDATE public.reports SET title='STG R2 Updated Temp' WHERE id=v_ctx.r2_id;
    GET DIAGNOSTICS v_rows=ROW_COUNT;
    SELECT report_title_snapshot INTO v_snap_title FROM public.report_students WHERE report_id=v_ctx.r2_id LIMIT 1;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_rows=1 AND v_snap_title='STG R2 Updated Temp' THEN v_st:='PASS'; v_rsn:='Owner update draft & snapshot sinkron.';
    ELSE v_st:='FAIL'; v_rsn:=format('rows=%s snap=%s',v_rows,COALESCE(v_snap_title,'NULL')); END IF;
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_425';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_425' THEN v_st:='FAIL'; v_rsn:='Sentinel mismatch: '||v_msg; END IF;
    PERFORM pg_temp.log_res('4.2','4.2.5_OWNER_UPDATE_DRAFT','guru(owner)',v_ctx.r2_id,'draft','UPDATE title',v_rsn,v_state,v_src,v_rows,'Rolled back',v_st,v_rsn);
  END;

  SELECT COUNT(*) INTO v_inact_prof_ok FROM public.profiles WHERE id=v_ctx.inactive_id AND is_active=FALSE;
  SELECT COUNT(*) INTO v_r5_rep_cnt FROM public.reports WHERE id=v_ctx.r5_id AND user_id=v_ctx.inactive_id AND status='menunggu';
  SELECT COUNT(*) INTO v_r5_rs_cnt FROM public.report_students WHERE report_id=v_ctx.r5_id AND reporter_id=v_ctx.inactive_id;
  PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.ks_id,'authenticated');
  SELECT COUNT(*) INTO v_ks_r5_cnt FROM public.report_students WHERE report_id=v_ctx.r5_id;
  PERFORM pg_temp.reset_auth_ctx();

  PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.inactive_id,'authenticated');
  SELECT COUNT(*) INTO v_c1 FROM public.report_students WHERE report_id=v_ctx.r5_id;
  SELECT COUNT(*) INTO v_c2 FROM public.report_students WHERE id=ANY(v_ctx.all_rs_ids);
  PERFORM pg_temp.reset_auth_ctx();

  IF v_c1>0 OR v_c2>0 THEN
    v_st := 'FAIL'; v_rsn := format('CRITICAL: User nonaktif membaca r5=%s / all_rs=%s baris!', v_c1, v_c2);
  ELSIF NOT (v_420_ok AND v_inact_prof_ok=1 AND v_r5_rep_cnt=1 AND v_r5_rs_cnt=1 AND v_ks_r5_cnt=1) THEN
    v_st := 'INCONCLUSIVE';
    v_rsn := format('Positive control ketersediaan fixture r5 gagal (420=%s prof_inact=%s r5_rep=%s r5_rs=%s ks_r5=%s); 0 baris tidak sah dianggap bukti blokir.',
                    v_420_ok, v_inact_prof_ok, v_r5_rep_cnt, v_r5_rs_cnt, v_ks_r5_cnt);
  ELSE
    v_st := 'PASS';
    v_rsn := 'Positive control r5 tersedia & terbaca aktor aktif (KS=1/1); user nonaktif ditolak membaca r5 maupun seluruh report_students.';
  END IF;

  PERFORM pg_temp.log_res('4.2','4.2.6_INACTIVE_SELECT_RS','guru(inactive)',v_ctx.r5_id,
    format('prof_inact=%s r5_rep=%s r5_rs=%s ks_pos=%s',v_inact_prof_ok,v_r5_rep_cnt,v_r5_rs_cnt,v_ks_r5_cnt),
    'Positive control + SELECT COUNT(*)',format('r5_rows=%s all_rs_rows=%s',v_c1,v_c2),NULL,NULL,v_c2,'No mutation',v_st,v_rsn);

  IF NOT (v_bf_ok AND v_420_ok AND v_421_ok) THEN
    PERFORM pg_temp.log_res('4.2','4.2.7_KS_SELECT_NONDRAFT','kepala_sekolah','all_rs_ids','Prasyarat gagal','SKIP','Blocked',NULL,NULL,0,'No mutation','INCONCLUSIVE','Prasyarat gagal.');
  ELSE
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.ks_id,'authenticated');
    SELECT COUNT(*) INTO v_c1 FROM public.report_students WHERE id=ANY(v_ctx.all_rs_ids);
    SELECT COUNT(*) INTO v_c2 FROM public.report_students WHERE report_id IN (v_ctx.r2_id,v_ctx.r10_id);
    PERFORM pg_temp.reset_auth_ctx();
    PERFORM pg_temp.log_res('4.2','4.2.7_KS_SELECT_NONDRAFT','kepala_sekolah','4 non-draft vs 3 draft','4.2.0 OK',
      'SELECT COUNT(*)','visible='||v_c1||' draft_leaked='||v_c2,NULL,NULL,v_c1,'No mutation',
      CASE WHEN v_c1=4 AND v_c2=0 THEN 'PASS' ELSE 'FAIL' END,
      CASE WHEN v_c1=4 AND v_c2=0 THEN 'KS melihat tepat 4 baris non-draft.' ELSE 'Visibilitas KS meleset.' END);
  END IF;

  v_st:='FAIL'; v_rows:=0;
  SELECT COUNT(*) INTO v_c1 FROM public.reports WHERE id=v_ctx.r2_id AND status='draft';
  IF v_c1<>1 OR NOT v_420_ok THEN
    PERFORM pg_temp.log_res('4.2','4.2.8_KS_UPDATE_DRAFT_FORBIDDEN','kepala_sekolah',v_ctx.r2_id,'Precheck failed','Precheck','failed',NULL,NULL,0,'No mutation','INCONCLUSIVE','r2/positive control gagal.');
  ELSE
    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.ks_id,'authenticated');
      UPDATE public.reports SET status='diproses' WHERE id=v_ctx.r2_id;
      GET DIAGNOSTICS v_rows=ROW_COUNT;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_rows=0 THEN v_st:='PASS'; v_rsn:='KS ditolak mengubah laporan draft.';
      ELSE v_st:='FAIL'; v_rsn:='CRITICAL (Temuan #1): KS mengubah status laporan draft!'; END IF;
      RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_428';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_428' THEN v_st:='FAIL'; v_rsn:='Error: '||v_msg; END IF;
      PERFORM pg_temp.log_res('4.2','4.2.8_KS_UPDATE_DRAFT_FORBIDDEN','kepala_sekolah',v_ctx.r2_id,'r2 draft','UPDATE status',v_rsn,v_state,v_src,v_rows,'Rolled back',v_st,v_rsn);
    END;
  END IF;

  v_st:='FAIL'; v_rows:=0;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.ks_id,'authenticated');
    UPDATE public.reports SET status='diproses' WHERE id=v_ctx.r3_id;
    GET DIAGNOSTICS v_rows=ROW_COUNT;
    SELECT report_title_snapshot, report_status_snapshot INTO v_snap_title, v_snap_status FROM public.report_students WHERE report_id=v_ctx.r3_id LIMIT 1;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_rows=1 AND v_snap_status='diproses' AND v_snap_title='STG R3 Menunggu' THEN v_st:='PASS'; v_rsn:='KS update status r3 & status_snapshot sinkron.';
    ELSE v_st:='FAIL'; v_rsn:=format('rows=%s st=%s ttl=%s',v_rows,COALESCE(v_snap_status,'NULL'),COALESCE(v_snap_title,'NULL')); END IF;
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_429A';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_429A' THEN v_st:='FAIL'; v_rsn:='Error: '||v_msg; END IF;
    PERFORM pg_temp.log_res('4.2','4.2.9a_KS_UPDATE_NONDRAFT_STATUS','kepala_sekolah',v_ctx.r3_id,'r3 menunggu','UPDATE status',v_rsn,v_state,v_src,v_rows,'Rolled back',v_st,v_rsn);
  END;

  v_st:='FAIL'; v_rows:=0;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
    UPDATE public.reports SET title='STG R3 Title By Owner' WHERE id=v_ctx.r3_id;
    GET DIAGNOSTICS v_rows=ROW_COUNT;
    SELECT report_title_snapshot INTO v_snap_title FROM public.report_students WHERE report_id=v_ctx.r3_id LIMIT 1;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_rows=1 AND v_snap_title='STG R3 Title By Owner' THEN v_st:='PASS'; v_rsn:='Owner update title & snapshot sinkron.';
    ELSE v_st:='FAIL'; v_rsn:=format('rows=%s ttl=%s',v_rows,COALESCE(v_snap_title,'NULL')); END IF;
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_429B';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_429B' THEN v_st:='FAIL'; v_rsn:='Error: '||v_msg; END IF;
    PERFORM pg_temp.log_res('4.2','4.2.9b_OWNER_UPDATE_TITLE_SYNC','guru(owner)',v_ctx.r3_id,'r3 owned','UPDATE title',v_rsn,v_state,v_src,v_rows,'Rolled back',v_st,v_rsn);
  END;

  v_st:='FAIL'; v_rows:=0;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.ks_id,'authenticated');
    SELECT COUNT(*) INTO v_c1 FROM public.reports WHERE id=v_ctx.r3_id;
    IF v_c1<>1 THEN v_st:='INCONCLUSIVE'; v_rsn:='r3 tidak visible bagi KS.';
    ELSE
      DELETE FROM public.reports WHERE id=v_ctx.r3_id;
      GET DIAGNOSTICS v_rows=ROW_COUNT;
      IF v_rows=0 THEN v_st:='PASS'; v_rsn:='KS ditolak menghapus r3 non-selesai.';
      ELSE v_st:='FAIL'; v_rsn:='CRITICAL: KS menghapus r3 non-selesai!'; END IF;
    END IF;
    PERFORM pg_temp.reset_auth_ctx();
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_4210';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_4210' THEN v_st:='FAIL'; v_rsn:='Error: '||v_msg; END IF;
    PERFORM pg_temp.log_res('4.2','4.2.10_KS_DELETE_NON_SELESAI','kepala_sekolah',v_ctx.r3_id,'r3 visible & menunggu','DELETE r3',v_rsn,v_state,v_src,v_rows,'Rolled back',v_st,v_rsn);
  END;

  PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.other_user_id,'authenticated');
  SELECT COUNT(*) INTO v_oth_own_rep FROM public.reports WHERE id=v_ctx.r4_id;
  SELECT COUNT(*) INTO v_oth_own_rs  FROM public.report_students WHERE report_id=v_ctx.r4_id;
  SELECT COUNT(*) INTO v_c1 FROM public.report_students WHERE report_id=v_ctx.r1_id;
  SELECT COUNT(*) INTO v_c2 FROM public.report_students WHERE id=ANY(v_ctx.all_rs_ids) AND report_id<>v_ctx.r4_id;
  PERFORM pg_temp.reset_auth_ctx();

  IF v_c1>0 OR v_c2>0 THEN
    v_st := 'FAIL'; v_rsn := format('CRITICAL: Kebocoran lintas user (r1=%s, semua_asing=%s).', v_c1, v_c2);
  ELSIF NOT (v_oth_own_rep=1 AND v_oth_own_rs=1) THEN
    v_st := 'INCONCLUSIVE';
    v_rsn := format('Positive control other_user membaca miliknya sendiri (r4) gagal (rep=%s/1, rs=%s/1); isolasi 0 baris tidak boleh dianggap PASS.', v_oth_own_rep, v_oth_own_rs);
  ELSE
    v_st := 'PASS';
    v_rsn := 'Positive control r4 milik other_user terbaca (rep=1/1, rs=1/1) & seluruh 6 baris asing terisolasi (0 baris).';
  END IF;

  PERFORM pg_temp.log_res('4.2','4.2.11a_OTHER_SELECT_FOREIGN','wali_asuh(other)',v_ctx.r1_id,
    format('pos_own_rep=%s pos_own_rs=%s',v_oth_own_rep,v_oth_own_rs),'Positive control own r4 + SELECT foreign',
    format('own=%s/%s foreign_r1=%s foreign_all=%s',v_oth_own_rep,v_oth_own_rs,v_c1,v_c2),NULL,NULL,v_c2,'No mutation',v_st,v_rsn);

  v_st:='FAIL'; v_has_rs_ins := has_table_privilege('authenticated','public.report_students','INSERT');
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.other_user_id,'authenticated');
    INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,reporter_id,reporter_name)
    VALUES (gen_random_uuid(),v_ctx.r1_id,'e-r1-1',0,v_ctx.stu_active_id,'SRMP','STG','Laki-laki','7A','Sakit','Intrusion',DATE '2026-12-05',v_ctx.other_user_id,'Other');
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_4211B_ALLOWED';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT, v_con=CONSTRAINT_NAME;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='P0002' AND v_msg='RB_4211B_ALLOWED' THEN
      v_st := 'FAIL'; v_rsn := 'CRITICAL: other_user berhasil INSERT ke r1!';
    ELSIF v_state='42501' AND v_msg ~* 'row-level security' THEN
      v_st := 'PASS'; v_rsn := 'Ditolak tegas oleh RLS WITH CHECK (42501): ' || v_msg;
    ELSIF v_state='42501' THEN
      v_st := 'INCONCLUSIVE'; v_rsn := format('Ditolak ACL (42501 permission denied, has_ins=%s) bukan RLS WITH CHECK: %s', v_has_rs_ins, v_msg);
    ELSIF v_state='P0001' AND COALESCE(v_src,'') LIKE '%function validate_report_student_write()%' THEN
      v_st := 'LIMITATION';
      v_rsn := 'Ditolak oleh BEFORE INSERT trigger validate_report_student_write() (P0001) sebelum RLS WITH CHECK dievaluasi; P0001 BUKAN bukti RLS menolak operasi: ' || v_msg;
    ELSIF v_state LIKE '23%' THEN
      v_st := 'INCONCLUSIVE'; v_rsn := format('Ditolak constraint (%s, con=%s) bukan RLS/ownership: %s', v_state, COALESCE(v_con,'-'), v_msg);
    ELSE
      v_st := 'INCONCLUSIVE'; v_rsn := format('Exception tidak terklasifikasi (%s, con=%s): %s', v_state, COALESCE(v_con,'-'), v_msg);
    END IF;
    PERFORM pg_temp.log_res('4.2','4.2.11b_OTHER_INSERT_FOREIGN','wali_asuh(other)',v_ctx.r1_id,
      format('r1 owned by owner; has_ins=%s',v_has_rs_ins),'INSERT foreign report_students',
      format('state=%s con=%s msg=%s',v_state,COALESCE(v_con,'-'),v_msg),v_state,v_src,0,'Rolled back',v_st,v_rsn);
  END;

  SELECT COUNT(*) INTO v_pre_rs FROM public.report_students WHERE id=ANY(v_ctx.all_rs_ids);
  v_has_rs_del := has_table_privilege('authenticated','public.report_students','DELETE');
  SELECT EXISTS (
    SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='report_students' AND NOT t.tgisinternal AND (t.tgtype & 8)=8
  ) INTO v_has_rs_del_trg;
  v_st:='FAIL'; v_rows:=0; v_del_state:=NULL; v_del_msg:=NULL; v_del_src:=NULL; v_del_con:=NULL;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
    SELECT COUNT(*) INTO v_c1 FROM public.report_students WHERE report_id=v_ctx.r1_id;
    IF v_c1<>1 THEN
      v_st:='INCONCLUSIVE'; v_rsn:='Baris anak r1 tidak visible bagi owner.';
    ELSE
      BEGIN
        DELETE FROM public.report_students WHERE report_id=v_ctx.r1_id;
        GET DIAGNOSTICS v_rows=ROW_COUNT;
      EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_del_state=RETURNED_SQLSTATE, v_del_msg=MESSAGE_TEXT, v_del_src=PG_EXCEPTION_CONTEXT, v_del_con=CONSTRAINT_NAME;
      END;
      IF v_rows > 0 THEN
        v_st:='FAIL'; v_rsn:=format('CRITICAL: Owner berhasil DELETE langsung %s baris report_students!', v_rows);
      ELSIF v_del_state='42501' AND COALESCE(v_del_msg,'') ~* 'permission denied' AND NOT v_has_rs_del THEN
        v_st:='PASS'; v_rsn:='Ditolak tegas oleh ACL (REVOKE DELETE -> 42501 permission denied).';
      ELSIF v_del_state='42501' AND COALESCE(v_del_msg,'') ~* 'row-level security' THEN
        v_st:='PASS'; v_rsn:='Ditolak tegas oleh RLS DELETE policy (42501).';
      ELSIF v_del_state IS NULL AND v_rows=0 AND v_has_rs_del THEN
        v_st:='PASS'; v_rsn:='Ditolak oleh RLS default-deny DELETE (0 baris terhapus walau ACL DELETE ada).';
      ELSIF v_del_state='P0001' AND v_has_rs_del_trg THEN
        v_st:='LIMITATION'; v_rsn:='Ditolak trigger DELETE (P0001) bukan ACL/RLS: '||COALESCE(v_del_msg,'');
      ELSE
        v_st:='INCONCLUSIVE'; v_rsn:=format('Penolakan DELETE tidak cocok ACL/RLS yang diharapkan (state=%s con=%s rows=%s msg=%s).',
                                            COALESCE(v_del_state,'NONE'), COALESCE(v_del_con,'-'), v_rows, COALESCE(v_del_msg,'NONE'));
      END IF;
    END IF;
    PERFORM pg_temp.reset_auth_ctx();
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_4212';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_4212' THEN
      v_st:='FAIL'; v_rsn:=format('Sentinel mismatch RB_4212 (%s): %s', v_state, v_msg);
    END IF;
    SELECT COUNT(*) INTO v_post_rs FROM public.report_students WHERE id=ANY(v_ctx.all_rs_ids);
    PERFORM pg_temp.log_res('4.2','4.2.12_OWNER_DIRECT_DELETE_RS','guru(owner)',v_ctx.r1_id,
      format('pre=%s del_priv=%s',v_pre_rs,v_has_rs_del),'DELETE report_students',
      format('del_state=%s rows=%s msg=%s',COALESCE(v_del_state,'NONE'),v_rows,COALESCE(v_del_msg,v_rsn)),
      COALESCE(v_del_state,v_state),COALESCE(v_del_src,v_src),v_rows,'post='||v_post_rs,
      CASE WHEN v_post_rs=v_pre_rs THEN v_st ELSE 'FAIL' END, v_rsn);
  END;

  IF NOT (v_bf_ok AND v_420_ok AND v_421_ok) THEN
    PERFORM pg_temp.log_res('4.2','4.2.13_R10_MULTI_ENTRY_QENTRY',CURRENT_USER,v_ctx.r10_id,'Prasyarat gagal','SKIP','Blocked',NULL,NULL,0,'No mutation','INCONCLUSIVE','Prasyarat gagal.');
  ELSE
    SELECT COUNT(*) FILTER (WHERE entry_id='e-r10-1' AND question_index=0 AND question_entry_id IS NULL),
           COUNT(*) FILTER (WHERE entry_id='e-r10-2' AND question_index=2 AND question_entry_id='e-r10-2::q2')
    INTO v_c1, v_c2 FROM public.report_students WHERE report_id=v_ctx.r10_id;
    PERFORM pg_temp.log_res('4.2','4.2.13_R10_MULTI_ENTRY_QENTRY',CURRENT_USER,v_ctx.r10_id,'q0 NULL & q2 ::q2','Verify pairs individually',
      format('q0=%s q2=%s',v_c1,v_c2),NULL,NULL,v_c1+v_c2,'No mutation',
      CASE WHEN v_c1=1 AND v_c2=1 THEN 'PASS' ELSE 'FAIL' END,CASE WHEN v_c1=1 AND v_c2=1 THEN 'Kedua pasangan r10 valid.' ELSE 'Pasangan r10 invalid.' END);
  END IF;

  v_ks_ins_state:=NULL; v_ks_ins_msg:=NULL; v_ks_ins_src:=NULL; v_ks_ins_con:=NULL;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.ks_id,'authenticated');
    INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,reporter_id,reporter_name)
    VALUES (gen_random_uuid(),v_ctx.r1_id,'e-r1-1',0,v_ctx.stu_active_id,'SRMP','KS','Laki-laki','7A','Sakit','KS',DATE '2026-12-05',v_ctx.ks_id,'KS');
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_4214A_ALLOWED';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_ks_ins_state=RETURNED_SQLSTATE, v_ks_ins_msg=MESSAGE_TEXT, v_ks_ins_src=PG_EXCEPTION_CONTEXT, v_ks_ins_con=CONSTRAINT_NAME;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_ks_ins_state='P0002' AND v_ks_ins_msg='RB_4214A_ALLOWED' THEN v_ks_ins_mech:='ALLOWED';
    ELSIF v_ks_ins_state='42501' AND COALESCE(v_ks_ins_msg,'') ~* 'row-level security' THEN v_ks_ins_mech:='RLS_WITH_CHECK';
    ELSIF v_ks_ins_state='42501' THEN v_ks_ins_mech:='ACL_42501';
    ELSIF v_ks_ins_state='P0001' AND COALESCE(v_ks_ins_src,'') LIKE '%function validate_report_student_write()%' THEN v_ks_ins_mech:='TRIGGER_P0001';
    ELSIF v_ks_ins_state LIKE '23%' THEN v_ks_ins_mech:='CONSTRAINT_'||v_ks_ins_state;
    ELSE v_ks_ins_mech:='UNEXPECTED_'||COALESCE(v_ks_ins_state,'NULL');
    END IF;
    v_ks_det := format('[INS(%s):%s/%s/%s] ', v_ks_ins_mech, COALESCE(v_ks_ins_state,'NONE'), COALESCE(v_ks_ins_con,'-'), COALESCE(v_ks_ins_msg,''));
  END;

  v_rows:=0; v_c1:=0; v_ks_upd_state:=NULL; v_ks_upd_msg:=NULL; v_ks_upd_src:=NULL; v_ks_upd_con:=NULL;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.ks_id,'authenticated');
    SELECT COUNT(*) INTO v_c1 FROM public.report_students WHERE report_id=v_ctx.r1_id;
    IF v_c1=1 THEN
      BEGIN
        UPDATE public.report_students SET incident_description='Tamper KS' WHERE report_id=v_ctx.r1_id;
        GET DIAGNOSTICS v_rows=ROW_COUNT;
      EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_ks_upd_state=RETURNED_SQLSTATE, v_ks_upd_msg=MESSAGE_TEXT, v_ks_upd_src=PG_EXCEPTION_CONTEXT, v_ks_upd_con=CONSTRAINT_NAME;
      END;
      IF v_rows > 0 THEN v_ks_upd_mech:='ALLOWED';
      ELSIF v_ks_upd_state IS NULL AND v_rows=0 THEN v_ks_upd_mech:='RLS_USING_0_ROWS';
      ELSIF v_ks_upd_state='42501' AND COALESCE(v_ks_upd_msg,'') ~* 'row-level security' THEN v_ks_upd_mech:='RLS_42501';
      ELSIF v_ks_upd_state='42501' THEN v_ks_upd_mech:='ACL_42501';
      ELSIF v_ks_upd_state='P0001' AND COALESCE(v_ks_upd_src,'') LIKE '%function validate_report_student_write()%' THEN v_ks_upd_mech:='TRIGGER_P0001';
      ELSIF v_ks_upd_state LIKE '23%' THEN v_ks_upd_mech:='CONSTRAINT_'||v_ks_upd_state;
      ELSE v_ks_upd_mech:='UNEXPECTED_'||COALESCE(v_ks_upd_state,'NULL');
      END IF;
      v_ks_det := v_ks_det || format('[UPD(%s):rows=%s/state=%s/con=%s]', v_ks_upd_mech, v_rows, COALESCE(v_ks_upd_state,'NONE'), COALESCE(v_ks_upd_con,'-'));
    ELSE
      v_ks_upd_mech := 'PRECHECK_INVISIBLE';
      v_ks_det := v_ks_det || '[UPD_PRECHECK_INVISIBLE]';
    END IF;
    PERFORM pg_temp.reset_auth_ctx();
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_4214B';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_4214B' THEN
      v_ks_upd_mech := 'SENTINEL_ERR';
      v_ks_det := v_ks_det || '[SENTINEL_ERR:' || v_msg || ']';
    END IF;
  END;

  IF v_ks_ins_mech='ALLOWED' OR v_ks_upd_mech='ALLOWED' OR v_ks_ins_mech LIKE 'UNEXPECTED_%' OR v_ks_upd_mech LIKE 'UNEXPECTED_%' OR v_ks_upd_mech='SENTINEL_ERR' THEN
    v_st := 'FAIL';
    v_rsn := 'KS tulis langsung berhasil atau error tak terduga: ' || v_ks_det;
  ELSIF v_c1 <> 1 THEN
    v_st := 'INCONCLUSIVE';
    v_rsn := 'Precheck KS membaca anak r1 gagal ('||v_c1||'), hasil UPDATE tidak konklusif: ' || v_ks_det;
  ELSIF v_ks_ins_mech='RLS_WITH_CHECK' AND v_ks_upd_mech IN ('RLS_USING_0_ROWS','RLS_42501') THEN
    v_st := 'PASS';
    v_rsn := 'KS ditolak INSERT (RLS WITH CHECK 42501) maupun UPDATE (RLS USING) secara eksplisit: ' || v_ks_det;
  ELSIF v_ks_ins_mech IN ('TRIGGER_P0001','ACL_42501') OR v_ks_ins_mech LIKE 'CONSTRAINT_%'
        OR v_ks_upd_mech IN ('TRIGGER_P0001','ACL_42501') OR v_ks_upd_mech LIKE 'CONSTRAINT_%' THEN
    v_st := 'LIMITATION';
    v_rsn := 'Operasi KS diblokir, namun minimal satu jalur diblokir trigger P0001/ACL/constraint sebelum RLS dievaluasi sehingga tidak dihitung sebagai bukti RLS: ' || v_ks_det;
  ELSE
    v_st := 'INCONCLUSIVE';
    v_rsn := 'Klasifikasi penolakan KS belum konklusif: ' || v_ks_det;
  END IF;

  PERFORM pg_temp.log_res('4.2','4.2.14_KS_DIRECT_RS_WRITE_DENIED','kepala_sekolah',v_ctx.r1_id,'r1 visible KS','INSERT & UPDATE report_students',
    v_ks_det,COALESCE(v_ks_upd_state,v_ks_ins_state),COALESCE(v_ks_upd_src,v_ks_ins_src),v_rows,'Rolled back',v_st,v_rsn);

  v_st:='FAIL'; v_rows:=0; v_del_state:=NULL; v_del_msg:=NULL; v_del_src:=NULL; v_del_con:=NULL;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
    SELECT COUNT(*) INTO v_c1 FROM public.reports WHERE id=v_ctx.r3_id AND status='menunggu';
    IF v_c1<>1 THEN
      v_st:='INCONCLUSIVE'; v_rsn:='r3 (status=menunggu) tidak visible bagi owner.';
    ELSE
      BEGIN
        DELETE FROM public.reports WHERE id=v_ctx.r3_id;
        GET DIAGNOSTICS v_rows=ROW_COUNT;
      EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_del_state=RETURNED_SQLSTATE, v_del_msg=MESSAGE_TEXT, v_del_src=PG_EXCEPTION_CONTEXT, v_del_con=CONSTRAINT_NAME;
      END;
      IF v_rows > 0 THEN
        v_st:='FAIL'; v_rsn:='CRITICAL: Owner DELETE r3 non-selesai!';
      ELSIF v_del_state IN ('23503','23001') THEN
        v_st:='FAIL'; v_rsn:=format('CRITICAL: RLS DELETE meloloskan r3 non-selesai hingga FK menolak (%s/%s): %s', v_del_state, COALESCE(v_del_con,'-'), v_del_msg);
      ELSIF v_del_state IS NULL AND v_rows=0 THEN
        v_st:='PASS'; v_rsn:='Owner ditolak DELETE r3 status=menunggu oleh RLS DELETE USING (0 baris).';
      ELSIF v_del_state='42501' AND COALESCE(v_del_msg,'') ~* 'row-level security' THEN
        v_st:='PASS'; v_rsn:='Owner ditolak DELETE r3 non-selesai oleh RLS (42501).';
      ELSIF v_del_state='42501' THEN
        v_st:='LIMITATION'; v_rsn:='Ditolak ACL (42501 permission denied) bukan kebijakan status non-selesai: '||COALESCE(v_del_msg,'');
      ELSIF v_del_state='P0001' THEN
        v_st:='LIMITATION'; v_rsn:='Ditolak trigger (P0001) bukan kebijakan RLS DELETE: '||COALESCE(v_del_msg,'');
      ELSE
        v_st:='INCONCLUSIVE'; v_rsn:=format('Error tak terduga saat DELETE r3 (%s/%s): %s', COALESCE(v_del_state,'NONE'), COALESCE(v_del_con,'-'), COALESCE(v_del_msg,'NONE'));
      END IF;
    END IF;
    PERFORM pg_temp.reset_auth_ctx();
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_4215';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_4215' THEN
      v_st:='FAIL'; v_rsn:=format('Sentinel mismatch RB_4215 (%s): %s', v_state, v_msg);
    END IF;
    PERFORM pg_temp.log_res('4.2','4.2.15_OWNER_DELETE_NON_SELESAI','guru(owner)',v_ctx.r3_id,'r3 visible & menunggu','DELETE r3',
      COALESCE(v_del_msg,v_rsn),COALESCE(v_del_state,v_state),COALESCE(v_del_src,v_src),v_rows,'Rolled back',v_st,v_rsn);
  END;

  -- 4.2.16 Verifikasi Kebijakan Opsi B: FK student_id ON DELETE CASCADE, non-Admin/anon ditolak, Admin aktif dapat DELETE permanen siswa & cascade report_students
  SELECT COALESCE((
    SELECT CASE con.confdeltype WHEN 'c' THEN 'CASCADE' WHEN 'r' THEN 'RESTRICT' WHEN 'a' THEN 'NO ACTION' WHEN 'n' THEN 'SET NULL' ELSE con.confdeltype::TEXT END
    FROM pg_constraint con JOIN pg_class c ON c.oid=con.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname='report_students' AND con.conname='report_students_student_id_fkey' AND con.contype='f' LIMIT 1
  ), 'NONE') INTO v_stu_fk_del;

  SELECT (
    to_regprocedure('public.prevent_student_delete()') IS NOT NULL
    OR EXISTS (
      SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE n.nspname='public' AND c.relname='students' AND t.tgname='trg_prevent_student_delete'
    )
  ) INTO v_has_legacy_stu_block;

  -- a) Non-admin (owner) ditolak DELETE students
  v_rows := 0; v_del_state := NULL; v_del_msg := NULL;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
    DELETE FROM public.students WHERE id=v_ctx.stu_active_id;
    GET DIAGNOSTICS v_rows=ROW_COUNT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_rows = 0 THEN v_stu_own_ok := TRUE; END IF;
    v_stu_det := v_stu_det || format('[own_del:rows=%s] ', v_rows);
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_4216_OWN';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='42501' THEN v_stu_own_ok := TRUE; v_stu_det := v_stu_det || '[own_del:42501] ';
    ELSIF v_state IS DISTINCT FROM 'P0002' THEN v_stu_det := v_stu_det || format('[own_del_err:%s/%s] ', v_state, v_msg); END IF;
  END;

  -- b) anon ditolak DELETE students
  v_rows := 0;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('anon',NULL,'anon');
    DELETE FROM public.students WHERE id=v_ctx.stu_active_id;
    GET DIAGNOSTICS v_rows=ROW_COUNT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_rows = 0 THEN v_stu_anon_ok := TRUE; END IF;
    v_stu_det := v_stu_det || format('[anon_del:rows=%s] ', v_rows);
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_4216_ANON';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='42501' THEN v_stu_anon_ok := TRUE; v_stu_det := v_stu_det || '[anon_del:42501] ';
    ELSIF v_state IS DISTINCT FROM 'P0002' THEN v_stu_det := v_stu_det || format('[anon_del_err:%s/%s] ', v_state, v_msg); END IF;
  END;

  -- c) Admin aktif dapat DELETE siswa & riwayat di report_students ikut terhapus via ON DELETE CASCADE (lalu di-rollback)
  v_stu_adm_rows := 0; v_stu_cas_rs := -1; v_del_state := NULL; v_del_msg := NULL; v_del_src := NULL;
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.admin_id,'authenticated');
    DELETE FROM public.students WHERE id=v_ctx.stu_inactive_id;
    GET DIAGNOSTICS v_stu_adm_rows=ROW_COUNT;
    PERFORM pg_temp.reset_auth_ctx();
    SELECT COUNT(*) INTO v_stu_cas_rs FROM public.report_students WHERE student_id=v_ctx.stu_inactive_id;
    v_stu_det := v_stu_det || format('[adm_del:rows=%s,rem_rs=%s]', v_stu_adm_rows, v_stu_cas_rs);
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_4216_ADM';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT, v_src=PG_EXCEPTION_CONTEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_4216_ADM' THEN
      v_del_state := v_state; v_del_msg := v_msg; v_del_src := v_src;
      v_stu_det := v_stu_det || format('[adm_err:%s/%s]', v_state, v_msg);
    END IF;
  END;

  SELECT COUNT(*) INTO v_stu_post_s FROM public.students WHERE id=v_ctx.stu_inactive_id;
  SELECT COUNT(*) INTO v_stu_post_rs FROM public.report_students WHERE student_id=v_ctx.stu_inactive_id;

  IF v_stu_fk_del='CASCADE' AND NOT v_ctx.has_rep_fk AND NOT v_has_legacy_stu_block
     AND v_stu_own_ok AND v_stu_anon_ok
     AND v_stu_adm_rows=1 AND v_stu_cas_rs=0 AND v_del_state IS NULL
     AND v_stu_post_s=1 AND v_stu_post_rs=1 THEN
    v_st := 'PASS';
    v_rsn := 'Kebijakan Opsi B terverifikasi: FK student_id=CASCADE, tanpa FK report_id, non-admin/anon ditolak, Admin aktif DELETE siswa + cascade report_students berhasil (rolled back).';
  ELSE
    v_st := 'FAIL';
    v_rsn := format('Verifikasi Opsi B gagal (fk=%s, rep_fk=%s, legacy_trg=%s, own_ok=%s, anon_ok=%s, adm_rows=%s, rem_rs=%s, post=%s/%s): %s',
                    v_stu_fk_del, v_ctx.has_rep_fk, v_has_legacy_stu_block, v_stu_own_ok, v_stu_anon_ok, v_stu_adm_rows, v_stu_cas_rs, v_stu_post_s, v_stu_post_rs, v_stu_det);
  END IF;

  PERFORM pg_temp.log_res('4.2','4.2.16_OPTION_B_STUDENT_DELETE_CASCADE','admin/owner/anon',v_ctx.stu_inactive_id::TEXT,
    format('fk_stu=%s rep_fk=%s legacy_blk=%s',v_stu_fk_del,v_ctx.has_rep_fk,v_has_legacy_stu_block),
    'DELETE students (owner, anon, admin + RB_4216)',v_stu_det,v_del_state,v_del_src,v_stu_adm_rows,
    format('POST_RB: stu=%s rs=%s',v_stu_post_s,v_stu_post_rs),v_st,v_rsn);
END $$;

-- ============================================================================
-- BAGIAN 4.3A: AUDIT DELETE r1 STATUS='selesai' (FK, TRIGGER GUARD & ROLLBACK)
-- ============================================================================
DO $$
DECLARE
  v_ctx public._sibahar_stg_ctx%ROWTYPE;
  v_r1_cnt INT; v_r1_owner UUID; v_r1_status TEXT; v_before_rs BIGINT; v_r1_rs_id UUID;
  v_exp_dig_with TEXT; v_exp_dig_no TEXT;
  v_del_rows BIGINT := 0; v_del_state TEXT; v_del_msg TEXT; v_del_src TEXT; v_del_con TEXT;
  v_trg_guard BOOLEAN := FALSE; v_after_r1 BIGINT; v_surv_cnt BIGINT; v_null_rep BIGINT; v_dist_rep BIGINT;
  v_join_parent BIGINT; v_join_status TEXT; v_ks_child BIGINT; v_ks_def_parent BIGINT;
  v_after_dig_with TEXT; v_after_dig_no TEXT;
  v_st TEXT := 'FAIL'; v_rsn TEXT := 'Belum dievaluasi';
  v_post_r1 BIGINT; v_post_rs BIGINT; v_post_dig TEXT; v_rb_state TEXT; v_rb_msg TEXT;
BEGIN
  SELECT * INTO STRICT v_ctx FROM public._sibahar_stg_ctx WHERE run_tag = current_setting('sibahar.current_run_tag', false);

  SELECT COUNT(*) INTO v_r1_cnt FROM public.reports WHERE id=v_ctx.r1_id;
  IF v_r1_cnt<>1 THEN
    PERFORM pg_temp.log_res('4.3A','4.3A_DELETE_SELESAI_IMPACT','guru(owner)',v_ctx.r1_id,'r1_cnt='||v_r1_cnt,'Precheck','missing',NULL,NULL,0,'No mutation','INCONCLUSIVE','r1 tidak tepat satu.'); RETURN;
  END IF;
  SELECT user_id, status INTO STRICT v_r1_owner, v_r1_status FROM public.reports WHERE id=v_ctx.r1_id;
  SELECT COUNT(*) INTO v_before_rs FROM public.report_students WHERE report_id=v_ctx.r1_id;
  IF v_r1_owner<>v_ctx.owner_id OR v_r1_status<>'selesai' OR v_before_rs<>1 THEN
    PERFORM pg_temp.log_res('4.3A','4.3A_DELETE_SELESAI_IMPACT','guru(owner)',v_ctx.r1_id,'mismatch','Precheck','mismatch',NULL,NULL,0,'No mutation','INCONCLUSIVE','Prasyarat r1 tidak terpenuhi.'); RETURN;
  END IF;

  SELECT id,
    md5(row(id,report_id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at,updated_at)::TEXT),
    md5(row(id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at)::TEXT)
  INTO STRICT v_r1_rs_id, v_exp_dig_with, v_exp_dig_no FROM public.report_students WHERE report_id=v_ctx.r1_id;

  BEGIN
    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
      DELETE FROM public.reports WHERE id=v_ctx.r1_id;
      GET DIAGNOSTICS v_del_rows=ROW_COUNT;
      PERFORM pg_temp.reset_auth_ctx();
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_del_state=RETURNED_SQLSTATE, v_del_msg=MESSAGE_TEXT, v_del_src=PG_EXCEPTION_CONTEXT, v_del_con=CONSTRAINT_NAME;
      PERFORM pg_temp.reset_auth_ctx();
    END;

    SELECT COUNT(*) INTO v_after_r1 FROM public.reports WHERE id=v_ctx.r1_id;
    SELECT COUNT(*), COUNT(*) FILTER (WHERE report_id IS NULL), COUNT(DISTINCT report_id),
      md5(row(id,report_id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at,updated_at)::TEXT),
      md5(row(id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at)::TEXT)
    INTO v_surv_cnt, v_null_rep, v_dist_rep, v_after_dig_with, v_after_dig_no FROM public.report_students WHERE id=v_r1_rs_id;

    SELECT COUNT(*) INTO v_join_parent FROM public.report_students rs JOIN public.reports r ON r.id=rs.report_id WHERE rs.id=v_r1_rs_id;
    IF v_join_parent=1 THEN SELECT r.status INTO STRICT v_join_status FROM public.report_students rs JOIN public.reports r ON r.id=rs.report_id WHERE rs.id=v_r1_rs_id;
    ELSE v_join_status:=NULL; END IF;

    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.ks_id,'authenticated');
    SELECT COUNT(*) INTO v_ks_child FROM public.report_students WHERE id=v_r1_rs_id;
    SELECT COUNT(*) INTO v_ks_def_parent FROM public.report_students rs JOIN public.reports r ON r.id=rs.report_id WHERE rs.id=v_r1_rs_id;
    PERFORM pg_temp.reset_auth_ctx();

    IF v_del_state IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_proc p ON p.oid=t.tgfoid
        WHERE n.nspname='public' AND c.relname='reports' AND NOT t.tgisinternal AND (t.tgtype & 8)=8 AND COALESCE(v_del_src,'') LIKE '%function '||p.proname||'()%'
      ) INTO v_trg_guard;

      IF (v_del_state IN ('23001','23503') AND v_del_con='report_students_report_id_fkey' AND v_ctx.has_rep_fk AND v_ctx.rep_fk_confdel IN ('RESTRICT','NO ACTION'))
         OR (v_del_state='P0001' AND v_trg_guard) THEN
        IF v_after_r1=1 AND v_surv_cnt=1 AND v_after_dig_with=v_exp_dig_with THEN
          v_st:='PASS'; v_rsn:=format('Penolakan terverifikasi (%s, con=%s, trg=%s): %s',v_del_state,COALESCE(v_del_con,'-'),v_trg_guard,v_del_msg);
        ELSE v_st:='FAIL'; v_rsn:='Guard error tetapi state berubah.'; END IF;
      ELSE
        v_st:='INCONCLUSIVE'; v_rsn:=format('Error DELETE tak terverifikasi (state=%s con=%s trg=%s msg=%s).',v_del_state,COALESCE(v_del_con,'-'),v_trg_guard,v_del_msg);
      END IF;
    ELSIF v_del_rows=1 AND v_after_r1=0 THEN
      IF v_surv_cnt=0 THEN v_st:='FAIL'; v_rsn:='CRITICAL (CASCADE): Hapus reports ikut menghapus '||v_r1_rs_id;
      ELSIF v_null_rep=1 AND v_after_dig_no=v_exp_dig_no THEN
        IF v_ctx.has_rep_fk AND v_ctx.rep_fk_confdel='SET NULL' THEN
          v_st:=CASE WHEN v_ks_child=1 THEN 'LIMITATION' ELSE 'FAIL' END;
          v_rsn:=CASE WHEN v_ks_child=1 THEN 'SET NULL menyelamatkan anak, report_id menjadi NULL.' ELSE 'SET NULL memutus visibilitas KS.' END;
        ELSE v_st:='INCONCLUSIVE'; v_rsn:='report_id NULL tetapi FK bukan SET NULL.'; END IF;
      ELSIF v_dist_rep=1 AND v_join_parent=1 AND v_after_dig_no=v_exp_dig_no THEN
        IF v_ctx.has_rep_fk AND v_ctx.rep_fk_confdel='SET DEFAULT' AND v_ctx.rep_fk_default IS NOT NULL THEN
          IF v_join_status='draft' AND v_ks_def_parent=0 THEN v_st:='FAIL'; v_rsn:='SET DEFAULT ke parent draft.';
          ELSIF v_ks_child=1 THEN v_st:='PASS'; v_rsn:='SET DEFAULT valid & KS terjaga.';
          ELSE v_st:='FAIL'; v_rsn:='SET DEFAULT memutus visibilitas KS.'; END IF;
        ELSE v_st:='INCONCLUSIVE'; v_rsn:='Parent baru terdeteksi tetapi metadata bukan SET DEFAULT.'; END IF;
      ELSIF NOT v_ctx.has_rep_fk AND v_join_parent=0 AND v_after_dig_with=v_exp_dig_with THEN
        IF v_ks_child=1 THEN v_st:='PASS'; v_rsn:='Tanpa FK: r1 terhapus, baris '||v_r1_rs_id||' utuh 22 kolom & terbaca KS.';
        ELSE v_st:='FAIL'; v_rsn:='Tanpa FK: KS kehilangan akses baca anak.'; END IF;
      ELSE v_st:='INCONCLUSIVE'; v_rsn:='Status pasca-DELETE belum konklusif.'; END IF;
    ELSE v_st:='INCONCLUSIVE'; v_rsn:='Perilaku DELETE tidak konklusif.'; END IF;

    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_43A';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_rb_state=RETURNED_SQLSTATE, v_rb_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_rb_state IS DISTINCT FROM 'P0002' OR v_rb_msg IS DISTINCT FROM 'RB_43A' THEN
      v_st:='FAIL'; v_rsn:=format('SENTINEL MISMATCH: %s/%s | %s',v_rb_state,v_rb_msg,v_rsn);
    END IF;
  END;

  SELECT COUNT(*) INTO v_post_r1 FROM public.reports WHERE id=v_ctx.r1_id;
  SELECT COUNT(*),
    md5(row(id,report_id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at,updated_at)::TEXT)
  INTO v_post_rs, v_post_dig FROM public.report_students WHERE id=v_r1_rs_id;
  IF v_post_r1<>1 OR v_post_rs<>1 OR v_post_dig IS DISTINCT FROM v_exp_dig_with THEN
    v_st:='FAIL'; v_rsn:=format('POST_ROLLBACK_VERIFY_FAILED: r1=%s rs=%s dig=%s',v_post_r1,v_post_rs,(v_post_dig=v_exp_dig_with));
  END IF;

  PERFORM pg_temp.log_res('4.3A','4.3A_DELETE_SELESAI_IMPACT','guru(owner)',v_ctx.r1_id||'/'||v_r1_rs_id::TEXT,
    format('fk=%s(%s)',v_ctx.has_rep_fk,COALESCE(v_ctx.rep_fk_confdel,'NONE')),'DELETE r1 + RB_43A',
    format('rows=%s err=%s surv=%s ks=%s',v_del_rows,COALESCE(v_del_state,'NONE'),v_surv_cnt,v_ks_child),v_del_state,v_del_src,v_del_rows,
    format('POST_RB: r1=%s rs=%s dig_ok=%s',v_post_r1,v_post_rs,(v_post_dig=v_exp_dig_with)),v_st,v_rsn);
END $$;

-- ============================================================================
-- BAGIAN 4.3B: AUDIT UPDATE r10, FORMULA NOMOR LAPORAN, SNAPSHOT & ROLLBACK
-- ============================================================================
DO $$
DECLARE
  v_ctx public._sibahar_stg_ctx%ROWTYPE;
  v_r10_cnt INT; v_r10_owner UUID; v_r10_status TEXT;
  v_init_created TIMESTAMPTZ; v_init_rep_dig TEXT; v_post_rep_dig TEXT; v_post_r10_cnt INT;
  v_cnt_all BIGINT; v_cnt_p1 BIGINT; v_cnt_p2 BIGINT; v_rs1_id UUID; v_rs2_id UUID; v_init_dig TEXT;
  v_upd_rows BIGINT := 0; v_exp_rep_num TEXT; v_shift2 TEXT := 'Shift 2 (15.00 WIB - 23.00 WIB)';
  v_in_cnt BIGINT; v_in_sync BIGINT; v_in_rel BIGINT;
  v_st TEXT := 'FAIL'; v_rsn TEXT := 'Belum dievaluasi'; v_rb_state TEXT; v_rb_msg TEXT; v_rb_src TEXT;
  v_post_cnt BIGINT; v_post_dig TEXT;
BEGIN
  SELECT * INTO STRICT v_ctx FROM public._sibahar_stg_ctx WHERE run_tag = current_setting('sibahar.current_run_tag', false);

  SELECT COUNT(*) INTO v_r10_cnt FROM public.reports WHERE id=v_ctx.r10_id;
  IF v_r10_cnt<>1 THEN
    PERFORM pg_temp.log_res('4.3B','4.3B_UPDATE_SYNC_AND_ROLLBACK','guru(owner)',v_ctx.r10_id,'r10_cnt='||v_r10_cnt,'Precheck','missing',NULL,NULL,0,'No mutation','INCONCLUSIVE','r10 tidak tepat satu.'); RETURN;
  END IF;
  SELECT r.user_id, r.status, r.created_at,
         md5(to_jsonb(r)::TEXT) || ':' || md5(r::TEXT)
  INTO STRICT v_r10_owner, v_r10_status, v_init_created, v_init_rep_dig
  FROM public.reports r WHERE r.id=v_ctx.r10_id;

  SELECT COUNT(*) INTO v_cnt_all FROM public.report_students WHERE report_id=v_ctx.r10_id;
  SELECT COUNT(*) INTO v_cnt_p1 FROM public.report_students WHERE report_id=v_ctx.r10_id AND student_id=v_ctx.stu_active_id AND entry_id='e-r10-1' AND question_index=0 AND question_entry_id IS NULL;
  SELECT COUNT(*) INTO v_cnt_p2 FROM public.report_students WHERE report_id=v_ctx.r10_id AND student_id=v_ctx.stu_active_id AND entry_id='e-r10-2' AND question_index=2 AND question_entry_id='e-r10-2::q2';
  IF v_r10_owner<>v_ctx.owner_id OR v_r10_status<>'draft' OR v_cnt_all<>2 OR v_cnt_p1<>1 OR v_cnt_p2<>1 THEN
    PERFORM pg_temp.log_res('4.3B','4.3B_UPDATE_SYNC_AND_ROLLBACK','guru(owner)',v_ctx.r10_id,'precheck mismatch','Precheck','mismatch',NULL,NULL,0,'No mutation','INCONCLUSIVE','Prasyarat 2 pasangan r10 gagal.'); RETURN;
  END IF;

  SELECT id INTO STRICT v_rs1_id FROM public.report_students WHERE report_id=v_ctx.r10_id AND entry_id='e-r10-1' AND question_index=0;
  SELECT id INTO STRICT v_rs2_id FROM public.report_students WHERE report_id=v_ctx.r10_id AND entry_id='e-r10-2' AND question_index=2;
  SELECT md5(string_agg(row(id,report_id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at,updated_at)::TEXT,'|' ORDER BY id))
  INTO v_init_dig FROM public.report_students WHERE id IN (v_rs1_id,v_rs2_id);

  v_exp_rep_num := CASE WHEN v_ctx.r10_id ~ '^[0-9]{8}/' OR v_ctx.r10_id ILIKE '%DRAFT-%' THEN v_ctx.r10_id
    ELSE to_char(COALESCE(timezone('Asia/Jakarta',v_init_created),(DATE '2026-12-06')::timestamp),'DDMMYYYY')||'/'||upper(left(replace(regexp_replace(v_ctx.r10_id,'^draft-','','i'),'-',''),8)) END;

  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated',v_ctx.owner_id,'authenticated');
    UPDATE public.reports SET title='STG R10 Modified', shift=v_shift2, incident_date=DATE '2026-12-06', reporter_name='STG Owner Synced',
      entries=jsonb_build_array(jsonb_build_object('id','e-r10-1','jenjang','SRMP','mode','other'),jsonb_build_object('id','e-r10-2','jenjang','SRMP','mode','checklist','checklistAnswers',jsonb_build_array(jsonb_build_object('questionIndex',2,'answer','ya'))))
    WHERE id=v_ctx.r10_id;
    GET DIAGNOSTICS v_upd_rows=ROW_COUNT;
    PERFORM pg_temp.reset_auth_ctx();

    SELECT COUNT(*),
      COUNT(*) FILTER (WHERE report_number_snapshot=v_exp_rep_num AND report_title_snapshot='STG R10 Modified' AND report_status_snapshot='draft' AND incident_date=DATE '2026-12-06' AND shift=v_shift2 AND reporter_name='STG Owner Synced'),
      COUNT(*) FILTER (WHERE (id=v_rs1_id AND student_id=v_ctx.stu_active_id AND entry_id='e-r10-1' AND question_index=0 AND question_entry_id IS NULL) OR (id=v_rs2_id AND student_id=v_ctx.stu_active_id AND entry_id='e-r10-2' AND question_index=2 AND question_entry_id='e-r10-2::q2'))
    INTO v_in_cnt, v_in_sync, v_in_rel FROM public.report_students WHERE id IN (v_rs1_id,v_rs2_id);

    IF v_upd_rows=1 AND v_in_cnt=2 AND v_in_sync=2 AND v_in_rel=2 THEN v_st:='PASS'; v_rsn:='ROW_COUNT=1; 6 kolom snapshot + nomor laporan & relasi 2 pasangan tersinkron penuh.';
    ELSE v_st:='FAIL'; v_rsn:=format('Sinkronisasi gagal: upd=%s cnt=%s sync=%s rel=%s',v_upd_rows,v_in_cnt,v_in_sync,v_in_rel); END IF;
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_43B';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_rb_state=RETURNED_SQLSTATE, v_rb_msg=MESSAGE_TEXT, v_rb_src=PG_EXCEPTION_CONTEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_rb_state IS DISTINCT FROM 'P0002' OR v_rb_msg IS DISTINCT FROM 'RB_43B' THEN v_st:='FAIL'; v_rsn:=format('SENTINEL MISMATCH: %s/%s | %s',v_rb_state,v_rb_msg,v_rsn); END IF;
  END;

  SELECT COUNT(*), MAX(md5(to_jsonb(r)::TEXT) || ':' || md5(r::TEXT))
  INTO v_post_r10_cnt, v_post_rep_dig
  FROM public.reports r WHERE r.id=v_ctx.r10_id;

  SELECT COUNT(*), md5(string_agg(row(id,report_id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at,updated_at)::TEXT,'|' ORDER BY id))
  INTO v_post_cnt, v_post_dig FROM public.report_students WHERE id IN (v_rs1_id,v_rs2_id);

  IF v_post_r10_cnt<>1 OR v_post_rep_dig IS DISTINCT FROM v_init_rep_dig OR v_post_cnt<>2 OR v_post_dig IS DISTINCT FROM v_init_dig THEN
    v_st:='FAIL'; v_rsn:=format('POST_ROLLBACK_VERIFY_FAILED pada 4.3B (rep_cnt=%s, rep_dig_ok=%s, rs_cnt=%s, rs_dig_ok=%s).',
                                v_post_r10_cnt, (v_post_rep_dig=v_init_rep_dig), v_post_cnt, (v_post_dig=v_init_dig));
  END IF;

  PERFORM pg_temp.log_res('4.3B','4.3B_UPDATE_SYNC_AND_ROLLBACK','guru(owner)',v_ctx.r10_id,format('rs1=%s rs2=%s',v_rs1_id,v_rs2_id),
    'UPDATE r10 + RB_43B',format('upd=%s sync=%s rel=%s',v_upd_rows,v_in_sync,v_in_rel),v_rb_state,v_rb_src,v_upd_rows,
    format('POST_RB: rep_cnt=%s rep_dig_ok=%s rs_cnt=%s rs_dig_ok=%s',v_post_r10_cnt,(v_post_rep_dig=v_init_rep_dig),v_post_cnt,(v_post_dig=v_init_dig)),v_st,v_rsn);
END $$;

-- ============================================================================
-- BAGIAN 4.4: PENGUJIAN PROTEKSI TRIGGER, AUDIT, LAST-ADMIN & RPC SINKRONISASI
-- ============================================================================
DO $$
DECLARE
  v_ctx public._sibahar_stg_ctx%ROWTYPE;
  v_st TEXT; v_rsn TEXT; v_state TEXT; v_msg TEXT; v_src TEXT;
  v_det TEXT;
  v_ks_title_ok BOOLEAN := FALSE; v_ks_draft_ok BOOLEAN := FALSE;
  v_own_immut_ok BOOLEAN := FALSE; v_ks_followup_ok BOOLEAN := FALSE;
  v_rows BIGINT := 0;
  v_r3_title_post TEXT; v_r3_status_post TEXT;
  v_r2_created_post TIMESTAMPTZ; v_r2_created_init TIMESTAMPTZ;
  v_r3_init_dig TEXT; v_r3_post_dig TEXT;
  v_r2_init_dig TEXT; v_r2_post_dig TEXT;

  -- 4.4.2 variables
  v_aud_adm_ok BOOLEAN := FALSE; v_aud_own_ok BOOLEAN := FALSE;
  v_not_adm_ok BOOLEAN := FALSE; v_not_own_ok BOOLEAN := FALSE;
  v_tmp_rep_id TEXT;
  v_cnt_create BIGINT := 0; v_cnt_non_note BIGINT := 0; v_cnt_noop_before BIGINT := 0; v_cnt_noop_after BIGINT := 0;
  v_cnt_upd_stat BIGINT := 0; v_cnt_add_note BIGINT := 0; v_upd_stat_has_note BOOLEAN := TRUE;
  v_cnt_uid_set BIGINT := 0; v_cnt_uid_null_before BIGINT := 0; v_cnt_uid_null_after BIGINT := 0;
  v_cnt_del BIGINT := 0; v_post_aud_cnt BIGINT := 0;
  v_rep_cast TEXT; v_rep_typtype CHAR; v_rep_us TEXT; v_rep_un TEXT;

  -- 4.4.3 variables
  v_stu_tmp_id UUID := gen_random_uuid();
  v_s_name TEXT; v_s_kelas TEXT; v_s_cby UUID; v_s_uby UUID; v_s_cat TIMESTAMPTZ; v_s_uat TIMESTAMPTZ;
  v_s_cby2 UUID; v_s_uby2 UUID; v_s_cat2 TIMESTAMPTZ; v_s_uat2 TIMESTAMPTZ;
  v_stu_tmp_post BIGINT := 0;

  -- 4.4.4 variables
  v_prof_cast TEXT; v_prof_typtype CHAR; v_prof_us TEXT; v_prof_un TEXT;
  v_own_role_after TEXT; v_own_act_after BOOLEAN; v_own_email_after TEXT; v_own_name_after TEXT;
  v_esc_ok BOOLEAN := FALSE;
  v_rpc_self JSONB; v_rpc_nonadm JSONB;
  v_other_adm_ids UUID[];
  v_last_deact_ok BOOLEAN := FALSE; v_last_demote_ok BOOLEAN := FALSE; v_last_del_ok BOOLEAN := FALSE;
  v_act_adm_before BIGINT := 0; v_act_adm_after BIGINT := 0;
  v_own_name_post TEXT; v_adm_act_post BOOLEAN;

  -- 4.4.5 variables
  v_r10_rs1_id UUID; v_r10_rs2_id UUID;
  v_r10_init_dig TEXT; v_r10_post_dig TEXT;
  v_rpc_res1 JSONB; v_rpc_res2 JSONB;
  v_r10_cnt_mid BIGINT := 0; v_r10_promo_id UUID; v_r10_promo_qidx INT; v_r10_promo_qeid TEXT;
  v_leg_rep_id TEXT; v_leg_rs_id UUID; v_rpc_res_leg JSONB;
  v_leg_qidx INT; v_leg_qeid TEXT; v_leg_inact_ins_ok BOOLEAN := FALSE;
  v_r10_post_cnt BIGINT := 0; v_leg_post_cnt BIGINT := 0;

  -- 4.4.6 variables
  v_anon_exec_priv BOOLEAN := TRUE;
  v_deny_anon_ok BOOLEAN := FALSE; v_deny_oth_ok BOOLEAN := FALSE;
  v_deny_ks_ok BOOLEAN := FALSE; v_deny_adm_ok BOOLEAN := FALSE;
  v_deny_inact_ok BOOLEAN := FALSE; v_deny_dup_ok BOOLEAN := FALSE;
  v_deny_jenj_ok BOOLEAN := FALSE; v_deny_qno_ok BOOLEAN := FALSE;
  v_r2_rs_init_cnt BIGINT := 0; v_r2_rs_post_cnt BIGINT := 0;
BEGIN
  SELECT * INTO STRICT v_ctx FROM public._sibahar_stg_ctx WHERE run_tag = current_setting('sibahar.current_run_tag', false);

  SELECT t.typtype, ic.udt_schema, ic.udt_name INTO STRICT v_rep_typtype, v_rep_us, v_rep_un
  FROM information_schema.columns ic JOIN pg_namespace n ON n.nspname=ic.udt_schema JOIN pg_type t ON t.typnamespace=n.oid AND t.typname=ic.udt_name
  WHERE ic.table_schema='public' AND ic.table_name='reports' AND ic.column_name='user_role';
  v_rep_cast := CASE WHEN v_rep_typtype='e' THEN format('%I.%I', v_rep_us, v_rep_un) ELSE 'text' END;

  SELECT t.typtype, ic.udt_schema, ic.udt_name INTO STRICT v_prof_typtype, v_prof_us, v_prof_un
  FROM information_schema.columns ic JOIN pg_namespace n ON n.nspname=ic.udt_schema JOIN pg_type t ON t.typnamespace=n.oid AND t.typname=ic.udt_name
  WHERE ic.table_schema='public' AND ic.table_name='profiles' AND ic.column_name='role';
  v_prof_cast := CASE WHEN v_prof_typtype='e' THEN format('%I.%I', v_prof_us, v_prof_un) ELSE 'text' END;

  -- --------------------------------------------------------------------------
  -- 4.4.1 protect_reports_followup_fields()
  -- --------------------------------------------------------------------------
  v_st := 'FAIL'; v_det := '';
  SELECT created_at, md5(to_jsonb(r)::TEXT) INTO STRICT v_r2_created_init, v_r2_init_dig FROM public.reports r WHERE id=v_ctx.r2_id;
  SELECT md5(to_jsonb(r)::TEXT) INTO STRICT v_r3_init_dig FROM public.reports r WHERE id=v_ctx.r3_id;

  BEGIN
    -- a) KS ditolak mengubah title laporan non-draft
    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.ks_id, 'authenticated');
      UPDATE public.reports SET title='KS Tamper Title' WHERE id=v_ctx.r3_id;
      PERFORM pg_temp.reset_auth_ctx();
      v_det := v_det || '[ks_title:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state='42501' THEN v_ks_title_ok := TRUE; END IF;
      v_det := v_det || format('[ks_title:%s] ', v_state);
    END;

    -- b) KS ditolak mengubah status ke draft
    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.ks_id, 'authenticated');
      UPDATE public.reports SET status='draft' WHERE id=v_ctx.r3_id;
      PERFORM pg_temp.reset_auth_ctx();
      v_det := v_det || '[ks_draft:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state='42501' THEN v_ks_draft_ok := TRUE; END IF;
      v_det := v_det || format('[ks_draft:%s] ', v_state);
    END;

    -- c) Owner ditolak mengubah created_at
    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
      UPDATE public.reports SET created_at=now() - interval '10 days' WHERE id=v_ctx.r2_id;
      PERFORM pg_temp.reset_auth_ctx();
      v_det := v_det || '[own_created:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state='42501' THEN v_own_immut_ok := TRUE; END IF;
      v_det := v_det || format('[own_created:%s] ', v_state);
    END;

    -- d) KS diizinkan memperbarui kolom tindak lanjut (status, assigned_to, logs) pada r3 non-draft
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.ks_id, 'authenticated');
    UPDATE public.reports
    SET status='diproses', assigned_to='Wali Asrama', logs=jsonb_build_array(jsonb_build_object('action','Perubahan Status','note','Diproses KS'))
    WHERE id=v_ctx.r3_id;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    PERFORM pg_temp.reset_auth_ctx();
    SELECT title, status INTO v_r3_title_post, v_r3_status_post FROM public.reports WHERE id=v_ctx.r3_id;
    IF v_rows=1 AND v_r3_status_post='diproses' AND v_r3_title_post='STG R3 Menunggu' THEN
      v_ks_followup_ok := TRUE;
    END IF;
    v_det := v_det || format('[ks_followup:rows=%s,st=%s]', v_rows, COALESCE(v_r3_status_post,'NULL'));

    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_441';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_441' THEN
      v_det := v_det || format('[SENTINEL_ERR:%s/%s]', v_state, v_msg);
    END IF;
  END;

  SELECT created_at, md5(to_jsonb(r)::TEXT) INTO STRICT v_r2_created_post, v_r2_post_dig FROM public.reports r WHERE id=v_ctx.r2_id;
  SELECT md5(to_jsonb(r)::TEXT) INTO STRICT v_r3_post_dig FROM public.reports r WHERE id=v_ctx.r3_id;

  IF v_ks_title_ok AND v_ks_draft_ok AND v_own_immut_ok AND v_ks_followup_ok
     AND v_r2_created_post=v_r2_created_init AND v_r2_post_dig=v_r2_init_dig AND v_r3_post_dig=v_r3_init_dig THEN
    v_st := 'PASS';
    v_rsn := 'protect_reports_followup_fields() memblokir modifikasi kolom laporan/draft oleh KS & kolom identitas oleh owner, mengizinkan tindak lanjut KS, dan rollback bersih.';
  ELSE
    v_st := 'FAIL';
    v_rsn := format('Gagal 4.4.1 (title=%s draft=%s immut=%s followup=%s post_rb=%s/%s): %s',
                    v_ks_title_ok, v_ks_draft_ok, v_own_immut_ok, v_ks_followup_ok,
                    (v_r2_post_dig=v_r2_init_dig), (v_r3_post_dig=v_r3_init_dig), v_det);
  END IF;
  PERFORM pg_temp.log_res('4.4','4.4.1_PROTECT_REPORTS_FOLLOWUP_FIELDS','kepala_sekolah/guru',v_ctx.r3_id||'/'||v_ctx.r2_id,
    'Trigger protect_reports_followup_fields() active','KS tamper/followup & owner created_at + RB_441',v_det,NULL,NULL,v_rows,
    format('POST_RB: r2_ok=%s r3_ok=%s', (v_r2_post_dig=v_r2_init_dig), (v_r3_post_dig=v_r3_init_dig)), v_st, v_rsn);

  -- --------------------------------------------------------------------------
  -- 4.4.2 audit_logs + notifications INSERT denial & audit_report_lifecycle()
  -- --------------------------------------------------------------------------
  v_st := 'FAIL'; v_det := '';
  v_tmp_rep_id := '20261212/STG-442-' || substr(v_ctx.run_tag, 12);

  BEGIN
    -- a) Direct INSERT ke audit_logs oleh admin & owner ditolak
    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.admin_id, 'authenticated');
      INSERT INTO public.audit_logs (user_id, user_role, action, entity_type, entity_id)
      VALUES (v_ctx.admin_id, 'admin', 'FAKE_AUDIT', 'reports', v_ctx.r1_id);
      PERFORM pg_temp.reset_auth_ctx();
      v_det := v_det || '[aud_adm:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state='42501' THEN v_aud_adm_ok := TRUE; END IF;
      v_det := v_det || format('[aud_adm:%s] ', v_state);
    END;

    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
      INSERT INTO public.audit_logs (user_id, user_role, action, entity_type, entity_id)
      VALUES (v_ctx.owner_id, 'guru', 'FAKE_AUDIT', 'reports', v_ctx.r1_id);
      PERFORM pg_temp.reset_auth_ctx();
      v_det := v_det || '[aud_own:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state='42501' THEN v_aud_own_ok := TRUE; END IF;
      v_det := v_det || format('[aud_own:%s] ', v_state);
    END;

    -- b) Direct INSERT ke notifications oleh admin & owner ditolak
    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.admin_id, 'authenticated');
      INSERT INTO public.notifications (recipient_id, title, message)
      VALUES (v_ctx.ks_id, 'Fake', 'Fake');
      PERFORM pg_temp.reset_auth_ctx();
      v_det := v_det || '[not_adm:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state='42501' THEN v_not_adm_ok := TRUE; END IF;
      v_det := v_det || format('[not_adm:%s] ', v_state);
    END;

    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
      INSERT INTO public.notifications (recipient_id, title, message)
      VALUES (v_ctx.ks_id, 'Fake', 'Fake');
      PERFORM pg_temp.reset_auth_ctx();
      v_det := v_det || '[not_own:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state='42501' THEN v_not_own_ok := TRUE; END IF;
      v_det := v_det || format('[not_own:%s] ', v_state);
    END;

    -- c) Lifecycle trigger: CREATE_REPORT -> non-note log -> noop -> STATUS + Catatan Tindak Lanjut -> user_id change vs NULL -> DELETE_REPORT
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
    EXECUTE format(
      'INSERT INTO public.reports (id,user_id,user_role,title,category,priority,description,incident_date,status,reporter_name,jenjang,entries)
       VALUES ($1,$2,$3::%s,''STG 442 Audit'',''pembelajaran'',''sedang'',''Desc 442'',DATE ''2026-12-12'',''menunggu'',''Owner 442'',''SRMP'',$4)',
      v_rep_cast)
    USING v_tmp_rep_id, v_ctx.owner_id, 'guru', jsonb_build_array(jsonb_build_object('id','e-442','jenjang','SRMP','mode','other'));
    PERFORM pg_temp.reset_auth_ctx();

    SELECT COUNT(*) INTO v_cnt_create FROM public.audit_logs WHERE entity_id=v_tmp_rep_id AND action='CREATE_REPORT';

    -- Append log dengan action BUKAN 'Catatan Tindak Lanjut' -> tidak boleh memicu ADD_REPORT_NOTE
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.ks_id, 'authenticated');
    UPDATE public.reports
    SET logs = jsonb_build_array(jsonb_build_object('action','Pemeriksaan Awal','note','Bukan catatan tindak lanjut'))
    WHERE id=v_tmp_rep_id;
    PERFORM pg_temp.reset_auth_ctx();
    SELECT COUNT(*) INTO v_cnt_non_note FROM public.audit_logs WHERE entity_id=v_tmp_rep_id AND action='ADD_REPORT_NOTE';

    -- No-op UPDATE -> tidak boleh menambah baris audit_logs
    SELECT COUNT(*) INTO v_cnt_noop_before FROM public.audit_logs WHERE entity_id=v_tmp_rep_id;
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
    UPDATE public.reports SET title='STG 442 Audit' WHERE id=v_tmp_rep_id;
    PERFORM pg_temp.reset_auth_ctx();
    SELECT COUNT(*) INTO v_cnt_noop_after FROM public.audit_logs WHERE entity_id=v_tmp_rep_id;

    -- KS ubah status & tambah 'Catatan Tindak Lanjut'
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.ks_id, 'authenticated');
    UPDATE public.reports
    SET status='selesai',
        logs=logs || jsonb_build_array(jsonb_build_object('action','Catatan Tindak Lanjut','note','Sudah ditangani'))
    WHERE id=v_tmp_rep_id;
    PERFORM pg_temp.reset_auth_ctx();

    SELECT COUNT(*) INTO v_cnt_upd_stat FROM public.audit_logs WHERE entity_id=v_tmp_rep_id AND action='UPDATE_STATUS';
    SELECT COUNT(*) INTO v_cnt_add_note FROM public.audit_logs WHERE entity_id=v_tmp_rep_id AND action='ADD_REPORT_NOTE';
    SELECT COALESCE(bool_or(details ? 'note'), FALSE) INTO v_upd_stat_has_note
    FROM public.audit_logs WHERE entity_id=v_tmp_rep_id AND action='UPDATE_STATUS';

    -- Backend service_role ubah user_id ke non-NULL (harus tercatat) lalu ke NULL (ON DELETE SET NULL, tidak tercatat)
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
    UPDATE public.reports SET user_id = v_ctx.other_user_id WHERE id=v_tmp_rep_id;
    SELECT COUNT(*) INTO v_cnt_uid_set FROM public.audit_logs
    WHERE entity_id=v_tmp_rep_id AND action='UPDATE_REPORT' AND (details->'changedFields') @> '["user_id"]'::jsonb;

    SELECT COUNT(*) INTO v_cnt_uid_null_before FROM public.audit_logs WHERE entity_id=v_tmp_rep_id;
    UPDATE public.reports SET user_id = NULL WHERE id=v_tmp_rep_id;
    SELECT COUNT(*) INTO v_cnt_uid_null_after FROM public.audit_logs WHERE entity_id=v_tmp_rep_id;
    PERFORM pg_temp.reset_auth_ctx();

    -- KS hapus laporan selesai -> DELETE_REPORT tercatat
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.ks_id, 'authenticated');
    DELETE FROM public.reports WHERE id=v_tmp_rep_id;
    PERFORM pg_temp.reset_auth_ctx();
    SELECT COUNT(*) INTO v_cnt_del FROM public.audit_logs WHERE entity_id=v_tmp_rep_id AND action='DELETE_REPORT';

    v_det := v_det || format('[crt=%s,non_note=%s,noop=%s->%s,stat=%s(note=%s),add_note=%s,uid_set=%s,uid_null=%s->%s,del=%s]',
      v_cnt_create, v_cnt_non_note, v_cnt_noop_before, v_cnt_noop_after,
      v_cnt_upd_stat, v_upd_stat_has_note, v_cnt_add_note,
      v_cnt_uid_set, v_cnt_uid_null_before, v_cnt_uid_null_after, v_cnt_del);

    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_442';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_442' THEN
      v_det := v_det || format('[SENTINEL_ERR:%s/%s]', v_state, v_msg);
    END IF;
  END;

  SELECT COUNT(*) INTO v_post_aud_cnt FROM public.audit_logs WHERE entity_id=v_tmp_rep_id;
  IF v_aud_adm_ok AND v_aud_own_ok AND v_not_adm_ok AND v_not_own_ok
     AND v_cnt_create=1 AND v_cnt_non_note=0 AND v_cnt_noop_after=v_cnt_noop_before
     AND v_cnt_upd_stat=1 AND NOT v_upd_stat_has_note AND v_cnt_add_note=1
     AND v_cnt_uid_set=1 AND v_cnt_uid_null_after=v_cnt_uid_null_before AND v_cnt_del=1
     AND v_post_aud_cnt=0 THEN
    v_st := 'PASS';
    v_rsn := 'INSERT langsung audit_logs & notifications diblokir; audit_report_lifecycle() akurat untuk CREATE/UPDATE/STATUS/ADD_REPORT_NOTE/user_id/DELETE & rollback bersih.';
  ELSE
    v_st := 'FAIL';
    v_rsn := 'Gagal 4.4.2 (post_aud='||v_post_aud_cnt||'): '||v_det;
  END IF;
  PERFORM pg_temp.log_res('4.4','4.4.2_AUDIT_LOGS_AND_NOTIF_PROTECTION','admin/owner/ks',v_tmp_rep_id,
    'audit_logs & notifications client INSERT revoked + lifecycle trigger','Direct INSERT denials & lifecycle trigger test + RB_442',
    v_det,NULL,NULL,v_cnt_create+v_cnt_upd_stat+v_cnt_add_note+v_cnt_del,'POST_RB: tmp_aud='||v_post_aud_cnt, v_st, v_rsn);

  -- --------------------------------------------------------------------------
  -- 4.4.3 touch_students_updated_at()
  -- --------------------------------------------------------------------------
  v_st := 'FAIL'; v_det := '';
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.admin_id, 'authenticated');
    INSERT INTO public.students (id, full_name, gender, jenjang, kelas, is_active)
    VALUES (v_stu_tmp_id, '  STG   Siswa   443  ', 'Laki-laki', 'SRMP', '  8   C  ', true);
    SELECT full_name, kelas, created_by, updated_by, created_at, updated_at
    INTO STRICT v_s_name, v_s_kelas, v_s_cby, v_s_uby, v_s_cat, v_s_uat
    FROM public.students WHERE id=v_stu_tmp_id;

    PERFORM pg_sleep(0.02);
    UPDATE public.students
    SET kelas = '  9   A  ', created_by = v_ctx.owner_id, created_at = now() - interval '30 days'
    WHERE id=v_stu_tmp_id;
    SELECT kelas, created_by, updated_by, created_at, updated_at
    INTO STRICT v_s_kelas, v_s_cby2, v_s_uby2, v_s_cat2, v_s_uat2
    FROM public.students WHERE id=v_stu_tmp_id;
    PERFORM pg_temp.reset_auth_ctx();

    v_det := format('name=[%s] kelas=[%s] cby=%s->%s uby=%s cat_eq=%s uat_gt=%s',
      v_s_name, v_s_kelas, (v_s_cby=v_ctx.admin_id), (v_s_cby2=v_ctx.admin_id),
      (v_s_uby2=v_ctx.admin_id), (v_s_cat2=v_s_cat), (v_s_uat2 > v_s_uat));
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_443';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_443' THEN
      v_det := v_det || format(' [SENTINEL_ERR:%s/%s]', v_state, v_msg);
    END IF;
  END;

  SELECT COUNT(*) INTO v_stu_tmp_post FROM public.students WHERE id=v_stu_tmp_id;
  IF v_s_name='STG Siswa 443' AND v_s_kelas='9 A'
     AND v_s_cby=v_ctx.admin_id AND v_s_uby=v_ctx.admin_id
     AND v_s_cby2=v_ctx.admin_id AND v_s_uby2=v_ctx.admin_id
     AND v_s_cat2=v_s_cat AND v_s_uat2 > v_s_uat AND v_stu_tmp_post=0 THEN
    v_st := 'PASS';
    v_rsn := 'touch_students_updated_at() menormalkan spasi, mengunci created_by/created_at, memperbarui updated_by/updated_at, dan rollback bersih.';
  ELSE
    v_st := 'FAIL';
    v_rsn := 'Gagal 4.4.3 (post='||v_stu_tmp_post||'): '||v_det;
  END IF;
  PERFORM pg_temp.log_res('4.4','4.4.3_TOUCH_STUDENTS_UPDATED_AT','admin',v_stu_tmp_id::TEXT,
    'Trigger trg_students_updated_at active','INSERT padded & UPDATE created_by/created_at + RB_443',
    v_det,NULL,NULL,1,'POST_RB: tmp_stu='||v_stu_tmp_post, v_st, v_rsn);

  -- --------------------------------------------------------------------------
  -- 4.4.4 Last-Active-Admin & protect_profile_fields() & delete_user_profile()
  -- --------------------------------------------------------------------------
  v_st := 'FAIL'; v_det := '';
  SELECT COUNT(*) INTO v_act_adm_before FROM public.profiles WHERE role::text='admin' AND is_active=true;
  SELECT ARRAY(SELECT id FROM public.profiles WHERE role::text='admin' AND is_active=true AND id <> v_ctx.admin_id ORDER BY id)
  INTO v_other_adm_ids;

  BEGIN
    -- a) Non-admin update profil sendiri mencoba eskalasi role/is_active/email -> dinetralkan trigger
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
    EXECUTE format(
      'UPDATE public.profiles SET full_name=''Owner Name Ok'', role=''admin''::%s, is_active=false, email=''hacked_444@stg.local'' WHERE id=$1',
      v_prof_cast)
    USING v_ctx.owner_id;
    PERFORM pg_temp.reset_auth_ctx();

    SELECT full_name, role::text, is_active, email
    INTO STRICT v_own_name_after, v_own_role_after, v_own_act_after, v_own_email_after
    FROM public.profiles WHERE id=v_ctx.owner_id;
    IF v_own_name_after='Owner Name Ok' AND v_own_role_after='guru' AND v_own_act_after IS TRUE AND v_own_email_after=(v_ctx.run_tag||'_own@stg.local') THEN
      v_esc_ok := TRUE;
    END IF;
    v_det := v_det || format('[esc_neut=%s] ', v_esc_ok);

    -- b) delete_user_profile(): tolak self-delete & tolak pemanggil non-admin
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.admin_id, 'authenticated');
    v_rpc_self := public.delete_user_profile(v_ctx.admin_id::text);
    PERFORM pg_temp.reset_auth_ctx();

    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
    v_rpc_nonadm := public.delete_user_profile(v_ctx.other_user_id::text);
    PERFORM pg_temp.reset_auth_ctx();
    v_det := v_det || format('[self_del=%s,nonadm_del=%s] ', (v_rpc_self->>'success'), (v_rpc_nonadm->>'success'));

    -- c) Isolasi sementara agar v_ctx.admin_id menjadi Admin aktif terakhir di dalam savepoint RB_444
    IF COALESCE(array_length(v_other_adm_ids, 1), 0) > 0 THEN
      PERFORM set_config('request.jwt.claim.role', 'service_role', true);
      PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
      UPDATE public.profiles SET is_active=false WHERE id=ANY(v_other_adm_ids);
      PERFORM pg_temp.reset_auth_ctx();
    END IF;

    -- 1. Deaktivasi admin aktif terakhir ditolak
    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.admin_id, 'authenticated');
      UPDATE public.profiles SET is_active=false WHERE id=v_ctx.admin_id;
      PERFORM pg_temp.reset_auth_ctx();
      v_det := v_det || '[last_deact:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state='P0001' AND v_msg LIKE '%minimal satu akun Administrator aktif%' THEN v_last_deact_ok := TRUE; END IF;
      v_det := v_det || format('[last_deact:%s] ', v_state);
    END;

    -- 2. Demosi admin aktif terakhir ditolak
    BEGIN
      PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.admin_id, 'authenticated');
      EXECUTE format('UPDATE public.profiles SET role=''guru''::%s WHERE id=$1', v_prof_cast) USING v_ctx.admin_id;
      PERFORM pg_temp.reset_auth_ctx();
      v_det := v_det || '[last_demote:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state='P0001' AND v_msg LIKE '%minimal satu akun Administrator aktif%' THEN v_last_demote_ok := TRUE; END IF;
      v_det := v_det || format('[last_demote:%s] ', v_state);
    END;

    -- 3. DELETE langsung profil admin aktif terakhir (via service_role) ditolak trigger
    BEGIN
      PERFORM set_config('request.jwt.claim.role', 'service_role', true);
      PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
      DELETE FROM public.profiles WHERE id=v_ctx.admin_id;
      PERFORM pg_temp.reset_auth_ctx();
      v_det := v_det || '[last_del:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
      PERFORM pg_temp.reset_auth_ctx();
      IF v_state='P0001' AND v_msg LIKE '%minimal satu akun Administrator aktif%' THEN v_last_del_ok := TRUE; END IF;
      v_det := v_det || format('[last_del:%s] ', v_state);
    END;

    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_444';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_444' THEN
      v_det := v_det || format('[SENTINEL_ERR:%s/%s]', v_state, v_msg);
    END IF;
  END;

  SELECT COUNT(*) INTO v_act_adm_after FROM public.profiles WHERE role::text='admin' AND is_active=true;
  SELECT full_name INTO STRICT v_own_name_post FROM public.profiles WHERE id=v_ctx.owner_id;
  SELECT is_active INTO STRICT v_adm_act_post FROM public.profiles WHERE id=v_ctx.admin_id;

  IF v_esc_ok
     AND (v_rpc_self->>'success')='false' AND COALESCE(v_rpc_self->>'error','') LIKE '%sedang aktif digunakan%'
     AND (v_rpc_nonadm->>'success')='false' AND COALESCE(v_rpc_nonadm->>'error','') LIKE '%Hanya akun Administrator%'
     AND v_last_deact_ok AND v_last_demote_ok AND v_last_del_ok
     AND v_act_adm_after=v_act_adm_before AND v_adm_act_post IS TRUE AND v_own_name_post=('STG Owner '||v_ctx.run_tag) THEN
    v_st := 'PASS';
    v_rsn := 'Proteksi eskalasi non-admin, penolakan self-delete/non-admin pada delete_user_profile(), dan blokir hilangnya Admin aktif terakhir terverifikasi penuh & rollback bersih.';
  ELSE
    v_st := 'FAIL';
    v_rsn := 'Gagal 4.4.4: '||v_det;
  END IF;
  PERFORM pg_temp.log_res('4.4','4.4.4_LAST_ACTIVE_ADMIN_PROTECTION','admin/guru/service_role',v_ctx.admin_id::TEXT,
    'act_admins_before='||v_act_adm_before,'Escalation neutralization, RPC guards, last-active-Admin blocks + RB_444',
    v_det,NULL,NULL,NULL,format('POST_RB: act_adm=%s/%s own_ok=%s',v_act_adm_after,v_act_adm_before,(v_own_name_post=('STG Owner '||v_ctx.run_tag))), v_st, v_rsn);

  -- --------------------------------------------------------------------------
  -- 4.4.5 public.sync_report_students_for_report() owner workflow + q0->qN
  -- --------------------------------------------------------------------------
  v_st := 'FAIL'; v_det := '';
  SELECT id INTO STRICT v_r10_rs1_id FROM public.report_students WHERE report_id=v_ctx.r10_id AND entry_id='e-r10-1' AND question_index=0;
  SELECT id INTO STRICT v_r10_rs2_id FROM public.report_students WHERE report_id=v_ctx.r10_id AND entry_id='e-r10-2' AND question_index=2;
  SELECT md5(string_agg(row(id,report_id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at,updated_at)::TEXT,'|' ORDER BY id))
  INTO v_r10_init_dig FROM public.report_students WHERE report_id=v_ctx.r10_id;

  v_leg_rep_id := '20261212/STG-LEG-' || substr(v_ctx.run_tag, 12);

  BEGIN
    -- Step A: Ubah e-r10-1 menjadi checklist Q3='ya' & e-r10-2 semua 'tidak'; panggil RPC hanya target (e-r10-1, q3)
    -- Harus mempromosikan v_r10_rs1_id q0 -> q3 (mempertahankan UUID) dan menghapus baris usang v_r10_rs2_id.
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
    UPDATE public.reports
    SET entries = jsonb_build_array(
      jsonb_build_object('id','e-r10-1','jenjang','SRMP','mode','checklist','checklistAnswers',jsonb_build_array(jsonb_build_object('questionIndex',3,'answer','ya'))),
      jsonb_build_object('id','e-r10-2','jenjang','SRMP','mode','checklist','checklistAnswers',jsonb_build_array(jsonb_build_object('questionIndex',2,'answer','tidak')))
    )
    WHERE id=v_ctx.r10_id;

    v_rpc_res1 := public.sync_report_students_for_report(
      v_ctx.r10_id,
      jsonb_build_array(jsonb_build_object(
        'entry_id','e-r10-1','question_index',3,'student_id',v_ctx.stu_active_id::text,'jenjang','SRMP',
        'incident_category','Pelanggaran','incident_description','Promoted to q3'
      ))
    );
    PERFORM pg_temp.reset_auth_ctx();

    SELECT COUNT(*) INTO v_r10_cnt_mid FROM public.report_students WHERE report_id=v_ctx.r10_id;
    SELECT id, question_index, question_entry_id INTO v_r10_promo_id, v_r10_promo_qidx, v_r10_promo_qeid
    FROM public.report_students WHERE report_id=v_ctx.r10_id LIMIT 1;

    -- Step B: Uji promosi q0 -> qN untuk siswa nonaktif historis (diperbolehkan promosi jika q0 sudah ada)
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
    EXECUTE format(
      'INSERT INTO public.reports (id,user_id,user_role,title,category,priority,description,incident_date,status,reporter_name,jenjang,entries)
       VALUES ($1,$2,$3::%s,''STG Legacy Promo'',''pengasuhan'',''sedang'',''Legacy'',DATE ''2026-12-12'',''draft'',''Owner'',''SRMA'',$4)',
      v_rep_cast)
    USING v_leg_rep_id, v_ctx.owner_id, 'guru', jsonb_build_array(jsonb_build_object('id','e-leg-1','jenjang','SRMA','mode','other'));

    PERFORM pg_catalog.set_config('sibahar.internal_backfill', '1', true);
    INSERT INTO public.report_students (id,report_id,entry_id,question_index,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,incident_description,incident_date,reporter_id,reporter_name)
    VALUES (gen_random_uuid(),v_leg_rep_id,'e-leg-1',0,v_ctx.stu_inactive_id,'SRMA','STG Siswa Nonaktif '||v_ctx.run_tag,'Perempuan','10B','Sakit','Legacy q0',DATE '2026-12-12',v_ctx.owner_id,'Owner')
    RETURNING id INTO v_leg_rs_id;
    PERFORM pg_catalog.set_config('sibahar.internal_backfill', '0', true);
    PERFORM pg_temp.reset_auth_ctx();

    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
    UPDATE public.reports
    SET entries = jsonb_build_array(
      jsonb_build_object('id','e-leg-1','jenjang','SRMA','mode','checklist','checklistAnswers',jsonb_build_array(jsonb_build_object('questionIndex',4,'answer','ya')))
    )
    WHERE id=v_leg_rep_id;

    v_rpc_res2 := public.sync_report_students_for_report(
      v_leg_rep_id,
      jsonb_build_array(jsonb_build_object(
        'entry_id','e-leg-1','question_index',4,'student_id',v_ctx.stu_inactive_id::text,'jenjang','SRMA',
        'incident_category','Sakit','incident_description','Legacy q0 promoted q4'
      ))
    );
    PERFORM pg_temp.reset_auth_ctx();

    SELECT question_index, question_entry_id INTO v_leg_qidx, v_leg_qeid
    FROM public.report_students WHERE id=v_leg_rs_id;

    v_det := format('[r10:res=%s cnt=%s promo_id_ok=%s q=%s qe=%s] [leg:res=%s q=%s qe=%s]',
      v_rpc_res1::text, v_r10_cnt_mid, (v_r10_promo_id=v_r10_rs1_id), v_r10_promo_qidx, COALESCE(v_r10_promo_qeid,'NULL'),
      v_rpc_res2::text, v_leg_qidx, COALESCE(v_leg_qeid,'NULL'));

    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_445';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_catalog.set_config('sibahar.internal_backfill', '0', true);
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_445' THEN
      v_det := v_det || format(' [SENTINEL_ERR:%s/%s]', v_state, v_msg);
    END IF;
  END;

  SELECT COUNT(*), md5(string_agg(row(id,report_id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at,updated_at)::TEXT,'|' ORDER BY id))
  INTO v_r10_post_cnt, v_r10_post_dig FROM public.report_students WHERE report_id=v_ctx.r10_id;
  SELECT COUNT(*) INTO v_leg_post_cnt FROM public.report_students WHERE report_id=v_leg_rep_id;

  IF (v_rpc_res1->>'promoted')='1' AND (v_rpc_res1->>'deleted')='1'
     AND v_r10_cnt_mid=1 AND v_r10_promo_id=v_r10_rs1_id AND v_r10_promo_qidx=3 AND v_r10_promo_qeid='e-r10-1::q3'
     AND (v_rpc_res2->>'promoted')='1' AND v_leg_qidx=4 AND v_leg_qeid='e-leg-1::q4'
     AND v_r10_post_cnt=2 AND v_r10_post_dig=v_r10_init_dig AND v_leg_post_cnt=0 THEN
    v_st := 'PASS';
    v_rsn := 'sync_report_students_for_report() berhasil mempromosikan q0->qN (termasuk siswa nonaktif historis), menghapus baris usang tanpa izin DELETE langsung, dan rollback bersih.';
  ELSE
    v_st := 'FAIL';
    v_rsn := 'Gagal 4.4.5: '||v_det;
  END IF;
  PERFORM pg_temp.log_res('4.4','4.4.5_RPC_SYNC_REPORT_STUDENTS_OWNER','guru(owner)',v_ctx.r10_id,
    'r10 init=2 rows (q0 & q2)','RPC sync_report_students_for_report promote q0->qN & delete stale + RB_445',
    v_det,NULL,NULL,1,format('POST_RB: r10_cnt=%s r10_dig_ok=%s leg_cnt=%s',v_r10_post_cnt,(v_r10_post_dig=v_r10_init_dig),v_leg_post_cnt), v_st, v_rsn);

  -- --------------------------------------------------------------------------
  -- 4.4.6 public.sync_report_students_for_report() security & validation denials
  -- --------------------------------------------------------------------------
  v_st := 'FAIL'; v_det := '';
  SELECT COUNT(*) INTO v_r2_rs_init_cnt FROM public.report_students WHERE report_id=v_ctx.r2_id;
  SELECT md5(string_agg(row(id,report_id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at,updated_at)::TEXT,'|' ORDER BY id))
  INTO v_r2_init_dig FROM public.report_students WHERE report_id=v_ctx.r2_id;

  v_anon_exec_priv := has_function_privilege('anon', 'public.sync_report_students_for_report(text, jsonb)', 'EXECUTE');

  -- a) anon execution denied
  BEGIN
    PERFORM pg_temp.set_auth_ctx('anon', NULL, 'anon');
    PERFORM public.sync_report_students_for_report(v_ctx.r10_id, '[]'::jsonb);
    PERFORM pg_temp.reset_auth_ctx();
    v_det := v_det || '[anon:ALLOWED] ';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='42501' THEN v_deny_anon_ok := TRUE; END IF;
    v_det := v_det || format('[anon:%s] ', v_state);
  END;

  -- b) other_user denied
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.other_user_id, 'authenticated');
    PERFORM public.sync_report_students_for_report(v_ctx.r10_id, '[]'::jsonb);
    PERFORM pg_temp.reset_auth_ctx();
    v_det := v_det || '[oth:ALLOWED] ';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='42501' THEN v_deny_oth_ok := TRUE; END IF;
    v_det := v_det || format('[oth:%s] ', v_state);
  END;

  -- c) kepala_sekolah denied on r3 non-draft
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.ks_id, 'authenticated');
    PERFORM public.sync_report_students_for_report(v_ctx.r3_id, '[]'::jsonb);
    PERFORM pg_temp.reset_auth_ctx();
    v_det := v_det || '[ks:ALLOWED] ';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='42501' THEN v_deny_ks_ok := TRUE; END IF;
    v_det := v_det || format('[ks:%s] ', v_state);
  END;

  -- d) admin denied on r10
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.admin_id, 'authenticated');
    PERFORM public.sync_report_students_for_report(v_ctx.r10_id, '[]'::jsonb);
    PERFORM pg_temp.reset_auth_ctx();
    v_det := v_det || '[adm:ALLOWED] ';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='42501' THEN v_deny_adm_ok := TRUE; END IF;
    v_det := v_det || format('[adm:%s] ', v_state);
  END;

  -- e) owner tries adding brand-new inactive student -> rejected ('Tidak Aktif') & existing r2 rows stay intact (atomic)
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
    UPDATE public.reports
    SET entries = entries || jsonb_build_array(
      jsonb_build_object('id','e-r2-srma','jenjang','SRMA','mode','checklist','checklistAnswers',jsonb_build_array(jsonb_build_object('questionIndex',1,'answer','ya')))
    )
    WHERE id=v_ctx.r2_id;

    BEGIN
      PERFORM public.sync_report_students_for_report(
        v_ctx.r2_id,
        jsonb_build_array(jsonb_build_object(
          'entry_id','e-r2-srma','question_index',1,'student_id',v_ctx.stu_inactive_id::text,'jenjang','SRMA',
          'incident_category','Sakit','incident_description','Should fail inactive'
        ))
      );
      v_det := v_det || '[inact:ALLOWED] ';
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
      IF v_state='P0001' AND v_msg LIKE '%Tidak Aktif%' THEN v_deny_inact_ok := TRUE; END IF;
      v_det := v_det || format('[inact:%s] ', v_state);
    END;

    PERFORM pg_temp.reset_auth_ctx();
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='RB_446E';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state IS DISTINCT FROM 'P0002' OR v_msg IS DISTINCT FROM 'RB_446E' THEN
      v_deny_inact_ok := FALSE;
      v_det := v_det || format('[inact_rb_err:%s/%s] ', v_state, v_msg);
    END IF;
  END;

  -- f) duplicate item in payload -> rejected
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
    PERFORM public.sync_report_students_for_report(
      v_ctx.r2_id,
      jsonb_build_array(
        jsonb_build_object('entry_id','e-r2-1','question_index',1,'student_id',v_ctx.stu_active_id::text,'jenjang','SRMP','incident_category','Sakit','incident_description','A'),
        jsonb_build_object('entry_id','e-r2-1','question_index',1,'student_id',v_ctx.stu_active_id::text,'jenjang','SRMP','incident_category','Sakit','incident_description','B')
      )
    );
    PERFORM pg_temp.reset_auth_ctx();
    v_det := v_det || '[dup:ALLOWED] ';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='P0001' AND v_msg LIKE '%duplikasi%' THEN v_deny_dup_ok := TRUE; END IF;
    v_det := v_det || format('[dup:%s] ', v_state);
  END;

  -- g) wrong jenjang mismatch -> rejected
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
    PERFORM public.sync_report_students_for_report(
      v_ctx.r2_id,
      jsonb_build_array(
        jsonb_build_object('entry_id','e-r2-1','question_index',1,'student_id',v_ctx.stu_active_id::text,'jenjang','SRMA','incident_category','Sakit','incident_description','Jenjang')
      )
    );
    PERFORM pg_temp.reset_auth_ctx();
    v_det := v_det || '[jenj:ALLOWED] ';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='P0001' AND v_msg LIKE '%Jenjang siswa%' THEN v_deny_jenj_ok := TRUE; END IF;
    v_det := v_det || format('[jenj:%s] ', v_state);
  END;

  -- h) non-YA checklist question -> rejected
  BEGIN
    PERFORM pg_temp.set_auth_ctx('authenticated', v_ctx.owner_id, 'authenticated');
    PERFORM public.sync_report_students_for_report(
      v_ctx.r2_id,
      jsonb_build_array(
        jsonb_build_object('entry_id','e-r2-1','question_index',5,'student_id',v_ctx.stu_active_id::text,'jenjang','SRMP','incident_category','Sakit','incident_description','No5')
      )
    );
    PERFORM pg_temp.reset_auth_ctx();
    v_det := v_det || '[qno:ALLOWED] ';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state=RETURNED_SQLSTATE, v_msg=MESSAGE_TEXT;
    PERFORM pg_temp.reset_auth_ctx();
    IF v_state='P0001' AND v_msg LIKE '%berstatus YA%' THEN v_deny_qno_ok := TRUE; END IF;
    v_det := v_det || format('[qno:%s] ', v_state);
  END;

  SELECT COUNT(*) INTO v_r2_rs_post_cnt FROM public.report_students WHERE report_id=v_ctx.r2_id;
  SELECT md5(string_agg(row(id,report_id,report_number_snapshot,report_title_snapshot,report_status_snapshot,entry_id,question_index,question_entry_id,student_id,jenjang,student_name_snapshot,student_gender_snapshot,kelas_snapshot,incident_category,custom_category,incident_description,incident_date,shift,reporter_id,reporter_name,created_at,updated_at)::TEXT,'|' ORDER BY id))
  INTO v_r2_post_dig FROM public.report_students WHERE report_id=v_ctx.r2_id;

  IF NOT v_anon_exec_priv AND v_deny_anon_ok AND v_deny_oth_ok AND v_deny_ks_ok AND v_deny_adm_ok
     AND v_deny_inact_ok AND v_deny_dup_ok AND v_deny_jenj_ok AND v_deny_qno_ok
     AND v_r2_rs_post_cnt=v_r2_rs_init_cnt AND v_r2_post_dig=v_r2_init_dig THEN
    v_st := 'PASS';
    v_rsn := 'Seluruh penolakan keamanan & validasi pada sync_report_students_for_report() (anon, non-owner, KS, Admin, siswa nonaktif, duplikasi, jenjang, non-YA) atomik tanpa mutasi parsial.';
  ELSE
    v_st := 'FAIL';
    v_rsn := 'Gagal 4.4.6 (anon_priv='||v_anon_exec_priv||', r2_dig_ok='||(v_r2_post_dig=v_r2_init_dig)||'): '||v_det;
  END IF;
  PERFORM pg_temp.log_res('4.4','4.4.6_RPC_SYNC_REPORT_STUDENTS_DENIALS','anon/other/ks/admin/owner',v_ctx.r2_id||'/'||v_ctx.r10_id,
    'r2_cnt='||v_r2_rs_init_cnt,'Call sync_report_students_for_report with unauthorized actors & invalid payloads',
    v_det,NULL,NULL,0,format('POST_STATE: r2_cnt=%s r2_dig_ok=%s',v_r2_rs_post_cnt,(v_r2_post_dig=v_r2_init_dig)), v_st, v_rsn);
END $$;

-- ============================================================================
-- BAGIAN 5: VERIFIKASI KETAT TEPAT 44 TEST_ID, RUN_TAG & LIMITATION TERDOKUMENTASI
-- ============================================================================
SELECT seq_no,run_tag,section,test_id,actor_role,target_fixture,status,sqlstate_code,affected_rows,reason
FROM public._sibahar_stg_results WHERE run_tag=current_setting('sibahar.current_run_tag',false) ORDER BY seq_no;

WITH cur AS (SELECT current_setting('sibahar.current_run_tag',false) AS tag),
required_tests(req_id) AS (
  SELECT unnest(ARRAY[
    '0.0_META','1.1_SCHEMA_ENUM_AND_AUTH_TRIGGER','1.2_FIXTURES_AND_COUNTS_VERIFIED',
    '2.1_COLUMNS_TYPES_NULLABILITY_CONSTRAINTS','2.2_INDEXES_FUNCTIONS_AND_TRIGGERS','2.3_SECURITY_DEFINER_SEARCH_PATH',
    '3.1_BACKFILL_AND_ALL_SNAPSHOTS','4.0.1_RLS_ENABLED_CORE_TABLES','4.0.2_EFFECTIVE_PRIVILEGES_SCHEMA_SEQ_ACL',
    '4.0.3_POLICY_USING_WITH_CHECK_INDICATIVE','4.1.1_ANON_SELECT_REPORTS','4.1.2_ANON_SELECT_RS','4.1.3_ANON_INSERT_RS',
    '4.1.4_ANON_SELECT_PROFILES','4.1.5_ANON_SELECT_STUDENTS','4.1.6a_ANON_RPC_DELETE_USER_PROFILE','4.1.6b_ANON_TRIGGER_FN_ACL',
    '4.2.0_AUTHENTICATED_POSITIVE_CONTROLS','4.2.1_ADMIN_RLS_BOUNDARY_RS','4.2.2_OWNER_SELECT_RS','4.2.3_OUT_OF_RANGE_QIDX',
    '4.2.4_INSERT_INACTIVE_STU','4.2.5_OWNER_UPDATE_DRAFT','4.2.6_INACTIVE_SELECT_RS','4.2.7_KS_SELECT_NONDRAFT',
    '4.2.8_KS_UPDATE_DRAFT_FORBIDDEN','4.2.9a_KS_UPDATE_NONDRAFT_STATUS','4.2.9b_OWNER_UPDATE_TITLE_SYNC',
    '4.2.10_KS_DELETE_NON_SELESAI','4.2.11a_OTHER_SELECT_FOREIGN','4.2.11b_OTHER_INSERT_FOREIGN',
    '4.2.12_OWNER_DIRECT_DELETE_RS','4.2.13_R10_MULTI_ENTRY_QENTRY','4.2.14_KS_DIRECT_RS_WRITE_DENIED',
    '4.2.15_OWNER_DELETE_NON_SELESAI','4.2.16_OPTION_B_STUDENT_DELETE_CASCADE','4.3A_DELETE_SELESAI_IMPACT','4.3B_UPDATE_SYNC_AND_ROLLBACK',
    '4.4.1_PROTECT_REPORTS_FOLLOWUP_FIELDS','4.4.2_AUDIT_LOGS_AND_NOTIF_PROTECTION','4.4.3_TOUCH_STUDENTS_UPDATED_AT',
    '4.4.4_LAST_ACTIVE_ADMIN_PROTECTION','4.4.5_RPC_SYNC_REPORT_STUDENTS_OWNER','4.4.6_RPC_SYNC_REPORT_STUDENTS_DENIALS'
  ])
),
run_rows AS (SELECT r.* FROM public._sibahar_stg_results r, cur WHERE r.run_tag=cur.tag AND r.test_id<>'6A_CONSERVATIVE_CLEANUP'),
foreign_tags AS (SELECT COUNT(*) AS cnt FROM public._sibahar_stg_results r, cur WHERE r.run_tag IS DISTINCT FROM cur.tag),
missing_req AS (SELECT req_id FROM required_tests rt WHERE NOT EXISTS (SELECT 1 FROM run_rows r WHERE r.test_id=rt.req_id)),
dup_ids AS (SELECT test_id FROM run_rows GROUP BY test_id HAVING COUNT(*)<>1),
unknown_ids AS (SELECT test_id FROM run_rows r WHERE NOT EXISTS (SELECT 1 FROM required_tests rt WHERE rt.req_id=r.test_id)),
bad_status AS (SELECT test_id FROM run_rows WHERE status IS NULL OR status NOT IN ('PASS','FAIL','NOT TESTED','INCONCLUSIVE','LIMITATION')),
classified_rows AS (
  SELECT r.*,
    (
      r.status = 'LIMITATION'
      AND (
        (
          r.test_id = '4.2.11b_OTHER_INSERT_FOREIGN'
          AND r.sqlstate_code = 'P0001'
          AND COALESCE(r.exception_src,'') LIKE '%function validate_report_student_write()%'
          AND COALESCE(r.affected_rows,-1) = 0
          AND r.actual_result LIKE 'state=P0001 %'
          AND r.reason LIKE 'Ditolak oleh BEFORE INSERT trigger validate_report_student_write() (P0001) sebelum RLS WITH CHECK dievaluasi; P0001 BUKAN bukti RLS menolak operasi:%'
        )
        OR (
          r.test_id = '4.2.14_KS_DIRECT_RS_WRITE_DENIED'
          AND (r.sqlstate_code = 'P0001' OR r.sqlstate_code = '42501' OR r.sqlstate_code LIKE '23%')
          AND COALESCE(r.affected_rows,-1) = 0
          AND r.actual_result ~ '\[(INS|UPD)\((TRIGGER_P0001|ACL_42501|CONSTRAINT_23[0-9A-Z]+)\):'
          AND r.actual_result !~ '\[(INS|UPD)\((ALLOWED|UNEXPECTED_|PRECHECK_INVISIBLE)|\[UPD_PRECHECK_INVISIBLE\]|\[SENTINEL_ERR:'
          AND r.reason LIKE 'Operasi KS diblokir, namun minimal satu jalur diblokir trigger P0001/ACL/constraint sebelum RLS dievaluasi sehingga tidak dihitung sebagai bukti RLS:%'
        )
      )
    ) AS is_valid_doc_limitation
  FROM run_rows r
),
blocking_rows AS (
  SELECT test_id || '(' || COALESCE(status,'NULL') || ':' || COALESCE(sqlstate_code,'-') || ')' AS info
  FROM classified_rows
  WHERE status IS DISTINCT FROM 'PASS' AND NOT is_valid_doc_limitation
),
doc_lim_rows AS (
  SELECT test_id || '(' || COALESCE(sqlstate_code,'-') || ')' AS info
  FROM classified_rows
  WHERE is_valid_doc_limitation
),
agg AS (
  SELECT COUNT(*) AS total_recorded,
    COUNT(*) FILTER (WHERE status='PASS') AS pass_cnt,
    COUNT(*) FILTER (WHERE status='FAIL') AS fail_cnt,
    COUNT(*) FILTER (WHERE status='NOT TESTED') AS not_tested_cnt,
    COUNT(*) FILTER (WHERE status='INCONCLUSIVE') AS inconclusive_cnt,
    COUNT(*) FILTER (WHERE status='LIMITATION') AS limitation_cnt,
    COUNT(*) FILTER (WHERE is_valid_doc_limitation) AS doc_lim_cnt,
    COUNT(*) FILTER (WHERE status='LIMITATION' AND NOT is_valid_doc_limitation) AS invalid_lim_cnt,
    COUNT(*) FILTER (WHERE status IS DISTINCT FROM 'PASS' AND NOT is_valid_doc_limitation) AS blocking_non_pass_cnt
  FROM classified_rows
)
SELECT
  (SELECT COUNT(*) FROM required_tests) AS required_cnt,
  agg.total_recorded, agg.pass_cnt, agg.doc_lim_cnt, agg.invalid_lim_cnt,
  agg.fail_cnt, agg.not_tested_cnt, agg.inconclusive_cnt, agg.limitation_cnt,
  (SELECT cnt FROM foreign_tags) AS foreign_run_tag_cnt,
  (SELECT string_agg(req_id,', ') FROM missing_req) AS missing_ids,
  (SELECT string_agg(test_id,', ') FROM dup_ids) AS duplicate_ids,
  (SELECT string_agg(test_id,', ') FROM unknown_ids) AS unknown_ids,
  (SELECT string_agg(info,', ') FROM doc_lim_rows) AS documented_limitation_ids,
  (SELECT string_agg(info,', ') FROM blocking_rows) AS blocking_non_pass_ids,
  CASE
    WHEN agg.total_recorded<>(SELECT COUNT(*) FROM required_tests)
      OR (SELECT cnt FROM foreign_tags)>0
      OR EXISTS (SELECT 1 FROM missing_req)
      OR EXISTS (SELECT 1 FROM dup_ids)
      OR EXISTS (SELECT 1 FROM unknown_ids)
      OR EXISTS (SELECT 1 FROM bad_status)
      OR agg.fail_cnt>0 OR agg.not_tested_cnt>0 OR agg.inconclusive_cnt>0
      OR agg.invalid_lim_cnt>0 OR agg.blocking_non_pass_cnt>0
      OR (agg.pass_cnt + agg.doc_lim_cnt)<>(SELECT COUNT(*) FROM required_tests) OR agg.doc_lim_cnt>2
      THEN 'TIDAK LULUS — SYARAT KELULUSAN STAGING TIDAK TERPENUHI'
    WHEN agg.doc_lim_cnt BETWEEN 1 AND 2 AND agg.pass_cnt + agg.doc_lim_cnt = (SELECT COUNT(*) FROM required_tests)
      THEN 'LULUS DENGAN LIMITATION TERDOKUMENTASI (DI STAGING, BUKAN BUKTI RLS PENUH/PRODUKSI)'
    ELSE 'LULUS 44/44 PASS (DI STAGING, BUKAN BUKTI APLIKASI/PRODUKSI)'
  END AS staging_verdict
FROM agg;

-- ============================================================================
-- BAGIAN 6A: CLEANUP KONSERVATIF TANPA DELETE DATA HISTORIS
-- Kebijakan Mutlak:
--   - DILARANG DELETE public.report_students, public.students, public.audit_logs,
--     public.reports, public.profiles, maupun auth.users.
--   - Hanya melakukan deaktivasi aman (is_active=false) pada siswa & profil fixture.
--   - Inventarisasi seluruh FK & referensi selesai sebelum DML cleanup apa pun.
-- ============================================================================
DO $$
DECLARE
  v_ctx public._sibahar_stg_ctx%ROWTYPE;
  v_fk RECORD;
  v_inv_fk TEXT := ''; v_block_rep TEXT := ''; v_block_prof TEXT := ''; v_notes TEXT := '';
  v_allow_deact_stu BOOLEAN := TRUE; v_allow_deact_prof BOOLEAN := TRUE;
  v_rs_cnt_before BIGINT := 0; v_rep_cnt_before BIGINT := 0;
  v_rs_cnt_after BIGINT := 0; v_rep_cnt_after BIGINT := 0;
  v_notif_rep_cnt BIGINT := 0; v_notif_rec_cnt BIGINT := 0; v_notif_cnt BIGINT := 0;
  v_audit_user_cnt BIGINT := 0; v_audit_entity_cnt BIGINT := 0; v_audit_cnt BIGINT := 0;
  v_deact_stu BIGINT := 0; v_fail_stu BIGINT := 0;
  v_deact_prof BIGINT := 0; v_fail_prof BIGINT := 0;
  v_outside_active_admins BIGINT := 0; v_expected_prof_inact BIGINT := 5;
  v_stu_total_after BIGINT := 0; v_prof_total_after BIGINT := 0;
  v_stu_inact_after BIGINT := 0; v_prof_inact_after BIGINT := 0; v_auth_after BIGINT := 0;
  v_ent_type TEXT; v_uid_type TEXT;
  v_notif_rep_type TEXT; v_notif_rec_type TEXT;
  v_user_id_txt TEXT[];
  v_entity_uuid_ids UUID[];
  v_entity_txt_ids TEXT[];
  v_limitation_flag BOOLEAN := FALSE;
  v_fail_flag BOOLEAN := FALSE;
  v_outcome_class TEXT := 'DIBLOKIR_HISTORIS'; v_status TEXT := 'LIMITATION';
BEGIN
  IF (SELECT COUNT(*) FROM public._sibahar_stg_ctx) <> 1 THEN
    RAISE EXCEPTION 'ABORT 6A: _sibahar_stg_ctx <> 1 baris.';
  END IF;
  SELECT * INTO STRICT v_ctx FROM public._sibahar_stg_ctx
  WHERE run_tag = current_setting('sibahar.current_run_tag', false);

  -- Fase 1: Inventarisasi lengkap seluruh FK & referensi sebelum DML cleanup apa pun
  FOR v_fk IN
    SELECT con.conname, ns.nspname||'.'||cl.relname AS child_tbl, refcl.relname AS parent_tbl,
      array_length(con.conkey,1) AS key_cnt,
      (SELECT string_agg(a.attname,',' ORDER BY k.ord)
       FROM unnest(con.conkey) WITH ORDINALITY k(attnum,ord)
       JOIN pg_attribute a ON a.attrelid=con.conrelid AND a.attnum=k.attnum) AS cols,
      con.confdeltype
    FROM pg_constraint con
    JOIN pg_class cl ON cl.oid=con.conrelid
    JOIN pg_namespace ns ON ns.oid=cl.relnamespace
    JOIN pg_class refcl ON refcl.oid=con.confrelid
    JOIN pg_namespace refns ON refns.oid=refcl.relnamespace
    WHERE con.contype='f' AND refns.nspname='public' AND refcl.relname IN ('reports','students','profiles')
  LOOP
    v_inv_fk := v_inv_fk || format('[%s:%s(%s)->%s:%s] ', v_fk.conname, v_fk.child_tbl, v_fk.cols, v_fk.parent_tbl, v_fk.confdeltype);
  END LOOP;

  SELECT COUNT(*) INTO v_rs_cnt_before
  FROM public.report_students
  WHERE id = ANY(v_ctx.all_rs_ids) OR report_id = ANY(v_ctx.all_report_ids);

  SELECT COUNT(*) INTO v_rep_cnt_before
  FROM public.reports
  WHERE id = ANY(v_ctx.all_report_ids);

  v_user_id_txt := ARRAY(SELECT x::TEXT FROM unnest(v_ctx.all_user_ids) x);

  -- Inventarisasi public.notifications secara terpisah (tidak pernah dicampur dengan audit_logs)
  IF to_regclass('public.notifications') IS NOT NULL THEN
    BEGIN
      SELECT data_type INTO v_notif_rep_type
      FROM information_schema.columns
      WHERE table_schema='public' AND table_name='notifications' AND column_name='report_id';

      SELECT data_type INTO v_notif_rec_type
      FROM information_schema.columns
      WHERE table_schema='public' AND table_name='notifications' AND column_name='recipient_id';

      IF v_notif_rep_type IN ('text','character varying') THEN
        EXECUTE 'SELECT COUNT(*) FROM public.notifications WHERE report_id = ANY($1)'
          INTO v_notif_rep_cnt USING v_ctx.all_report_ids;
      ELSIF v_notif_rep_type IS NULL THEN
        v_limitation_flag := TRUE;
        v_notes := v_notes || '[notifications.report_id tidak ditemukan] ';
      ELSE
        v_limitation_flag := TRUE;
        v_notes := v_notes || format('[notifications.report_id tipe %s tidak dikenal] ', v_notif_rep_type);
      END IF;

      IF v_notif_rec_type = 'uuid' THEN
        EXECUTE 'SELECT COUNT(*) FROM public.notifications WHERE recipient_id = ANY($1)'
          INTO v_notif_rec_cnt USING v_ctx.all_user_ids;
      ELSIF v_notif_rec_type IN ('text','character varying') THEN
        EXECUTE 'SELECT COUNT(*) FROM public.notifications WHERE recipient_id = ANY($1)'
          INTO v_notif_rec_cnt USING v_user_id_txt;
      ELSIF v_notif_rec_type IS NULL THEN
        v_limitation_flag := TRUE;
        v_notes := v_notes || '[notifications.recipient_id tidak ditemukan] ';
      ELSE
        v_limitation_flag := TRUE;
        v_notes := v_notes || format('[notifications.recipient_id tipe %s tidak dikenal] ', v_notif_rec_type);
      END IF;

      v_notif_cnt := v_notif_rep_cnt + v_notif_rec_cnt;
    EXCEPTION WHEN OTHERS THEN
      v_limitation_flag := TRUE;
      v_notes := v_notes || '[Inspeksi notifications err: ' || SQLERRM || '] ';
    END;
  ELSE
    v_limitation_flag := TRUE;
    v_notes := v_notes || '[Tabel public.notifications tidak ditemukan] ';
  END IF;

  -- Inventarisasi public.audit_logs dengan pemisahan tipe & counter user_id vs entity_id
  IF to_regclass('public.audit_logs') IS NOT NULL THEN
    BEGIN
      v_entity_uuid_ids := v_ctx.all_user_ids || v_ctx.all_stu_ids || v_ctx.all_rs_ids;
      v_entity_txt_ids := v_ctx.all_report_ids
        || ARRAY(SELECT x::TEXT FROM unnest(v_ctx.all_user_ids) x)
        || ARRAY(SELECT x::TEXT FROM unnest(v_ctx.all_stu_ids) x)
        || ARRAY(SELECT x::TEXT FROM unnest(v_ctx.all_rs_ids) x);

      SELECT data_type INTO v_uid_type
      FROM information_schema.columns
      WHERE table_schema='public' AND table_name='audit_logs' AND column_name='user_id';

      SELECT data_type INTO v_ent_type
      FROM information_schema.columns
      WHERE table_schema='public' AND table_name='audit_logs' AND column_name='entity_id';

      IF v_uid_type = 'uuid' THEN
        EXECUTE 'SELECT COUNT(*) FROM public.audit_logs WHERE user_id = ANY($1)'
          INTO v_audit_user_cnt USING v_ctx.all_user_ids;
      ELSIF v_uid_type IN ('text','character varying') THEN
        EXECUTE 'SELECT COUNT(*) FROM public.audit_logs WHERE user_id = ANY($1)'
          INTO v_audit_user_cnt USING v_user_id_txt;
      ELSE
        v_limitation_flag := TRUE;
        v_notes := v_notes || format('[audit_logs.user_id tipe tidak dikenal/hilang: %s] ', COALESCE(v_uid_type, 'NULL'));
      END IF;

      IF v_ent_type = 'uuid' THEN
        EXECUTE 'SELECT COUNT(*) FROM public.audit_logs WHERE entity_id = ANY($1)'
          INTO v_audit_entity_cnt USING v_entity_uuid_ids;
        v_notes := v_notes || '[audit_logs.entity_id bertipe uuid; diperiksa dengan ID UUID fixture tanpa all_report_ids TEXT] ';
      ELSIF v_ent_type IN ('text','character varying') THEN
        EXECUTE 'SELECT COUNT(*) FROM public.audit_logs WHERE entity_id = ANY($1)'
          INTO v_audit_entity_cnt USING v_entity_txt_ids;
      ELSE
        v_limitation_flag := TRUE;
        v_notes := v_notes || format('[audit_logs.entity_id tipe tidak dikenal/hilang: %s] ', COALESCE(v_ent_type, 'NULL'));
      END IF;

      v_audit_cnt := v_audit_user_cnt + v_audit_entity_cnt;
    EXCEPTION WHEN OTHERS THEN
      v_limitation_flag := TRUE;
      v_notes := v_notes || '[Inspeksi audit_logs err: ' || SQLERRM || '] ';
    END;
  ELSE
    v_limitation_flag := TRUE;
    v_notes := v_notes || '[Tabel public.audit_logs tidak ditemukan] ';
  END IF;

  -- Kebijakan mutlak: seluruh baris historis (report_students, students, audit_logs, reports, profiles, auth.users)
  -- DIPERTAHANKAN tanpa DELETE.
  v_block_rep := format('report_students_protected=%s audit_user=%s audit_entity=%s notif=%s',
                        v_rs_cnt_before, v_audit_user_cnt, v_audit_entity_cnt, v_notif_cnt);
  v_block_prof := 'prefer_deactivate_and_preserve_history';

  -- Fase 2: Deaktivasi aman siswa fixture (tanpa DELETE public.students)
  IF v_allow_deact_stu THEN
    BEGIN
      UPDATE public.students SET is_active=FALSE WHERE id=ANY(v_ctx.all_stu_ids);
      GET DIAGNOSTICS v_deact_stu=ROW_COUNT;
    EXCEPTION WHEN OTHERS THEN
      v_fail_stu:=1; v_notes:=v_notes||'[Deactivate students err: '||SQLERRM||'] ';
    END;
  END IF;

  -- Fase 3: Deaktivasi aman profil fixture (tanpa DELETE public.profiles maupun auth.users)
  -- Jaga invarian last-active-Admin: bila tidak ada Admin aktif di luar fixture, pertahankan v_ctx.admin_id aktif.
  SELECT COUNT(*)
  INTO v_outside_active_admins
  FROM public.profiles
  WHERE role::text = 'admin'
    AND is_active = true
    AND NOT (id = ANY(v_ctx.all_user_ids));

  IF v_allow_deact_prof THEN
    BEGIN
      IF v_outside_active_admins >= 1 THEN
        v_expected_prof_inact := 5;
        UPDATE public.profiles SET is_active=FALSE WHERE id=ANY(v_ctx.all_user_ids);
      ELSE
        v_expected_prof_inact := 4;
        UPDATE public.profiles SET is_active=FALSE WHERE id=ANY(v_ctx.all_user_ids) AND id <> v_ctx.admin_id;
        v_notes := v_notes || '[Tidak ada admin aktif di luar fixture: v_ctx.admin_id tetap aktif untuk menjaga invarian minimal satu Administrator aktif] ';
      END IF;
      GET DIAGNOSTICS v_deact_prof=ROW_COUNT;
    EXCEPTION WHEN OTHERS THEN
      v_fail_prof:=1; v_notes:=v_notes||'[Deactivate profiles err: '||SQLERRM||'] ';
    END;
  END IF;

  -- Fase 4: Verifikasi kondisi akhir seluruh fixture & keutuhan data historis
  SELECT COUNT(*), COUNT(*) FILTER (WHERE is_active=FALSE)
  INTO v_stu_total_after, v_stu_inact_after
  FROM public.students WHERE id=ANY(v_ctx.all_stu_ids);

  SELECT COUNT(*), COUNT(*) FILTER (WHERE is_active=FALSE)
  INTO v_prof_total_after, v_prof_inact_after
  FROM public.profiles WHERE id=ANY(v_ctx.all_user_ids);

  SELECT COUNT(*) INTO v_auth_after
  FROM auth.users WHERE id=ANY(v_ctx.all_user_ids);

  SELECT COUNT(*) INTO v_rs_cnt_after
  FROM public.report_students
  WHERE id = ANY(v_ctx.all_rs_ids) OR report_id = ANY(v_ctx.all_report_ids);

  SELECT COUNT(*) INTO v_rep_cnt_after
  FROM public.reports
  WHERE id = ANY(v_ctx.all_report_ids);

  IF v_fail_stu > 0 OR v_fail_prof > 0
     OR v_stu_total_after <> 2 OR v_stu_inact_after <> 2
     OR v_prof_total_after <> 5 OR v_prof_inact_after <> v_expected_prof_inact
     OR v_auth_after <> 5
     OR v_rs_cnt_after IS DISTINCT FROM v_rs_cnt_before
     OR v_rep_cnt_after IS DISTINCT FROM v_rep_cnt_before THEN
    v_fail_flag := TRUE;
  END IF;

  IF v_fail_flag THEN
    v_status := 'FAIL';
    v_outcome_class := 'GAGAL_INVARIANT_CLEANUP';
  ELSIF v_limitation_flag THEN
    v_status := 'LIMITATION';
    v_outcome_class := 'TERDEAKTIVASI_DENGAN_KETERBATASAN_INSPEKSI';
  ELSE
    v_status := 'PASS';
    v_outcome_class := CASE WHEN v_expected_prof_inact = 4 THEN 'TERDEAKTIVASI_AMAN_JAGA_LAST_ADMIN' ELSE 'TERDEAKTIVASI_AMAN_HISTORIS_UTUH' END;
  END IF;

  PERFORM pg_temp.log_res('6A','6A_CONSERVATIVE_CLEANUP',CURRENT_USER,v_ctx.run_tag,'FK inventory completed before DML',
    'Deactivate fixture students(2) & profiles(5, keeping fixture admin if outside_active_admins=0); preserve historical rows',
    format('outcome=%s outside_admins=%s stu_inact=%s/%s(upd=%s) prof_inact=%s/%s(exp=%s,upd=%s) auth_kept=%s/5 rs=%s->%s rep=%s->%s audit_u=%s audit_e=%s notif=%s',
           v_outcome_class,v_outside_active_admins,v_stu_inact_after,v_stu_total_after,v_deact_stu,v_prof_inact_after,v_prof_total_after,v_expected_prof_inact,v_deact_prof,
           v_auth_after,v_rs_cnt_before,v_rs_cnt_after,v_rep_cnt_before,v_rep_cnt_after,
           v_audit_user_cnt,v_audit_entity_cnt,v_notif_cnt),
    NULL,NULL,v_deact_stu+v_deact_prof,
    format('fk_inv=%s | rep_blk=%s | prof_blk=%s | notes=%s',COALESCE(NULLIF(v_inv_fk,''),'NONE'),v_block_rep,v_block_prof,COALESCE(NULLIF(v_notes,''),'NONE')),
    v_status,
    CASE v_status
      WHEN 'PASS' THEN
        CASE WHEN v_expected_prof_inact = 4
          THEN 'Tidak ada DELETE pada tabel historis; siswa(2) & profil non-admin(4) nonaktif, admin fixture dipertahankan aktif karena tidak ada Admin aktif lain di luar fixture, auth.users(5) & jumlah report_students/reports utuh.'
          ELSE 'Tidak ada DELETE pada tabel historis; siswa(2) & profil(5) nonaktif, auth.users(5) & jumlah report_students/reports utuh, seluruh inspeksi terkonfirmasi.'
        END
      WHEN 'LIMITATION' THEN 'Deaktivasi & keutuhan data historis terverifikasi, namun terdapat kolom/tabel audit atau notifikasi yang tidak dapat dipastikan.'
      ELSE 'Invariant cleanup konservatif gagal (deaktivasi, auth.users<>5, atau perubahan jumlah report_students/reports).'
    END);
END $$;

SELECT seq_no,run_tag,test_id,status,actual_result,post_state,reason
FROM public._sibahar_stg_results WHERE run_tag=current_setting('sibahar.current_run_tag',false) AND test_id='6A_CONSERVATIVE_CLEANUP';

-- ============================================================================
-- BAGIAN 6B: PENGHAPUSAN MANUAL TABEL BANTU (TANPA CASCADE, TRANSAKSI ATOMIK)
-- Jalankan manual HANYA setelah menyimpan seluruh hasil Bagian 5 & 6A:
--   SET sibahar.confirm_manual_drop_helpers = 'YES_RESULTS_AND_6A_SAVED';
-- Jika 6A berstatus LIMITATION dan tetap disetujui untuk dibersihkan, tambahkan eksplisit:
--   SET sibahar.allow_drop_on_6a_limitation = 'YES_I_ACKNOWLEDGE_6A_LIMITATION';
-- ============================================================================
DO $$
DECLARE
  v_drop_ok       TEXT := NULLIF(current_setting('sibahar.confirm_manual_drop_helpers', true), '');
  v_lim_ok        TEXT := NULLIF(current_setting('sibahar.allow_drop_on_6a_limitation', true), '');
  v_tag           TEXT := NULLIF(current_setting('sibahar.current_run_tag', true), '');
  v_ctx_cnt       INT;
  v_foreign_cnt   INT;
  v_meta_cnt      INT;
  v_37_cnt        INT;
  v_37_pass_cnt   INT;
  v_doc_lim_cnt   INT;
  v_invalid_lim_cnt INT;
  v_6a_cnt        INT;
  v_6a_status     TEXT;
  v_missing_ids   TEXT;
  v_dup_ids       TEXT;
  v_unknown_ids   TEXT;
  v_bad_status_ids TEXT;
  v_doc_lim_ids   TEXT;
  v_blocking_ids  TEXT;
  v_ctx           public._sibahar_stg_ctx%ROWTYPE;
  v_res_rk        TEXT; v_ctx_rk  TEXT;
  v_res_cmt       TEXT; v_ctx_cmt TEXT;
  v_res_own       NAME; v_ctx_own NAME;
BEGIN
  IF v_drop_ok IS DISTINCT FROM 'YES_RESULTS_AND_6A_SAVED' THEN
    RAISE NOTICE '6B_SKIPPED: Tabel bantu dipertahankan agar hasil Bagian 5 & 6A dapat dibaca & disimpan.';
    RETURN;
  END IF;
  IF v_tag IS NULL THEN
    RAISE EXCEPTION 'ABORT 6B: sibahar.current_run_tag kosong.';
  END IF;

  SELECT COUNT(*) INTO v_ctx_cnt FROM public._sibahar_stg_ctx;
  IF v_ctx_cnt <> 1 THEN
    RAISE EXCEPTION 'ABORT 6B: _sibahar_stg_ctx harus tepat 1 baris (aktual %).', v_ctx_cnt;
  END IF;
  SELECT * INTO STRICT v_ctx FROM public._sibahar_stg_ctx;
  IF v_ctx.run_tag IS DISTINCT FROM v_tag THEN
    RAISE EXCEPTION 'ABORT 6B: run_tag context (%) tidak cocok sesi (%).', v_ctx.run_tag, v_tag;
  END IF;

  SELECT COUNT(*) INTO v_foreign_cnt FROM public._sibahar_stg_results WHERE run_tag IS DISTINCT FROM v_tag;
  IF v_foreign_cnt <> 0 THEN
    RAISE EXCEPTION 'ABORT 6B: Ditemukan % baris asing di _sibahar_stg_results untuk run_tag selain %.', v_foreign_cnt, v_tag;
  END IF;

  SELECT COUNT(*) INTO v_meta_cnt FROM public._sibahar_stg_results WHERE run_tag=v_tag AND test_id='0.0_META';
  IF v_meta_cnt <> 1 THEN
    RAISE EXCEPTION 'ABORT 6B: Record 0.0_META untuk run_tag % harus tepat 1 (aktual %).', v_tag, v_meta_cnt;
  END IF;

  WITH required_tests(req_id) AS (
    SELECT unnest(ARRAY[
      '0.0_META','1.1_SCHEMA_ENUM_AND_AUTH_TRIGGER','1.2_FIXTURES_AND_COUNTS_VERIFIED',
      '2.1_COLUMNS_TYPES_NULLABILITY_CONSTRAINTS','2.2_INDEXES_FUNCTIONS_AND_TRIGGERS','2.3_SECURITY_DEFINER_SEARCH_PATH',
      '3.1_BACKFILL_AND_ALL_SNAPSHOTS','4.0.1_RLS_ENABLED_CORE_TABLES','4.0.2_EFFECTIVE_PRIVILEGES_SCHEMA_SEQ_ACL',
      '4.0.3_POLICY_USING_WITH_CHECK_INDICATIVE','4.1.1_ANON_SELECT_REPORTS','4.1.2_ANON_SELECT_RS','4.1.3_ANON_INSERT_RS',
      '4.1.4_ANON_SELECT_PROFILES','4.1.5_ANON_SELECT_STUDENTS','4.1.6a_ANON_RPC_DELETE_USER_PROFILE','4.1.6b_ANON_TRIGGER_FN_ACL',
      '4.2.0_AUTHENTICATED_POSITIVE_CONTROLS','4.2.1_ADMIN_RLS_BOUNDARY_RS','4.2.2_OWNER_SELECT_RS','4.2.3_OUT_OF_RANGE_QIDX',
      '4.2.4_INSERT_INACTIVE_STU','4.2.5_OWNER_UPDATE_DRAFT','4.2.6_INACTIVE_SELECT_RS','4.2.7_KS_SELECT_NONDRAFT',
      '4.2.8_KS_UPDATE_DRAFT_FORBIDDEN','4.2.9a_KS_UPDATE_NONDRAFT_STATUS','4.2.9b_OWNER_UPDATE_TITLE_SYNC',
      '4.2.10_KS_DELETE_NON_SELESAI','4.2.11a_OTHER_SELECT_FOREIGN','4.2.11b_OTHER_INSERT_FOREIGN',
      '4.2.12_OWNER_DIRECT_DELETE_RS','4.2.13_R10_MULTI_ENTRY_QENTRY','4.2.14_KS_DIRECT_RS_WRITE_DENIED',
      '4.2.15_OWNER_DELETE_NON_SELESAI','4.2.16_OPTION_B_STUDENT_DELETE_CASCADE','4.3A_DELETE_SELESAI_IMPACT','4.3B_UPDATE_SYNC_AND_ROLLBACK',
      '4.4.1_PROTECT_REPORTS_FOLLOWUP_FIELDS','4.4.2_AUDIT_LOGS_AND_NOTIF_PROTECTION','4.4.3_TOUCH_STUDENTS_UPDATED_AT',
      '4.4.4_LAST_ACTIVE_ADMIN_PROTECTION','4.4.5_RPC_SYNC_REPORT_STUDENTS_OWNER','4.4.6_RPC_SYNC_REPORT_STUDENTS_DENIALS'
    ])
  ),
  run_37 AS (
    SELECT * FROM public._sibahar_stg_results
    WHERE run_tag=v_tag AND test_id<>'6A_CONSERVATIVE_CLEANUP'
  ),
  missing_req AS (
    SELECT req_id FROM required_tests rt
    WHERE NOT EXISTS (SELECT 1 FROM run_37 r WHERE r.test_id=rt.req_id)
  ),
  dup_ids AS (
    SELECT test_id FROM run_37 GROUP BY test_id HAVING COUNT(*)<>1
  ),
  unknown_ids AS (
    SELECT test_id FROM run_37 r
    WHERE NOT EXISTS (SELECT 1 FROM required_tests rt WHERE rt.req_id=r.test_id)
  ),
  bad_status AS (
    SELECT test_id FROM run_37
    WHERE status IS NULL OR status NOT IN ('PASS','FAIL','NOT TESTED','INCONCLUSIVE','LIMITATION')
  ),
  classified_37 AS (
    SELECT r.*,
      (
        r.status = 'LIMITATION'
        AND (
          (
            r.test_id = '4.2.11b_OTHER_INSERT_FOREIGN'
            AND r.sqlstate_code = 'P0001'
            AND COALESCE(r.exception_src,'') LIKE '%function validate_report_student_write()%'
            AND COALESCE(r.affected_rows,-1) = 0
            AND r.actual_result LIKE 'state=P0001 %'
            AND r.reason LIKE 'Ditolak oleh BEFORE INSERT trigger validate_report_student_write() (P0001) sebelum RLS WITH CHECK dievaluasi; P0001 BUKAN bukti RLS menolak operasi:%'
          )
          OR (
            r.test_id = '4.2.14_KS_DIRECT_RS_WRITE_DENIED'
            AND (r.sqlstate_code = 'P0001' OR r.sqlstate_code = '42501' OR r.sqlstate_code LIKE '23%')
            AND COALESCE(r.affected_rows,-1) = 0
            AND r.actual_result ~ '\[(INS|UPD)\((TRIGGER_P0001|ACL_42501|CONSTRAINT_23[0-9A-Z]+)\):'
            AND r.actual_result !~ '\[(INS|UPD)\((ALLOWED|UNEXPECTED_|PRECHECK_INVISIBLE)|\[UPD_PRECHECK_INVISIBLE\]|\[SENTINEL_ERR:'
            AND r.reason LIKE 'Operasi KS diblokir, namun minimal satu jalur diblokir trigger P0001/ACL/constraint sebelum RLS dievaluasi sehingga tidak dihitung sebagai bukti RLS:%'
          )
        )
      ) AS is_valid_doc_limitation
    FROM run_37 r
  ),
  doc_lim_rows AS (
    SELECT test_id || '(' || COALESCE(sqlstate_code,'-') || ')' AS info
    FROM classified_37
    WHERE is_valid_doc_limitation
  ),
  blocking_rows AS (
    SELECT test_id || '(' || COALESCE(status,'NULL') || ':' || COALESCE(sqlstate_code,'-') || ')' AS info
    FROM classified_37
    WHERE status IS DISTINCT FROM 'PASS' AND NOT is_valid_doc_limitation
  )
  SELECT
    (SELECT COUNT(*) FROM classified_37),
    (SELECT COUNT(*) FROM classified_37 WHERE status='PASS'),
    (SELECT COUNT(*) FROM classified_37 WHERE is_valid_doc_limitation),
    (SELECT COUNT(*) FROM classified_37 WHERE status='LIMITATION' AND NOT is_valid_doc_limitation),
    (SELECT string_agg(req_id,', ') FROM missing_req),
    (SELECT string_agg(test_id,', ') FROM dup_ids),
    (SELECT string_agg(test_id,', ') FROM unknown_ids),
    (SELECT string_agg(test_id,', ') FROM bad_status),
    (SELECT string_agg(info,', ') FROM doc_lim_rows),
    (SELECT string_agg(info,', ') FROM blocking_rows)
  INTO v_37_cnt, v_37_pass_cnt, v_doc_lim_cnt, v_invalid_lim_cnt,
       v_missing_ids, v_dup_ids, v_unknown_ids, v_bad_status_ids, v_doc_lim_ids, v_blocking_ids;

  IF v_37_cnt <> 44
     OR (v_37_pass_cnt + v_doc_lim_cnt) <> 44
     OR v_doc_lim_cnt > 2
     OR v_invalid_lim_cnt > 0
     OR v_missing_ids IS NOT NULL OR v_dup_ids IS NOT NULL
     OR v_unknown_ids IS NOT NULL OR v_bad_status_ids IS NOT NULL OR v_blocking_ids IS NOT NULL THEN
    RAISE EXCEPTION 'ABORT 6B (TIDAK LULUS): Validasi 44 test_id gagal (total=%, pass=%, doc_lim=%, invalid_lim=%, missing=%, dup=%, unknown=%, bad_status=%, blocking=%).',
      v_37_cnt, v_37_pass_cnt, v_doc_lim_cnt, v_invalid_lim_cnt,
      COALESCE(v_missing_ids,'NONE'), COALESCE(v_dup_ids,'NONE'),
      COALESCE(v_unknown_ids,'NONE'), COALESCE(v_bad_status_ids,'NONE'), COALESCE(v_blocking_ids,'NONE');
  END IF;

  IF v_doc_lim_cnt > 0 THEN
    RAISE NOTICE '6B_NOTICE: Hasil 44 test_id berstatus LULUS DENGAN LIMITATION TERDOKUMENTASI pada [%].', v_doc_lim_ids;
  ELSE
    RAISE NOTICE '6B_NOTICE: Hasil 44 test_id berstatus LULUS 44/44 PASS.';
  END IF;

  SELECT COUNT(*) INTO v_6a_cnt FROM public._sibahar_stg_results WHERE run_tag=v_tag AND test_id='6A_CONSERVATIVE_CLEANUP';
  IF v_6a_cnt <> 1 THEN
    RAISE EXCEPTION 'ABORT 6B: Hasil 6A_CONSERVATIVE_CLEANUP untuk run_tag % harus tepat 1 (aktual %).', v_tag, v_6a_cnt;
  END IF;
  SELECT status INTO STRICT v_6a_status FROM public._sibahar_stg_results WHERE run_tag=v_tag AND test_id='6A_CONSERVATIVE_CLEANUP';

  IF v_6a_status = 'PASS' THEN
    NULL;
  ELSIF v_6a_status = 'LIMITATION' THEN
    IF v_lim_ok IS DISTINCT FROM 'YES_I_ACKNOWLEDGE_6A_LIMITATION' THEN
      RAISE EXCEPTION 'ABORT 6B: Cleanup 6A berstatus LIMITATION tanpa persetujuan eksplisit (sibahar.allow_drop_on_6a_limitation).';
    END IF;
    RAISE NOTICE '6B_NOTICE: Melanjutkan DROP dengan persetujuan eksplisit atas status 6A=LIMITATION.';
  ELSE
    RAISE EXCEPTION 'ABORT 6B: Cleanup 6A berstatus %. Tabel bantu dipertahankan untuk audit.', COALESCE(v_6a_status,'NULL');
  END IF;

  SELECT c.relkind::TEXT, obj_description(c.oid,'pg_class'), pg_get_userbyid(c.relowner)
  INTO v_res_rk, v_res_cmt, v_res_own
  FROM pg_class c WHERE c.oid=v_ctx.results_oid;

  SELECT c.relkind::TEXT, obj_description(c.oid,'pg_class'), pg_get_userbyid(c.relowner)
  INTO v_ctx_rk, v_ctx_cmt, v_ctx_own
  FROM pg_class c WHERE c.oid=v_ctx.ctx_oid;

  IF v_res_rk='r' AND v_ctx_rk='r'
     AND v_res_own = CURRENT_USER::NAME AND v_ctx_own = CURRENT_USER::NAME
     AND v_res_cmt='SIBAHAR_STG_TEMP_RESULTS_20261205' AND v_ctx_cmt='SIBAHAR_STG_TEMP_CTX_20261205'
     AND 'public._sibahar_stg_results'::regclass::oid=v_ctx.results_oid
     AND 'public._sibahar_stg_ctx'::regclass::oid=v_ctx.ctx_oid THEN
    EXECUTE 'DROP TABLE public._sibahar_stg_ctx';
    EXECUTE 'DROP TABLE public._sibahar_stg_results';
    RAISE NOTICE '6B_PASS: Kedua tabel bantu run_tag % dihapus tanpa CASCADE setelah seluruh syarat terpenuhi.', v_tag;
  ELSE
    RAISE EXCEPTION 'ABORT 6B: Validasi OID/relkind/owner/COMMENT gagal.';
  END IF;
END $$;
