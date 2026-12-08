-- Rollback-only prompt-diagnostic fixtures, restricted to the disposable database.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';
do $test$
declare
  today date := (clock_timestamp() at time zone 'America/New_York')::date;
  admin_id uuid := gen_random_uuid(); player_id uuid := gen_random_uuid(); legacy_id uuid := gen_random_uuid();
  anonymous_id uuid := gen_random_uuid();
  caption_ids uuid[]; v_entries uuid[]; v_round_id uuid; chosen uuid; previous_state jsonb;
  payload jsonb; row_data jsonb; exported jsonb; step integer;
begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use isolated arena_isolated_test'; end if;
  if exists(select 1 from arena_private.rounds where canonical_day=today) then raise exception 'Fixtures need empty today'; end if;
  if has_function_privilege('anon','public.arena_prompt_metrics(date,date,uuid)','execute')
    or has_function_privilege('anon','public.arena_label_entry(uuid,text,text,text)','execute')
    or has_function_privilege('anon','public.arena_submit_choice(uuid,integer,uuid,boolean)','execute')
    or has_table_privilege('authenticated','arena_private.entries','update')
    or has_table_privilege('authenticated','arena_private.choices','insert') then
    raise exception 'New diagnostic endpoints expose private data';
  end if;
  if (select prosecdef from pg_proc where oid='public.arena_prompt_metrics(date,date,uuid)'::regprocedure)
    or (select prosecdef from pg_proc where oid='public.arena_label_entry(uuid,text,text,text)'::regprocedure)
    or (select prosecdef from pg_proc where oid='public.arena_submit_choice(uuid,integer,uuid,boolean)'::regprocedure) then
    raise exception 'Public endpoints must use caller privileges';
  end if;
  insert into auth.users(id,email,is_anonymous) values
    (admin_id,admin_id::text||'@prompt-test.invalid',false),
    (player_id,player_id::text||'@prompt-test.invalid',false),
    (legacy_id,legacy_id::text||'@prompt-test.invalid',false),
    (anonymous_id,anonymous_id::text||'@prompt-test.invalid',true);
  insert into public.profiles(id) values(admin_id),(player_id),(legacy_id),(anonymous_id);
  update public.profiles set is_superadmin=true where id=admin_id;
  select array_agg(id order by id) into caption_ids from (select id from public.captions order by id limit 8) q;
  update public.captions set llm_prompt_chain_id=9 where id=any(caption_ids);
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  v_round_id:=public.arena_publish_round(today,caption_ids);
  reset role;
  select array_agg(e.id order by e.slot) into v_entries from arena_private.entries e where e.round_id=v_round_id;
  set local role authenticated;
  perform public.arena_label_entry(v_entries[1],' People ',' Wordplay ',' Prompt A ');
  perform public.arena_label_entry(v_entries[2],'People','Misdirection','Prompt B');
  perform public.arena_label_entry(v_entries[3],'Animals','Absurdity',null);
  perform public.arena_label_entry(v_entries[4],'Animals','Misdirection',null);
  begin
    perform public.arena_label_entry(v_entries[1],repeat('x',81),'Wordplay','Prompt A');
    raise exception 'Oversized label accepted';
  exception when sqlstate '22023' then null; end;
  payload:=public.arena_prompt_metrics(today,today,v_round_id);
  if jsonb_array_length(payload->'entries')<>8 or jsonb_array_length(payload->'imageCategories')<>0
    or (payload#>>'{feedback,comparisons}')::integer<>0 then raise exception 'Empty metrics invalid'; end if;
  reset role;
  if (select image_category from arena_private.entries where id=v_entries[2])<>'People' then
    raise exception 'Image category not shared by the image pair';
  end if;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  begin perform public.arena_prompt_metrics(today,today,v_round_id); raise exception 'Nonadmin metrics allowed';
    exception when sqlstate '42501' then null; end;
  begin perform public.arena_label_entry(v_entries[1],'Changed',null,null); raise exception 'Nonadmin label allowed';
    exception when sqlstate '42501' then null; end;
  perform public.arena_start_round(v_round_id);
  begin perform public.arena_submit_choice(v_round_id,1,v_entries[1],null::boolean); raise exception 'Null new feedback allowed';
    exception when sqlstate '22023' then null; end;
  for step in 1..7 loop
    chosen:=case when step<=4 then v_entries[(step-1)*2+1] when step=6 then v_entries[5] else v_entries[1] end;
    payload:=public.arena_submit_choice(v_round_id,step,chosen,step in (1,5));
    if payload#>>array['attempt','choices',(step-1)::text,'neitherFunny']<>(step in (1,5))::text then
      raise exception 'Saved feedback not returned for pick %',step;
    end if;
    previous_state:=public.arena_submit_choice(v_round_id,step,chosen,step in (1,5));
    if previous_state#>'{attempt,choices}' is distinct from payload#>'{attempt,choices}' then
      raise exception 'Same feedback replay not idempotent';
    end if;
    begin perform public.arena_submit_choice(v_round_id,step,chosen,not(step in (1,5))); raise exception 'Conflicting feedback accepted';
      exception when raise_exception then if sqlerrm<>'ARENA_CONFLICT' then raise; end if; end;
  end loop;
  -- Old deployed clients may replay the selected caption without changing flags.
  perform public.arena_submit_choice(v_round_id,1,v_entries[1]);
  payload:=public.arena_get_state(v_round_id);
  if payload#>>'{attempt,choices,0,neitherFunny}'<>'true' or payload#>>'{attempt,completedAt}' is null then
    raise exception 'Legacy replay cleared feedback or failed tournament completion';
  end if;
  perform set_config('request.jwt.claim.sub',legacy_id::text,true);
  perform public.arena_start_round(v_round_id);
  payload:=public.arena_submit_choice(v_round_id,1,v_entries[1]);
  if payload#>'{attempt,choices,0,neitherFunny}'<>'null'::jsonb then raise exception 'Legacy feedback must stay unknown'; end if;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  payload:=public.arena_prompt_metrics(today,today,v_round_id);
  if payload#>'{feedback}'<>jsonb_build_object('comparisons',8,'ratedComparisons',7,'neitherCount',2) then
    raise exception 'Neither denominator counts legacy or duplicates feedback: %',payload;
  end if;
  select item into row_data from jsonb_array_elements(payload->'imageCategories') item
    where item->>'label'='People' and item->>'promptLabel'='Prompt A';
  if (row_data->>'shown')::integer<>2 or (row_data->>'wins')::integer<>2
    or (row_data->>'ratedComparisons')::integer<>1 or (row_data->>'neitherCount')::integer<>1 then
    raise exception 'Category/cohort exposures or partial-attempt counts wrong: %',row_data;
  end if;
  select item into row_data from jsonb_array_elements(payload->'imageCategories') item
    where item->>'label'='Animals' and item->>'promptLabel'='Chain 9';
  if (row_data->>'shown')::integer<>2 or (row_data->>'wins')::integer<>1
    or (row_data->>'ratedComparisons')::integer<>1 or (row_data->>'neitherCount')::integer<>0 then
    raise exception 'Numeric chain fallback or matchup feedback deduplication wrong: %',row_data;
  end if;
  if (select sum((item->>'shown')::integer) from jsonb_array_elements(payload->'imageCategories') item)<>10
    or (select sum((item->>'wins')::integer) from jsonb_array_elements(payload->'jokeTechniques') item)<>5 then
    raise exception 'Cross-image comparisons leaked into caption breakdowns';
  end if;
  exported:=public.arena_export_preferences(v_round_id);
  if jsonb_array_length(exported)<>8 or not exists(select 1 from jsonb_array_elements(exported) item
    where item->>'neitherFunny'='true' and item#>>'{chosen,labels,promptLabel}'='Prompt A') then
    raise exception 'Export lacks feedback or labels';
  end if;
  begin perform public.arena_prompt_metrics(today,today+366,null); raise exception 'Invalid range accepted';
    exception when sqlstate '22023' then null; end;
  begin perform public.arena_prompt_metrics(today-1,today-1,v_round_id); raise exception 'Round outside range accepted';
    exception when sqlstate '22023' then null; end;
  perform public.arena_label_entry(v_entries[1],'','',null);
  payload:=public.arena_prompt_metrics(today,today,v_round_id);
  if payload#>>'{entries,0,imageCategory}' is not null or payload#>>'{entries,1,imageCategory}' is not null then
    raise exception 'Clearing image annotation failed';
  end if;
  perform set_config('request.jwt.claim.sub',anonymous_id::text,true);
  begin perform public.arena_prompt_metrics(today,today,null); raise exception 'Anonymous identity allowed';
    exception when sqlstate '42501' then null; end;
  reset role;
  update arena_private.rounds set status='unavailable' where id=v_round_id;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  payload:=public.arena_prompt_metrics(today,today,v_round_id);
  if jsonb_array_length(payload->'entries')<>0 or jsonb_array_length(payload->'imageCategories')<>0
    or jsonb_array_length(public.arena_export_preferences(v_round_id))<>0 then
    raise exception 'Explicitly unavailable round exposed annotations';
  end if;
  reset role;
  update arena_private.rounds set status='published' where id=v_round_id;
  update public.captions set content=content||' changed' where id=caption_ids[1];
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  payload:=public.arena_prompt_metrics(today,today,v_round_id);
  if jsonb_array_length(payload->'entries')<>0 or jsonb_array_length(payload->'imageCategories')<>0
    or jsonb_array_length(payload->'jokeTechniques')<>0 or (payload#>>'{feedback,comparisons}')::integer<>8 then
    raise exception 'Withdrawn content labels exposed or historical counts removed';
  end if;
  begin perform public.arena_label_entry(v_entries[1],'People',null,null); raise exception 'Withdrawn entry label allowed';
    exception when sqlstate '22023' then null; end;
  reset role;
  raise notice 'Arena prompt diagnostics: feedback, legacy compatibility, cohort denominators, auth, labels and withdrawal passed';
end $test$;
rollback;
