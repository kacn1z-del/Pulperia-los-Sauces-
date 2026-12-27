# Caja Pulpería Los Sauces

- `index.html`: toda la página. Sin conexión configurada funciona como demostración.
- `catalogo-base.csv`: lista base de productos, sin precio ni código. Se carga en *Productos > Importar lista*.
- `supabase/schema.sql`: la base de datos.
- `supabase/02-usuarios.sql`: crear y quitar usuarios desde la página.
- `supabase/03-cliente.sql`: datos del cliente en el tiquete.

## Ponerlo a trabajar

1. **Base de datos.** Cree un proyecto nuevo en Supabase. En *SQL Editor* pegue todo `supabase/schema.sql` y pulse *Run* una sola vez. Después haga lo mismo con `02-usuarios.sql` y `03-cliente.sql`, en ese orden.
2. **Su usuario.** En *Authentication > Users > Add user* créese primero usted, con *Auto Confirm User* marcado. El usuario más antiguo queda como administrador, aunque lo haya creado antes del paso 1.
3. **Cierre el registro público.** En la configuración de *Authentication* desactive que cualquiera pueda registrarse.
4. **Conexión.** En la configuración de API del proyecto copie la URL y la clave *publishable* (o *anon*). Péguelas en `CONFIG`, al inicio de `index.html`. Nunca use la clave *secret* ni *service_role*.
5. **Publicar.** Suba `index.html` a un sitio con HTTPS (Vercel, GitHub Pages u otro) y ábralo en cada caja.
6. **Cajeros.** Créelos en la página: *Ajustes > Usuarios > Agregar usuario*.
7. **Productos.** *Productos > Importar lista* con un CSV: `codigo, nombre, precio, categoria, unidad, iva, existencia, minimo, cabys`. Solo las tres primeras son obligatorias. Revise la tarifa de IVA de cada producto: si falta, se usa 13 %.

## Impresora de 58 mm

Instale el controlador, déjela como predeterminada y elija papel de 58 mm. En la ventana de impresión: márgenes *Ninguno*, escala 100 %, sin encabezados.
Para imprimir sin esa ventana, abra Chrome con un acceso directo que termine en `--kiosk-printing` (cierre antes todas las ventanas de Chrome).

## Lector de códigos

Debe enviar *Enter* al final de cada código; casi todos vienen así. Para varias unidades escriba `6*` y escanee. Para peso, `0,350*V01`. `F2` cobra.

## Reglas del sistema

- Los precios incluyen IVA. Cada línea se redondea al colón.
- Se puede vender aunque el inventario diga cero; la caja avisa y la existencia queda negativa.
- El cajero cuenta el efectivo antes de ver cuánto debía haber.
- Solo el administrador anula ventas, y solo mientras esa caja siga abierta.
- Sin internet se puede escanear, pero no cobrar.
- El tiquete es un comprobante interno. No envía factura electrónica a Hacienda.
