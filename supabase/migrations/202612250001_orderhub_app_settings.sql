-- Central application settings for SRSP OrderHub.
-- Additive migration: does not modify existing orders, customers, payments, or vendor jobs.
create table if not exists public.orderhub_app_settings (
  id integer primary key default 1 check (id = 1),
  app_name text not null default 'SRSP OrderHub',
  tagline text not null default 'Asisten Order Sablon · Bikin Kaos Bikin Hepi',
  logo_url text,
  print_footer text default 'SRSP Bikin Kaos Bikin Hepi',
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

insert into public.orderhub_app_settings (id)
values (1)
on conflict (id) do nothing;

alter table public.orderhub_app_settings enable row level security;

drop policy if exists "orderhub settings read authenticated" on public.orderhub_app_settings;
create policy "orderhub settings read authenticated"
on public.orderhub_app_settings
for select
to authenticated
using (true);

drop policy if exists "orderhub settings write admins" on public.orderhub_app_settings;
create policy "orderhub settings write admins"
on public.orderhub_app_settings
for all
to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.role in ('owner', 'admin')
      and coalesce(p.access_status, 'approved') = 'approved'
  )
)
with check (
  exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.role in ('owner', 'admin')
      and coalesce(p.access_status, 'approved') = 'approved'
  )
);

create or replace function public.orderhub_app_settings_touch_updated_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists orderhub_app_settings_touch_updated_at on public.orderhub_app_settings;
create trigger orderhub_app_settings_touch_updated_at
before update on public.orderhub_app_settings
for each row execute function public.orderhub_app_settings_touch_updated_at();
