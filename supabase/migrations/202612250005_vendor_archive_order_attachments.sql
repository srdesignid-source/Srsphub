-- Archive SRSP Hub order attachments from the Vendor Workspace without deleting the originals.
create table if not exists public.vendor_portal_order_attachment_archive (
  job_id uuid not null references public.order_vendor_jobs(id) on delete cascade,
  attachment_id uuid not null references public.order_attachments(id) on delete cascade,
  archived_at timestamptz not null default now(),
  archived_by uuid references auth.users(id) on delete set null,
  archive_reason text,
  primary key(job_id,attachment_id)
);
alter table public.vendor_portal_order_attachment_archive enable row level security;
revoke all on public.vendor_portal_order_attachment_archive from anon,authenticated;
drop policy if exists vendor_portal_order_attachment_archive_select on public.vendor_portal_order_attachment_archive;
create policy vendor_portal_order_attachment_archive_select
  on public.vendor_portal_order_attachment_archive for select to authenticated
  using (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(job_id));
grant select on public.vendor_portal_order_attachment_archive to authenticated;

create or replace function public.vendor_portal_archive_order_attachment(p_job_id uuid,p_attachment_id uuid,p_reason text default null)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_order_id uuid;
begin
  if auth.uid() is null or not (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(p_job_id)) then
    raise exception 'Akses ditolak untuk mengarsipkan file order ini.';
  end if;
  select order_id into v_order_id from public.order_vendor_jobs where id=p_job_id;
  if v_order_id is null then raise exception 'Pekerjaan vendor tidak ditemukan.'; end if;
  if not exists(select 1 from public.order_attachments a where a.id=p_attachment_id and a.order_id=v_order_id) then
    raise exception 'File tidak terhubung dengan order vendor ini.';
  end if;
  insert into public.vendor_portal_order_attachment_archive(job_id,attachment_id,archived_at,archived_by,archive_reason)
  values(p_job_id,p_attachment_id,now(),auth.uid(),left(coalesce(p_reason,''),300))
  on conflict(job_id,attachment_id) do update set archived_at=now(),archived_by=auth.uid(),archive_reason=left(coalesce(p_reason,''),300);
end;
$$;
create or replace function public.vendor_portal_restore_order_attachment(p_job_id uuid,p_attachment_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(p_job_id)) then
    raise exception 'Akses ditolak untuk memulihkan file order ini.';
  end if;
  delete from public.vendor_portal_order_attachment_archive where job_id=p_job_id and attachment_id=p_attachment_id;
end;
$$;
revoke all on function public.vendor_portal_archive_order_attachment(uuid,uuid,text) from public,anon;
revoke all on function public.vendor_portal_restore_order_attachment(uuid,uuid) from public,anon;
grant execute on function public.vendor_portal_archive_order_attachment(uuid,uuid,text) to authenticated;
grant execute on function public.vendor_portal_restore_order_attachment(uuid,uuid) to authenticated;
