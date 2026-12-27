-- Pulpería Los Sauces: crear y quitar usuarios desde la página.
-- Ejecutar después de schema.sql, en Supabase > SQL Editor. Se puede repetir sin dañar nada.

begin;

alter table public.pos_perfiles add column if not exists quitado boolean not null default false;

create or replace function public.pos_usuarios() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.pos_yo(true);
  return (select coalesce(jsonb_agg(to_jsonb(p) order by p.activo desc, p.nombre),'[]') from public.pos_perfiles p where not p.quitado);
end $$;

-- Interna: cambia la clave y cierra las sesiones abiertas de ese usuario.
create or replace function public.pos_poner_clave(p_id uuid, p_clave text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_clave is null or length(p_clave) < 8 or octet_length(p_clave) > 72 then
    raise exception 'La contraseña debe tener entre 8 y 72 caracteres'; end if;
  update auth.users set encrypted_password = extensions.crypt(p_clave, extensions.gen_salt('bf', 10)),
    email_confirmed_at = coalesce(email_confirmed_at, now()), updated_at = now() where id = p_id;
  if not found then raise exception 'El usuario no existe'; end if;
  delete from auth.sessions where user_id = p_id;
end $$;

create or replace function public.pos_crear_usuario(p_correo text, p_nombre text, p_rol text, p_clave text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_correo text := lower(trim(p_correo)); v_id uuid; v_quitado boolean;
begin
  perform public.pos_yo(true);
  if v_correo is null or v_correo !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then raise exception 'Revise el correo'; end if;
  if coalesce(trim(p_nombre),'') = '' then raise exception 'Escriba el nombre'; end if;
  if p_rol is null or p_rol not in ('admin','cajero') then raise exception 'Rol inválido'; end if;

  select u.id, p.quitado into v_id, v_quitado from auth.users u
    left join public.pos_perfiles p on p.id = u.id where lower(u.email) = v_correo limit 1;
  if v_id is not null and not coalesce(v_quitado, true) then raise exception 'Ya existe un usuario con ese correo'; end if;

  if v_id is null then
    v_id := gen_random_uuid();
    insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, recovery_token, email_change, email_change_token_new)
    values ('00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated', v_correo, '', now(),
      '{"provider":"email","providers":["email"]}', '{}', now(), now(), '', '', '', '');
    insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
    values (v_id::text, v_id, jsonb_build_object('sub', v_id::text, 'email', v_correo, 'email_verified', true), 'email', now(), now(), now());
  end if;
  perform public.pos_poner_clave(v_id, p_clave);
  insert into public.pos_perfiles (id, correo, nombre, rol, activo) values (v_id, v_correo, trim(p_nombre), p_rol, true)
    on conflict (id) do update set correo = excluded.correo, nombre = excluded.nombre, rol = excluded.rol, activo = true, quitado = false;
end $$;

create or replace function public.pos_clave_usuario(p_id uuid, p_clave text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.pos_yo(true);
  if not exists (select 1 from public.pos_perfiles where id = p_id and not quitado) then raise exception 'El usuario no existe'; end if;
  perform public.pos_poner_clave(p_id, p_clave);
end $$;

-- Sin historial se borra del todo. Con ventas o turnos se quita el acceso y se conserva su nombre en el historial.
create or replace function public.pos_quitar_usuario(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u public.pos_perfiles := public.pos_yo(true);
begin
  if p_id = u.id then raise exception 'No puede quitarse a usted mismo'; end if;
  if exists (select 1 from public.pos_turnos where usuario_id = p_id and cerrado_en is null) then
    raise exception 'Ese usuario tiene una caja abierta. Ciérrela primero.'; end if;
  begin
    delete from public.pos_perfiles where id = p_id;
    if not found then raise exception 'El usuario no existe'; end if;
    delete from auth.users where id = p_id;
  exception when foreign_key_violation then
    update public.pos_perfiles set activo = false, quitado = true where id = p_id;
    perform public.pos_poner_clave(p_id, encode(extensions.gen_random_bytes(24), 'hex'));
  end;
end $$;

revoke all on function public.pos_poner_clave(uuid,text) from public, anon, authenticated;
revoke all on function public.pos_crear_usuario(text,text,text,text), public.pos_clave_usuario(uuid,text), public.pos_quitar_usuario(uuid) from public, anon;
grant execute on function public.pos_crear_usuario(text,text,text,text), public.pos_clave_usuario(uuid,text), public.pos_quitar_usuario(uuid) to authenticated;

commit;
notify pgrst, 'reload schema';
select 'LISTO: ya puede crear y quitar usuarios desde la página' as resultado;
