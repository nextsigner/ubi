# ubi

App QML para [Runik](https://github.com/nextsigner/runik) que avisa cuándo bajarse del colectivo u ómnibus.

- Guardás 3 o 4 lugares puntuales (rutas, puentes, caminos) con su nombre.
- Antes de salir, tocás el lugar donde te vas a bajar.
- Cuando faltan 2,5 veces la distancia de aviso, vibra corto y dice cuánto falta.
- Al llegar a la distancia de aviso (500 m por defecto), vibra fuerte y dice "Bajate" cada 5 segundos hasta que tocás **LISTO, YA ME BAJO**.

- Si no te bajaste y el colectivo sigue, se da cuenta de que te pasaste (estuviste cerca y ahora te alejás a más de 12 km/h): pantalla **¡TE PASASTE!**, vibra y dice a cuánta distancia quedaste cada 12 segundos hasta que tocás **ENTENDIDO**. Después lo sigue diciendo cada 500 m más.
- **SIMULAR UN VIAJE**: un colectivo de mentira sale desde donde estás, pasa por el lugar elegido y sigue de largo. Si tocás **LISTO, YA ME BAJO**, simula que te bajaste; si no, prueba el aviso de "te pasaste".

No muestra mapas, locales ni líneas de colectivo: solo tus lugares.

## Cómo cargar un lugar
- **Usar donde estoy ahora**: parado en el lugar (o pasando por él en el colectivo).
- **Pegar coordenadas**: en Google Maps, mantener apretado el punto, copiar las coordenadas (ej. `-34.6037, -58.3816`) y tocar **PEGAR**. También acepta un enlace de Google Maps.

## Durante el viaje
Dejá la app abierta: la pantalla no se apaga y baja el brillo sola a los 20 segundos (tocala para verla). Android frena el GPS de las apps que quedan detrás.

Necesita una versión de Runik con el objeto `dispositivo` y QtPositioning (ver `DISPOSITIVO.md` en Runik).

## Perfiles y categorías
Cada perfil (por ahora **Ricardo**) tiene sus propios sitios, guardados en `perfilesJson`. Hay dos categorías:
- **Sitio**: origen o destino final. Se elige para viajar y avisa para bajarse (y si te pasaste).
- **Lugar de paso**: no se elige como destino. Durante cualquier viaje avisa una vez *"Estamos en …"* con dos vibraciones cortas.

Precargados en Ricardo (coordenadas de OpenStreetMap):
- **Puente Saavedra** (sitio): parada de General Paz y Av. Cabildo / Maipú, `-34.5392635, -58.4756386`.
- **Liniers** (lugar de paso): parada General Paz y Rivadavia, `-34.6398777, -58.5299775`.

**VER SITIOS** muestra todos, de las dos categorías, en una lista a pantalla completa.
La simulación pasa por los lugares de paso antes de llegar al sitio elegido.

## Accesibilidad: pensada para usarla sin mirar
Pantalla completa, todo negro con bordes blancos de 1 px y texto blanco, sin textos explicativos.
El **modo exploración** (`Exploracion.qml`, el de hegel adaptado) está siempre activo, con o sin TalkBack
(con TalkBack, Runik le pasa el dedo con `accesibilidad.exploracionPropia`):
- **Un dedo**: dice qué hay debajo (un marco blanco lo muestra).
- **Doble toque**: activa lo que se dijo.
- **Dos dedos arriba / abajo**: desplaza la pantalla.
- **Distancia de aviso**: deslizar rápido arriba / abajo sobre el número la sube o la baja de a 100 m.

Cada control tiene `property string voz` y `function activar()`.
