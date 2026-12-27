-- Pulpería Los Sauces: base de datos del punto de venta.
-- Pegar completo en Supabase > SQL Editor > Run, una sola vez, en un proyecto NUEVO.
-- La página nunca toca las tablas: todo pasa por las funciones de este archivo,
-- que revisan quién es el usuario y calculan precios, IVA y cierres en el servidor.

begin;

create table public.pos_perfiles (
  id uuid primary key references auth.users(id) on delete restrict,
  correo text,
  nombre text not null,
  rol text not null default 'cajero' check (rol in ('admin','cajero')),
  activo boolean not null default false
);

create table public.pos_negocio (
  id int primary key default 1 check (id = 1),
  nombre text not null default 'Pulpería Los Sauces',
  cedula text not null default '',
  telefono text not null default '',
  direccion text not null default '',
  mensaje text not null default '¡Gracias por su preferencia!',
  leyenda text not null default 'Comprobante interno. No es factura electrónica.',
  descuento_max numeric(5,2) not null default 10 check (descuento_max between 0 and 100),
  ultimo_numero bigint not null default 0
);
insert into public.pos_negocio default values;

create table public.pos_cajas (
  id bigint generated always as identity primary key,
  nombre text not null unique check (nombre <> ''),
  activa boolean not null default true
);
insert into public.pos_cajas (nombre) values ('Caja 1'), ('Caja 2');

create table public.pos_productos (
  id bigint generated always as identity primary key,
  codigo text not null unique check (codigo <> ''),
  nombre text not null check (nombre <> ''),
  categoria text not null default 'Abarrotes'
    check (categoria in ('Licores','Verduras','Snacks','Abarrotes','Servicio Express')),
  unidad text not null default 'und' check (unidad in ('und','kg','serv')),
  cabys text not null default '' check (cabys ~ '^([0-9]{13})?$'),
  precio numeric(12,2) not null check (precio >= 0),          -- IVA incluido
  iva numeric(4,2) not null default 13 check (iva in (0,1,2,4,13)),
  existencia numeric(12,3) not null default 0,
  minimo numeric(12,3) not null default 0,
  activo boolean not null default true,
  actualizado_en timestamptz not null default now()
);
create index on public.pos_productos (actualizado_en);

create table public.pos_turnos (
  id bigint generated always as identity primary key,
  caja_id bigint not null references public.pos_cajas,
  usuario_id uuid not null references public.pos_perfiles,
  fondo numeric(12,2) not null check (fondo >= 0),
  abierto_en timestamptz not null default now(),
  cerrado_en timestamptz,
  contado numeric(12,2),
  esperado numeric(12,2),
  nota text not null default ''
);
create unique index pos_un_turno_por_caja on public.pos_turnos (caja_id) where cerrado_en is null;
create unique index pos_un_turno_por_usuario on public.pos_turnos (usuario_id) where cerrado_en is null;

create table public.pos_movimientos_caja (
  id bigint generated always as identity primary key,
  turno_id bigint not null references public.pos_turnos,
  usuario_id uuid not null references public.pos_perfiles,
  tipo text not null check (tipo in ('entrada','salida')),
  monto numeric(12,2) not null check (monto > 0),
  motivo text not null check (motivo <> ''),
  creado_en timestamptz not null default now()
);
create index on public.pos_movimientos_caja (turno_id);

create table public.pos_ventas (
  id uuid primary key,                       -- lo genera la caja: reintentar no duplica
  numero bigint not null unique,
  turno_id bigint not null references public.pos_turnos,
  usuario_id uuid not null references public.pos_perfiles,
  caja text not null,
  cajero text not null,
  creado_en timestamptz not null default now(),
  descuento_pct numeric(5,2) not null default 0,
  descuento numeric(12,2) not null default 0,
  iva numeric(12,2) not null,
  total numeric(12,2) not null,
  metodo text not null check (metodo in ('efectivo','tarjeta','sinpe')),
  recibido numeric(12,2) not null,
  vuelto numeric(12,2) not null,
  referencia text not null default '',
  anulada_en timestamptz,
  anulada_por text,
  anulada_motivo text
);
create index on public.pos_ventas (creado_en);
create index on public.pos_ventas (turno_id);

create table public.pos_venta_lineas (
  id bigint generated always as identity primary key,
  venta_id uuid not null references public.pos_ventas,
  producto_id bigint not null references public.pos_productos,
  codigo text not null,
  nombre text not null,
  categoria text not null,
  unidad text not null,
  cantidad numeric(12,3) not null check (cantidad > 0),
  precio numeric(12,2) not null,
  iva_tasa numeric(4,2) not null,
  iva numeric(12,2) not null,
  total numeric(12,2) not null
);
create index on public.pos_venta_lineas (venta_id);

create table public.pos_ajustes (
  id bigint generated always as identity primary key,
  producto_id bigint not null references public.pos_productos,
  usuario_id uuid not null references public.pos_perfiles,
  cantidad numeric(12,3) not null,
  motivo text not null check (motivo <> ''),
  creado_en timestamptz not null default now()
);

-- Tablas cerradas: sin políticas y sin permisos directos.
do $$ declare t text; begin
  foreach t in array array['perfiles','negocio','cajas','productos','turnos','movimientos_caja','ventas','venta_lineas','ajustes'] loop
    execute format('alter table public.pos_%s enable row level security', t);
    execute format('revoke all on public.pos_%s from anon, authenticated', t);
  end loop;
end $$;

-- El primer usuario queda como administrador; los demás, inactivos hasta que lo aprueben.
create function public.pos_usuario_nuevo() returns trigger
language plpgsql security definer set search_path = '' as $$
declare primero boolean;
begin
  perform pg_advisory_xact_lock(77001);
  primero := not exists (select 1 from public.pos_perfiles);
  insert into public.pos_perfiles (id, correo, nombre, rol, activo)
  values (new.id, new.email, coalesce(nullif(split_part(new.email,'@',1),''),'Usuario'),
          case when primero then 'admin' else 'cajero' end, primero);
  return new;
end $$;
create trigger pos_usuario_nuevo after insert on auth.users
  for each row execute function public.pos_usuario_nuevo();

-- Usuarios creados antes de ejecutar este archivo: el más antiguo queda como administrador.
insert into public.pos_perfiles (id, correo, nombre, rol, activo)
select id, email, coalesce(nullif(split_part(email,'@',1),''),'Usuario'),
  case when n = 1 then 'admin' else 'cajero' end, n = 1
from (select id, email, row_number() over (order by created_at, id) as n from auth.users) x;

-- Quién llama. Falla si no está activo o si se exige administrador.
create function public.pos_yo(p_admin boolean default false) returns public.pos_perfiles
language plpgsql stable security definer set search_path = '' as $$
declare u public.pos_perfiles;
begin
  select * into u from public.pos_perfiles where id = auth.uid() and activo;
  if u.id is null then raise exception 'Su usuario no está activo'; end if;
  if p_admin and u.rol <> 'admin' then raise exception 'Solo un administrador puede hacer esto'; end if;
  return u;
end $$;

create function public.pos_inicio() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u public.pos_perfiles;
begin
  select * into u from public.pos_perfiles where id = auth.uid();
  if u.id is null or not u.activo then
    return jsonb_build_object('perfil', jsonb_build_object('nombre', u.nombre, 'activo', false));
  end if;
  return jsonb_build_object(
    'perfil', to_jsonb(u),
    'negocio', (select to_jsonb(n) from public.pos_negocio n),
    'cajas', (select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'nombre',c.nombre,'activa',c.activa,
        'turno_id',t.id,'abierto_en',t.abierto_en,'cajero',p.nombre) order by c.id),'[]')
      from public.pos_cajas c
      left join public.pos_turnos t on t.caja_id = c.id and t.cerrado_en is null
      left join public.pos_perfiles p on p.id = t.usuario_id),
    'turno', (select jsonb_build_object('id',t.id,'caja',c.nombre,'fondo',t.fondo,'abierto_en',t.abierto_en,
        'movimientos',(select coalesce(jsonb_agg(to_jsonb(m) order by m.id desc),'[]')
                       from public.pos_movimientos_caja m where m.turno_id = t.id))
      from public.pos_turnos t join public.pos_cajas c on c.id = t.caja_id
      where t.usuario_id = u.id and t.cerrado_en is null));
end $$;

create function public.pos_productos_desde(p_desde timestamptz default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.pos_yo();
  -- Se resta un minuto para no perder cambios que se estaban guardando.
  return jsonb_build_object('hasta', now() - interval '1 minute', 'productos',
    (select coalesce(jsonb_agg(to_jsonb(p) order by p.nombre),'[]') from public.pos_productos p
     where p_desde is null or p.actualizado_en >= p_desde));
end $$;

create function public.pos_guardar_producto(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare u public.pos_perfiles := public.pos_yo(true); r public.pos_productos; v_id bigint := (p->>'id')::bigint;
begin
  if v_id is null then
    insert into public.pos_productos (codigo,nombre,categoria,unidad,cabys,precio,iva,existencia,minimo,activo)
    values (trim(p->>'codigo'), trim(p->>'nombre'), p->>'categoria', p->>'unidad', coalesce(p->>'cabys',''),
      (p->>'precio')::numeric, (p->>'iva')::numeric, coalesce((p->>'existencia')::numeric,0),
      coalesce((p->>'minimo')::numeric,0), coalesce((p->>'activo')::boolean,true)) returning * into r;
  else
    -- La existencia no se toca aquí: cambia con ventas y ajustes.
    update public.pos_productos set codigo=trim(p->>'codigo'), nombre=trim(p->>'nombre'), categoria=p->>'categoria',
      unidad=p->>'unidad', cabys=coalesce(p->>'cabys',''), precio=(p->>'precio')::numeric, iva=(p->>'iva')::numeric,
      minimo=coalesce((p->>'minimo')::numeric,0), activo=coalesce((p->>'activo')::boolean,true),
      actualizado_en=clock_timestamp()
    where id = v_id returning * into r;
    if r.id is null then raise exception 'El producto no existe'; end if;
  end if;
  return to_jsonb(r);
exception when unique_violation then
  raise exception 'Ya existe un producto con el código %', p->>'codigo';
end $$;

-- Código nuevo: se crea. Código existente: se actualiza todo menos la existencia.
create function public.pos_importar_productos(p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare f jsonb; nuevos int := 0; cambiados int := 0; v_nuevo boolean;
begin
  perform public.pos_yo(true);
  for f in select value from jsonb_array_elements(p_filas) order by value->>'codigo' loop
    insert into public.pos_productos as x (codigo,nombre,categoria,unidad,cabys,precio,iva,existencia,minimo)
    values (trim(f->>'codigo'), trim(f->>'nombre'), f->>'categoria', f->>'unidad', coalesce(f->>'cabys',''),
      (f->>'precio')::numeric, (f->>'iva')::numeric, (f->>'existencia')::numeric, (f->>'minimo')::numeric)
    on conflict (codigo) do update set nombre=excluded.nombre, categoria=excluded.categoria, unidad=excluded.unidad,
      cabys=excluded.cabys, precio=excluded.precio, iva=excluded.iva, minimo=excluded.minimo, activo=true,
      actualizado_en=clock_timestamp()
    returning (xmax = 0) into v_nuevo;
    if v_nuevo then nuevos := nuevos + 1; else cambiados := cambiados + 1; end if;
  end loop;
  return jsonb_build_object('nuevos', nuevos, 'actualizados', cambiados);
end $$;

create function public.pos_ajustar_existencia(p_producto bigint, p_cantidad numeric, p_motivo text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare u public.pos_perfiles := public.pos_yo(true); r public.pos_productos;
begin
  update public.pos_productos set existencia = existencia + p_cantidad, actualizado_en = clock_timestamp()
    where id = p_producto and unidad <> 'serv' returning * into r;
  if r.id is null then raise exception 'Este producto no lleva inventario'; end if;
  insert into public.pos_ajustes (producto_id,usuario_id,cantidad,motivo) values (p_producto,u.id,p_cantidad,trim(p_motivo));
  return to_jsonb(r);
end $$;

create function public.pos_abrir_turno(p_caja bigint, p_fondo numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare u public.pos_perfiles := public.pos_yo();
begin
  if not exists (select 1 from public.pos_cajas where id = p_caja and activa) then raise exception 'Esa caja no está activa'; end if;
  insert into public.pos_turnos (caja_id,usuario_id,fondo) values (p_caja,u.id,p_fondo);
exception when unique_violation then
  raise exception 'Esa caja ya está abierta, o usted ya tiene otra caja abierta';
end $$;

create function public.pos_mover_caja(p_tipo text, p_monto numeric, p_motivo text) returns void
language plpgsql security definer set search_path = '' as $$
declare u public.pos_perfiles := public.pos_yo(); v_turno bigint;
begin
  select id into v_turno from public.pos_turnos where usuario_id = u.id and cerrado_en is null for share;
  if v_turno is null then raise exception 'No tiene una caja abierta'; end if;
  insert into public.pos_movimientos_caja (turno_id,usuario_id,tipo,monto,motivo) values (v_turno,u.id,p_tipo,p_monto,trim(p_motivo));
end $$;

-- Interna: no revisa permisos y no se puede llamar desde la página.
create function public.pos_calcular_turno(p_turno bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select to_jsonb(x) || jsonb_build_object('diferencia', x.contado - x.esperado) from (
    select t.id, c.nombre as caja, p.nombre as cajero, t.abierto_en, t.cerrado_en, t.fondo, t.contado, t.nota,
      v.ventas, v.anuladas, v.efectivo, v.tarjeta, v.sinpe, v.total, m.entradas, m.salidas,
      coalesce(t.esperado, t.fondo + v.efectivo + m.entradas - m.salidas) as esperado
    from public.pos_turnos t
    join public.pos_cajas c on c.id = t.caja_id
    join public.pos_perfiles p on p.id = t.usuario_id
    cross join lateral (select
        count(*) filter (where anulada_en is null) as ventas,
        count(*) filter (where anulada_en is not null) as anuladas,
        coalesce(sum(total) filter (where anulada_en is null and metodo='efectivo'),0) as efectivo,
        coalesce(sum(total) filter (where anulada_en is null and metodo='tarjeta'),0) as tarjeta,
        coalesce(sum(total) filter (where anulada_en is null and metodo='sinpe'),0) as sinpe,
        coalesce(sum(total) filter (where anulada_en is null),0) as total
      from public.pos_ventas where turno_id = t.id) v
    cross join lateral (select
        coalesce(sum(monto) filter (where tipo='entrada'),0) as entradas,
        coalesce(sum(monto) filter (where tipo='salida'),0) as salidas
      from public.pos_movimientos_caja where turno_id = t.id) m
    where t.id = p_turno) x
$$;

-- Cierre a ciegas: el cajero declara lo contado y solo entonces ve lo esperado.
create function public.pos_cerrar_turno(p_turno bigint, p_contado numeric, p_nota text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare u public.pos_perfiles := public.pos_yo(); t public.pos_turnos;
begin
  select * into t from public.pos_turnos where id = p_turno for update;
  if t.id is null or (t.usuario_id <> u.id and u.rol <> 'admin') then raise exception 'No puede cerrar esa caja'; end if;
  if t.cerrado_en is not null then raise exception 'Esa caja ya estaba cerrada'; end if;
  if p_contado is null or p_contado < 0 then raise exception 'Indique el efectivo contado'; end if;
  update public.pos_turnos set esperado = (public.pos_calcular_turno(p_turno)->>'esperado')::numeric,
    contado = p_contado, nota = coalesce(trim(p_nota),''), cerrado_en = now() where id = p_turno;
  return public.pos_calcular_turno(p_turno);
end $$;

create function public.pos_venta_json(p_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select to_jsonb(v) || jsonb_build_object(
    'turno_abierto', exists (select 1 from public.pos_turnos t where t.id = v.turno_id and t.cerrado_en is null),
    'lineas', (select jsonb_agg(to_jsonb(l) order by l.id) from public.pos_venta_lineas l where l.venta_id = v.id))
  from public.pos_ventas v where v.id = p_id
$$;

create function public.pos_registrar_venta(p_id uuid, p_lineas jsonb, p_descuento numeric, p_metodo text,
  p_recibido numeric, p_referencia text, p_total numeric) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u public.pos_perfiles := public.pos_yo(); n public.pos_negocio; t public.pos_turnos; v public.pos_ventas;
  v_caja text; v_total numeric; v_bruto numeric; v_iva numeric; v_num bigint; v_pedidas int; v_halladas int;
begin
  select * into v from public.pos_ventas where id = p_id;
  if v.id is not null then
    if v.usuario_id <> u.id or v.total <> p_total then
      raise exception 'Esta venta ya se registró con el número % y otro contenido. Revísela en Ventas.', v.numero;
    end if;
    return public.pos_venta_json(p_id);
  end if;

  select * into t from public.pos_turnos where usuario_id = u.id and cerrado_en is null for share;
  if t.id is null then raise exception 'Abra una caja antes de vender'; end if;
  select nombre into v_caja from public.pos_cajas where id = t.caja_id;
  select * into n from public.pos_negocio;
  if p_descuento is null or p_descuento < 0 or p_descuento > 100 then raise exception 'Descuento inválido'; end if;
  if u.rol <> 'admin' and p_descuento > n.descuento_max then
    raise exception 'El descuento máximo para cajeros es % %%', n.descuento_max::float; end if;

  create temp table if not exists pg_temp.pos_l (producto_id bigint primary key, cantidad numeric) on commit delete rows;
  delete from pg_temp.pos_l;
  insert into pg_temp.pos_l select (e->>'producto_id')::bigint, sum((e->>'cantidad')::numeric)
    from jsonb_array_elements(p_lineas) e group by 1;
  select count(*) into v_pedidas from pg_temp.pos_l;
  if v_pedidas = 0 then raise exception 'La venta está vacía'; end if;
  if exists (select 1 from pg_temp.pos_l where cantidad is null or cantidad <= 0) then raise exception 'Cantidad inválida'; end if;

  -- Siempre en el mismo orden, para que dos cajas no se bloqueen entre sí.
  perform 1 from public.pos_productos where id in (select producto_id from pg_temp.pos_l) order by id for update;
  select count(*) into v_halladas from public.pos_productos p join pg_temp.pos_l l on l.producto_id = p.id
    where p.activo and (p.unidad = 'kg' or l.cantidad = trunc(l.cantidad));
  if v_halladas <> v_pedidas then raise exception 'Hay un producto inactivo o con una cantidad no permitida'; end if;

  select sum(round(p.precio*l.cantidad*(1-p_descuento/100))), sum(round(p.precio*l.cantidad)),
         sum(round(round(p.precio*l.cantidad*(1-p_descuento/100))*p.iva/(100+p.iva),2))
    into v_total, v_bruto, v_iva
    from public.pos_productos p join pg_temp.pos_l l on l.producto_id = p.id;
  if v_total <> p_total then raise exception 'Cambió el precio de un producto. Revise el nuevo total y cobre otra vez.'; end if;
  if p_metodo = 'efectivo' and (p_recibido is null or p_recibido < v_total) then
    raise exception 'El efectivo recibido no alcanza'; end if;

  update public.pos_negocio set ultimo_numero = ultimo_numero + 1 returning ultimo_numero into v_num;
  insert into public.pos_ventas (id,numero,turno_id,usuario_id,caja,cajero,descuento_pct,descuento,iva,total,metodo,recibido,vuelto,referencia)
  values (p_id,v_num,t.id,u.id,v_caja,u.nombre,p_descuento,v_bruto-v_total,v_iva,v_total,p_metodo,
    case when p_metodo='efectivo' then p_recibido else v_total end,
    case when p_metodo='efectivo' then p_recibido-v_total else 0 end, coalesce(trim(p_referencia),''));
  insert into public.pos_venta_lineas (venta_id,producto_id,codigo,nombre,categoria,unidad,cantidad,precio,iva_tasa,iva,total)
    select p_id,p.id,p.codigo,p.nombre,p.categoria,p.unidad,l.cantidad,p.precio,p.iva,
      round(round(p.precio*l.cantidad*(1-p_descuento/100))*p.iva/(100+p.iva),2),
      round(p.precio*l.cantidad*(1-p_descuento/100))
    from public.pos_productos p join pg_temp.pos_l l on l.producto_id = p.id order by p.nombre;
  update public.pos_productos p set existencia = existencia - l.cantidad, actualizado_en = clock_timestamp()
    from pg_temp.pos_l l where l.producto_id = p.id and p.unidad <> 'serv';
  return public.pos_venta_json(p_id);
end $$;

create function public.pos_anular_venta(p_id uuid, p_motivo text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare u public.pos_perfiles := public.pos_yo(true); v public.pos_ventas; v_abierto boolean;
begin
  if coalesce(trim(p_motivo),'') = '' then raise exception 'Escriba el motivo'; end if;
  select turno_id into v.turno_id from public.pos_ventas where id = p_id;
  select cerrado_en is null into v_abierto from public.pos_turnos where id = v.turno_id for share;
  select * into v from public.pos_ventas where id = p_id for update;
  if v.id is null then raise exception 'La venta no existe'; end if;
  if v.anulada_en is not null then raise exception 'La venta ya estaba anulada'; end if;
  if not v_abierto then
    raise exception 'Esa caja ya cerró. Registre la devolución como salida de efectivo y ajuste el inventario.'; end if;
  update public.pos_ventas set anulada_en = now(), anulada_por = u.nombre, anulada_motivo = trim(p_motivo) where id = p_id;
  perform 1 from public.pos_productos where id in (select producto_id from public.pos_venta_lineas where venta_id = p_id) order by id for update;
  update public.pos_productos p set existencia = existencia + l.cantidad, actualizado_en = clock_timestamp()
    from public.pos_venta_lineas l where l.venta_id = p_id and l.producto_id = p.id and p.unidad <> 'serv';
  return public.pos_venta_json(p_id);
end $$;

create function public.pos_ventas_lista(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u public.pos_perfiles := public.pos_yo();
begin
  return (select coalesce(jsonb_agg(public.pos_venta_json(v.id) order by v.numero desc),'[]')
    from public.pos_ventas v
    where v.creado_en >= p_desde::timestamp at time zone 'America/Costa_Rica'
      and v.creado_en < (p_hasta+1)::timestamp at time zone 'America/Costa_Rica'
      and (u.rol = 'admin' or v.usuario_id = u.id));
end $$;

create function public.pos_reporte(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare d timestamptz := p_desde::timestamp at time zone 'America/Costa_Rica';
        h timestamptz := (p_hasta+1)::timestamp at time zone 'America/Costa_Rica';
begin
  perform public.pos_yo(true);
  return jsonb_build_object(
    'resumen', (select jsonb_build_object('ventas',count(*),'total',coalesce(sum(total),0),'iva',coalesce(sum(iva),0),
        'descuento',coalesce(sum(descuento),0),
        'efectivo',coalesce(sum(total) filter (where metodo='efectivo'),0),
        'tarjeta',coalesce(sum(total) filter (where metodo='tarjeta'),0),
        'sinpe',coalesce(sum(total) filter (where metodo='sinpe'),0))
      from public.pos_ventas where creado_en >= d and creado_en < h and anulada_en is null),
    'categorias', (select coalesce(jsonb_agg(to_jsonb(x) order by x.total desc),'[]') from (
      select l.categoria as nombre, sum(l.total) as total from public.pos_venta_lineas l join public.pos_ventas v on v.id=l.venta_id
      where v.creado_en >= d and v.creado_en < h and v.anulada_en is null group by 1) x),
    'productos', (select coalesce(jsonb_agg(to_jsonb(x) order by x.total desc),'[]') from (
      select (array_agg(l.nombre order by l.id desc))[1] as nombre, l.unidad, sum(l.cantidad) as cantidad, sum(l.total) as total
      from public.pos_venta_lineas l join public.pos_ventas v on v.id=l.venta_id
      where v.creado_en >= d and v.creado_en < h and v.anulada_en is null group by l.producto_id, l.unidad order by total desc limit 10) x),
    'iva', (select coalesce(jsonb_agg(to_jsonb(x) order by x.tasa desc),'[]') from (
      select l.iva_tasa as tasa, sum(l.total) as total, sum(l.iva) as iva
      from public.pos_venta_lineas l join public.pos_ventas v on v.id=l.venta_id
      where v.creado_en >= d and v.creado_en < h and v.anulada_en is null group by 1) x),
    'turnos', (select coalesce(jsonb_agg(public.pos_calcular_turno(t.id) order by t.id desc),'[]') from public.pos_turnos t
      where t.cerrado_en is null or (t.abierto_en < h and t.cerrado_en >= d)));
end $$;

create function public.pos_guardar_negocio(p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.pos_yo(true);
  update public.pos_negocio set nombre=trim(p->>'nombre'), cedula=trim(p->>'cedula'), telefono=trim(p->>'telefono'),
    direccion=trim(p->>'direccion'), mensaje=trim(p->>'mensaje'), leyenda=trim(p->>'leyenda'),
    descuento_max=(p->>'descuento_max')::numeric where id = 1;
end $$;

create function public.pos_guardar_caja(p_id bigint, p_nombre text, p_activa boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.pos_yo(true);
  if p_id is null then insert into public.pos_cajas (nombre,activa) values (trim(p_nombre),true);
  else
    if not p_activa and exists (select 1 from public.pos_turnos where caja_id = p_id and cerrado_en is null) then
      raise exception 'Cierre la caja antes de desactivarla'; end if;
    update public.pos_cajas set nombre=trim(p_nombre), activa=p_activa where id=p_id;
  end if;
exception when unique_violation then raise exception 'Ya hay una caja con ese nombre';
end $$;

create function public.pos_usuarios() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.pos_yo(true);
  return (select coalesce(jsonb_agg(to_jsonb(p) order by p.activo desc, p.nombre),'[]') from public.pos_perfiles p);
end $$;

create function public.pos_guardar_usuario(p_id uuid, p_nombre text, p_rol text, p_activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u public.pos_perfiles := public.pos_yo(true);
begin
  if p_id = u.id and (p_rol <> 'admin' or not p_activo) then
    raise exception 'No puede quitarse a usted mismo el acceso de administrador'; end if;
  update public.pos_perfiles set nombre=trim(p_nombre), rol=p_rol, activo=p_activo where id=p_id;
end $$;

-- Solo usuarios con sesión, y solo las funciones públicas de la página.
do $$ declare f record; begin
  for f in select p.oid::regprocedure as firma, p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace
           where n.nspname='public' and p.proname like 'pos\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.firma);
    if f.proname not in ('pos_usuario_nuevo','pos_yo','pos_calcular_turno','pos_venta_json') then
      execute format('grant execute on function %s to authenticated', f.firma);
    end if;
  end loop;
end $$;

commit;
notify pgrst, 'reload schema';
