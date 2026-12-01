begin;
do $test$
declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); rid uuid; other_id uuid; client uuid:=gen_random_uuid(); mid bigint; room uuid; fid uuid; p jsonb; c jsonb; x jsonb; i int;
begin
 insert into auth.users(id,is_anonymous) values(a,true),(b,true);
 p:='{"schema":"univ-na04/v2","kind":"review","course":{"school":"Experience QA","title":"QA class","professor":"QA teacher","offering":{"year":2026,"term":"2","number":"QA","meetings":[{"day":0,"start":"09:00","end":"11:00"}]}},"review":{"date":"2026-11-10","weekStart":"2026-09-01","session":"QA","comment":"ordinary","overall":4,"understanding":4,"delivery":4,"structure":4}}';c:=p->'course';
 insert into na04_private.reviews(uid,client_id,payload) values(a,client,p) returning id,room_id into rid,room;
 for i in 1..105 loop insert into na04_private.reviews(uid,client_id,payload) values(b,gen_random_uuid(),p);end loop;
 insert into na04_private.reviews(uid,client_id,payload,updated_at) values(b,gen_random_uuid(),jsonb_set(p,'{review,comment}','"old unique comment"'),now()-interval '1 year') returning id into other_id;
 perform set_config('request.jwt.claim.sub',a::text,true);
 x:=public.na04_api('feed_page','{}');if x->>'total'<>'107' or jsonb_array_length(x->'records')<>100 then raise exception 'page count %',x;end if;
 x:=public.na04_api('feed_page','{"offset":100}');if jsonb_array_length(x->'records')<>7 then raise exception 'page tail';end if;
 x:=public.na04_api('feed_page','{"query":"old unique","date":"2026-11-10","week":11}');if x->>'total'<>'1' or x->'records'->0->>'id'<>other_id::text then raise exception 'search before pagination %',x;end if;
 x:=public.na04_api('feed_page','{"week":10}');if x->>'total'<>'0' then raise exception 'week filter';end if;
 -- Settings are account-specific and preserve room identity.
 x:=public.na04_api('lesson_save',jsonb_build_object('course',c,'settings','{"cancelled":["2026-12-21"],"makeups":[{"date":"2026-12-20","start":"09:00","end":"10:00"}],"lastDate":""}'::jsonb));if x->>'lastDate'<>'2026-12-20' then raise exception 'lesson calculation %',x;end if;
 x:=public.na04_api('final_status',jsonb_build_object('course',c));if x->>'lastDate'<>'2026-12-20' then raise exception 'final date not personalized';end if;
 perform set_config('request.jwt.claim.sub',b::text,true);x:=public.na04_api('final_status',jsonb_build_object('course',c));if x->>'lastDate'<>'2026-12-21' then raise exception 'settings leaked between accounts';end if;
 x:=public.na04_api('lesson_save',jsonb_build_object('course',c,'settings','{"cancelled":["2027-01-01"],"makeups":[],"lastDate":""}'::jsonb));if not x?'error' then raise exception 'out of term setting accepted';end if;
 -- Historical public final reviews only, never daily reviews or another professor.
 insert into na04_private.final_reviews(uid,room_id,payload) values(a,room,p) returning id into fid;
 x:=public.na04_api('rating_history',jsonb_build_object('course',jsonb_set(c,'{offering,year}','2027')));if jsonb_array_length(x)<>1 or x->0->>'count'<>'1' then raise exception 'history crossing term %',x;end if;
 x:=public.na04_api('rating_history',jsonb_build_object('course',jsonb_set(c,'{professor}','"other"')));if x<>'[]'::jsonb then raise exception 'other professor mixed';end if;
 perform public.na04_api('delete_final',jsonb_build_object('id',fid));if not exists(select 1 from na04_private.final_reviews where id=fid) then raise exception 'foreign final deleted';end if;
 insert into na04_private.messages(uid,review_id,room_id,body) values(b,rid,room,'other author message') returning id into mid;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform public.na04_api('delete_message',jsonb_build_object('id',mid));if not exists(select 1 from na04_private.messages where id=mid) then raise exception 'foreign message deleted';end if;
 perform public.na04_api('delete_final',jsonb_build_object('id',fid));if exists(select 1 from na04_private.final_reviews where id=fid) then raise exception 'own final not deleted';end if;
 -- Account limit and duplicate protection; deleting cannot reset the counter.
 insert into na04_private.write_limits values(a,'review',date_trunc('hour',now()),30);
 x:=public.na04_api('review',jsonb_build_object('clientId',gen_random_uuid(),'payload',p));if not x?'error' then raise exception 'quota bypass';end if;
 perform public.na04_api('delete_review',jsonb_build_object('clientId',client));
 if exists(select 1 from na04_private.reviews where id=rid) then raise exception 'own review not deleted';end if;
 if not exists(select 1 from na04_private.messages where id=mid and room_id=room and review_id is null) then raise exception 'independent message lost';end if;
 x:=public.na04_api('feed_page','{}');if x->>'locked'<>'true' then raise exception 'deleted membership retained';end if;
 if (select count from na04_private.write_limits where uid=a and action='review')<>31 then raise exception 'delete reset quota';end if;
 perform set_config('request.jwt.claim.sub',b::text,true);perform public.na04_api('delete_message',jsonb_build_object('id',mid));if exists(select 1 from na04_private.messages where id=mid) then raise exception 'own message not deleted';end if;
end;
$test$;
select 'course experience security and functional checks passed' as result;
rollback;
