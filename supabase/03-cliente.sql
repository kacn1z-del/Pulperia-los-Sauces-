-- Pulpería Los Sauces: datos opcionales del cliente en el tiquete.
-- Ejecutar después de 02-usuarios.sql, en Supabase > SQL Editor. Se puede repetir sin dañar nada.

begin;

alter table public.pos_ventas
  add column if not exists cliente_nombre text not null default '',
  add column if not exists cliente_cedula text not null default '',
  add column if not exists cliente_telefono text not null default '';

-- El cajero solo puede anotar clientes en sus propias ventas. No cambia montos ni productos.
create or replace function public.pos_cliente_venta(p_id uuid, p_nombre text, p_cedula text, p_telefono text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare u public.pos_perfiles := public.pos_yo();
begin
  if length(p_nombre) > 80 or length(p_cedula) > 30 or length(p_telefono) > 30 then
    raise exception 'Los datos del cliente son demasiado largos'; end if;
  update public.pos_ventas set cliente_nombre = coalesce(trim(p_nombre),''), cliente_cedula = coalesce(trim(p_cedula),''),
    cliente_telefono = coalesce(trim(p_telefono),'')
  where id = p_id and (usuario_id = u.id or u.rol = 'admin');
  if not found then raise exception 'No puede cambiar esa venta'; end if;
  return public.pos_venta_json(p_id);
end $$;

revoke all on function public.pos_cliente_venta(uuid,text,text,text) from public, anon;
grant execute on function public.pos_cliente_venta(uuid,text,text,text) to authenticated;

commit;
notify pgrst, 'reload schema';
select 'LISTO: ya puede poner los datos del cliente en el tiquete' as resultado;
