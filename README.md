# ubi

App QML para [Runik](https://github.com/nextsigner/runik) que avisa cuándo bajarse del colectivo u ómnibus.

- Guardás 3 o 4 lugares puntuales (rutas, puentes, caminos) con su nombre.
- Antes de salir, tocás el lugar donde te vas a bajar.
- Cuando faltan 2,5 veces la distancia de aviso, vibra corto y dice cuánto falta.
- Al llegar a la distancia de aviso (500 m por defecto), vibra fuerte y dice "Bajate" cada 5 segundos hasta que tocás **LISTO, YA ME BAJO**.

No muestra mapas, locales ni líneas de colectivo: solo tus lugares.

## Cómo cargar un lugar
- **Usar donde estoy ahora**: parado en el lugar (o pasando por él en el colectivo).
- **Pegar coordenadas**: en Google Maps, mantener apretado el punto, copiar las coordenadas (ej. `-34.6037, -58.3816`) y tocar **PEGAR**. También acepta un enlace de Google Maps.

## Durante el viaje
Dejá la app abierta: la pantalla no se apaga y baja el brillo sola a los 20 segundos (tocala para verla). Android frena el GPS de las apps que quedan detrás.

Necesita una versión de Runik con el objeto `dispositivo` y QtPositioning (ver `DISPOSITIVO.md` en Runik).
