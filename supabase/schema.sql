-- Carlume fleet mode: database for Supabase (Postgres).
-- Run once in a new Supabase project: SQL editor > paste > Run.
-- Every table has row-level security, so the app's public key can only reach a user's own data.

create extension if not exists pgcrypto;

-- People ---------------------------------------------------------------------------------
create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  full_name text not null default '',
  email text not null default '',
  role text not null default 'driver' check (role in ('driver', 'manager')),
  created_at timestamptz not null default now()
);

-- Fleets and who belongs to them -----------------------------------------------------------
create table if not exists public.fleets (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  country text not null default 'XX',
  owner_id uuid not null references auth.users on delete cascade,
  plan text not null default 'free',            -- a row in public.plans
  vehicle_limit int not null default 2,          -- set from the plan; the free plan allows 2
  subscription_status text not null default 'none', -- none, trialing, active, past_due, canceled
  stripe_customer_id text,
  stripe_subscription_id text,
  current_period_end timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.fleet_members (
  fleet_id uuid references public.fleets on delete cascade,
  user_id uuid references auth.users on delete cascade,
  role text not null check (role in ('driver', 'manager')),
  created_at timestamptz not null default now(),
  primary key (fleet_id, user_id)
);

-- Vehicles. A driver joins one with its 6-character code. -----------------------------------
create or replace function public.new_join_code() returns text language sql volatile set search_path = public as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
  from generate_series(1, 6)
$$;

create table if not exists public.vehicles (
  id uuid primary key default gen_random_uuid(),
  fleet_id uuid not null references public.fleets on delete cascade,
  name text not null,
  plate text not null default '',
  make text not null default '',
  model text not null default '',
  year text not null default '',
  vin text not null default '',
  join_code text not null unique default public.new_join_code(),
  driver_id uuid references auth.users on delete set null,
  created_at timestamptz not null default now()
);

-- Latest state of each vehicle, sent by the driver's phone about once a minute. -------------
create table if not exists public.vehicle_status (
  vehicle_id uuid primary key references public.vehicles on delete cascade,
  driver_id uuid references auth.users on delete set null,
  updated_at timestamptz not null default now(),
  connected boolean not null default false,
  engine_running boolean not null default false,
  status text not null default 'ok' check (status in ('ok', 'warning', 'urgent')),
  battery_v real,
  fuel_pct real,
  odometer_km real,
  coolant_c real,
  speed_kmh real,
  mil_on boolean,
  codes jsonb not null default '[]',            -- [{code, kind, text, verdict}]
  next_service text,
  service_state text,
  battery_grade text,
  last_trip jsonb,
  live jsonb                                    -- everything the driver's screens show, for the manager's live view
);
alter table public.vehicle_status add column if not exists live jsonb;

create table if not exists public.trips (
  id uuid primary key,
  vehicle_id uuid not null references public.vehicles on delete cascade,
  driver_id uuid references auth.users on delete set null,
  started_at timestamptz not null,
  ended_at timestamptz not null,
  km real not null default 0,
  minutes real not null default 0,
  score int not null default 0,
  idle_pct real not null default 0,
  harsh_accel int not null default 0,
  harsh_brake int not null default 0,
  litres real,
  cost real,
  currency text
);

create table if not exists public.alerts (
  id uuid primary key default gen_random_uuid(),
  vehicle_id uuid not null references public.vehicles on delete cascade,
  driver_id uuid references auth.users on delete set null,
  created_at timestamptz not null default now(),
  level text not null check (level in ('info', 'warning', 'danger')),
  message text not null,
  advice text not null default ''
);

create index if not exists trips_vehicle_idx on public.trips (vehicle_id, started_at desc);
create index if not exists alerts_vehicle_idx on public.alerts (vehicle_id, created_at desc);

-- Helpers for the access rules --------------------------------------------------------------
create or replace function public.is_fleet_manager(f uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from fleet_members where fleet_id = f and user_id = auth.uid() and role = 'manager')
$$;

create or replace function public.manages_vehicle(v uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from vehicles x join fleet_members m on m.fleet_id = x.fleet_id
                 where x.id = v and m.user_id = auth.uid() and m.role = 'manager')
$$;

create or replace function public.drives_vehicle(v uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from vehicles where id = v and driver_id = auth.uid())
$$;

-- Access rules ------------------------------------------------------------------------------
alter table public.profiles enable row level security;
alter table public.fleets enable row level security;
alter table public.fleet_members enable row level security;
alter table public.vehicles enable row level security;
alter table public.vehicle_status enable row level security;
alter table public.trips enable row level security;
alter table public.alerts enable row level security;

-- Profiles: your own; managers can see the names of drivers in their fleets.
create policy "own profile" on public.profiles for all using (id = auth.uid()) with check (id = auth.uid());
create policy "managers see their drivers" on public.profiles for select using (
  exists (select 1 from fleet_members d join fleet_members m on m.fleet_id = d.fleet_id
          where d.user_id = profiles.id and m.user_id = auth.uid() and m.role = 'manager'));

-- Fleets: members can see; managers can rename.
create policy "members see fleet" on public.fleets for select using (
  exists (select 1 from fleet_members where fleet_id = fleets.id and user_id = auth.uid()));
create policy "managers update fleet" on public.fleets for update using (public.is_fleet_manager(id));

create policy "see own memberships" on public.fleet_members for select using (
  user_id = auth.uid() or public.is_fleet_manager(fleet_id));
create policy "managers remove members" on public.fleet_members for delete using (public.is_fleet_manager(fleet_id));
create policy "leave a fleet" on public.fleet_members for delete using (user_id = auth.uid());

-- Vehicles: managers add, edit and remove; drivers see the one they drive.
create policy "managers manage vehicles" on public.vehicles for all
  using (public.is_fleet_manager(fleet_id)) with check (public.is_fleet_manager(fleet_id));
create policy "driver sees own vehicle" on public.vehicles for select using (driver_id = auth.uid());

-- Status, trips and alerts: the driver writes, managers read.
create policy "driver writes status" on public.vehicle_status for all
  using (public.drives_vehicle(vehicle_id)) with check (public.drives_vehicle(vehicle_id));
create policy "managers read status" on public.vehicle_status for select using (public.manages_vehicle(vehicle_id));

create policy "driver writes trips" on public.trips for insert with check (public.drives_vehicle(vehicle_id));
create policy "driver reads own trips" on public.trips for select using (driver_id = auth.uid());
create policy "driver updates own trips" on public.trips for update
  using (driver_id = auth.uid() and public.drives_vehicle(vehicle_id))
  with check (driver_id = auth.uid() and public.drives_vehicle(vehicle_id));
create policy "managers read trips" on public.trips for select using (public.manages_vehicle(vehicle_id));

create policy "driver writes alerts" on public.alerts for insert with check (public.drives_vehicle(vehicle_id));
create policy "managers read alerts" on public.alerts for select using (public.manages_vehicle(vehicle_id));

-- Actions the app calls --------------------------------------------------------------------
-- A new manager makes a fleet and becomes its manager.
create or replace function public.create_fleet(fleet_name text, fleet_country text)
returns uuid language plpgsql security definer set search_path = public as $$
declare f uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  insert into fleets (name, country, owner_id) values (fleet_name, fleet_country, auth.uid()) returning id into f;
  insert into fleet_members (fleet_id, user_id, role) values (f, auth.uid(), 'manager');
  return f;
end $$;

-- A driver joins a vehicle with its code. The previous driver of that vehicle, if any, is replaced.
create or replace function public.join_vehicle(code text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v vehicles;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into v from vehicles where join_code = upper(trim(code));
  if not found then raise exception 'No vehicle has that code'; end if;
  update vehicles set driver_id = null where driver_id = auth.uid() and id <> v.id;
  update vehicles set driver_id = auth.uid() where id = v.id;
  insert into fleet_members (fleet_id, user_id, role) values (v.fleet_id, auth.uid(), 'driver')
    on conflict (fleet_id, user_id) do nothing;
  return v.id;
end $$;

-- A driver stops driving a vehicle.
create or replace function public.leave_vehicle()
returns void language sql security definer set search_path = public as $$
  update vehicles set driver_id = null where driver_id = auth.uid()
$$;

-- A manager gives a vehicle a new code (the old one stops working).
create or replace function public.new_vehicle_code(v uuid)
returns text language plpgsql security definer set search_path = public as $$
declare c text;
begin
  if not public.manages_vehicle(v) then raise exception 'Not your vehicle'; end if;
  c := public.new_join_code();
  update vehicles set join_code = c where id = v;
  return c;
end $$;

grant execute on function public.create_fleet(text, text), public.join_vehicle(text),
  public.leave_vehicle(), public.new_vehicle_code(uuid) to authenticated;

-- A profile row for every new account, with the role chosen at sign-up.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, full_name, email, role)
  values (new.id, coalesce(new.raw_user_meta_data->>'full_name', ''), coalesce(new.email, ''),
          case when new.raw_user_meta_data->>'role' = 'manager' then 'manager' else 'driver' end)
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();


-- ========================================================================================
-- SaaS: plans, subscriptions and the admin (the app's owner)
-- ========================================================================================

-- People who can see and manage everything in the web app's Admin pages.
create table if not exists public.admins (
  user_id uuid primary key references auth.users on delete cascade
);
alter table public.admins enable row level security;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from admins where user_id = auth.uid())
$$;
grant execute on function public.is_admin() to authenticated;

create policy "admins see admins" on public.admins for select using (public.is_admin());

-- Plans shown on the pricing page. Prices are in US dollars a month; the real charge comes
-- from the payment provider's price (stripe_price_id), set up by the admin.
create table if not exists public.plans (
  id text primary key,
  name text not null,
  price_usd_month numeric not null default 0,
  vehicle_limit int not null,
  stripe_price_id text,
  features text not null default '',
  sort int not null default 0,
  active boolean not null default true
);
alter table public.plans enable row level security;
create policy "anyone sees plans" on public.plans for select using (true);
create policy "admins edit plans" on public.plans for all using (public.is_admin()) with check (public.is_admin());

insert into public.plans (id, name, price_usd_month, vehicle_limit, features, sort) values
  ('free', 'Free', 0, 2, 'Up to 2 vehicles, live status, alerts, trips', 0),
  ('fleet10', 'Fleet 10', 29, 10, 'Up to 10 vehicles, everything in Free, reports and exports', 1),
  ('fleet50', 'Fleet 50', 99, 50, 'Up to 50 vehicles, everything in Fleet 10, priority support', 2)
on conflict (id) do nothing;

-- Admins see and change everything.
create policy "admins all fleets" on public.fleets for all using (public.is_admin()) with check (public.is_admin());
create policy "admins all members" on public.fleet_members for all using (public.is_admin()) with check (public.is_admin());
create policy "admins all vehicles" on public.vehicles for all using (public.is_admin()) with check (public.is_admin());
create policy "admins all status" on public.vehicle_status for select using (public.is_admin());
create policy "admins all trips" on public.trips for select using (public.is_admin());
create policy "admins all alerts" on public.alerts for select using (public.is_admin());
create policy "admins all profiles" on public.profiles for select using (public.is_admin());

-- Managers can't raise their own limits: plan, limit and billing fields change only through
-- the payment webhook (service role) or an admin.
create or replace function public.protect_fleet_billing() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.role() = 'service_role' or public.is_admin() then return new; end if;
  new.plan := old.plan;
  new.vehicle_limit := old.vehicle_limit;
  new.subscription_status := old.subscription_status;
  new.stripe_customer_id := old.stripe_customer_id;
  new.stripe_subscription_id := old.stripe_subscription_id;
  new.current_period_end := old.current_period_end;
  return new;
end $$;
drop trigger if exists fleets_protect_billing on public.fleets;
create trigger fleets_protect_billing before update on public.fleets
  for each row execute function public.protect_fleet_billing();

-- A fleet can't have more vehicles than its plan allows.
create or replace function public.check_vehicle_limit() returns trigger
language plpgsql security definer set search_path = public as $$
declare lim int; n int;
begin
  select vehicle_limit into lim from fleets where id = new.fleet_id;
  select count(*) into n from vehicles where fleet_id = new.fleet_id;
  if n >= lim then
    raise exception 'Your plan allows % vehicles. Upgrade the plan in the Carlume web app to add more.', lim;
  end if;
  return new;
end $$;
drop trigger if exists vehicles_limit on public.vehicles;
create trigger vehicles_limit before insert on public.vehicles
  for each row execute function public.check_vehicle_limit();

-- Numbers for the admin dashboard.
create or replace function public.admin_overview()
returns json language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  return json_build_object(
    'fleets', (select count(*) from fleets),
    'paying_fleets', (select count(*) from fleets where subscription_status in ('active', 'trialing')),
    'vehicles', (select count(*) from vehicles),
    'users', (select count(*) from profiles),
    'drivers_online', (select count(*) from vehicle_status where updated_at > now() - interval '15 minutes'),
    'monthly_revenue_usd', (select coalesce(sum(p.price_usd_month), 0) from fleets f join plans p on p.id = f.plan
                            where f.subscription_status = 'active'),
    'urgent_now', (select count(*) from vehicle_status where status = 'urgent' and updated_at > now() - interval '1 hour')
  );
end $$;
grant execute on function public.admin_overview() to authenticated;

-- After you create your own account, make yourself admin once (SQL editor):
--   insert into public.admins (user_id) select id from auth.users where email = 'YOUR EMAIL';

-- Daily vehicle checks ---------------------------------------------------------------------
-- A driver does a short walk-round check when starting the day (check-in) and when finishing
-- (check-out). Each answer is kept as JSON: [{id, label, icon, result: ok|issue|na, note}].
-- A fleet can use its own list of items (fleets.checklist); empty means the app's default list.
alter table public.fleets add column if not exists checklist jsonb;

create table if not exists public.vehicle_checks (
  id uuid primary key default gen_random_uuid(),
  vehicle_id uuid not null references public.vehicles on delete cascade,
  driver_id uuid references auth.users on delete set null,
  kind text not null check (kind in ('check_in', 'check_out')),
  created_at timestamptz not null default now(),
  odometer_km numeric,
  fuel_pct numeric,
  battery_v numeric,
  codes text[] not null default '{}',
  items jsonb not null default '[]',
  issue_count int not null default 0,
  notes text not null default '',
  shift_minutes int
);
create index if not exists checks_vehicle_idx on public.vehicle_checks (vehicle_id, created_at desc);
alter table public.vehicle_checks enable row level security;

create policy "driver adds checks" on public.vehicle_checks for insert
  with check (public.drives_vehicle(vehicle_id) and driver_id = auth.uid());
create policy "driver reads own checks" on public.vehicle_checks for select using (driver_id = auth.uid());
create policy "managers read checks" on public.vehicle_checks for select using (public.manages_vehicle(vehicle_id));
create policy "admins all checks" on public.vehicle_checks for select using (public.is_admin());

-- Who may call the functions: nobody signed out; signed-in users only what the apps use.
-- (The access-rule helpers must stay callable by signed-in users because the rules use them.)
revoke execute on all functions in schema public from public, anon;
revoke execute on function public.handle_new_user(), public.protect_fleet_billing(),
  public.check_vehicle_limit() from authenticated;
grant execute on function public.create_fleet(text, text), public.join_vehicle(text), public.leave_vehicle(),
  public.new_vehicle_code(uuid), public.is_admin(), public.admin_overview(), public.is_fleet_manager(uuid),
  public.manages_vehicle(uuid), public.drives_vehicle(uuid), public.new_join_code() to authenticated;
alter default privileges in schema public revoke execute on functions from public, anon;

-- Incidents, accidents and documents ---------------------------------------------------------
create or replace function public.is_fleet_member(f uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from fleet_members where fleet_id = f and user_id = auth.uid())
$$;
revoke execute on function public.is_fleet_member(uuid) from public, anon;
grant execute on function public.is_fleet_member(uuid) to authenticated;

-- An issue or accident a driver (or manager) reports. Photos are paths in the fleet-files bucket.
create table if not exists public.incidents (
  id uuid primary key default gen_random_uuid(),
  fleet_id uuid not null references public.fleets on delete cascade,
  vehicle_id uuid references public.vehicles on delete set null,
  reported_by uuid references auth.users on delete set null,
  driver_id uuid references auth.users on delete set null,
  kind text not null check (kind in ('issue', 'accident')),
  title text not null,
  description text not null default '',
  severity text not null default 'medium' check (severity in ('low', 'medium', 'high')),
  happened_at timestamptz not null default now(),
  location text not null default '',
  injuries boolean not null default false,
  other_party text not null default '',
  police_report text not null default '',
  odometer_km numeric,
  photos text[] not null default '{}',
  status text not null default 'open' check (status in ('open', 'in_progress', 'resolved')),
  manager_note text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists incidents_fleet_idx on public.incidents (fleet_id, happened_at desc);
alter table public.incidents enable row level security;

create policy "members report incidents" on public.incidents for insert with check (
  reported_by = auth.uid() and public.is_fleet_member(fleet_id)
  and (public.is_fleet_manager(fleet_id) or vehicle_id is null or public.drives_vehicle(vehicle_id)));
create policy "reporter reads own incidents" on public.incidents for select using (reported_by = auth.uid() or driver_id = auth.uid());
create policy "reporter adds to own open incident" on public.incidents for update
  using (reported_by = auth.uid() and status = 'open') with check (reported_by = auth.uid());
create policy "managers handle incidents" on public.incidents for all
  using (public.is_fleet_manager(fleet_id)) with check (public.is_fleet_manager(fleet_id));
create policy "admins read incidents" on public.incidents for select using (public.is_admin());

-- A driver can't change the status or the manager's note.
create or replace function public.protect_incident() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.updated_at := now();
  if not public.is_fleet_manager(old.fleet_id) and not public.is_admin() then
    new.status := old.status;
    new.manager_note := old.manager_note;
    new.fleet_id := old.fleet_id;
  end if;
  return new;
end $$;
drop trigger if exists incidents_protect on public.incidents;
create trigger incidents_protect before update on public.incidents
  for each row execute function public.protect_incident();
revoke execute on function public.protect_incident() from public, anon, authenticated;

-- Licences, IDs, registration, insurance and other papers, for a driver or a vehicle.
create table if not exists public.documents (
  id uuid primary key default gen_random_uuid(),
  fleet_id uuid references public.fleets on delete cascade,
  owner_type text not null check (owner_type in ('driver', 'vehicle')),
  driver_id uuid references auth.users on delete cascade,
  vehicle_id uuid references public.vehicles on delete cascade,
  kind text not null,
  title text not null default '',
  number text not null default '',
  issued_on date,
  expires_on date,
  remind_days int not null default 30,
  note text not null default '',
  file_path text,
  created_by uuid references auth.users on delete set null,
  created_at timestamptz not null default now(),
  check ((owner_type = 'driver' and driver_id is not null) or (owner_type = 'vehicle' and vehicle_id is not null))
);
create index if not exists documents_fleet_idx on public.documents (fleet_id, expires_on);
alter table public.documents enable row level security;

create policy "drivers keep own documents" on public.documents for all
  using (owner_type = 'driver' and driver_id = auth.uid())
  with check (owner_type = 'driver' and driver_id = auth.uid() and (fleet_id is null or public.is_fleet_member(fleet_id)));
create policy "drivers keep their vehicle's documents" on public.documents for all
  using (owner_type = 'vehicle' and public.drives_vehicle(vehicle_id))
  with check (owner_type = 'vehicle' and public.drives_vehicle(vehicle_id));
create policy "managers keep fleet documents" on public.documents for all
  using (public.is_fleet_manager(fleet_id)) with check (public.is_fleet_manager(fleet_id));
create policy "admins read documents" on public.documents for select using (public.is_admin());

-- Files (incident photos, document scans) live in a private bucket, one folder per fleet:
--   fleet-files/<fleet_id>/<uploader id>/<file>
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fleet-files', 'fleet-files', false, 10485760,
        array['image/jpeg', 'image/png', 'image/heic', 'application/pdf'])
on conflict (id) do nothing;

create policy "fleet members upload files" on storage.objects for insert to authenticated with check (
  bucket_id = 'fleet-files' and (storage.foldername(name))[2] = auth.uid()::text
  and public.is_fleet_member(((storage.foldername(name))[1])::uuid));
create policy "uploader or manager reads files" on storage.objects for select to authenticated using (
  bucket_id = 'fleet-files' and ((storage.foldername(name))[2] = auth.uid()::text
  or public.is_fleet_manager(((storage.foldername(name))[1])::uuid) or public.is_admin()));
create policy "uploader or manager deletes files" on storage.objects for delete to authenticated using (
  bucket_id = 'fleet-files' and ((storage.foldername(name))[2] = auth.uid()::text
  or public.is_fleet_manager(((storage.foldername(name))[1])::uuid)));

-- ---------------------------------------------------------------------------
-- Driver rules, daily driving limits and more trip events (Dec 23)
-- ---------------------------------------------------------------------------
alter table public.fleets add column if not exists speed_limit_kmh integer
  check (speed_limit_kmh is null or speed_limit_kmh between 30 and 200);
alter table public.fleets add column if not exists work_start_min integer check (work_start_min is null or work_start_min between 0 and 1439);
alter table public.fleets add column if not exists work_end_min integer check (work_end_min is null or work_end_min between 0 and 1439);
alter table public.fleets add column if not exists area_lat double precision check (area_lat is null or area_lat between -90 and 90);
alter table public.fleets add column if not exists area_lon double precision check (area_lon is null or area_lon between -180 and 180);
alter table public.fleets add column if not exists area_radius_km real check (area_radius_km is null or area_radius_km between 1 and 2000);
alter table public.fleets add column if not exists daily_limit_min integer check (daily_limit_min is null or daily_limit_min between 60 and 1440);
alter table public.fleet_members add column if not exists daily_limit_min integer check (daily_limit_min is null or daily_limit_min between 60 and 1440);

alter table public.trips add column if not exists speeding_s real not null default 0;
alter table public.trips add column if not exists over_revs integer not null default 0;
alter table public.trips add column if not exists sharp_turns integer not null default 0;

-- Managers may set a driver's limit, and nothing else on the membership.
create or replace function public.protect_member_fields() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.is_admin() then return new; end if;
  if new.fleet_id is distinct from old.fleet_id or new.user_id is distinct from old.user_id
     or new.role is distinct from old.role then
    raise exception 'Only the daily driving limit can be changed here.';
  end if;
  return new;
end $$;
revoke execute on function public.protect_member_fields() from public, anon, authenticated;
drop trigger if exists protect_member_fields on public.fleet_members;
create trigger protect_member_fields before update on public.fleet_members
  for each row execute function public.protect_member_fields();
drop policy if exists "managers update members" on public.fleet_members;
create policy "managers update members" on public.fleet_members
  for update using (public.is_fleet_manager(fleet_id)) with check (public.is_fleet_manager(fleet_id));
