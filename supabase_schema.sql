-- =====================================================================
-- BURAK TURGUT ÖĞRETMEN PORTALI — SUPABASE VERİTABANI ŞEMASI VE GÜVENLİK
-- =====================================================================
-- Kurulum:
--   1. Supabase Dashboard -> SQL Editor -> New Query
--   2. Bu dosyanın tamamını yapıştırıp "Run" düğmesine basın.
--   3. Tüm tablolar, şifreli yönetici hesabı, güvenlik kuralları (RLS)
--      ve portal RPC fonksiyonları tek seferde kurulur.
--
-- Not: Yönetici hesabı güvenli bcrypt özetiyle (pgcrypto) oluşturulur.
--      İlk girişten sonra Yönetim Paneli'nden şifrenizi güçlendirmeniz önerilir.
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- =====================================================================
-- 1. TABLOLAR
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.portal_users (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  username TEXT NOT NULL,
  username_norm TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  role TEXT NOT NULL DEFAULT 'student' CHECK (role IN ('admin', 'student')),
  total_active_seconds BIGINT NOT NULL DEFAULT 0,
  last_seen_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.portal_sessions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.portal_users(id) ON DELETE CASCADE,
  token_hash TEXT NOT NULL UNIQUE,
  expires_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.portal_files (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id UUID NOT NULL REFERENCES public.portal_users(id) ON DELETE CASCADE,
  scope TEXT NOT NULL CHECK (scope IN ('message', 'homework', 'submission')),
  file_name TEXT NOT NULL,
  mime_type TEXT NOT NULL,
  file_size INTEGER NOT NULL CHECK (file_size > 0 AND file_size <= 3145728),
  content_base64 TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.portal_messages (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sender_id UUID NOT NULL REFERENCES public.portal_users(id) ON DELETE CASCADE,
  recipient_id UUID NOT NULL REFERENCES public.portal_users(id) ON DELETE CASCADE,
  body TEXT NOT NULL DEFAULT '',
  file_id UUID REFERENCES public.portal_files(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.portal_homeworks (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  created_by UUID NOT NULL REFERENCES public.portal_users(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  subject TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  file_id UUID REFERENCES public.portal_files(id) ON DELETE SET NULL,
  deadline_at TIMESTAMPTZ,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.portal_homework_submissions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  homework_id UUID NOT NULL REFERENCES public.portal_homeworks(id) ON DELETE CASCADE,
  student_id UUID NOT NULL REFERENCES public.portal_users(id) ON DELETE CASCADE,
  body TEXT NOT NULL DEFAULT '',
  file_id UUID REFERENCES public.portal_files(id) ON DELETE SET NULL,
  grade NUMERIC(5,2) CHECK (grade IS NULL OR (grade >= 0 AND grade <= 100)),
  feedback TEXT NOT NULL DEFAULT '',
  submitted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  graded_at TIMESTAMPTZ,
  UNIQUE (homework_id, student_id)
);

CREATE TABLE IF NOT EXISTS public.portal_activity_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.portal_users(id) ON DELETE CASCADE,
  action_type TEXT NOT NULL,
  target TEXT NOT NULL DEFAULT '',
  detail TEXT NOT NULL DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.portal_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  data JSONB NOT NULL DEFAULT '{}'::jsonb,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- İndeksler
CREATE INDEX IF NOT EXISTS idx_portal_sessions_user ON public.portal_sessions(user_id);
CREATE INDEX IF NOT EXISTS idx_portal_sessions_exp ON public.portal_sessions(expires_at);
CREATE INDEX IF NOT EXISTS idx_portal_messages_pair ON public.portal_messages(sender_id, recipient_id, created_at);
CREATE INDEX IF NOT EXISTS idx_portal_messages_rec ON public.portal_messages(recipient_id, created_at);
CREATE INDEX IF NOT EXISTS idx_portal_submissions_hw ON public.portal_homework_submissions(homework_id);
CREATE INDEX IF NOT EXISTS idx_portal_submissions_st ON public.portal_homework_submissions(student_id);
CREATE INDEX IF NOT EXISTS idx_portal_activity_user ON public.portal_activity_logs(user_id, created_at DESC);

-- =====================================================================
-- 2. ROW LEVEL SECURITY (RLS) — TÜM TABLOLAR DIŞ ERİŞİME KAPALI
--    Verilere yalnızca oturum doğrulayan RPC fonksiyonları erişebilir.
-- =====================================================================

ALTER TABLE public.portal_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.portal_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.portal_files ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.portal_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.portal_homeworks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.portal_homework_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.portal_activity_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.portal_state ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
  public.portal_users,
  public.portal_sessions,
  public.portal_files,
  public.portal_messages,
  public.portal_homeworks,
  public.portal_homework_submissions,
  public.portal_activity_logs,
  public.portal_state
FROM anon, authenticated;

-- =====================================================================
-- 3. VARSAYILAN YÖNETİCİ HESABI VE PORTAL KAYDI
--    Kullanıcı adı: burak | İlk şifre: 123456 (bcrypt ile özetlenir)
-- =====================================================================

INSERT INTO public.portal_users (username, username_norm, password_hash, role)
VALUES (
  'burak',
  'burak',
  extensions.crypt('123456', extensions.gen_salt('bf')),
  'admin'
)
ON CONFLICT (username_norm) DO NOTHING;

INSERT INTO public.portal_state (id, data)
VALUES (1, '{}'::jsonb)
ON CONFLICT (id) DO NOTHING;

-- =====================================================================
-- 4. YARDIMCI DOĞRULAMA FONKSİYONLARI (Dışa kapalı)
-- =====================================================================

CREATE OR REPLACE FUNCTION public._portal_hash_token(p_token TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = public, extensions
AS $$
  SELECT encode(extensions.digest(COALESCE(p_token, ''), 'sha256'), 'hex');
$$;

CREATE OR REPLACE FUNCTION public._portal_require_user(p_token TEXT)
RETURNS public.portal_users
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
BEGIN
  IF p_token IS NULL OR length(trim(p_token)) < 20 THEN
    RAISE EXCEPTION 'Oturum gerekli.';
  END IF;

  DELETE FROM public.portal_sessions WHERE expires_at < NOW();

  SELECT u.*
    INTO v_user
  FROM public.portal_sessions s
  JOIN public.portal_users u ON u.id = s.user_id
  WHERE s.token_hash = public._portal_hash_token(p_token)
    AND s.expires_at > NOW()
  LIMIT 1;

  IF v_user.id IS NULL THEN
    RAISE EXCEPTION 'Oturum geçersiz veya süresi dolmuş.';
  END IF;

  RETURN v_user;
END;
$$;

CREATE OR REPLACE FUNCTION public._portal_save_file(
  p_owner_id UUID,
  p_scope TEXT,
  p_file_name TEXT,
  p_mime_type TEXT,
  p_file_base64 TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_clean_name TEXT;
  v_ext TEXT;
  v_mime TEXT;
  v_size INTEGER;
  v_file_id UUID;
  v_allowed_exts TEXT[] := ARRAY['pdf','png','jpg','jpeg','gif','webp','doc','docx','xls','xlsx','ppt','pptx','txt','csv','zip'];
BEGIN
  IF p_file_base64 IS NULL OR length(p_file_base64) = 0 THEN
    RETURN NULL;
  END IF;

  v_clean_name := regexp_replace(COALESCE(trim(p_file_name), 'dosya'), '[/\\:*?"<>|]+', '_', 'g');
  v_clean_name := left(v_clean_name, 140);
  v_ext := lower(substring(v_clean_name FROM '\.([a-zA-Z0-9]+)$'));

  IF v_ext IS NULL OR NOT (v_ext = ANY(v_allowed_exts)) THEN
    RAISE EXCEPTION 'İzin verilmeyen dosya türü. Güvenli türler: pdf, png, jpg, doc, docx, xls, xlsx, ppt, pptx, txt, csv, zip.';
  END IF;

  -- Base64 yaklaşık bayt hesabı ve katı 3 MB sınırı
  IF length(p_file_base64) > 4250000 THEN
    RAISE EXCEPTION 'Dosya boyutu en fazla 3 MB olabilir.';
  END IF;

  v_size := GREATEST(1, floor(length(p_file_base64) * 0.75)::integer);
  IF v_size > 3145728 THEN
    RAISE EXCEPTION 'Dosya boyutu en fazla 3 MB olabilir.';
  END IF;

  v_mime := left(COALESCE(NULLIF(trim(p_mime_type), ''), 'application/octet-stream'), 120);
  IF lower(v_mime) IN ('text/html', 'image/svg+xml', 'application/javascript', 'text/javascript') THEN
    v_mime := 'application/octet-stream';
  END IF;

  INSERT INTO public.portal_files (owner_id, scope, file_name, mime_type, file_size, content_base64)
  VALUES (p_owner_id, p_scope, v_clean_name, v_mime, v_size, p_file_base64)
  RETURNING id INTO v_file_id;

  RETURN v_file_id;
END;
$$;

REVOKE ALL ON FUNCTION public._portal_hash_token(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._portal_require_user(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._portal_save_file(UUID, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;

-- =====================================================================
-- 5. KİMLİK DOĞRULAMA RPC'LERİ (Yalnızca Kullanıcı Adı ve Parola)
-- =====================================================================

CREATE OR REPLACE FUNCTION public.portal_register_student(
  p_username TEXT,
  p_password TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user TEXT;
  v_norm TEXT;
BEGIN
  v_user := trim(COALESCE(p_username, ''));
  v_norm := lower(v_user);

  IF length(v_user) < 2 OR length(v_user) > 30 THEN
    RAISE EXCEPTION 'Kullanıcı adı 2 ile 30 karakter arasında olmalıdır.';
  END IF;

  IF v_user ~ '\s' THEN
    RAISE EXCEPTION 'Kullanıcı adı boşluk içeremez.';
  END IF;

  IF p_password IS NULL OR length(p_password) < 4 OR length(p_password) > 100 THEN
    RAISE EXCEPTION 'Parola en az 4 karakter olmalıdır.';
  END IF;

  IF EXISTS (SELECT 1 FROM public.portal_users WHERE username_norm = v_norm) THEN
    RAISE EXCEPTION 'Bu kullanıcı adı zaten alınmış. Farklı bir kullanıcı adı seçin.';
  END IF;

  INSERT INTO public.portal_users (username, username_norm, password_hash, role)
  VALUES (v_user, v_norm, extensions.crypt(p_password, extensions.gen_salt('bf')), 'student');

  RETURN jsonb_build_object(
    'ok', true,
    'username', v_user,
    'message', 'Kayıt başarılı! Şimdi kullanıcı adı ve parolanızla giriş yapabilirsiniz.'
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_login(
  p_username TEXT,
  p_password TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_norm TEXT;
  v_user public.portal_users;
  v_token TEXT;
  v_expires TIMESTAMPTZ;
BEGIN
  v_norm := lower(trim(COALESCE(p_username, '')));

  SELECT *
    INTO v_user
  FROM public.portal_users
  WHERE username_norm = v_norm
  LIMIT 1;

  IF v_user.id IS NULL OR v_user.password_hash <> extensions.crypt(COALESCE(p_password, ''), v_user.password_hash) THEN
    RAISE EXCEPTION 'Kullanıcı adı veya parola hatalı.';
  END IF;

  v_token := encode(extensions.gen_random_bytes(32), 'hex');
  v_expires := NOW() + INTERVAL '24 hours';

  INSERT INTO public.portal_sessions (user_id, token_hash, expires_at)
  VALUES (v_user.id, public._portal_hash_token(v_token), v_expires);

  UPDATE public.portal_users SET last_seen_at = NOW() WHERE id = v_user.id;

  INSERT INTO public.portal_activity_logs (user_id, action_type, target, detail)
  VALUES (v_user.id, 'giris', v_user.role, 'Sisteme giriş yapıldı');

  RETURN jsonb_build_object(
    'token', v_token,
    'expires_at', v_expires,
    'user', jsonb_build_object(
      'id', v_user.id,
      'username', v_user.username,
      'role', v_user.role,
      'total_active_seconds', v_user.total_active_seconds
    )
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_logout(p_token TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF p_token IS NOT NULL AND length(p_token) >= 20 THEN
    DELETE FROM public.portal_sessions WHERE token_hash = public._portal_hash_token(p_token);
  END IF;
  RETURN jsonb_build_object('ok', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_change_password(
  p_token TEXT,
  p_new_password TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
BEGIN
  v_user := public._portal_require_user(p_token);

  IF p_new_password IS NULL OR length(p_new_password) < 4 OR length(p_new_password) > 100 THEN
    RAISE EXCEPTION 'Yeni parola en az 4 karakter olmalıdır.';
  END IF;

  UPDATE public.portal_users
  SET password_hash = extensions.crypt(p_new_password, extensions.gen_salt('bf'))
  WHERE id = v_user.id;

  -- Diğer oturumları geçersiz kıl
  DELETE FROM public.portal_sessions
  WHERE user_id = v_user.id AND token_hash <> public._portal_hash_token(p_token);

  RETURN jsonb_build_object('ok', true);
END;
$$;

-- =====================================================================
-- 6. GENEL PORTAL VERİSİ (Oyunlar, Planlar, Kaynaklar, Takip, Söz Hakkı)
-- =====================================================================

CREATE OR REPLACE FUNCTION public.portal_get_public_state()
RETURNS JSONB
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT jsonb_build_object(
    'data', COALESCE((SELECT data FROM public.portal_state WHERE id = 1), '{}'::jsonb),
    'teacher_username', COALESCE((SELECT username FROM public.portal_users WHERE role = 'admin' ORDER BY created_at ASC LIMIT 1), 'burak'),
    'updated_at', (SELECT updated_at FROM public.portal_state WHERE id = 1)
  );
$$;

CREATE OR REPLACE FUNCTION public.portal_save_state(
  p_token TEXT,
  p_data JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
BEGIN
  v_user := public._portal_require_user(p_token);
  IF v_user.role <> 'admin' THEN
    RAISE EXCEPTION 'Bu işlem yalnızca yönetici (öğretmen) tarafından yapılabilir.';
  END IF;

  INSERT INTO public.portal_state (id, data, updated_at)
  VALUES (1, COALESCE(p_data, '{}'::jsonb), NOW())
  ON CONFLICT (id) DO UPDATE
    SET data = EXCLUDED.data,
        updated_at = NOW();

  RETURN jsonb_build_object('ok', true, 'updated_at', NOW());
END;
$$;

-- =====================================================================
-- 7. ÖĞRENCİ AKTİF SÜRE VE TIKLAMA / ETKİNLİK TAKİBİ
-- =====================================================================

CREATE OR REPLACE FUNCTION public.portal_heartbeat(
  p_token TEXT,
  p_seconds INTEGER DEFAULT 30
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
  v_add INTEGER;
  v_total BIGINT;
BEGIN
  v_user := public._portal_require_user(p_token);
  v_add := LEAST(GREATEST(COALESCE(p_seconds, 30), 5), 120);

  UPDATE public.portal_users
  SET total_active_seconds = total_active_seconds + v_add,
      last_seen_at = NOW()
  WHERE id = v_user.id
  RETURNING total_active_seconds INTO v_total;

  RETURN jsonb_build_object('ok', true, 'total_active_seconds', v_total);
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_log_activity(
  p_token TEXT,
  p_action_type TEXT,
  p_target TEXT DEFAULT '',
  p_detail TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
BEGIN
  v_user := public._portal_require_user(p_token);

  INSERT INTO public.portal_activity_logs (user_id, action_type, target, detail)
  VALUES (
    v_user.id,
    left(COALESCE(trim(p_action_type), 'etkinlik'), 60),
    left(COALESCE(trim(p_target), ''), 160),
    left(COALESCE(trim(p_detail), ''), 400)
  );

  UPDATE public.portal_users SET last_seen_at = NOW() WHERE id = v_user.id;

  RETURN jsonb_build_object('ok', true);
END;
$$;

-- Yalnızca Öğretmen: Kayıtlı tüm öğrenciler, aktif süreleri, tıklama & ödev özetleri
CREATE OR REPLACE FUNCTION public.portal_admin_get_students(p_token TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
BEGIN
  v_user := public._portal_require_user(p_token);
  IF v_user.role <> 'admin' THEN
    RAISE EXCEPTION 'Yetkisiz erişim.';
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(row_json ORDER BY created_at DESC)
    FROM (
      SELECT
        u.created_at,
        jsonb_build_object(
          'id', u.id,
          'username', u.username,
          'created_at', u.created_at,
          'last_seen_at', u.last_seen_at,
          'total_active_seconds', u.total_active_seconds,
          'activity_count', (SELECT count(*) FROM public.portal_activity_logs a WHERE a.user_id = u.id),
          'message_count', (SELECT count(*) FROM public.portal_messages m WHERE m.sender_id = u.id OR m.recipient_id = u.id),
          'submission_count', (SELECT count(*) FROM public.portal_homework_submissions s WHERE s.student_id = u.id)
        ) AS row_json
      FROM public.portal_users u
      WHERE u.role = 'student'
    ) t
  ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_admin_get_student_activity(
  p_token TEXT,
  p_student_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
BEGIN
  v_user := public._portal_require_user(p_token);
  IF v_user.role <> 'admin' THEN
    RAISE EXCEPTION 'Yetkisiz erişim.';
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(row_json ORDER BY created_at DESC)
    FROM (
      SELECT
        a.created_at,
        jsonb_build_object(
          'id', a.id,
          'user_id', a.user_id,
          'username', u.username,
          'action_type', a.action_type,
          'target', a.target,
          'detail', a.detail,
          'created_at', a.created_at
        ) AS row_json
      FROM public.portal_activity_logs a
      JOIN public.portal_users u ON u.id = a.user_id
      WHERE (p_student_id IS NULL OR a.user_id = p_student_id)
      ORDER BY a.created_at DESC
      LIMIT 150
    ) t
  ), '[]'::jsonb);
END;
$$;

-- =====================================================================
-- 8. MESAJLAŞMA (Öğrenci<->Öğretmen, Öğrenci<->Öğrenci, Metin + Dosya)
--    Öğrenciler arkadaş listesi göremez; tam kullanıcı adını yazmak zorundadır.
--    Öğretmen tüm öğrencileri ve aralarındaki tüm mesajları görebilir.
-- =====================================================================

CREATE OR REPLACE FUNCTION public.portal_send_message(
  p_token TEXT,
  p_recipient_username TEXT,
  p_body TEXT DEFAULT '',
  p_file_name TEXT DEFAULT NULL,
  p_file_mime TEXT DEFAULT NULL,
  p_file_base64 TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_sender public.portal_users;
  v_recipient public.portal_users;
  v_clean_body TEXT;
  v_file_id UUID;
  v_msg_id UUID;
BEGIN
  v_sender := public._portal_require_user(p_token);
  v_clean_body := trim(COALESCE(p_body, ''));

  IF length(v_clean_body) = 0 AND (p_file_base64 IS NULL OR length(p_file_base64) = 0) THEN
    RAISE EXCEPTION 'Lütfen bir mesaj yazın veya dosya ekleyin.';
  END IF;

  IF length(v_clean_body) > 4000 THEN
    RAISE EXCEPTION 'Mesaj en fazla 4000 karakter olabilir.';
  END IF;

  SELECT *
    INTO v_recipient
  FROM public.portal_users
  WHERE username_norm = lower(trim(COALESCE(p_recipient_username, '')))
  LIMIT 1;

  IF v_recipient.id IS NULL THEN
    RAISE EXCEPTION 'Bu kullanıcı adına sahip bir kullanıcı bulunamadı.';
  END IF;

  IF v_recipient.id = v_sender.id THEN
    RAISE EXCEPTION 'Kendinize mesaj gönderemezsiniz.';
  END IF;

  IF p_file_base64 IS NOT NULL AND length(p_file_base64) > 0 THEN
    v_file_id := public._portal_save_file(v_sender.id, 'message', p_file_name, p_file_mime, p_file_base64);
  END IF;

  INSERT INTO public.portal_messages (sender_id, recipient_id, body, file_id)
  VALUES (v_sender.id, v_recipient.id, v_clean_body, v_file_id)
  RETURNING id INTO v_msg_id;

  INSERT INTO public.portal_activity_logs (user_id, action_type, target, detail)
  VALUES (
    v_sender.id,
    'mesaj_gonderme',
    v_recipient.username,
    CASE WHEN v_file_id IS NOT NULL THEN 'Dosyalı mesaj gönderildi' ELSE 'Metin mesajı gönderildi' END
  );

  RETURN jsonb_build_object(
    'ok', true,
    'id', v_msg_id,
    'recipient', v_recipient.username
  );
END;
$$;

-- Kullanıcının kendi mesajları (Öğretmen ise tüm sistem mesajlarını görebilir)
CREATE OR REPLACE FUNCTION public.portal_get_messages(
  p_token TEXT,
  p_scope TEXT DEFAULT 'mine' -- 'mine' | 'all' (yalnızca admin)
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
  v_all BOOLEAN;
BEGIN
  v_user := public._portal_require_user(p_token);
  v_all := (v_user.role = 'admin' AND p_scope = 'all');

  RETURN COALESCE((
    SELECT jsonb_agg(row_json ORDER BY created_at DESC)
    FROM (
      SELECT
        m.created_at,
        jsonb_build_object(
          'id', m.id,
          'sender_id', m.sender_id,
          'sender_username', su.username,
          'sender_role', su.role,
          'recipient_id', m.recipient_id,
          'recipient_username', ru.username,
          'recipient_role', ru.role,
          'body', m.body,
          'file_id', m.file_id,
          'file_name', f.file_name,
          'file_size', f.file_size,
          'file_mime', f.mime_type,
          'created_at', m.created_at
        ) AS row_json
      FROM public.portal_messages m
      JOIN public.portal_users su ON su.id = m.sender_id
      JOIN public.portal_users ru ON ru.id = m.recipient_id
      LEFT JOIN public.portal_files f ON f.id = m.file_id
      WHERE v_all OR m.sender_id = v_user.id OR m.recipient_id = v_user.id
      ORDER BY m.created_at DESC
      LIMIT 300
    ) t
  ), '[]'::jsonb);
END;
$$;

-- =====================================================================
-- 9. DOSYALİ ÖDEV, ÖĞRENCİ TESLİMİ, NOTLANDIRMA VE ZAMAN KRİTERİ
-- =====================================================================

CREATE OR REPLACE FUNCTION public.portal_create_homework(
  p_token TEXT,
  p_title TEXT,
  p_subject TEXT,
  p_description TEXT DEFAULT '',
  p_deadline_at TIMESTAMPTZ DEFAULT NULL,
  p_file_name TEXT DEFAULT NULL,
  p_file_mime TEXT DEFAULT NULL,
  p_file_base64 TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
  v_file_id UUID;
  v_hw_id UUID;
BEGIN
  v_user := public._portal_require_user(p_token);
  IF v_user.role <> 'admin' THEN
    RAISE EXCEPTION 'Yalnızca öğretmen ödev ekleyebilir.';
  END IF;

  IF trim(COALESCE(p_title, '')) = '' OR trim(COALESCE(p_subject, '')) = '' THEN
    RAISE EXCEPTION 'Ödev başlığı ve ders alanı zorunludur.';
  END IF;

  IF p_file_base64 IS NOT NULL AND length(p_file_base64) > 0 THEN
    v_file_id := public._portal_save_file(v_user.id, 'homework', p_file_name, p_file_mime, p_file_base64);
  END IF;

  INSERT INTO public.portal_homeworks (created_by, title, subject, description, file_id, deadline_at, is_active)
  VALUES (
    v_user.id,
    left(trim(p_title), 140),
    left(trim(p_subject), 60),
    left(trim(COALESCE(p_description, '')), 2000),
    v_file_id,
    p_deadline_at,
    TRUE
  )
  RETURNING id INTO v_hw_id;

  RETURN jsonb_build_object('ok', true, 'id', v_hw_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_toggle_homework(
  p_token TEXT,
  p_homework_id UUID,
  p_is_active BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
BEGIN
  v_user := public._portal_require_user(p_token);
  IF v_user.role <> 'admin' THEN
    RAISE EXCEPTION 'Yalnızca öğretmen ödev durumunu değiştirebilir.';
  END IF;

  UPDATE public.portal_homeworks
  SET is_active = COALESCE(p_is_active, TRUE)
  WHERE id = p_homework_id;

  RETURN jsonb_build_object('ok', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_delete_homework(
  p_token TEXT,
  p_homework_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
BEGIN
  v_user := public._portal_require_user(p_token);
  IF v_user.role <> 'admin' THEN
    RAISE EXCEPTION 'Yalnızca öğretmen ödev silebilir.';
  END IF;

  DELETE FROM public.portal_homeworks WHERE id = p_homework_id;
  RETURN jsonb_build_object('ok', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_get_homeworks(p_token TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
  v_has_user BOOLEAN := FALSE;
BEGIN
  IF p_token IS NOT NULL AND length(p_token) >= 20 THEN
    BEGIN
      v_user := public._portal_require_user(p_token);
      v_has_user := TRUE;
    EXCEPTION WHEN OTHERS THEN
      v_has_user := FALSE;
    END;
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(row_json ORDER BY created_at DESC)
    FROM (
      SELECT
        h.created_at,
        jsonb_build_object(
          'id', h.id,
          'title', h.title,
          'subject', h.subject,
          'description', h.description,
          'file_id', h.file_id,
          'file_name', f.file_name,
          'file_size', f.file_size,
          'deadline_at', h.deadline_at,
          'is_active', h.is_active,
          'is_expired', (h.deadline_at IS NOT NULL AND h.deadline_at < NOW()),
          'effectively_active', (h.is_active AND (h.deadline_at IS NULL OR h.deadline_at >= NOW())),
          'created_at', h.created_at,
          'submission_count', CASE
            WHEN v_has_user AND v_user.role = 'admin'
            THEN (SELECT count(*) FROM public.portal_homework_submissions s WHERE s.homework_id = h.id)
            ELSE NULL
          END,
          'my_submission', CASE
            WHEN v_has_user AND v_user.role = 'student' THEN (
              SELECT jsonb_build_object(
                'id', s.id,
                'body', s.body,
                'file_id', s.file_id,
                'file_name', sf.file_name,
                'file_size', sf.file_size,
                'grade', s.grade,
                'feedback', s.feedback,
                'submitted_at', s.submitted_at,
                'graded_at', s.graded_at
              )
              FROM public.portal_homework_submissions s
              LEFT JOIN public.portal_files sf ON sf.id = s.file_id
              WHERE s.homework_id = h.id AND s.student_id = v_user.id
              LIMIT 1
            )
            ELSE NULL
          END
        ) AS row_json
      FROM public.portal_homeworks h
      LEFT JOIN public.portal_files f ON f.id = h.file_id
    ) t
  ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_submit_homework(
  p_token TEXT,
  p_homework_id UUID,
  p_body TEXT DEFAULT '',
  p_file_name TEXT DEFAULT NULL,
  p_file_mime TEXT DEFAULT NULL,
  p_file_base64 TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
  v_hw public.portal_homeworks;
  v_clean_body TEXT;
  v_file_id UUID;
BEGIN
  v_user := public._portal_require_user(p_token);
  IF v_user.role <> 'student' THEN
    RAISE EXCEPTION 'Ödev teslimi öğrenci hesapları içindir.';
  END IF;

  SELECT * INTO v_hw FROM public.portal_homeworks WHERE id = p_homework_id LIMIT 1;
  IF v_hw.id IS NULL THEN
    RAISE EXCEPTION 'Ödev bulunamadı.';
  END IF;

  IF NOT v_hw.is_active OR (v_hw.deadline_at IS NOT NULL AND v_hw.deadline_at < NOW()) THEN
    RAISE EXCEPTION 'Bu ödevin süresi dolmuş veya pasif hâle getirilmiş.';
  END IF;

  v_clean_body := left(trim(COALESCE(p_body, '')), 4000);
  IF length(v_clean_body) = 0 AND (p_file_base64 IS NULL OR length(p_file_base64) = 0) THEN
    RAISE EXCEPTION 'Ödev teslimi için metin yazın veya dosya yükleyin.';
  END IF;

  IF p_file_base64 IS NOT NULL AND length(p_file_base64) > 0 THEN
    v_file_id := public._portal_save_file(v_user.id, 'submission', p_file_name, p_file_mime, p_file_base64);
  END IF;

  INSERT INTO public.portal_homework_submissions (homework_id, student_id, body, file_id, submitted_at)
  VALUES (p_homework_id, v_user.id, v_clean_body, v_file_id, NOW())
  ON CONFLICT (homework_id, student_id) DO UPDATE
    SET body = EXCLUDED.body,
        file_id = COALESCE(EXCLUDED.file_id, public.portal_homework_submissions.file_id),
        submitted_at = NOW();

  INSERT INTO public.portal_activity_logs (user_id, action_type, target, detail)
  VALUES (
    v_user.id,
    'odev_teslim',
    v_hw.title,
    CASE WHEN v_file_id IS NOT NULL THEN 'Dosyalı ödev teslim edildi' ELSE 'Metin olarak ödev teslim edildi' END
  );

  RETURN jsonb_build_object('ok', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_admin_get_submissions(
  p_token TEXT,
  p_homework_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
BEGIN
  v_user := public._portal_require_user(p_token);
  IF v_user.role <> 'admin' THEN
    RAISE EXCEPTION 'Yetkisiz erişim.';
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(row_json ORDER BY submitted_at DESC)
    FROM (
      SELECT
        s.submitted_at,
        jsonb_build_object(
          'id', s.id,
          'homework_id', s.homework_id,
          'student_id', s.student_id,
          'student_username', u.username,
          'body', s.body,
          'file_id', s.file_id,
          'file_name', sf.file_name,
          'file_size', sf.file_size,
          'grade', s.grade,
          'feedback', s.feedback,
          'submitted_at', s.submitted_at,
          'graded_at', s.graded_at
        ) AS row_json
      FROM public.portal_homework_submissions s
      JOIN public.portal_users u ON u.id = s.student_id
      LEFT JOIN public.portal_files sf ON sf.id = s.file_id
      WHERE s.homework_id = p_homework_id
    ) t
  ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_admin_grade_submission(
  p_token TEXT,
  p_submission_id UUID,
  p_grade NUMERIC,
  p_feedback TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
BEGIN
  v_user := public._portal_require_user(p_token);
  IF v_user.role <> 'admin' THEN
    RAISE EXCEPTION 'Yalnızca öğretmen not verebilir.';
  END IF;

  IF p_grade IS NOT NULL AND (p_grade < 0 OR p_grade > 100) THEN
    RAISE EXCEPTION 'Not 0 ile 100 arasında olmalıdır.';
  END IF;

  UPDATE public.portal_homework_submissions
  SET grade = p_grade,
      feedback = left(trim(COALESCE(p_feedback, '')), 1000),
      graded_at = NOW()
  WHERE id = p_submission_id;

  RETURN jsonb_build_object('ok', true);
END;
$$;

-- =====================================================================
-- 10. YETKİ KONTROLLÜ DOSYA İNDİRME
-- =====================================================================

CREATE OR REPLACE FUNCTION public.portal_get_file(
  p_token TEXT,
  p_file_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user public.portal_users;
  v_file public.portal_files;
  v_allowed BOOLEAN := FALSE;
BEGIN
  v_user := public._portal_require_user(p_token);

  SELECT * INTO v_file FROM public.portal_files WHERE id = p_file_id LIMIT 1;
  IF v_file.id IS NULL THEN
    RAISE EXCEPTION 'Dosya bulunamadı.';
  END IF;

  -- Yönetici (öğretmen) veya dosya sahibi erişebilir
  IF v_user.role = 'admin' OR v_file.owner_id = v_user.id THEN
    v_allowed := TRUE;
  -- Ödev dosyalarına giriş yapan her öğrenci erişebilir
  ELSIF v_file.scope = 'homework' THEN
    v_allowed := TRUE;
  -- Mesaj dosyasına yalnızca gönderen veya alıcı erişebilir
  ELSIF v_file.scope = 'message' AND EXISTS (
    SELECT 1 FROM public.portal_messages m
    WHERE m.file_id = v_file.id AND (m.sender_id = v_user.id OR m.recipient_id = v_user.id)
  ) THEN
    v_allowed := TRUE;
  END IF;

  IF NOT v_allowed THEN
    RAISE EXCEPTION 'Bu dosyayı indirme yetkiniz yok.';
  END IF;

  RETURN jsonb_build_object(
    'file_name', v_file.file_name,
    'mime_type', v_file.mime_type,
    'file_size', v_file.file_size,
    'content_base64', v_file.content_base64
  );
END;
$$;

-- =====================================================================
-- 11. RPC ÇALIŞTIRMA İZİNLERİ (anon / authenticated)
-- =====================================================================

GRANT EXECUTE ON FUNCTION public.portal_register_student(TEXT, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_login(TEXT, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_logout(TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_change_password(TEXT, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_get_public_state() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_save_state(TEXT, JSONB) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_heartbeat(TEXT, INTEGER) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_log_activity(TEXT, TEXT, TEXT, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_admin_get_students(TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_admin_get_student_activity(TEXT, UUID) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_send_message(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_get_messages(TEXT, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_create_homework(TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_toggle_homework(TEXT, UUID, BOOLEAN) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_delete_homework(TEXT, UUID) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_get_homeworks(TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_submit_homework(TEXT, UUID, TEXT, TEXT, TEXT, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_admin_get_submissions(TEXT, UUID) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_admin_grade_submission(TEXT, UUID, NUMERIC, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_get_file(TEXT, UUID) TO anon, authenticated;
