-- Recover an accepted generation after the browser missed the response.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

create function arena_private.find_experiment_generation(
  p_study_id bigint,p_study_image_set_id bigint,p_idempotency_key uuid
) returns uuid language plpgsql stable security definer set search_path='' as $$
declare caller_id uuid; job_ids uuid[];
begin
  caller_id:=arena_private.require_superadmin();
  if p_study_id is null or p_study_image_set_id is null or p_idempotency_key is null
    or not exists (
      select 1 from arena_private.experiment_generation_batches b
      where b.owner_id=caller_id and b.idempotency_key=p_idempotency_key
        and b.study_id=p_study_id and b.study_image_set_id=p_study_image_set_id
    ) then
    raise exception 'ARENA_EXPERIMENT_INVALID_GENERATION' using errcode='22023';
  end if;
  if to_regclass('public.caption_generation_jobs') is null then
    raise exception 'ARENA_GENERATION_PROOF_UNAVAILABLE' using errcode='22023';
  end if;
  execute $find$
    select array_agg(job.id) from (
      select j.id from public.caption_generation_jobs j
      where j.user_id=$1 and j.idempotency_key::text=$2::text
        and j.request->>'studyId'=$3::text and j.request->>'studyImageSetId'=$4::text
      limit 2
    ) job
  $find$ into job_ids using caller_id,p_idempotency_key,p_study_id,p_study_image_set_id;
  if cardinality(job_ids)>1 then
    raise exception 'ARENA_EXPERIMENT_GENERATION_CONFLICT' using errcode='40001';
  end if;
  return job_ids[1];
end $$;

create function public.arena_find_experiment_generation(
  p_study_id bigint,p_study_image_set_id bigint,p_idempotency_key uuid
) returns uuid language sql stable security invoker set search_path='' as $$
  select arena_private.find_experiment_generation(p_study_id,p_study_image_set_id,p_idempotency_key)
$$;

revoke all on function arena_private.find_experiment_generation(bigint,bigint,uuid),
  public.arena_find_experiment_generation(bigint,bigint,uuid) from public,anon,authenticated;
grant execute on function arena_private.find_experiment_generation(bigint,bigint,uuid),
  public.arena_find_experiment_generation(bigint,bigint,uuid) to authenticated;
notify pgrst,'reload schema';
commit;
