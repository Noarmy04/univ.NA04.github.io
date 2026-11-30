-- Synthetic users/messages only. No operational records are read or changed.
begin;
create temp table report_security_results(result jsonb);
do $$
declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); rid uuid; mid bigint; x jsonb; p jsonb; i int;
begin
 insert into auth.users(id,is_anonymous) values(a,true),(b,true);
 p:='{"schema":"univ-na04/v2","kind":"review","course":{"school":"SECURITY QA","title":"synthetic only","professor":"QA","offering":{"year":2026,"term":"2","meetings":[{"day":1,"start":"09:00","end":"11:00"}]}},"review":{"date":"2026-11-17","session":"QA","comment":"test","overall":4,"understanding":4,"delivery":4,"structure":4}}';
 insert into na04_private.reviews(uid,client_id,payload) values(a,gen_random_uuid(),p) returning id into rid;
 insert into na04_private.messages(uid,review_id,body) values(a,rid,'synthetic report target') returning id into mid;
 perform set_config('request.jwt.claim.sub',b::text,true);
 x:=public.na04_api('report',jsonb_build_object('messageId',mid));
 insert into report_security_results values(jsonb_build_object('outsiderReportBlocked',x ? 'error','outsiderRowAbsent',not exists(select 1 from na04_private.reports where uid=b and message_id=mid)));
 perform set_config('request.jwt.claim.sub',a::text,true);
 x:=public.na04_api('report',jsonb_build_object('messageId',mid));
 insert into report_security_results values(jsonb_build_object('memberReportAccepted',x->>'ok'='true'));
 x:=public.na04_api('report',jsonb_build_object('messageId',mid));
 insert into report_security_results values(jsonb_build_object('duplicateIdempotent',(select count(*)=1 from na04_private.reports where uid=a and message_id=mid)));
 for i in 1..19 loop
  insert into na04_private.messages(uid,review_id,body) values(a,rid,'synthetic quota target') returning id into mid;
  perform public.na04_api('report',jsonb_build_object('messageId',mid));
 end loop;
 insert into na04_private.messages(uid,review_id,body) values(a,rid,'synthetic over-quota target') returning id into mid;
 x:=public.na04_api('report',jsonb_build_object('messageId',mid));
 insert into report_security_results values(jsonb_build_object('hourlyQuotaEnforced',x ? 'error','quotaRowAbsent',not exists(select 1 from na04_private.reports where uid=a and message_id=mid)));
 update na04_private.members set blocked_until=now()+interval '1 hour' where uid=a;
 x:=public.na04_api('sync_offerings','{"bindings":[]}');
 insert into report_security_results values(jsonb_build_object('blockedUserCannotSync',x ? 'error'));
 x:=public.na04_api('feed','[]');
 insert into report_security_results values(jsonb_build_object('invalidArgumentsRejected',x ? 'error'));
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='na04_private' and p.proname<>'na04_api' and (has_function_privilege('anon',p.oid,'execute') or has_function_privilege('authenticated',p.oid,'execute'))) then raise exception 'private helper is callable'; end if;
end;
$$;
select result from report_security_results;
rollback;
