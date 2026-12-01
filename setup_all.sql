-- منصة د. محمود فتحي: ملفات الإعداد بالترتيب (بدون كورس الفايب كودينج)
-- ⚠ ناقص الجداول الأساسية (profiles/subjects/courses/lessons...) — اقرأ README.md


-- ========== setup_v9.sql ==========
-- ============================================================
--  setup_v9.sql (محدّث) — جدول التقديمات بالأسماء الجديدة aa_edu_*
--  ✅ اتطبّق فعلًا على المشروع. آمن لو شغّلته تاني.
--  (الـ slug وربط المدرس بالمادة موجودين في setup_v13.sql، وتحسينات الدعم موجودة من قبل)
-- ============================================================

-- ---------- 3) التقديمات ----------
create table if not exists public.aa_edu_applications(
  id            bigint generated always as identity primary key,
  user_id       uuid not null default auth.uid() references auth.users(id) on delete cascade,
  kind          text not null check (kind in ('top_student','programmer','teacher','sport')),
  full_name     text not null check (char_length(full_name) between 3 and 80),
  phone         text,
  data          jsonb not null default '{}'::jsonb,
  terms_version text not null,
  terms_accepted boolean not null default false check (terms_accepted),
  accepted_at   timestamptz not null default now(),
  status        text not null default 'pending' check (status in ('pending','approved','rejected','withdrawn')),
  admin_note    text,
  reviewed_by   uuid,
  reviewed_at   timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
-- تقديم واحد نشط (قيد المراجعة أو مقبول) لكل نوع لكل مستخدم
create unique index if not exists aa_edu_app_one_active on public.aa_edu_applications(user_id, kind) where status in ('pending','approved');
create index if not exists aa_edu_app_status on public.aa_edu_applications(status, created_at desc);

alter table public.aa_edu_applications enable row level security;
drop policy if exists app_sel on public.aa_edu_applications;
create policy app_sel on public.aa_edu_applications for select to authenticated using (user_id = auth.uid() or public.edu_is_admin());
drop policy if exists app_ins on public.aa_edu_applications;
create policy app_ins on public.aa_edu_applications for insert to authenticated with check (user_id = auth.uid() and status = 'pending');
drop policy if exists app_upd_own on public.aa_edu_applications;
create policy app_upd_own on public.aa_edu_applications for update to authenticated
  using (user_id = auth.uid() and status = 'pending') with check (user_id = auth.uid());
drop policy if exists app_upd_admin on public.aa_edu_applications;
create policy app_upd_admin on public.aa_edu_applications for update to authenticated using (public.edu_is_admin()) with check (public.edu_is_admin());
drop policy if exists app_del_admin on public.aa_edu_applications;
create policy app_del_admin on public.aa_edu_applications for delete to authenticated using (public.edu_is_admin());
grant select, insert, update, delete on public.aa_edu_applications to authenticated;

-- الطالب مايقدرش يغيّر قرار الإدارة ولا الملاحظة؛ وكل تعديل يتسجّل وقته
create or replace function public.aa_edu_app_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.edu_is_admin() then
    if new.status is distinct from old.status then new.reviewed_by := auth.uid(); new.reviewed_at := now(); end if;
  else
    new.user_id := old.user_id; new.kind := old.kind; new.admin_note := old.admin_note;
    new.reviewed_by := old.reviewed_by; new.reviewed_at := old.reviewed_at;
    if new.status not in ('pending','withdrawn') then new.status := old.status; end if;
  end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists aa_edu_app_guard_t on public.aa_edu_applications;
create trigger aa_edu_app_guard_t before update on public.aa_edu_applications for each row execute function public.aa_edu_app_guard();

-- إشعار للطالب لما الإدارة تقبل أو ترفض
create or replace function public.aa_edu_app_notify() returns trigger language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if new.status is distinct from old.status and new.status in ('approved','rejected') then
    k := case new.kind when 'top_student' then 'طالب متفوق' when 'programmer' then 'مبرمج' when 'teacher' then 'مدرس' else 'سبورت' end;
    insert into public.aa_edu_notifications(user_id, title, body, link) values (
      new.user_id,
      case when new.status = 'approved' then 'تم قبول تقديمك كـ ' || k else 'بخصوص تقديمك كـ ' || k end,
      case when new.status = 'approved' then coalesce(nullif(new.admin_note,''), 'مبروك! هنتواصل معاك قريبًا.')
           else coalesce(nullif(new.admin_note,''), 'للأسف لم يتم قبول التقديم هذه المرة. تقدر تقدّم من جديد.') end,
      'profile#apply');
  end if;
  return new;
end $$;
drop trigger if exists aa_edu_app_notify_t on public.aa_edu_applications;
create trigger aa_edu_app_notify_t after update on public.aa_edu_applications for each row execute function public.aa_edu_app_notify();



-- ========== setup_v10.sql ==========
-- ============================================================
--  setup_v10.sql — نسخة المحتوى (بديل الـ Realtime / WebSocket)
--  شغّله مرة واحدة من Supabase → SQL Editor (آمن لو شغّلته أكتر من مرة)
--  كل تعديل على جداول المحتوى بيزوّد رقم جدوله تلقائيًا،
--  والموقع بيتابع الجدول ده بس عبر Realtime (لحظي)، ولو الاتصال وقع بيفحصه بطلب صغير كل 90 ثانية.
-- ============================================================
create table if not exists public.edu_content_version(
  tbl        text primary key,
  v          bigint not null default 1,
  updated_at timestamptz not null default now()
);

alter table public.edu_content_version enable row level security;
drop policy if exists ecv_read on public.edu_content_version;
create policy ecv_read on public.edu_content_version for select using (true);
grant select on public.edu_content_version to anon, authenticated;
-- الكتابة بس من الـ trigger (security definer) — مفيش صلاحية كتابة لأي مستخدم
revoke insert, update, delete on public.edu_content_version from anon, authenticated;

create or replace function public.edu_bump_version() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.edu_content_version(tbl, v) values (tg_table_name, 1)
  on conflict (tbl) do update set v = public.edu_content_version.v + 1, updated_at = now();
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array[
    'edu_books','edu_course_files','edu_course_solutions','edu_courses','edu_lessons',
    'edu_subjects','edu_teachers','edu_ads','edu_updates','edu_about','edu_quizzes','edu_quiz_questions'
  ] loop
    if to_regclass('public.'||t) is not null then
      insert into public.edu_content_version(tbl) values (t) on conflict (tbl) do nothing;
      execute format('drop trigger if exists edu_ver_%1$s on public.%1$I', t);
      execute format('create trigger edu_ver_%1$s after insert or update or delete on public.%1$I
                      for each statement execute function public.edu_bump_version()', t);
    end if;
  end loop;
end $$;

-- تفعيل Realtime على جدول النسخة فقط (اتصال واحد لكل طالب بدل متابعة 12 جدول)
do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='edu_content_version') then
    alter publication supabase_realtime add table public.edu_content_version;
  end if;
end $$;

-- setup_realtime.sql القديم مبقاش مطلوب (الموقع بقى يتابع edu_content_version بس).


-- ========== setup_v11.sql ==========
-- ============================================================
--  setup_v11.sql — (1) ترتيب الجداول في Table Editor  (2) عدّاد الطلاب + قفل التسجيل
--  شغّله مرة واحدة من Supabase → SQL Editor (آمن لو شغّلته أكتر من مرة).
--  ⚠ شغّله ثم ارفع ملفات الموقع الجديدة فورًا (الكود القديم بيدوّر على أسماء الجداول القديمة).
-- ============================================================

-- (1) كل جداول/Views المنصة (اللي بتبدأ بـ edu_) بتتسمّى aa_edu_... عشان تظهر في أول Table Editor.
--     كمان بيعدّل أسماء الجداول جوه أي دوال موجودة (الدوال بتخزّن الأسماء كنص ومبتتغيرش لوحدها).
do $$
declare r record; f record; t text; def text; nm text; olds text[] := '{}';
begin
  for r in select c.relname, c.relkind from pg_class c join pg_namespace n on n.oid=c.relnamespace
           where n.nspname='public' and c.relkind in ('r','p','v')
             and c.relname like 'edu\_%' and c.relname not like 'aa\_edu\_%' loop
    olds := olds || r.relname;
    if r.relkind='v' then execute format('alter view public.%I rename to %I', r.relname, 'aa_'||r.relname);
    else execute format('alter table public.%I rename to %I', r.relname, 'aa_'||r.relname); end if;
  end loop;

  if coalesce(array_length(olds,1),0) > 0 then
    for f in select p.oid from pg_proc p join pg_namespace n on n.oid=p.pronamespace
             where n.nspname='public' and p.prokind='f' loop
      def := pg_get_functiondef(f.oid); nm := def;
      foreach t in array olds loop
        nm := regexp_replace(nm, '\y'||t||'\y', 'aa_'||t, 'g');
      end loop;
      if nm <> def then execute nm; end if;
    end loop;

    if to_regclass('public.aa_edu_content_version') is not null then
      update public.aa_edu_content_version set tbl='aa_'||tbl where tbl like 'edu\_%';
    end if;
  end if;
end $$;

-- تريجرات نسخة المحتوى: شيل القديم وركّب بالأسماء الجديدة
do $$
declare r record; t text;
begin
  for r in select tg.tgname, c.relname from pg_trigger tg join pg_class c on c.oid=tg.tgrelid
           join pg_namespace n on n.oid=c.relnamespace
           where n.nspname='public' and not tg.tgisinternal and tg.tgname like 'edu\_ver\_%' loop
    execute format('drop trigger if exists %I on public.%I', r.tgname, r.relname);
  end loop;
  foreach t in array array[
    'aa_edu_books','aa_edu_course_files','aa_edu_course_solutions','aa_edu_courses','aa_edu_lessons',
    'aa_edu_subjects','aa_edu_teachers','aa_edu_ads','aa_edu_updates','aa_edu_about','aa_edu_quizzes','aa_edu_quiz_questions'
  ] loop
    if to_regclass('public.'||t) is not null then
      insert into public.aa_edu_content_version(tbl) values (t) on conflict (tbl) do nothing;
      execute format('create trigger edu_ver_%1$s after insert or update or delete on public.%1$I
                      for each statement execute function public.edu_bump_version()', t);
    end if;
  end loop;
end $$;

-- (2) إعدادات المنصة + حد التسجيل (غيّر الرقم من Table Editor → aa_edu_settings → signup_limit)
create table if not exists public.aa_edu_settings(key text primary key, value text not null);
alter table public.aa_edu_settings enable row level security;
revoke all on public.aa_edu_settings from anon, authenticated;
insert into public.aa_edu_settings(key, value) values ('signup_limit','150') on conflict (key) do nothing;

-- عدّاد عام (الصفحة الخارجية وصفحة التسجيل): عدد الطلاب + الحد
create or replace function public.edu_public_stats() returns json
language sql stable security definer set search_path = public, auth as $$
  select json_build_object(
    'n',   (select count(*) from auth.users where email like '%@academy-users.com'),
    'lim', coalesce((select value::int from public.aa_edu_settings where key='signup_limit'), 150));
$$;
grant execute on function public.edu_public_stats() to anon, authenticated;

-- قفل فعلي من السيرفر: أي حساب جديد بعد الحد بيترفض (مش بس إخفاء الزرار)
create or replace function public.edu_signup_guard() returns trigger
language plpgsql security definer set search_path = public, auth as $$
declare lim int; n int;
begin
  if new.email is null or new.email not like '%@academy-users.com' then return new; end if;
  select value::int into lim from public.aa_edu_settings where key='signup_limit';
  if lim is null then return new; end if;
  select count(*) into n from auth.users where email like '%@academy-users.com';
  if n >= lim then raise exception 'signup_closed'; end if;
  return new;
end $$;
drop trigger if exists edu_signup_guard_t on auth.users;
create trigger edu_signup_guard_t before insert on auth.users for each row execute function public.edu_signup_guard();

notify pgrst, 'reload schema';


-- ========== setup_v12.sql ==========
-- ============================================================
--  setup_v12.sql — قائمة الانتظار + أرقام ومدرسين حقيقيين للصفحة الخارجية
--  شغّله بعد setup_v11.sql (مرة واحدة، آمن لو اتشغّل تاني).
-- ============================================================

-- (1) قائمة الانتظار: لما التسجيل يتقفل، الطالب بيسيب اسمه ورقمه (من Table Editor → aa_edu_waitlist)
create table if not exists public.aa_edu_waitlist(
  id bigint generated always as identity primary key,
  name text not null,
  phone text not null unique,
  created_at timestamptz not null default now()
);
alter table public.aa_edu_waitlist enable row level security;
revoke all on public.aa_edu_waitlist from anon, authenticated;

create or replace function public.edu_join_waitlist(p_name text, p_phone text) returns json
language plpgsql security definer set search_path = public as $$
declare ph text := regexp_replace(coalesce(p_phone,''), '\D', '', 'g'); pos int;
begin
  if ph !~ '^01[0125][0-9]{8}$' then return json_build_object('ok', false, 'err', 'phone'); end if;
  if length(trim(coalesce(p_name,''))) < 2 then return json_build_object('ok', false, 'err', 'name'); end if;
  insert into public.aa_edu_waitlist(name, phone) values (left(trim(p_name), 60), ph) on conflict (phone) do nothing;
  select count(*) into pos from public.aa_edu_waitlist where id <= (select id from public.aa_edu_waitlist where phone = ph);
  return json_build_object('ok', true, 'pos', pos);
end $$;
grant execute on function public.edu_join_waitlist(text, text) to anon, authenticated;

-- (2) بيانات الصفحة الخارجية الحقيقية في طلب واحد: عدد الطلاب/الدروس/الاختبارات/المدرسين + المواد ومدرسينها (بصورهم)
create or replace function public.edu_public_home() returns json
language sql stable security definer set search_path = public, auth as $$
  select json_build_object(
    'n',        (select count(*) from auth.users where email like '%@academy-users.com'),
    'lim',      coalesce((select value::int from public.aa_edu_settings where key = 'signup_limit'), 150),
    'lessons',  (select count(*) from public.aa_edu_lessons),
    'courses',  (select count(*) from public.aa_edu_courses),
    'quizzes',  (select count(*) from public.aa_edu_quizzes),
    'teachers', (select count(*) from public.aa_edu_teachers),
    'subjects', coalesce((select json_agg(s order by s.sort) from (
        select sb.id, sb.name, sb.sort, sb.color, sb.icon,
          coalesce((select json_agg(json_build_object('name', t.name, 'image', t.image) order by t.id)
                    from public.aa_edu_teachers t
                    where sb.id = any(t.subject_ids)
                       or t.id in (select cv.teacher_id from public.aa_edu_courses_v cv where cv.subject_id = sb.id)),
                   '[]'::json) as teachers
        from public.aa_edu_subjects sb where sb.grade = 'prep3') s), '[]'::json));
$$;
grant execute on function public.edu_public_home() to anon, authenticated;

notify pgrst, 'reload schema';


-- ========== setup_v13.sql ==========
-- ============================================================
--  setup_v13.sql — إصلاح الحفظ + روابط نظيفة (مادة / درس / مدرس) + صلاحيات الأدمن
--  شغّله مرة واحدة من Supabase → SQL Editor بعد setup_v11.sql و setup_v12.sql
--  (آمن لو شغّلته أكتر من مرة). مش محتاج setup_admin_edit.sql تاني.
--
--  بيعمل إيه:
--   1) يضيف أعمدة slug / name_en / subject_ids لو ناقصة (ده سبب «تعذر الحفظ»)
--   2) يملأ الروابط: مادة = math ، درس = lesson-12 ، مدرس = اسمه بالإنجليزي أو اسمه معرّبًا أو عشوائي
--      => رابط الدرس يبقى: courses#course-math-lesson-12-mhmd-abrahym
--      => رابط المدرس يبقى: teachers?t=mhmd-abrahym
--   3) أي صف جديد بلا رابط يتولّد له رابط تلقائيًا (ومفيش تكرار)
--   4) يضمن إن حساب الأدمن يقدر يكتب في كل جداول المحتوى
--   5) يتأكد من إعداد حد التسجيل (150) ويفك أي قيد على طول وصف المدرس
-- ============================================================

-- ---------- 1) الأعمدة ----------
alter table public.aa_edu_subjects add column if not exists slug text;
alter table public.aa_edu_lessons  add column if not exists slug text;
alter table public.aa_edu_teachers add column if not exists slug text;
alter table public.aa_edu_teachers add column if not exists name_en text;
alter table public.aa_edu_teachers add column if not exists subject_ids int[] not null default '{}';

-- ---------- 2) دوال توليد الروابط ----------
-- تحويل الحروف العربية لإنجليزية (للروابط فقط)
create or replace function public.aa_edu_translit(t text) returns text
language plpgsql immutable as $$
declare r text := coalesce(t, '');
begin
  r := regexp_replace(r, '[\u064B-\u065F\u0640]', '', 'g');
  r := replace(r, 'ش', 'sh'); r := replace(r, 'خ', 'kh'); r := replace(r, 'ث', 'th');
  r := replace(r, 'ذ', 'dh'); r := replace(r, 'غ', 'gh');
  r := translate(r, 'اأإآبتجحدرزسصضطظعفقكلمنهوىيةؤئء', 'aaaabtghdrzssdtzafqklmnhwyyawy');
  r := trim(both '-' from regexp_replace(lower(r), '[^a-z0-9]+', '-', 'g'));
  return left(r, 40);
end $$;

-- تنضيف أي نص ليصلح رابطًا (حروف إنجليزية وأرقام وشرطات)
create or replace function public.aa_edu_clean_slug(t text) returns text
language sql immutable as $$
  select trim(both '-' from regexp_replace(lower(coalesce(t, '')), '[^a-z0-9]+', '-', 'g')) $$;

-- المواد: اسم إنجليزي معروف → وإلا اسمها معرّبًا → وإلا subject-ID
create or replace function public.aa_edu_subject_slug() returns trigger language plpgsql as $$
declare b text; s text; i int := 1;
begin
  b := public.aa_edu_clean_slug(new.slug);
  if b = '' or b ~ '^s?[0-9]+$' then
    b := case
      when new.name ilike '%رياضيات%' then 'math'
      when new.name ilike '%عربي%' then 'arabic'
      when new.name ilike '%انجليزي%' or new.name ilike '%إنجليزي%' or new.name ilike '%english%' then 'english'
      when new.name ilike '%علوم%' then 'science'
      when new.name ilike '%دراسات%' then 'social-studies'
      when new.name ilike '%حاسب%' then 'computer'
      when new.name ilike '%فرنس%' then 'french'
      when new.name ilike '%دين%' or new.name ilike '%إسلام%' then 'religion'
      else nullif(public.aa_edu_translit(new.name), '') end;
    b := coalesce(b, 'subject-' || new.id);
  end if;
  s := b;
  while exists (select 1 from public.aa_edu_subjects x where x.slug = s and x.id is distinct from new.id) loop
    i := i + 1; s := b || '-' || i;
  end loop;
  new.slug := s;
  return new;
end $$;

-- الدروس: lesson-ID (ثابت حتى لو اتغيّر الترتيب)، والأدمن يقدر يغيّره
create or replace function public.aa_edu_lesson_slug() returns trigger language plpgsql as $$
declare b text; s text; i int := 1;
begin
  b := public.aa_edu_clean_slug(new.slug);
  if b = '' or b ~ '^l?[0-9]+$' then b := 'lesson-' || new.id; end if;
  s := b;
  while exists (select 1 from public.aa_edu_lessons x where x.subject_id = new.subject_id and x.slug = s and x.id is distinct from new.id) loop
    i := i + 1; s := b || '-' || i;
  end loop;
  new.slug := s;
  return new;
end $$;

-- المدرسين: الاسم بالإنجليزي → وإلا الاسم العربي معرّبًا (من غير «مستر» وما بعد |) → وإلا عشوائي
create or replace function public.aa_edu_teacher_slug() returns trigger language plpgsql as $$
declare b text; s text; i int := 1; nm text;
begin
  b := public.aa_edu_clean_slug(new.slug);
  if b = '' or b ~ '^t?[0-9]+$' then
    b := public.aa_edu_clean_slug(new.name_en);
    if b = '' then
      nm := regexp_replace(split_part(coalesce(new.name, ''), '|', 1),
            '^\s*(مستر|ميستر|مس|الأستاذ|الاستاذ|أستاذ|استاذ|دكتور|د\.|أ\.)\s+', '');
      b := public.aa_edu_translit(nm);
    end if;
    if b = '' then b := 't-' || substr(md5(random()::text || clock_timestamp()::text), 1, 6); end if;
  end if;
  s := b;
  while exists (select 1 from public.aa_edu_teachers x where x.slug = s and x.id is distinct from new.id) loop
    i := i + 1; s := b || '-' || i;
  end loop;
  new.slug := s;
  return new;
end $$;

-- شيل التريجرات القديمة (بتاعة v9) وركّب الجديدة
drop trigger if exists edu_subjects_slug on public.aa_edu_subjects;
drop trigger if exists edu_lessons_slug  on public.aa_edu_lessons;
drop trigger if exists edu_teachers_slug on public.aa_edu_teachers;
drop trigger if exists aa_subjects_slug on public.aa_edu_subjects;
drop trigger if exists aa_lessons_slug  on public.aa_edu_lessons;
drop trigger if exists aa_teachers_slug on public.aa_edu_teachers;
create trigger aa_subjects_slug before insert or update of slug, name on public.aa_edu_subjects
  for each row execute function public.aa_edu_subject_slug();
create trigger aa_lessons_slug before insert or update of slug on public.aa_edu_lessons
  for each row execute function public.aa_edu_lesson_slug();
create trigger aa_teachers_slug before insert or update of slug, name_en on public.aa_edu_teachers
  for each row execute function public.aa_edu_teacher_slug();

-- ---------- 3) تعبئة الروابط الحالية (لو فاضية أو أرقام زي 2 / t2 / s3 / l11) ----------
do $$
declare r record;
begin
  for r in select id from public.aa_edu_subjects where coalesce(slug, '') = '' or slug ~ '^s?[0-9]+$' order by id loop
    update public.aa_edu_subjects set slug = '' where id = r.id;
  end loop;
  for r in select id from public.aa_edu_lessons where coalesce(slug, '') = '' or slug ~ '^l?[0-9]+$' order by id loop
    update public.aa_edu_lessons set slug = '' where id = r.id;
  end loop;
  for r in select id from public.aa_edu_teachers where coalesce(slug, '') = '' or slug ~ '^t?[0-9]+$' order by id loop
    update public.aa_edu_teachers set slug = '' where id = r.id;
  end loop;
end $$;

create unique index if not exists aa_edu_subjects_slug_u on public.aa_edu_subjects(slug);
create unique index if not exists aa_edu_lessons_slug_u  on public.aa_edu_lessons(subject_id, slug);
create unique index if not exists aa_edu_teachers_slug_u on public.aa_edu_teachers(slug);

-- المدرسين القدام: املأ موادهم من كورساتهم لو لسه فاضية
update public.aa_edu_teachers t set subject_ids = coalesce((
  select array_agg(distinct l.subject_id order by l.subject_id)
  from public.aa_edu_courses c join public.aa_edu_lessons l on l.id = c.lesson_id
  where c.teacher_id = t.id), '{}')
where cardinality(t.subject_ids) = 0;

-- ---------- 4) صلاحيات الأدمن للكتابة في جداول المحتوى ----------
create or replace function public.edu_is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.aa_edu_staff s where s.user_id = auth.uid() and s.role = 'admin') $$;

do $$
declare t text;
begin
  foreach t in array array[
    'aa_edu_subjects','aa_edu_lessons','aa_edu_teachers','aa_edu_courses','aa_edu_course_files',
    'aa_edu_course_solutions','aa_edu_ads','aa_edu_books','aa_edu_updates','aa_edu_about',
    'aa_edu_quizzes','aa_edu_quiz_questions'
  ] loop
    if to_regclass('public.' || t) is not null then
      execute format('alter table public.%I enable row level security', t);
      execute format('grant select, insert, update, delete on public.%I to authenticated', t);
      execute format('drop policy if exists aa_admin_all on public.%I', t);
      execute format('create policy aa_admin_all on public.%I for all to authenticated using (public.edu_is_admin()) with check (public.edu_is_admin())', t);
    end if;
  end loop;
end $$;

-- ---------- 5) قيود وإعدادات ----------
-- فك أي قيد (check) على طول وصف المدرس (الوصف الطويل كان بيفشل الحفظ)
do $$
declare c record;
begin
  for c in select conname from pg_constraint
           where conrelid = 'public.aa_edu_teachers'::regclass and contype = 'c'
             and pg_get_constraintdef(oid) ilike '%bio%' loop
    execute format('alter table public.aa_edu_teachers drop constraint %I', c.conname);
  end loop;
end $$;

-- حد التسجيل (غيّره من Table Editor → aa_edu_settings → signup_limit)
create table if not exists public.aa_edu_settings(key text primary key, value text not null);
alter table public.aa_edu_settings enable row level security;
revoke all on public.aa_edu_settings from anon, authenticated;
insert into public.aa_edu_settings(key, value) values ('signup_limit', '150') on conflict (key) do nothing;

notify pgrst, 'reload schema';

-- للتأكد: لازم الأرقام دي كلها 0
select
  (select count(*) from public.aa_edu_subjects where coalesce(slug, '') = '') as subjects_without_slug,
  (select count(*) from public.aa_edu_lessons  where coalesce(slug, '') = '') as lessons_without_slug,
  (select count(*) from public.aa_edu_teachers where coalesce(slug, '') = '') as teachers_without_slug;


-- ========== setup_v14.sql ==========
-- ============================================================
--  setup_v14.sql — إصلاح صفحة الدعم («تعذر التحميل، حدّث الصفحة»)
--  السبب: جدول aa_edu_tickets ناقص أعمدة rating / rating_note / closed_at
--  (كانت في setup_v9 على اسم الجدول القديم edu_tickets قبل ما يتغير الاسم)
--  شغّله مرة واحدة من Supabase → SQL Editor (آمن لو اتشغّل أكتر من مرة، ومش بيمسح أي بيانات)
-- ============================================================

alter table public.aa_edu_tickets add column if not exists rating smallint check (rating between 1 and 5);
alter table public.aa_edu_tickets add column if not exists rating_note text;
alter table public.aa_edu_tickets add column if not exists closed_at timestamptz;

-- وقت الإغلاق تلقائي (وإعادة الفتح بتمسحه)
create or replace function public.aa_edu_ticket_closed_at() returns trigger language plpgsql as $$
begin
  if new.status = 'closed' and old.status is distinct from 'closed' then new.closed_at := now();
  elsif new.status <> 'closed' then new.closed_at := null; end if;
  return new;
end $$;
drop trigger if exists aa_edu_ticket_closed_t on public.aa_edu_tickets;
create trigger aa_edu_ticket_closed_t before update on public.aa_edu_tickets
  for each row execute function public.aa_edu_ticket_closed_at();

-- حد أقصى 5 تذاكر مفتوحة للطالب (منع الإزعاج)
create or replace function public.aa_edu_ticket_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.aa_edu_tickets where user_id = new.user_id and status <> 'closed') >= 5 then
    raise exception 'عندك 5 تذاكر مفتوحة. انتظر الرد عليها أو أغلق ما انتهى.';
  end if;
  return new;
end $$;
drop trigger if exists aa_edu_ticket_limit_t on public.aa_edu_tickets;
create trigger aa_edu_ticket_limit_t before insert on public.aa_edu_tickets
  for each row execute function public.aa_edu_ticket_limit();

notify pgrst, 'reload schema';


-- ========== setup_v15.sql ==========
-- v15: حصر المدرس في دروس معيّنة (للأدمن فقط)
-- المدرس اللي lesson_ids بتاعته فاضية = يظهر في كل دروس مواده (زي ما كان).
-- المدرس اللي عنده دروس محددة = يظهر في اختيار المدرس عند إضافة محتوى للدروس دي بس.
alter table public.aa_edu_teachers add column if not exists lesson_ids int[] not null default '{}';

notify pgrst, 'reload schema';

-- للتأكد: لازم يرجّع صف واحد
select column_name, data_type from information_schema.columns
where table_schema = 'public' and table_name = 'aa_edu_teachers' and column_name = 'lesson_ids';


-- ========== setup_v16.sql ==========
-- v16: تصليح عدد الطلاب (الخارجي 22 مقابل الأدمن 9) + عدّاد الأدمن
-- السبب: 13 حساب دخول اتعمل من غير صف في aa_edu_profiles (والأدمن بيعرض الصفوف دي بس).
-- ✅ الملف ده اتطبّق فعلًا على المشروع — محفوظ هنا للتوثيق ولو احتجت تعيد تشغيله (آمن: مفيش فيه حذف ولا تعديل لبيانات موجودة).

-- 1) تريجر يعمل بروفايل الطالب تلقائيًا من السيرفر (حسابات @academy-users.com بس)
create or replace function public.aa_edu_profile_on_signup() returns trigger
language plpgsql security definer set search_path = public, auth as $$
begin
  begin
    insert into public.aa_edu_profiles(id, name, phone, grade)
    values (
      new.id,
      coalesce(nullif(btrim(new.raw_user_meta_data->>'name'), ''), 'طالب'),
      coalesce(nullif(btrim(new.raw_user_meta_data->>'phone'), ''), regexp_replace(split_part(new.email, '@', 1), '^u', '')),
      'prep3')
    on conflict (id) do nothing;
  exception when others then
    null;
  end;
  return new;
end $$;

drop trigger if exists aa_edu_profile_on_signup_t on auth.users;
create trigger aa_edu_profile_on_signup_t after insert on auth.users
  for each row when (new.email like '%@academy-users.com')
  execute function public.aa_edu_profile_on_signup();

-- 2) إنشاء البروفايلات الناقصة للحسابات الموجودة (إضافة فقط)
insert into public.aa_edu_profiles(id, name, phone, grade)
select u.id,
       coalesce(nullif(btrim(u.raw_user_meta_data->>'name'), ''), 'طالب'),
       coalesce(nullif(btrim(u.raw_user_meta_data->>'phone'), ''), regexp_replace(split_part(u.email, '@', 1), '^u', '')),
       'prep3'
from auth.users u
where u.email like '%@academy-users.com'
  and not exists (select 1 from public.aa_edu_profiles p where p.id = u.id)
on conflict (id) do nothing;

-- 3) عدّاد الأدمن في طلب واحد (الأدمن بس)
create or replace function public.aa_edu_cnt(t text, w text default '') returns bigint
language plpgsql stable security definer set search_path = public as $$
declare n bigint;
begin
  if to_regclass('public.' || t) is null then return null; end if;
  execute format('select count(*) from public.%I %s', t, w) into n;
  return n;
exception when others then return null;
end $$;
revoke all on function public.aa_edu_cnt(text, text) from public, anon, authenticated;

create or replace function public.edu_admin_counts() returns json
language sql stable security definer set search_path = public, auth as $$
  select case when public.edu_role() = 'admin' then json_build_object(
    'users',     (select count(*) from auth.users where email like '%@academy-users.com'),
    'courses',   public.aa_edu_cnt('aa_edu_courses'),
    'lessons',   public.aa_edu_cnt('aa_edu_lessons'),
    'teachers',  public.aa_edu_cnt('aa_edu_teachers'),
    'tickets',   public.aa_edu_cnt('aa_edu_tickets', 'where status = ''open'''),
    'questions', public.aa_edu_cnt('aa_edu_questions', 'where answer is null'),
    'apps',      public.aa_edu_cnt('aa_edu_applications', 'where status = ''pending''')
  ) end
$$;
revoke all on function public.edu_admin_counts() from public, anon;
grant execute on function public.edu_admin_counts() to authenticated;

notify pgrst, 'reload schema';


-- ========== setup_v17.sql ==========
-- ============================================================
--  setup_v17.sql — قسم «الفعاليات» (مواجهة 1 ضد 1 في نفس الدرس)
--  شغّله مرة واحدة من Supabase → SQL Editor (آمن لو شغّلته أكتر من مرة، مفيش فيه حذف لبيانات موجودة).
--  ⚠ شغّله قبل رفع الموقع الجديد.
--
--  الفكرة:  الطالب يختار درس عليه فعالية → السيستم يدوّر على طالب تاني في نفس الدرس
--           → 10 دقايق مراجعة (PDF) → امتحان 20 سؤال في 5 دقايق.
--           أول واحد يخلّص: وقت التاني المتبقي بيتقسم على 2.
--           الوقت لو خلص: الإجابات المحفوظة بس هي اللي بتتحسب والباقي = لم يُجب.
--           الأعلى درجة يكسب 50 نقطة (لو التعادل: الأسرع).
--  كل المنطق (الوقت، التصحيح، النقاط) على السيرفر، والإجابات الصح عمرها ما بتوصل للطالب قبل ما المواجهة تخلص.
-- ============================================================

-- ---------- 1) الجداول ----------
create table if not exists public.aa_edu_events(
  lesson_id   bigint primary key references public.aa_edu_lessons(id) on delete cascade,
  active      boolean not null default true,
  pdf_url     text,
  review_secs int not null default 600 check (review_secs between 30 and 3600),
  quiz_secs   int not null default 300 check (quiz_secs between 30 and 3600),
  created_at  timestamptz not null default now()
);

create table if not exists public.aa_edu_event_questions(
  id        bigint generated always as identity primary key,
  lesson_id bigint not null references public.aa_edu_lessons(id) on delete cascade,
  q         text not null check (char_length(q) between 2 and 600),
  options   jsonb not null,
  answer    int  not null check (answer between 0 and 5),
  created_at timestamptz not null default now()
);
create index if not exists aa_edu_evq_lesson on public.aa_edu_event_questions(lesson_id);

create table if not exists public.aa_edu_event_queue(
  user_id   uuid primary key references auth.users(id) on delete cascade,
  lesson_id bigint not null,
  seen      timestamptz not null default now()
);
create index if not exists aa_edu_evqueue_l on public.aa_edu_event_queue(lesson_id, seen);

create table if not exists public.aa_edu_matches(
  id          bigint generated always as identity primary key,
  lesson_id   bigint not null,
  status      text not null default 'review' check (status in ('review','quiz','done')),
  qids        bigint[] not null,
  review_ends timestamptz not null,
  quiz_secs   int not null,
  winner      uuid,
  awarded     boolean not null default false,
  created_at  timestamptz not null default now(),
  resolved_at timestamptz
);
create index if not exists aa_edu_matches_open on public.aa_edu_matches(status) where status <> 'done';

create table if not exists public.aa_edu_match_players(
  match_id    bigint not null references public.aa_edu_matches(id) on delete cascade,
  user_id     uuid   not null references auth.users(id) on delete cascade,
  answers     jsonb  not null default '{}'::jsonb,   -- {"0":2,"1":0,...}  رقم السؤال → رقم الاختيار
  score       int,
  deadline    timestamptz,
  finished_at timestamptz,
  primary key (match_id, user_id)
);
create index if not exists aa_edu_mp_user on public.aa_edu_match_players(user_id, match_id desc);

-- ---------- 2) الصلاحيات: الطالب مفيش له وصول مباشر، كله عن طريق الدوال ----------
alter table public.aa_edu_events          enable row level security;
alter table public.aa_edu_event_questions enable row level security;
alter table public.aa_edu_event_queue     enable row level security;
alter table public.aa_edu_matches         enable row level security;
alter table public.aa_edu_match_players   enable row level security;

revoke all on public.aa_edu_events, public.aa_edu_event_questions, public.aa_edu_event_queue,
              public.aa_edu_matches, public.aa_edu_match_players from anon, authenticated;

drop policy if exists aa_admin_all on public.aa_edu_events;
create policy aa_admin_all on public.aa_edu_events for all to authenticated using (public.edu_is_admin()) with check (public.edu_is_admin());
drop policy if exists aa_admin_all on public.aa_edu_event_questions;
create policy aa_admin_all on public.aa_edu_event_questions for all to authenticated using (public.edu_is_admin()) with check (public.edu_is_admin());
drop policy if exists aa_admin_sel on public.aa_edu_matches;
create policy aa_admin_sel on public.aa_edu_matches for select to authenticated using (public.edu_is_admin());
drop policy if exists aa_admin_sel on public.aa_edu_match_players;
create policy aa_admin_sel on public.aa_edu_match_players for select to authenticated using (public.edu_is_admin());

grant select, insert, update, delete on public.aa_edu_events, public.aa_edu_event_questions to authenticated;
grant select on public.aa_edu_matches, public.aa_edu_match_players to authenticated;

-- ---------- 3) النقاط (50 للفايز) ----------
-- ⚠ ملف إنشاء aa_edu_points_log / edu_award مش ضمن ملفات الـ SQL المرفوعة، فالدالة دي دفاعية:
--   بتسجّل في السجل لو الأعمدة مطابقة، وبتزوّد points في البروفايل مرة واحدة بس (حتى لو عندك تريجر بيزوّدها).
create or replace function public.aa_edu_event_award(p_user uuid, p_match bigint, p_amount int default 50) returns void
language plpgsql security definer set search_path = public as $$
declare b int; a int;
begin
  select points into b from public.aa_edu_profiles where id = p_user;
  begin
    insert into public.aa_edu_points_log(user_id, reason, ref, amount) values (p_user, 'event', p_match::text, p_amount);
  exception when others then null;
  end;
  select points into a from public.aa_edu_profiles where id = p_user;
  if a is not distinct from b then
    update public.aa_edu_profiles set points = coalesce(points, 0) + p_amount where id = p_user;
  end if;
end $$;
revoke all on function public.aa_edu_event_award(uuid, bigint, int) from public, anon, authenticated;

-- ---------- 4) محرّك المواجهة (بيتنفّذ تلقائيًا مع أي طلب من أي لاعب) ----------
create or replace function public.aa_edu_match_tick(p_match bigint) returns void
language plpgsql security definer set search_path = public as $$
declare m public.aa_edu_matches; r record; sc int; w uuid; n_open int; a record; b record;
begin
  select * into m from public.aa_edu_matches where id = p_match for update;
  if not found or m.status = 'done' then return; end if;

  if m.status = 'review' and now() >= m.review_ends then
    update public.aa_edu_matches set status = 'quiz' where id = m.id;
    update public.aa_edu_match_players set deadline = m.review_ends + make_interval(secs => m.quiz_secs) where match_id = m.id;
    m.status := 'quiz';
  end if;
  if m.status <> 'quiz' then return; end if;

  -- اللي وقته خلص: بنقفل إجاباته المحفوظة لحد دلوقتي
  update public.aa_edu_match_players set finished_at = deadline
   where match_id = m.id and finished_at is null and deadline <= now();

  select count(*) into n_open from public.aa_edu_match_players where match_id = m.id and finished_at is null;
  if n_open > 0 then return; end if;

  -- التصحيح: الإجابة الغلط أو اللي ما اتجاوبتش = صفر
  for r in select * from public.aa_edu_match_players where match_id = m.id loop
    select count(*) into sc
      from unnest(m.qids) with ordinality as t(qid, i)
      join public.aa_edu_event_questions q on q.id = t.qid
     where (r.answers ->> ((t.i - 1)::text)) = q.answer::text;
    update public.aa_edu_match_players set score = sc where match_id = m.id and user_id = r.user_id;
  end loop;

  select * into a from public.aa_edu_match_players where match_id = m.id order by user_id limit 1;
  select * into b from public.aa_edu_match_players where match_id = m.id order by user_id desc limit 1;
  select * into a from public.aa_edu_match_players where match_id = m.id and user_id = a.user_id;
  select * into b from public.aa_edu_match_players where match_id = m.id and user_id = b.user_id;

  w := null;
  if a.user_id <> b.user_id then
    if a.score > b.score then w := a.user_id;
    elsif b.score > a.score then w := b.user_id;
    elsif a.finished_at < b.finished_at then w := a.user_id;      -- تعادل في الدرجة: الأسرع يكسب
    elsif b.finished_at < a.finished_at then w := b.user_id;
    end if;
  end if;

  update public.aa_edu_matches set status = 'done', winner = w, resolved_at = now() where id = m.id;
  -- نقاط الفوز بس لو الفايز جاوب صح على سؤال على الأقل (بيمنع كسب نقاط من مواجهة محدش لعبها)
  if w is not null and not m.awarded and (select score from public.aa_edu_match_players where match_id = m.id and user_id = w) > 0 then
    perform public.aa_edu_event_award(w, m.id, 50);
    update public.aa_edu_matches set awarded = true where id = m.id;
  end if;
end $$;
revoke all on function public.aa_edu_match_tick(bigint) from public, anon, authenticated;

-- ---------- 5) الدوال اللي بيناديها الموقع ----------
-- قايمة الدروس اللي عليها فعاليات (لازم 20 سؤال على الأقل) + كام واحد مستني في كل درس
create or replace function public.edu_event_list() returns json
language plpgsql stable security definer set search_path = public as $$
declare me bigint;
begin
  if auth.uid() is null then return '[]'::json; end if;
  return coalesce((
    select json_agg(json_build_object(
      'lesson_id', e.lesson_id, 'title', l.title, 'subject_id', l.subject_id, 'unit', l.unit,
      'review_secs', e.review_secs, 'quiz_secs', e.quiz_secs,
      'waiting', (select count(*) from public.aa_edu_event_queue z where z.lesson_id = e.lesson_id and z.seen > now() - interval '20 seconds' and z.user_id <> auth.uid())
    ) order by l.subject_id, l.sort, l.id)
    from public.aa_edu_events e join public.aa_edu_lessons l on l.id = e.lesson_id
    where e.active and (select count(*) from public.aa_edu_event_questions q where q.lesson_id = e.lesson_id) >= 20
  ), '[]'::json);
end $$;

-- دخول الطابور / إيجاد خصم. الموقع بيناديها كل ~3 ثواني وهو مستني (idempotent)
create or replace function public.edu_event_join(p_lesson bigint) returns json
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); ev public.aa_edu_events; mid bigint; opp uuid; ids bigint[];
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  if exists (select 1 from public.aa_edu_profiles where id = uid and coalesce(banned, false)) then raise exception 'banned'; end if;

  -- عنده مواجهة شغالة؟ كمّل فيها
  for mid in select mp.match_id from public.aa_edu_match_players mp join public.aa_edu_matches m on m.id = mp.match_id
              where mp.user_id = uid and m.status <> 'done' and m.created_at > now() - interval '3 hours' order by mp.match_id desc loop
    perform public.aa_edu_match_tick(mid);
    if (select status from public.aa_edu_matches where id = mid) <> 'done' then
      delete from public.aa_edu_event_queue where user_id = uid;
      return json_build_object('match_id', mid);
    end if;
  end loop;

  select * into ev from public.aa_edu_events where lesson_id = p_lesson and active;
  if not found then raise exception 'event_not_found'; end if;
  if (select count(*) from public.aa_edu_event_questions where lesson_id = p_lesson) < 20 then raise exception 'event_not_ready'; end if;

  -- بنمسح أي طابور قديم له، وندوّر على خصم لسه بيستنى
  delete from public.aa_edu_event_queue where user_id = uid;
  select user_id into opp from public.aa_edu_event_queue
   where lesson_id = p_lesson and user_id <> uid and seen > now() - interval '20 seconds'
     and not exists (select 1 from public.aa_edu_match_players mp2 join public.aa_edu_matches m2 on m2.id = mp2.match_id
                      where mp2.user_id = aa_edu_event_queue.user_id and m2.status <> 'done' and m2.created_at > now() - interval '3 hours')
   order by seen limit 1 for update skip locked;

  if opp is null then
    insert into public.aa_edu_event_queue(user_id, lesson_id, seen) values (uid, p_lesson, now())
      on conflict (user_id) do update set lesson_id = excluded.lesson_id, seen = now();
    return json_build_object('waiting', true);
  end if;

  delete from public.aa_edu_event_queue where user_id = opp;
  select array_agg(id) into ids from (select id from public.aa_edu_event_questions where lesson_id = p_lesson order by random() limit 20) s;
  insert into public.aa_edu_matches(lesson_id, qids, review_ends, quiz_secs)
    values (p_lesson, ids, now() + make_interval(secs => ev.review_secs), ev.quiz_secs) returning id into mid;
  insert into public.aa_edu_match_players(match_id, user_id) values (mid, uid), (mid, opp);
  return json_build_object('match_id', mid);
end $$;

-- بيتنادى وهو مستني: يجدّد وجوده في الطابور أو يرجّع المواجهة لو خصم لقاه
create or replace function public.edu_event_poll(p_lesson bigint) returns json
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); mid bigint;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  select mp.match_id into mid from public.aa_edu_match_players mp join public.aa_edu_matches m on m.id = mp.match_id
   where mp.user_id = uid and m.status <> 'done' and m.created_at > now() - interval '3 hours' order by mp.match_id desc limit 1;
  if mid is not null then
    delete from public.aa_edu_event_queue where user_id = uid;
    return json_build_object('match_id', mid);
  end if;
  return public.edu_event_join(p_lesson);   -- بيجدّد وجوده في الطابور وبيحاول يلاقي خصم (لو اتنين دخلوا في نفس اللحظة)
end $$;

create or replace function public.edu_event_leave() returns void
language sql security definer set search_path = public as $$
  delete from public.aa_edu_event_queue where user_id = auth.uid();
$$;

-- حالة المواجهة كاملة (الموقع بيسأل عنها كل ثانيتين). مفيش فيها إجابات صح إلا بعد ما المواجهة تخلص.
create or replace function public.edu_event_state(p_match bigint) returns json
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); m public.aa_edu_matches; me public.aa_edu_match_players; op public.aa_edu_match_players;
        ev public.aa_edu_events; qs json; res json := null; oname text; ttl text;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  select * into me from public.aa_edu_match_players where match_id = p_match and user_id = uid;
  if not found then raise exception 'not_in_match'; end if;
  perform public.aa_edu_match_tick(p_match);
  select * into m  from public.aa_edu_matches where id = p_match;
  select * into me from public.aa_edu_match_players where match_id = p_match and user_id = uid;
  select * into op from public.aa_edu_match_players where match_id = p_match and user_id <> uid;
  select * into ev from public.aa_edu_events where lesson_id = m.lesson_id;
  select split_part(btrim(coalesce(name, 'طالب')), ' ', 1) into oname from public.aa_edu_profiles where id = op.user_id;
  select title into ttl from public.aa_edu_lessons where id = m.lesson_id;

  if m.status = 'quiz' and me.finished_at is null then
    select json_agg(json_build_object('i', t.i - 1, 'q', q.q, 'options', q.options) order by t.i)
      into qs from unnest(m.qids) with ordinality as t(qid, i) join public.aa_edu_event_questions q on q.id = t.qid;
  elsif m.status = 'done' then
    select json_agg(json_build_object('i', t.i - 1, 'q', q.q, 'options', q.options, 'answer', q.answer) order by t.i)
      into qs from unnest(m.qids) with ordinality as t(qid, i) join public.aa_edu_event_questions q on q.id = t.qid;
    res := json_build_object(
      'my_score', me.score, 'opp_score', op.score, 'win', m.winner = uid, 'draw', m.winner is null,
      'rank', case when m.winner is null then 0 when m.winner = uid then 1 else 2 end,
      'points', case when m.winner = uid and m.awarded then 50 else 0 end,
      'my_time', extract(epoch from (me.finished_at - m.review_ends))::int,
      'opp_time', extract(epoch from (op.finished_at - m.review_ends))::int);
  end if;

  return json_build_object(
    'status', m.status, 'lesson', ttl, 'pdf', ev.pdf_url, 'total', cardinality(m.qids),
    'now', (extract(epoch from now()) * 1000)::bigint,
    'review_ends', (extract(epoch from m.review_ends) * 1000)::bigint,
    'my_deadline', (extract(epoch from me.deadline) * 1000)::bigint,
    'opp_deadline', (extract(epoch from op.deadline) * 1000)::bigint,
    'me_finished', me.finished_at is not null,
    'opp_name', coalesce(oname, 'منافس'), 'opp_finished', op.finished_at is not null,
    'answers', case when m.status = 'review' then '{}'::jsonb else me.answers end,
    'questions', qs, 'result', res);
end $$;

create or replace function public.edu_event_answer(p_match bigint, p_idx int, p_choice int) returns json
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); m public.aa_edu_matches; me public.aa_edu_match_players;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  perform public.aa_edu_match_tick(p_match);
  select * into m from public.aa_edu_matches where id = p_match;
  select * into me from public.aa_edu_match_players where match_id = p_match and user_id = uid for update;
  if not found or m.status <> 'quiz' or me.finished_at is not null then return json_build_object('ok', false); end if;
  if p_idx < 0 or p_idx >= cardinality(m.qids) or p_choice < 0 or p_choice > 5 then return json_build_object('ok', false); end if;
  update public.aa_edu_match_players set answers = jsonb_set(answers, array[p_idx::text], to_jsonb(p_choice), true)
   where match_id = p_match and user_id = uid;
  return json_build_object('ok', true);
end $$;

-- «خلّصت»: وقت الخصم المتبقي بيتقسم على 2
create or replace function public.edu_event_finish(p_match bigint) returns json
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); m public.aa_edu_matches; me public.aa_edu_match_players;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  perform public.aa_edu_match_tick(p_match);
  select * into m from public.aa_edu_matches where id = p_match;
  select * into me from public.aa_edu_match_players where match_id = p_match and user_id = uid for update;
  if not found then raise exception 'not_in_match'; end if;
  if m.status = 'quiz' and me.finished_at is null then
    update public.aa_edu_match_players set finished_at = now() where match_id = p_match and user_id = uid;
    update public.aa_edu_match_players
       set deadline = now() + (deadline - now()) / 2
     where match_id = p_match and user_id <> uid and finished_at is null and deadline > now();
    perform public.aa_edu_match_tick(p_match);
  end if;
  return json_build_object('ok', true);
end $$;

-- سجل مواجهات الطالب (آخر 15)
create or replace function public.edu_event_history() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(x order by x.id desc), '[]'::json) from (
    select m.id, l.title, mp.score as my_score, op.score as opp_score,
           case when m.winner is null then 0 when m.winner = auth.uid() then 1 else 2 end as rank,
           m.resolved_at
      from public.aa_edu_match_players mp
      join public.aa_edu_matches m on m.id = mp.match_id and m.status = 'done'
      join public.aa_edu_match_players op on op.match_id = m.id and op.user_id <> mp.user_id
      join public.aa_edu_lessons l on l.id = m.lesson_id
     where mp.user_id = auth.uid() order by m.id desc limit 15) x
$$;

revoke all on function public.edu_event_list(), public.edu_event_join(bigint), public.edu_event_poll(bigint), public.edu_event_leave(),
  public.edu_event_state(bigint), public.edu_event_answer(bigint, int, int), public.edu_event_finish(bigint), public.edu_event_history() from public, anon;
grant execute on function public.edu_event_list(), public.edu_event_join(bigint), public.edu_event_poll(bigint), public.edu_event_leave(),
  public.edu_event_state(bigint), public.edu_event_answer(bigint, int, int), public.edu_event_finish(bigint), public.edu_event_history() to authenticated;

notify pgrst, 'reload schema';


-- ========== setup_v18.sql ==========
-- ============================================================
--  setup_v18.sql — الشاشة الرئيسية الجديدة
--    1) ترتيب الطلاب حسب النقاط  (edu_leaderboard)
--    2) جدول المذاكرة الأسبوعي الخاص بكل طالب (aa_edu_schedule)
--  شغّله مرة واحدة من Supabase → SQL Editor (آمن لو شغّلته أكتر من مرة، مفيش فيه حذف لبيانات موجودة).
--  ⚠ لو متشغّلش: الموقع هيشتغل عادي — الترتيب هيظهر "غير متاح"، والجدول هيتحفظ على جهاز الطالب بس.
-- ============================================================

-- ---------- 1) ترتيب الطلاب ----------
-- بيرجّع أول 10 + ترتيب الطالب الحالي (الاسم الأول والنقاط بس — مفيش أرقام تليفونات ولا بيانات حساسة).
-- المحظورين مش بيظهروا في الترتيب.
create or replace function public.edu_leaderboard() returns json
language sql stable security definer set search_path = public as $$
  with r as (
    select p.id,
           split_part(btrim(coalesce(nullif(p.name, ''), 'طالب')), ' ', 1) as nm,
           coalesce(p.points, 0) as pts,
           row_number() over (order by coalesce(p.points, 0) desc, p.created_at asc, p.id) as rk
    from public.aa_edu_profiles p
    where not coalesce(p.banned, false)
  )
  select json_build_object(
    'total', (select count(*) from r),
    'me',    (select json_build_object('rank', rk, 'points', pts) from r where id = auth.uid()),
    'top',   coalesce((select json_agg(json_build_object('rank', rk, 'name', nm, 'points', pts, 'me', id = auth.uid()) order by rk)
                       from r where rk <= 10), '[]'::json)
  );
$$;
revoke all on function public.edu_leaderboard() from public, anon;
grant execute on function public.edu_leaderboard() to authenticated;

-- ---------- 2) جدول المذاكرة ----------
create table if not exists public.aa_edu_schedule(
  id         bigint generated always as identity primary key,
  user_id    uuid   not null default auth.uid() references auth.users(id) on delete cascade,
  day        int    not null check (day between 0 and 6),          -- 0 = الأحد ... 6 = السبت (زي JavaScript getDay)
  tm         text   check (tm is null or tm ~ '^[0-2][0-9]:[0-5][0-9]$'),
  title      text   not null check (char_length(btrim(title)) between 1 and 80),
  subject_id bigint,
  done       boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists aa_edu_schedule_user on public.aa_edu_schedule(user_id);

alter table public.aa_edu_schedule enable row level security;

drop policy if exists aa_edu_schedule_own on public.aa_edu_schedule;
create policy aa_edu_schedule_own on public.aa_edu_schedule
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- حد أقصى 60 مهمة لكل طالب (منع التضخيم)
create or replace function public.aa_edu_schedule_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.aa_edu_schedule where user_id = new.user_id) >= 60 then
    raise exception 'schedule_limit';
  end if;
  return new;
end $$;
drop trigger if exists aa_edu_schedule_limit on public.aa_edu_schedule;
create trigger aa_edu_schedule_limit before insert on public.aa_edu_schedule
  for each row execute function public.aa_edu_schedule_limit();

grant select, insert, update, delete on public.aa_edu_schedule to authenticated;


-- ========== setup_v19.sql ==========
-- ============================================================
--  setup_v19.sql — قسم المجتمع: لايف + شات + غرفة صوتية + أدوات الإدارة
--  شغّله مرة واحدة من Supabase → SQL Editor (آمن لو شغّلته أكتر من مرة).
--  لازم يكون setup_v13.sql (دالة edu_is_admin) متشغّل قبله.
--  ⚠ لو متشغّلش: الموقع هيشتغل عادي وقسم المجتمع هيظهر "قريبًا".
-- ============================================================

-- ---------- 1) إعدادات القسم (صف واحد) ----------
create table if not exists public.aa_edu_comm_settings(
  id           int primary key default 1 check (id = 1),
  chat_locked  boolean not null default false,          -- قفل الشات (الأدمن بس يكتب)
  voice_open   boolean not null default true,           -- فتح/قفل الغرفة الصوتية
  live_on      boolean not null default false,          -- في لايف شغّال دلوقتي؟
  live_title   text    not null default '',
  live_url     text    not null default '',             -- رابط لايف يوتيوب
  max_speakers int     not null default 6 check (max_speakers between 1 and 12),
  updated_at   timestamptz not null default now()
);
insert into public.aa_edu_comm_settings(id) values (1) on conflict do nothing;

-- ---------- 2) الكتم / الحظر / الطرد ----------
create table if not exists public.aa_edu_comm_restrict(
  user_id    uuid primary key references auth.users(id) on delete cascade,
  name       text,
  kind       text not null check (kind in ('mute','ban','kick')),
  until      timestamptz,                                -- null = دائم
  reason     text,
  created_at timestamptz not null default now()
);

-- ---------- 3) رسائل الشات ----------
create table if not exists public.aa_edu_comm_msgs(
  id         bigint generated always as identity primary key,
  user_id    uuid    not null references auth.users(id) on delete cascade,
  name       text    not null,
  body       text    not null check (char_length(body) between 1 and 500),
  pinned     boolean not null default false,
  is_admin   boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists aa_edu_comm_msgs_t on public.aa_edu_comm_msgs(id desc);

-- ---------- 4) أعضاء الغرفة الصوتية ----------
create table if not exists public.aa_edu_voice_members(
  user_id     uuid primary key references auth.users(id) on delete cascade,
  name        text    not null,
  is_admin    boolean not null default false,
  wants_speak boolean not null default false,            -- رافع إيده (طلب تحدّث)
  can_speak   boolean not null default false,            -- الأدمن وافق يتكلم
  muted       boolean not null default false,            -- الأدمن كاتمه
  joined_at   timestamptz not null default now(),
  last_seen   timestamptz not null default now()
);

-- ---------- 5) إشارات WebRTC (التوقيع) — الـ from_user بيتتحقق منه بالـ RLS فمينفعش يتزوّر ----------
create table if not exists public.aa_edu_voice_sig(
  id         bigint generated always as identity primary key,
  from_user  uuid not null default auth.uid(),
  to_user    uuid not null,
  sid        text not null,
  kind       text not null check (kind in ('offer','answer','cand')),
  side       text not null check (side in ('out','in')),
  payload    text not null check (char_length(payload) <= 12000),
  created_at timestamptz not null default now()
);
create index if not exists aa_edu_voice_sig_to on public.aa_edu_voice_sig(to_user, id);

-- ---------- 6) الصلاحيات (RLS) ----------
do $$
declare t text;
begin
  foreach t in array array['aa_edu_comm_settings','aa_edu_comm_restrict','aa_edu_comm_msgs','aa_edu_voice_members','aa_edu_voice_sig'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('revoke all on public.%I from anon', t);
  end loop;
end $$;

drop policy if exists comm_admin_all on public.aa_edu_comm_settings;
create policy comm_admin_all on public.aa_edu_comm_settings for all to authenticated using (public.edu_is_admin()) with check (public.edu_is_admin());
drop policy if exists comm_read on public.aa_edu_comm_settings;
create policy comm_read on public.aa_edu_comm_settings for select to authenticated using (true);

drop policy if exists comm_admin_all on public.aa_edu_comm_restrict;
create policy comm_admin_all on public.aa_edu_comm_restrict for all to authenticated using (public.edu_is_admin()) with check (public.edu_is_admin());
drop policy if exists comm_own on public.aa_edu_comm_restrict;
create policy comm_own on public.aa_edu_comm_restrict for select to authenticated using (user_id = auth.uid());

drop policy if exists comm_admin_all on public.aa_edu_comm_msgs;
create policy comm_admin_all on public.aa_edu_comm_msgs for all to authenticated using (public.edu_is_admin()) with check (public.edu_is_admin());
drop policy if exists comm_read on public.aa_edu_comm_msgs;
create policy comm_read on public.aa_edu_comm_msgs for select to authenticated using (true);

drop policy if exists comm_admin_all on public.aa_edu_voice_members;
create policy comm_admin_all on public.aa_edu_voice_members for all to authenticated using (public.edu_is_admin()) with check (public.edu_is_admin());
drop policy if exists comm_read on public.aa_edu_voice_members;
create policy comm_read on public.aa_edu_voice_members for select to authenticated using (true);

drop policy if exists sig_read on public.aa_edu_voice_sig;
create policy sig_read on public.aa_edu_voice_sig for select to authenticated using (to_user = auth.uid());
drop policy if exists sig_write on public.aa_edu_voice_sig;
create policy sig_write on public.aa_edu_voice_sig for insert to authenticated
  with check (from_user = auth.uid()
              and exists (select 1 from public.aa_edu_voice_members m
                          where m.user_id = auth.uid() and m.last_seen > now() - interval '3 minutes'));

-- ---------- 7) دوال مساعدة ----------
-- نوع القيد الشغّال على الطالب دلوقتي (ban / kick / mute) أو null
create or replace function public.aa_edu_comm_block(uid uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare k text;
begin
  if exists (select 1 from public.aa_edu_profiles where id = uid and coalesce(banned, false)) then return 'ban'; end if;
  select kind into k from public.aa_edu_comm_restrict where user_id = uid and (until is null or until > now());
  return k;
end $$;

create or replace function public.aa_edu_comm_name(uid uuid) returns text
language sql stable security definer set search_path = public as $$
  select split_part(btrim(coalesce(nullif(name, ''), 'طالب')), ' ', 1) from public.aa_edu_profiles where id = uid $$;

-- ---------- 8) الشات ----------
create or replace function public.comm_send(p_body text) returns json
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); b text := btrim(coalesce(p_body, '')); adm boolean; blk text; s record; last_t timestamptz; nid bigint;
begin
  if uid is null then raise exception 'auth'; end if;
  if b = '' or char_length(b) > 500 then raise exception 'bad_body'; end if;
  adm := public.edu_is_admin();
  select * into s from public.aa_edu_comm_settings where id = 1;
  if not adm then
    blk := public.aa_edu_comm_block(uid);
    if blk is not null then raise exception 'blocked_%', blk; end if;
    if s.chat_locked then raise exception 'locked'; end if;
    select max(created_at) into last_t from public.aa_edu_comm_msgs where user_id = uid;
    if last_t is not null and last_t > now() - interval '1500 milliseconds' then raise exception 'slow'; end if;
  end if;
  insert into public.aa_edu_comm_msgs(user_id, name, body, is_admin)
  values (uid, case when adm then 'الإدارة' else coalesce(public.aa_edu_comm_name(uid), 'طالب') end, b, adm)
  returning id into nid;
  return json_build_object('id', nid);
end $$;

-- ---------- 9) ملخص للشاشة الرئيسية ----------
create or replace function public.comm_summary() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'live_on',     (select live_on from public.aa_edu_comm_settings where id = 1),
    'live_title',  (select live_title from public.aa_edu_comm_settings where id = 1),
    'voice_open',  (select voice_open from public.aa_edu_comm_settings where id = 1),
    'chat_locked', (select chat_locked from public.aa_edu_comm_settings where id = 1),
    'voice_count', (select count(*) from public.aa_edu_voice_members where last_seen > now() - interval '120 seconds'),
    'last', coalesce((select json_agg(x order by x.id desc) from (
              select id, name, left(body, 80) as body, created_at
              from public.aa_edu_comm_msgs order by id desc limit 2) x), '[]'::json)
  ) $$;

-- ---------- 10) الغرفة الصوتية ----------
create or replace function public.aa_edu_voice_view() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'settings', (select json_build_object('voice_open', voice_open, 'max_speakers', max_speakers) from public.aa_edu_comm_settings where id = 1),
    'members',  coalesce((select json_agg(json_build_object(
                    'id', user_id, 'name', name, 'admin', is_admin, 'want', wants_speak,
                    'can', (can_speak or is_admin) and not muted, 'muted', muted and not is_admin)
                  order by is_admin desc, can_speak desc, joined_at)
                  from public.aa_edu_voice_members where last_seen > now() - interval '120 seconds'), '[]'::json)
  ) $$;

create or replace function public.voice_join() returns json
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); adm boolean; blk text; s record;
begin
  if uid is null then raise exception 'auth'; end if;
  adm := public.edu_is_admin();
  select * into s from public.aa_edu_comm_settings where id = 1;
  if not adm then
    if not s.voice_open then raise exception 'closed'; end if;
    blk := public.aa_edu_comm_block(uid);
    if blk in ('ban', 'kick') then raise exception 'blocked_%', blk; end if;
  end if;
  delete from public.aa_edu_voice_sig where created_at < now() - interval '5 minutes';
  delete from public.aa_edu_voice_members where last_seen < now() - interval '10 minutes';
  insert into public.aa_edu_voice_members(user_id, name, is_admin, can_speak)
  values (uid, case when adm then 'الإدارة' else coalesce(public.aa_edu_comm_name(uid), 'طالب') end, adm, adm)
  on conflict (user_id) do update set last_seen = now(), is_admin = excluded.is_admin, name = excluded.name;
  return public.aa_edu_voice_view();
end $$;

create or replace function public.voice_ping() returns json
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); adm boolean; blk text; s record;
begin
  if uid is null then raise exception 'auth'; end if;
  adm := public.edu_is_admin();
  select * into s from public.aa_edu_comm_settings where id = 1;
  if not adm then
    blk := public.aa_edu_comm_block(uid);
    if blk in ('ban', 'kick') then
      delete from public.aa_edu_voice_members where user_id = uid;
      raise exception 'blocked_%', blk;
    end if;
    if not s.voice_open then delete from public.aa_edu_voice_members where user_id = uid; raise exception 'closed'; end if;
  end if;
  update public.aa_edu_voice_members set last_seen = now() where user_id = uid;
  if not found then raise exception 'not_member'; end if;
  return public.aa_edu_voice_view();
end $$;

create or replace function public.voice_leave() returns void
language sql security definer set search_path = public as $$
  delete from public.aa_edu_voice_members where user_id = auth.uid() $$;

-- رفع/إنزال الإيد (طلب تحدّث). p_up=false بينزّل الإيد وبيخرّج الطالب من المنصة لو كان بيتكلم.
create or replace function public.voice_hand(p_up boolean) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if p_up and public.aa_edu_comm_block(uid) = 'mute' then raise exception 'blocked_mute'; end if;
  if p_up then
    update public.aa_edu_voice_members set wants_speak = true where user_id = uid and not is_admin;
  else
    update public.aa_edu_voice_members set wants_speak = false, can_speak = false where user_id = uid and not is_admin;
  end if;
end $$;

-- أوامر الأدمن على عضو في الغرفة: accept / deny / revoke / mute / unmute / kick / ban
create or replace function public.voice_admin(p_user uuid, p_act text, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare m record; n int; mx int;
begin
  if not public.edu_is_admin() then raise exception 'forbidden'; end if;
  select * into m from public.aa_edu_voice_members where user_id = p_user;
  if p_act in ('kick', 'ban') and m.user_id is null then
    -- مش في الغرفة: ممكن يتحظر برضه
    if p_act = 'kick' then return; end if;
  end if;
  if m.is_admin then raise exception 'target_admin'; end if;
  if p_act = 'accept' then
    if m.user_id is null then raise exception 'gone'; end if;
    if public.aa_edu_comm_block(p_user) = 'mute' then raise exception 'target_muted'; end if;
    select max_speakers into mx from public.aa_edu_comm_settings where id = 1;
    select count(*) into n from public.aa_edu_voice_members
      where can_speak and not is_admin and last_seen > now() - interval '120 seconds';
    if n >= mx and not m.can_speak then raise exception 'speakers_full'; end if;
    update public.aa_edu_voice_members set can_speak = true, wants_speak = false, muted = false where user_id = p_user;
  elsif p_act = 'deny' then
    update public.aa_edu_voice_members set wants_speak = false where user_id = p_user;
  elsif p_act = 'revoke' then
    update public.aa_edu_voice_members set can_speak = false, wants_speak = false, muted = false where user_id = p_user;
  elsif p_act = 'mute' then
    update public.aa_edu_voice_members set muted = true where user_id = p_user;
  elsif p_act = 'unmute' then
    update public.aa_edu_voice_members set muted = false where user_id = p_user;
  elsif p_act = 'kick' then
    insert into public.aa_edu_comm_restrict(user_id, name, kind, until, reason)
    values (p_user, m.name, 'kick', now() + interval '5 minutes', p_reason)
    on conflict (user_id) do update set kind = case when public.aa_edu_comm_restrict.kind = 'ban' then 'ban' else 'kick' end,
      until = case when public.aa_edu_comm_restrict.kind = 'ban' then public.aa_edu_comm_restrict.until else excluded.until end,
      reason = excluded.reason;
    delete from public.aa_edu_voice_members where user_id = p_user;
  elsif p_act = 'ban' then
    insert into public.aa_edu_comm_restrict(user_id, name, kind, until, reason)
    values (p_user, coalesce(m.name, public.aa_edu_comm_name(p_user)), 'ban', null, p_reason)
    on conflict (user_id) do update set kind = 'ban', until = null, reason = excluded.reason;
    delete from public.aa_edu_voice_members where user_id = p_user;
  else
    raise exception 'bad_act';
  end if;
end $$;

-- ---------- 11) أوامر الإدارة العامة ----------
-- delete / pin / unpin / clear | mute / ban / unrestrict | lock / unlock | voice_open / voice_close
-- mute_all / unmute_all (الغرفة الصوتية) | live (p_text=الرابط، p_reason=العنوان) / live_off | max_speakers (p_minutes=العدد)
create or replace function public.comm_admin(p_act text, p_user uuid default null, p_minutes int default null,
                                             p_reason text default null, p_id bigint default null, p_text text default null) returns void
language plpgsql security definer set search_path = public as $$
declare nm text; u text;
begin
  if not public.edu_is_admin() then raise exception 'forbidden'; end if;
  if p_act = 'delete' then
    delete from public.aa_edu_comm_msgs where id = p_id;
  elsif p_act = 'pin' then
    update public.aa_edu_comm_msgs set pinned = false where pinned;
    update public.aa_edu_comm_msgs set pinned = true where id = p_id;
  elsif p_act = 'unpin' then
    update public.aa_edu_comm_msgs set pinned = false where id = p_id;
  elsif p_act = 'clear' then
    delete from public.aa_edu_comm_msgs;
  elsif p_act in ('mute', 'ban') then
    if p_user is null then raise exception 'bad_user'; end if;
    if exists (select 1 from public.aa_edu_staff where user_id = p_user and role = 'admin') then raise exception 'target_admin'; end if;
    nm := public.aa_edu_comm_name(p_user);
    insert into public.aa_edu_comm_restrict(user_id, name, kind, until, reason)
    values (p_user, nm, p_act, case when coalesce(p_minutes, 0) > 0 then now() + make_interval(mins => p_minutes) end, p_reason)
    on conflict (user_id) do update set kind = excluded.kind, until = excluded.until, reason = excluded.reason, name = excluded.name, created_at = now();
    if p_act = 'ban' then
      delete from public.aa_edu_voice_members where user_id = p_user;
    else
      update public.aa_edu_voice_members set can_speak = false, wants_speak = false where user_id = p_user;
    end if;
  elsif p_act = 'unrestrict' then
    delete from public.aa_edu_comm_restrict where user_id = p_user;
  elsif p_act = 'lock' then
    update public.aa_edu_comm_settings set chat_locked = true, updated_at = now() where id = 1;
  elsif p_act = 'unlock' then
    update public.aa_edu_comm_settings set chat_locked = false, updated_at = now() where id = 1;
  elsif p_act = 'voice_open' then
    update public.aa_edu_comm_settings set voice_open = true, updated_at = now() where id = 1;
  elsif p_act = 'voice_close' then
    update public.aa_edu_comm_settings set voice_open = false, updated_at = now() where id = 1;
    delete from public.aa_edu_voice_members where not is_admin;
  elsif p_act = 'mute_all' then
    update public.aa_edu_voice_members set muted = true where not is_admin and can_speak;
  elsif p_act = 'unmute_all' then
    update public.aa_edu_voice_members set muted = false where not is_admin;
  elsif p_act = 'max_speakers' then
    update public.aa_edu_comm_settings set max_speakers = greatest(1, least(12, coalesce(p_minutes, 6))), updated_at = now() where id = 1;
  elsif p_act = 'live' then
    u := btrim(coalesce(p_text, ''));
    if u !~ '^https://(www\.|m\.)?(youtube\.com|youtu\.be|youtube-nocookie\.com)/' then raise exception 'bad_url'; end if;
    update public.aa_edu_comm_settings set live_on = true, live_url = u, live_title = left(btrim(coalesce(p_reason, '')), 120), updated_at = now() where id = 1;
  elsif p_act = 'live_off' then
    update public.aa_edu_comm_settings set live_on = false, updated_at = now() where id = 1;
  else
    raise exception 'bad_act';
  end if;
end $$;

-- ---------- 12) صلاحيات تنفيذ الدوال ----------
do $$
declare f text;
begin
  foreach f in array array[
    'comm_send(text)', 'comm_summary()', 'voice_join()', 'voice_ping()', 'voice_leave()', 'voice_hand(boolean)',
    'voice_admin(uuid,text,text)', 'comm_admin(text,uuid,integer,text,bigint,text)', 'aa_edu_voice_view()'
  ] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
revoke all on function public.aa_edu_comm_block(uuid) from public, anon, authenticated;
revoke all on function public.aa_edu_comm_name(uuid) from public, anon, authenticated;

-- ---------- 13) Realtime ----------
do $$
declare t text;
begin
  foreach t in array array['aa_edu_comm_msgs','aa_edu_comm_settings','aa_edu_comm_restrict','aa_edu_voice_members','aa_edu_voice_sig'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;


-- ========== setup_about.sql ==========
-- جدول صفحة «عن المنصة» (صف واحد فقط id = 1)
-- شغّل الملف مرة واحدة من Supabase → SQL Editor
create table if not exists public.edu_about(
  id int primary key default 1 check (id = 1),
  platform_title text,
  platform_text  text,
  name           text,
  role_title     text,
  bio            text,
  photo          text,
  experience     text,   -- كل خبرة في سطر
  page_url       text,   -- رابط صفحتك الرئيسية
  page_label     text,
  socials        text,   -- كل سطر: الاسم|الرابط
  updated_at     timestamptz default now()
);

alter table public.edu_about enable row level security;

drop policy if exists about_read on public.edu_about;
create policy about_read on public.edu_about for select using (true);

drop policy if exists about_admin_ins on public.edu_about;
create policy about_admin_ins on public.edu_about for insert to authenticated
  with check (exists (select 1 from public.edu_staff s where s.user_id = auth.uid() and s.role = 'admin'));

drop policy if exists about_admin_upd on public.edu_about;
create policy about_admin_upd on public.edu_about for update to authenticated
  using      (exists (select 1 from public.edu_staff s where s.user_id = auth.uid() and s.role = 'admin'))
  with check (exists (select 1 from public.edu_staff s where s.user_id = auth.uid() and s.role = 'admin'));

grant select on public.edu_about to anon, authenticated;
grant insert, update on public.edu_about to authenticated;

insert into public.edu_about(id) values (1) on conflict (id) do nothing;


-- ========== setup_realtime.sql ==========
-- تفعيل التحديث الفوري للمحتوى (Realtime)
-- شغّل الملف مرة واحدة من Supabase → SQL Editor
-- بيضيف جداول المحتوى لقناة supabase_realtime عشان أي تعديل من الأدمن يوصل للطلاب لحظتها.
-- (التغيير بيتبعت كإشارة بس والموقع بيعيد تحميل المحتوى مرة واحدة، مفيش polling)
do $$
declare t text;
begin
  foreach t in array array[
    'edu_books','edu_course_files','edu_course_solutions','edu_courses','edu_lessons',
    'edu_subjects','edu_teachers','edu_ads','edu_updates','edu_about','edu_quizzes','edu_quiz_questions'
  ] loop
    if to_regclass('public.'||t) is not null
       and not exists (select 1 from pg_publication_tables
                       where pubname='supabase_realtime' and schemaname='public' and tablename=t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;
