-- Personal lesson exceptions do not change shared room identity.
create table na04_private.lesson_settings (
 uid uuid not null references auth.users(id) on delete cascade,
 room_key text not null, settings jsonb not null, primary key(uid,room_key)
);
create table na04_private.write_limits (
 uid uuid not null references auth.users(id) on delete cascade,
 action text not null, bucket timestamptz not null, count integer not null,
 primary key(uid,action)
);
alter table na04_private.lesson_settings enable row level security;
alter table na04_private.write_limits enable row level security;
revoke all on na04_private.lesson_settings,na04_private.write_limits from public,anon,authenticated;
-- Retain independent conversation messages when an author removes a review.
alter table na04_private.messages drop constraint messages_review_id_fkey;
alter table na04_private.messages alter column review_id drop not null;
alter table na04_private.messages add constraint messages_review_id_fkey foreign key(review_id) references na04_private.reviews(id) on delete set null;

create or replace function na04_private.pin_message_room() returns trigger
language plpgsql set search_path='' as $$
declare target uuid;
begin
  if tg_op='UPDATE' then
    -- Only FK cleanup after a deleted review can detach its reference.
    if new.room_id is not distinct from old.room_id and new.review_id is null and old.review_id is not null and not exists(select 1 from na04_private.reviews where id=old.review_id) then return new; end if;
    if new.room_id is distinct from old.room_id or new.review_id is distinct from old.review_id then raise exception 'Message room is immutable' using errcode='23514'; end if;
  else
    select room_id into target from na04_private.reviews where id=new.review_id for share;
    if new.room_id is not null and new.room_id is distinct from target then raise exception 'Message room does not match review' using errcode='23514'; end if;
    new.room_id:=target;
  end if;
  return new;
end;
$$;
revoke all on function na04_private.pin_message_room() from public,anon,authenticated;

create function na04_private.personal_last_class(c jsonb,starts_on date,ends_on date) returns date
language sql stable set search_path='' as $$
 with settings as (select coalesce((select settings from na04_private.lesson_settings where uid=auth.uid() and room_key=na04_private.discussion_key(jsonb_build_object('course',c))),'{}'::jsonb) s),
 dates as (
 select d::date as day from generate_series(starts_on::timestamp,ends_on::timestamp,interval '1 day') d,settings
 where exists(select 1 from jsonb_array_elements(c->'offering'->'meetings') m where (m->>'day')::int=extract(isodow from d)::int-1)
 and not coalesce(s->'cancelled','[]'::jsonb) ? to_char(d,'YYYY-MM-DD')
 union select (m->>'date')::date from settings,jsonb_array_elements(coalesce(s->'makeups','[]')) m
 ) select case when nullif(s->>'lastDate','') is not null then (s->>'lastDate')::date else (select max(day) from dates) end from settings
$$;
revoke all on function na04_private.personal_last_class(jsonb,date,date) from public,anon,authenticated;

create function na04_private.experience_api(action text,args jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare u uuid:=auth.uid(); c jsonb:=args->'course'; p jsonb; s jsonb; k text; v jsonb; period na04_private.academic_terms%rowtype;
 result jsonb; total bigint; offset_n int:=greatest(0,least(coalesce((args->>'offset')::int,0),100000));
 q text:=lower(btrim(coalesce(args->>'query',''))); date_filter text:=coalesce(args->>'date',''); week_n int:=nullif(args->>'week','')::int;
begin
 if action='rating_history' then
  if jsonb_typeof(c) is distinct from 'object' or exists(select 1 from unnest(array['school','title','professor']) key where jsonb_typeof(c->key) is distinct from 'string' or length(c->>key) not between 1 and 60) then return jsonb_build_object('error','강좌 정보를 확인해주세요.'); end if;
  with matching as (
   select f.* from na04_private.final_reviews f where na04_private.valid_review(f.payload)
   and f.payload->'course'->>'school'=c->>'school' and f.payload->'course'->>'title'=c->>'title' and f.payload->'course'->>'professor'=c->>'professor'
  ), grouped as (
   select room_id,count(*) n,round(avg((payload->'review'->>'overall')::numeric),1) average,
   (jsonb_agg(payload->'course'->'offering' order by updated_at desc,id)->0) offering
   from matching group by room_id
  ) select coalesce(jsonb_agg(jsonb_build_object('offering',offering,'count',n,'average',average,'comments',
    (select coalesce(jsonb_agg(x.comment),'[]') from (select payload->'review'->>'comment' comment from matching m where m.room_id=g.room_id order by updated_at desc,id limit 10) x)) order by offering->>'year' desc,offering->>'term' desc,room_id),'[]') into result from grouped g;
  return result;
 end if;
 if u is null then return jsonb_build_object('error','익명 연결이 필요합니다.'); end if;
 if action='feed_page' then
  if not exists(select 1 from na04_private.reviews where uid=u and na04_private.valid_review(payload)) then return jsonb_build_object('locked',true,'records','[]'::jsonb,'total',0); end if;
  with eligible as (
   select r.* from na04_private.reviews r where na04_private.valid_review(r.payload)
   and exists(select 1 from na04_private.reviews own where own.uid=u and own.room_id=r.room_id and na04_private.valid_review(own.payload))
   and (date_filter='' or r.payload->'review'->>'date'=date_filter)
   and (q='' or position(q in lower(concat_ws(' ',r.payload->'course'->>'title',r.payload->'course'->>'professor',r.payload->'course'->>'school',r.payload->'review'->>'session',r.payload->'review'->>'date',r.payload->'review'->>'comment')))>0)
   and (week_n is null or case when coalesce(r.payload->'review'->>'weekStart',case when r.payload->'course'->'offering'->>'year'='2026' and r.payload->'course'->'offering'->>'term'='2' then '2026-09-01' when r.payload->'course'->'offering'->>'year'='2026' and r.payload->'course'->'offering'->>'term'='1' then '2026-03-03' else '' end) ~ '^\d{4}-\d{2}-\d{2}$' then floor(((r.payload->'review'->>'date')::date-coalesce(r.payload->'review'->>'weekStart',case when r.payload->'course'->'offering'->>'term'='2' then '2026-09-01' else '2026-03-03' end)::date)/7.0)::int+1 end=week_n)
  ), page as (
   select * from eligible order by
    case when args->>'order'='highest' then (payload->'review'->>'overall')::int end desc,
    case when args->>'order'='lowest' then (payload->'review'->>'overall')::int end asc,
    case when args->>'order'='oldest' then payload->'review'->>'date' end asc,
    payload->'review'->>'date' desc,id limit 100 offset offset_n
  ) select jsonb_build_object('locked',false,'total',(select count(*) from eligible),'offset',offset_n,'records',coalesce((select jsonb_agg(jsonb_build_object('id',id,'payload',payload,'createdAt',created_at,'updatedAt',updated_at)) from page),'[]'::jsonb)) into result;
  return result;
 end if;
 if action='my_posts' then
  select jsonb_build_object('messages',coalesce((select jsonb_agg(x) from (select id,body,created_at as "createdAt" from na04_private.messages where uid=u order by id desc limit 100 offset offset_n) x),'[]'),
   'finals',coalesce((select jsonb_agg(x) from (select id,payload from na04_private.final_reviews where uid=u order by updated_at desc,id limit 100 offset offset_n) x),'[]')) into result;
  return result;
 end if;
 if action in ('delete_review','delete_final','delete_message') then
  perform pg_advisory_xact_lock(hashtextextended(u::text,0));
  if action='delete_review' then delete from na04_private.reviews where uid=u and client_id=(args->>'clientId')::uuid;
  elsif action='delete_final' then delete from na04_private.final_reviews where uid=u and id=(args->>'id')::uuid;
  else
   delete from na04_private.reports where message_id in (select id from na04_private.messages where uid=u and id=(args->>'id')::bigint);
   delete from na04_private.messages where uid=u and id=(args->>'id')::bigint;
  end if;
  return jsonb_build_object('ok',true);
 end if;
 if action in ('lesson_get','lesson_save') then
  p:=jsonb_build_object('schema','univ-na04/v2','kind','review','course',c,'review',jsonb_build_object('date','2026-01-01','session','settings','overall',3,'understanding',3,'delivery',3,'structure',3,'comment',''));
  if not na04_private.valid_review(p) then return jsonb_build_object('error','강좌 정보를 확인해주세요.'); end if;
  k:=na04_private.discussion_key(p);
  select * into period from na04_private.academic_terms where year=(c->'offering'->>'year')::int and term=c->'offering'->>'term';
  if not found then return jsonb_build_object('error','등록된 학기 일정이 없습니다.'); end if;
  if action='lesson_save' then
   s:=args->'settings';
   if jsonb_typeof(s) is distinct from 'object' or jsonb_typeof(s->'cancelled') is distinct from 'array' or jsonb_typeof(s->'makeups') is distinct from 'array' or jsonb_array_length(s->'cancelled')>40 or jsonb_array_length(s->'makeups')>40 then return jsonb_build_object('error','일정 형식을 확인해주세요.'); end if;
   for v in select value from jsonb_array_elements(s->'cancelled') loop
    if jsonb_typeof(v)<>'string' or (v#>>'{}')::date not between period.starts_on and period.ends_on then return jsonb_build_object('error','휴강일은 학기 안의 날짜로 입력해주세요.'); end if;
   end loop;
   for v in select value from jsonb_array_elements(s->'makeups') loop
    if not coalesce((v->>'date')::date between period.starts_on and period.ends_on and v->>'start' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' and v->>'end' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' and v->>'start'<v->>'end',false) then return jsonb_build_object('error','보강 날짜와 시간을 확인해주세요.'); end if;
   end loop;
   if nullif(s->>'lastDate','') is not null and (s->>'lastDate')::date not between period.starts_on and period.ends_on then return jsonb_build_object('error','종강일은 학기 안의 날짜로 입력해주세요.'); end if;
   if exists(select 1 from na04_private.members where uid=u and blocked_until>now()) then return jsonb_build_object('error','현재 글쓰기 이용이 제한되어 있습니다.'); end if;
   if nullif(s->>'lastDate','') is not null and exists(select 1 from jsonb_array_elements(s->'makeups') m where (m->>'date')::date>(s->>'lastDate')::date) then return jsonb_build_object('error','보강일보다 이른 종강일을 입력할 수 없습니다.'); end if;
   insert into na04_private.lesson_settings values(u,k,s) on conflict(uid,room_key) do update set settings=excluded.settings;
  end if;
  select settings into s from na04_private.lesson_settings where uid=u and room_key=k;
  return jsonb_build_object('settings',coalesce(s,'{"cancelled":[],"makeups":[],"lastDate":""}'),'lastDate',na04_private.personal_last_class(c,period.starts_on,period.ends_on),'startsOn',period.starts_on,'endsOn',period.ends_on);
 end if;
 return jsonb_build_object('error','지원하지 않는 요청입니다.');
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow or numeric_value_out_of_range then return jsonb_build_object('error','입력 형식과 날짜를 확인해주세요.');
end;
$$;
revoke all on function na04_private.experience_api(text,jsonb) from public,anon,authenticated;

create or replace function na04_private.final_review_api(action text,args jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare u uuid:=auth.uid(); c jsonb:=args->'course'; p jsonb; o jsonb; period na04_private.academic_terms%rowtype;
  last_day date; today date:=(now() at time zone 'Asia/Seoul')::date; room uuid; existing jsonb; member na04_private.members%rowtype;
begin
  if u is null then return jsonb_build_object('error','익명 연결이 필요합니다.'); end if;
  p:=jsonb_build_object('schema','univ-na04/v2','kind','review','course',c,'review',jsonb_build_object('date',today::text,'session','최종평가','comment','','overall',3,'understanding',3,'delivery',3,'structure',3));
  if not na04_private.valid_review(p) then return jsonb_build_object('error','강좌 정보를 확인해주세요.'); end if;
  o:=na04_private.normalize_offering(c->'offering');
  if o is null then return jsonb_build_object('error','분반 정보를 확인해주세요.'); end if;
  select * into period from na04_private.academic_terms where year=(o->>'year')::int and term=o->>'term';
  if not found then return jsonb_build_object('error','등록된 학기 일정이 없습니다.'); end if;
  last_day:=na04_private.personal_last_class(c,period.starts_on,period.ends_on);
  select id into room from na04_private.rooms where room_key=na04_private.discussion_key(jsonb_build_object('course',c));
  select payload into existing from na04_private.final_reviews where uid=u and room_id=room;
  if action='final_status' then return jsonb_build_object('lastDate',last_day,'endsOn',period.ends_on,'today',today,'canSubmit',last_day is not null and today between greatest(last_day,period.starts_on) and period.ends_on,'review',existing->'review'); end if;
  if last_day is null or today<greatest(last_day,period.starts_on) or today>period.ends_on then return jsonb_build_object('error','마지막 정규 수업일부터 학기 종료일까지만 최종평가를 작성·수정할 수 있습니다.'); end if;
  if args->'noticeAccepted' is distinct from 'true'::jsonb then return jsonb_build_object('error','최종평가 공개 안내를 확인해주세요.'); end if;
  p:=jsonb_build_object('schema','univ-na04/v2','kind','review','course',jsonb_set(c,'{offering}',o),'review',args->'review');
  if not na04_private.valid_review(p) or btrim(p->'review'->>'comment')='' or p->'review'->>'date'<>last_day::text or p->'review'->>'session'<>'최종평가' then return jsonb_build_object('error','최종평가 점수와 한줄평을 확인해주세요.'); end if;
  perform pg_advisory_xact_lock(hashtextextended(u::text,0));
  insert into na04_private.members(uid) values(u) on conflict do nothing;
  select * into member from na04_private.members where uid=u;
  if member.blocked_until>now() then return jsonb_build_object('error','현재 글쓰기 이용이 제한되어 있습니다.'); end if;
  if member.last_post>now()-interval '5 seconds' then return jsonb_build_object('error','잠시 후 다시 작성해주세요.'); end if;
  if p->'review'->>'comment' ~* '(씨[[:space:]]*발|시[[:space:]]*발|병[[:space:]]*신|개[[:space:]]*새[[:space:]]*끼|죽여[[:space:]]*버)' then
    update na04_private.members set strikes=strikes+1,blocked_until=case when strikes+1>=3 then now()+interval '24 hours' else blocked_until end where uid=u;
    return jsonb_build_object('error','사용할 수 없는 표현이 포함되어 있습니다. 반복 사용 시 글쓰기가 제한됩니다.');
  end if;
  insert into na04_private.rooms(room_key) values(na04_private.discussion_key(p)) on conflict(room_key) do update set room_key=excluded.room_key returning id into room;
  insert into na04_private.final_reviews(uid,room_id,payload) values(u,room,p) on conflict(uid,room_id) do update set payload=excluded.payload,updated_at=now();
  update na04_private.members set last_post=now() where uid=u;
  return jsonb_build_object('ok',true);
end;
$$;
revoke all on function na04_private.final_review_api(text,jsonb) from public,anon,authenticated;


-- Restrict reports to readable rooms; serialize and bound report submissions.
create or replace function na04_private.na04_api(action text,args jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); calendar jsonb; period jsonb; old_payload jsonb; binding jsonb; candidate jsonb; filtered jsonb:='[]'; limit_count int; result jsonb;
begin
  if jsonb_typeof(args) is distinct from 'object' or octet_length(args::text)>200000 then
    return jsonb_build_object('error','입력 형식과 크기를 확인해주세요.');
  end if;
  if action in ('rating_history','feed_page','my_posts','delete_review','delete_final','delete_message','lesson_get','lesson_save') then return na04_private.experience_api(action,args); end if;
  if action in ('review','message','final_review') and u is not null then
    perform pg_advisory_xact_lock(hashtextextended(u::text,0));
    insert into na04_private.write_limits values(u,action,date_trunc('hour',now()),1)
    on conflict on constraint write_limits_pkey do update set bucket=excluded.bucket,count=case when write_limits.bucket=excluded.bucket then write_limits.count+1 else 1 end returning count into limit_count;
    if limit_count>(case when action='message' then 120 when action='final_review' then 10 else 30 end) then return jsonb_build_object('error','이 계정의 시간당 작성 한도에 도달했습니다. 다음 시간에 다시 시도해주세요.'); end if;
    if action='review' and exists(select 1 from na04_private.reviews where uid=u and client_id<>(args->>'clientId')::uuid and room_id in (select id from na04_private.rooms where room_key=na04_private.discussion_key(args->'payload')) and payload->'review'->>'date'=args->'payload'->'review'->>'date' and payload->'review'->>'session'=args->'payload'->'review'->>'session') then return jsonb_build_object('error','같은 수업 날짜와 세션의 평가가 있습니다. 내 평가에서 수정해주세요.'); end if;
  end if;
  if action='report' then
    if u is null then return jsonb_build_object('error','익명 연결이 필요합니다.'); end if;
    perform pg_advisory_xact_lock(hashtextextended(u::text,0));
    if not exists (
      select 1 from na04_private.messages m join na04_private.reviews own on own.room_id=m.room_id
      where m.id=(args->>'messageId')::bigint and own.uid=u and na04_private.valid_review(own.payload)
    ) then return jsonb_build_object('error','열람할 수 있는 대화만 신고할 수 있습니다.'); end if;
    if not exists(select 1 from na04_private.reports where uid=u and message_id=(args->>'messageId')::bigint)
      and (select count(*) from na04_private.reports where uid=u and created_at>now()-interval '1 hour')>=20 then
      return jsonb_build_object('error','신고가 많습니다. 잠시 후 다시 시도해주세요.');
    end if;
  end if;
  if action='sync_offerings' and exists(select 1 from na04_private.members where uid=u and blocked_until>now()) then
    return jsonb_build_object('error','현재 글쓰기 이용이 제한되어 있습니다.');
  end if;
  calendar:=na04_private.evaluation_calendar();period:=calendar->'term';
  if action='calendar' then return calendar; end if;
  if action='feed' then return na04_private.class_review_feed(); end if;
  if action='ratings' then return na04_private.course_ratings(args->'courses'); end if;
  if action in ('final_status','final_review') then return na04_private.final_review_api(action,args); end if;
  if action='review' and u is not null then
    perform pg_advisory_xact_lock(hashtextextended(u::text,0));
    if not na04_private.review_in_term(args->'payload',period) then return jsonb_build_object('error','현재 학기의 과목과 수업 날짜만 평가할 수 있습니다.'); end if;
    select payload into old_payload from na04_private.reviews where uid=u and client_id=(args->>'clientId')::uuid;
    if old_payload is not null and not na04_private.review_in_term(old_payload,period,true) then return jsonb_build_object('error','지난 학기의 평가는 수정할 수 없습니다.'); end if;
  end if;
  if action='sync_offerings' and u is not null then
    if jsonb_typeof(args->'bindings') is distinct from 'array' then return jsonb_build_object('error','시간표 연결 정보를 확인해주세요.'); end if;
    if jsonb_array_length(args->'bindings')>100 then return jsonb_build_object('error','시간표 연결 정보를 확인해주세요.'); end if;
    perform pg_advisory_xact_lock(hashtextextended(u::text,0));
    for binding in select value from jsonb_array_elements(args->'bindings') loop
      if na04_private.normalize_offering(binding->'offering') is null then return jsonb_build_object('error','분반 정보를 확인해주세요.'); end if;
      old_payload:=null;
      select payload into old_payload from na04_private.reviews where uid=u and client_id=(binding->>'clientId')::uuid;
      candidate:=jsonb_set(old_payload,'{course,offering}',binding->'offering');
      if na04_private.review_in_term(old_payload,period,true) and na04_private.review_in_term(candidate,period) then filtered:=filtered||jsonb_build_array(binding); end if;
    end loop;
    args:=jsonb_build_object('bindings',filtered);
  end if;
  -- Keep the existing future-date check consistent with the Korean calendar.
  perform set_config('TimeZone','Asia/Seoul',true);
  return na04_private.na04_api_core(action,args);
exception when invalid_text_representation or numeric_value_out_of_range then return jsonb_build_object('error','입력 내용을 확인해주세요.');
end;
$$;
revoke all on function na04_private.na04_api(text,jsonb) from public;
grant execute on function na04_private.na04_api(text,jsonb) to anon,authenticated;
