import QtQuick
import QtQuick.Controls
import QtQuick.Window
import QtCore

// ubi: avisos de bajada para colectivo y ómnibus.
// Guardás 3 o 4 lugares (rutas, puentes, caminos), elegís a cuál vas
// y cuando el GPS ve que te acercás, el celular vibra y te avisa con voz.
// Si te pasaste, te avisa a cuánta distancia quedaste.
// Necesita Runik con el objeto "dispositivo" y QtPositioning (ver DISPOSITIVO.md de Runik).
//
// Pensada para usarla sin mirar: modo exploración siempre activo, igual que hegel
// (Exploracion.qml): un dedo dice qué hay debajo, doble toque activa, dos dedos desplazan.
// Cada control tiene "property string voz" y "function activar()".
// Todo negro, bordes blancos de 1 px y texto blanco, sin textos explicativos.
//
// Perfiles: cada perfil (por ahora "Ricardo") tiene sus sitios. Categorías:
//   "sitio": origen o destino (se elige para viajar, avisa para bajarse).
//   "lugar": lugar de paso; durante el viaje solo avisa "Estamos en ...".

ApplicationWindow {
    id: app
    visible: true
    visibility: Window.FullScreen
    width: 420
    height: 860
    color: "black"
    title: "ubi"

    // Texto grande, en negrita, blanco sobre negro
    property real fs: Math.max(18, Math.min(width, height) * 0.07)
    property real margen: fs * 0.5

    property bool hayDispositivo: typeof dispositivo !== "undefined"
    property bool hayVoz: typeof accesibilidad !== "undefined"
    readonly property bool hayTalkback: hayVoz && accesibilidad.talkback === true

    property var lugares: []
    property int vista: 0          // 0 inicio, 1 editar, 2 viaje, 3 lista de sitios
    property int vistaAnterior: 0  // a dónde vuelve el editor
    property var perfiles: ({})    // { "Ricardo": [ {nombre, lat, lon, radio, categoria} ] }
    property var enLugar: ({})     // lugares de paso en los que estamos ahora (por nombre)
    property int editIndex: -1     // -1 = lugar nuevo

    // GPS
    property var posActual: null
    property real precision: -1
    property real velocidad: -1    // km/h
    // 0 nada, 1 esperando GPS para un lugar nuevo, 2 esperando GPS para el editor
    property int esperandoCaptura: 0
    readonly property real precisionCaptura: 60   // metros

    // Viaje
    property int destino: -1
    property real distDestino: -1
    property real distMin: 1e9         // lo más cerca que se estuvo del destino
    property bool estuvoLejos: false
    property bool estuvoLejosPre: false
    property bool preAvisado: false
    property bool alarma: false
    property bool llego: false
    property int repeticiones: 0
    // Te pasaste
    property bool pasado: false
    property bool pasadoVisto: false   // se tocó ENTENDIDO
    property real proximoAvisoPasado: 0
    property int repeticionesPasado: 0
    readonly property real margenPasado: 150     // metros más que lo más cerca, para decidir que te pasaste
    readonly property real velocidadVehiculo: 12 // km/h: más lento es caminar (ya te bajaste)

    // Simulación de viaje (sin moverse): un colectivo de mentira va hacia el destino y sigue de largo
    property bool modoSimular: false   // esperando que se toque el destino
    property bool simulando: false
    property var simPuntos: []         // recorrido: origen, lugares de paso, destino
    property real simLargo: 0          // metros del origen al destino
    property real simRecorrido: 0      // metros recorridos
    property string mensajeSim: ""

    readonly property int maxLugares: 30
    readonly property real precisionMinima: 150   // metros: con peor precisión no se avisa

    readonly property bool alerta: vista === 2 && (alarma || pasado)

    Settings {
        id: datos
        category: "ubi"
        property string lugaresJson: "[]"      // versión vieja (sin perfiles): se pasa a Ricardo
        property string perfilesJson: ""
        property string perfilActual: "Ricardo"
        property int semillas: 0               // sitios precargados ya agregados
    }

    // El GPS está en Gps.qml: si falla, ubi abre igual y avisa
    property var gpsObj: null
    property string errorGps: ""
    property bool sinGps: errorGps !== ""
    property bool gpsConError: gpsObj !== null && gpsObj.hayError
    Binding {
        target: app.gpsObj
        property: "active"
        value: !app.hayDispositivo || dispositivo.ubicacion !== 2
        when: app.gpsObj !== null
    }
Settings{
id: apps
property bool autoLoad: false
Component.onCompleted: apps.autoLoad=false
}

    function crearGps() {
        try {
            let c = Qt.createComponent("Gps.qml")
            if (c.status === Component.Ready) {
                let o = c.createObject(app)
                if (o) {
                    o.fix.connect(app.posicionReal)
                    gpsObj = o
                    return
                }
                errorGps = "No se pudo crear el GPS"
            } else {
                errorGps = c.errorString()
            }
        } catch (e) {
            errorGps = "" + e
        }
        console.log("ubi GPS: " + errorGps)
    }

    // Alarma de llegada: repite vibración y voz hasta que se toque "LISTO"
    Timer {
        id: tAlarma
        interval: 5000
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (app.repeticiones >= 24) {   // unos 2 minutos
                app.pararAlarma()
                return
            }
            app.repeticiones++
            app.vibrarPatron([0, 1000, 300, 1000, 300, 1000])
            app.hablar("Bajate. Llegando a " + app.nombreDestino())
        }
    }

    // Alarma de "te pasaste": repite hasta que se toque "ENTENDIDO"
    Timer {
        id: tPasado
        interval: 12000
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (app.repeticionesPasado >= 10) { app.entendido(); return }
            app.repeticionesPasado++
            app.vibrarPatron([0, 500, 200, 500, 200, 500, 200, 500])
            app.hablar("Te pasaste de " + app.nombreDestino() + ". Ya estás a " + app.textoDist(app.distDestino))
        }
    }

    Timer {
        id: tSim
        interval: 1000
        repeat: true
        onTriggered: app.pasoSimulacion()
    }

    // Baja el brillo durante el viaje para ahorrar batería
    Timer {
        id: tBrillo
        interval: 20000
        onTriggered: if (app.vista === 2 && !app.alerta) app.ponerBrillo(0.03)
    }

    onClosing: (close) => {
        if (vista !== 0) {
            close.accepted = false
            if (vista === 2) terminarViaje()
            else if (vista === 1) vista = vistaAnterior
            else vista = 0
        } else {
            soltarPantalla()
        }
    }

    onVistaChanged: { esperandoCaptura = 0; modoSimular = false }

    Component.onCompleted: {
        cargar()
        crearGps()
        if (hayDispositivo && dispositivo.ubicacion !== 1)
            Qt.callLater(function() { dispositivo.pedirUbicacion() })
        tSaludo.start()
    }

    Timer {
        id: tSaludo
        interval: 1200
        onTriggered: app.hablar("ubi. Pasá el dedo para escuchar qué hay. Doble toque para activar. "
                                + "Dos dedos para ver más abajo."
                                + (app.hayDispositivo ? "" : " Atención: esta versión de Runik no puede vibrar."))
    }

    // ---------- Funciones ----------

    function leerJson(t, def) {
        try { let v = JSON.parse(t); return v === null || v === undefined ? def : v } catch (e) { return def }
    }

    function cargar() {
        let p = datos.perfilesJson !== "" ? leerJson(datos.perfilesJson, null) : null
        if (!p || typeof p !== "object") {
            // Primera vez con perfiles: los lugares de antes pasan al perfil Ricardo como "sitio"
            p = {}
            let viejos = leerJson(datos.lugaresJson, [])
            p["Ricardo"] = Array.isArray(viejos) ? viejos : []
        }
        if (!p[datos.perfilActual]) datos.perfilActual = Object.keys(p).length ? Object.keys(p)[0] : "Ricardo"
        if (!p[datos.perfilActual]) p[datos.perfilActual] = []
        for (let k in p)
            for (let i = 0; i < p[k].length; i++)
                if (p[k][i].categoria !== "lugar") p[k][i].categoria = "sitio"
        sembrarRicardo(p)
        perfiles = p
        lugares = p[datos.perfilActual]
        datos.perfilesJson = JSON.stringify(p)
    }

    // Sitios precargados del perfil Ricardo (coordenadas de OpenStreetMap)
    function sembrarRicardo(p) {
        if (datos.semillas >= 1) return
        if (!p["Ricardo"]) p["Ricardo"] = []
        let r = p["Ricardo"]
        function poner(n) {
            for (let i = 0; i < r.length; i++)
                if (r[i].nombre.toLowerCase() === n.nombre.toLowerCase()) {
                    r[i].lat = n.lat; r[i].lon = n.lon; r[i].categoria = n.categoria
                    return
                }
            r.push(n)
        }
        // Parada del 28 en General Paz y Av. Cabildo / Maipú
        poner({ nombre: "Puente Saavedra", lat: -34.5392635, lon: -58.4756386, radio: 500, categoria: "sitio" })
        // Parada General Paz y Rivadavia
        poner({ nombre: "Liniers", lat: -34.6398777, lon: -58.5299775, radio: 400, categoria: "lugar" })
        datos.semillas = 1
    }

    function guardar(l) {
        let p = perfiles
        p[datos.perfilActual] = l
        perfiles = p
        datos.perfilesJson = JSON.stringify(p)
        lugares = l
    }

    function esLugarDePaso(i) { return i >= 0 && i < lugares.length && lugares[i].categoria === "lugar" }
    function nombreCategoria(l) { return l.categoria === "lugar" ? "lugar de paso" : "sitio" }
    function cantidad(cat) {
        let n = 0
        for (let i = 0; i < lugares.length; i++) if ((lugares[i].categoria === "lugar") === (cat === "lugar")) n++
        return n
    }

    function abrirLista(simular) {
        vista = 3
        modoSimular = simular
        lista3.contentY = 0
        hablar((simular ? "Elegí el sitio para simular el viaje. " : "Lista de sitios. ")
               + cantidad("sitio") + " sitios y " + cantidad("lugar") + " lugares de paso")
    }

    function vibrar(ms) { if (hayDispositivo) dispositivo.vibrar(ms) }
    function vibrarPatron(p) { if (hayDispositivo) dispositivo.vibrarPatron(p) }
    // Habla por el mejor medio: con TalkBack lo lee TalkBack, si no la voz de Runik
    function hablar(t) {
        console.log("ubi voz: " + t)
        if (hayTalkback) { accesibilidad.anunciar(t); return }
        if (hayVoz) accesibilidad.decir(t)
    }
    function callar() { if (hayVoz) accesibilidad.callar() }
    function ponerBrillo(b) { if (hayDispositivo) dispositivo.brillo(b) }
    function soltarPantalla() {
        if (!hayDispositivo) return
        dispositivo.pantallaEncendida = false
        dispositivo.brillo(-1)
    }
    // Lo llama el modo exploración al tocar la pantalla
    function tocado() { despertarPantalla() }

    function nombreDestino() {
        return destino >= 0 && destino < lugares.length ? lugares[destino].nombre : ""
    }

    // Distancia en metros entre dos puntos (fórmula del haversine)
    function metros(lat1, lon1, lat2, lon2) {
        let r = 6371000, rad = Math.PI / 180
        let dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad
        let a = Math.sin(dLat / 2) * Math.sin(dLat / 2)
              + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(dLon / 2) * Math.sin(dLon / 2)
        return 2 * r * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))
    }

    function distanciaA(i) {
        if (!posActual || i < 0 || i >= lugares.length) return -1
        return metros(posActual.lat, posActual.lon, lugares[i].lat, lugares[i].lon)
    }

    function textoDist(m) {
        if (m < 0) return "—"
        if (m < 1000) return (Math.round(m / 10) * 10) + " metros"
        return (m / 1000).toFixed(1).replace(".", ",") + " km"
    }

    // Acepta "-34.6037, -58.3816", "-34,6037 -58,3816" o un enlace de Google Maps
    function parsearCoordenadas(t) {
        if (!t) return null
        let m = t.match(/(-?\d{1,3}\.\d+)[^\d.-]+(-?\d{1,3}\.\d+)/)
        if (!m) {
            let m2 = t.match(/(-?\d{1,3},\d+)\s+(-?\d{1,3},\d+)/)
            if (m2) m = [m2[0], m2[1].replace(",", "."), m2[2].replace(",", ".")]
        }
        if (!m) return null
        let lat = parseFloat(m[1]), lon = parseFloat(m[2])
        if (isNaN(lat) || isNaN(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) return null
        return { lat: lat, lon: lon }
    }

    // Posiciones del GPS de verdad (se ignoran mientras se simula)
    function posicionReal(lat, lon, prec, vel) {
        if (simulando) return
        procesarPosicion(lat, lon, prec, vel)
    }

    function tocarLugar(i) {
        if (esLugarDePaso(i)) {
            hablar(lugares[i].nombre + " es un lugar de paso: te aviso cuando pases, pero no se elige como destino")
            return
        }
        if (modoSimular) iniciarSimulacion(i)
        else iniciarViaje(i)
    }

    // Arranca desde donde estoy (o desde otro sitio si no hay GPS), pasa por los
    // lugares de paso (del más cercano al más lejano) y llega al sitio elegido.
    function iniciarSimulacion(i) {
        modoSimular = false
        let origen = null
        if (posActual) origen = { lat: posActual.lat, lon: posActual.lon }
        else {
            for (let k = 0; k < lugares.length; k++)
                if (k !== i && !esLugarDePaso(k)) { origen = lugares[k]; break }
        }
        if (!origen) {
            mensajeSim = "Para simular hace falta GPS o otro sitio guardado como salida."
            hablar(mensajeSim)
            return
        }
        let dest = lugares[i]
        if (metros(origen.lat, origen.lon, dest.lat, dest.lon) <= dest.radio * 1.2) {
            mensajeSim = "Estás muy cerca de " + dest.nombre + " para simular el viaje."
            hablar(mensajeSim)
            return
        }
        let paso = []
        for (let k = 0; k < lugares.length; k++)
            if (esLugarDePaso(k)) paso.push(lugares[k])
        paso.sort(function(a, b) { return metros(origen.lat, origen.lon, a.lat, a.lon) - metros(origen.lat, origen.lon, b.lat, b.lon) })
        let pts = [{ lat: origen.lat, lon: origen.lon, radio: 0 }]
        for (let k = 0; k < paso.length; k++) pts.push({ lat: paso[k].lat, lon: paso[k].lon, radio: paso[k].radio })
        pts.push({ lat: dest.lat, lon: dest.lon, radio: dest.radio })
        let largo = 0
        for (let k = 0; k < pts.length; k++) {
            pts[k].acum = largo
            if (k + 1 < pts.length) largo += metros(pts[k].lat, pts[k].lon, pts[k + 1].lat, pts[k + 1].lon)
        }
        mensajeSim = ""
        simPuntos = pts
        simLargo = largo
        simRecorrido = 0
        simulando = true
        iniciarViaje(i)
        tSim.start()
    }

    // Posición a "s" metros del origen sobre el recorrido (después del final sigue derecho)
    function puntoSim(s) {
        let pts = simPuntos
        let k = 0
        while (k + 2 < pts.length && s > pts[k + 1].acum) k++
        let a = pts[k], b = pts[k + 1]
        let tramo = Math.max(1, b.acum - a.acum)
        let f = (s - a.acum) / tramo
        return { lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f }
    }

    // El colectivo de mentira sigue de largo después del destino.
    // Si se toca LISTO antes de pasarse, se simula que te bajaste.
    function pasoSimulacion() {
        if (destino < 0) { tSim.stop(); return }
        if (llego && !pasado) {
            tSim.stop()
            hablar("Simulación: te bajaste. Doble toque en terminar viaje para volver.")
            return
        }
        // Próximo punto del recorrido (lugar de paso o destino)
        let prox = null
        for (let k = 1; k < simPuntos.length; k++)
            if (simPuntos[k].acum > simRecorrido) { prox = simPuntos[k]; break }
        let paso = 30   // 108 km/h cerca de los puntos y después del destino
        if (prox) {
            let falta = prox.acum - simRecorrido
            let cerca = prox.radio * 3
            if (falta > cerca) paso = Math.max(150, (falta - cerca) / 8)
            else paso = prox === simPuntos[simPuntos.length - 1] ? 30 : 60
            if (paso > falta) paso = falta   // pasa justo por el punto
        }
        simRecorrido += paso
        if (simRecorrido > simLargo + 2000) {
            tSim.stop()
            hablar("Fin de la simulación")
            return
        }
        let q = puntoSim(simRecorrido)
        procesarPosicion(q.lat, q.lon, 5, paso * 3.6)
    }

    function procesarPosicion(lat, lon, prec, vel) {
        precision = prec
        velocidad = vel
        posActual = { lat: lat, lon: lon }

        if (esperandoCaptura !== 0 && prec >= 0 && prec <= precisionCaptura) {
            let modo = esperandoCaptura
            esperandoCaptura = 0
            if (modo === 1) capturarNuevo()
            else capturarEnEditor()
        }

        if (vista !== 2 || destino < 0) return
        let d = distanciaA(destino)
        distDestino = d
        if (precision > precisionMinima) return

        avisarLugaresDePaso()

        let radio = lugares[destino].radio
        if (d < distMin) distMin = d
        if (d > radio * 1.2) estuvoLejos = true
        if (d > radio * 2.5) estuvoLejosPre = true

        // Te pasaste: estuviste cerca, ahora te alejás y vas en un vehículo
        // (sin dato de velocidad: si ya tocaste LISTO se supone que te bajaste)
        let enVehiculo = vel > velocidadVehiculo || (vel < 0 && !llego)
        if (!pasado && estuvoLejos && distMin <= radio * 2 && d > distMin + margenPasado && enVehiculo) {
            empezarPasado()
            return
        }
        if (pasado) {
            if (pasadoVisto && d >= proximoAvisoPasado) {
                proximoAvisoPasado = d + 500
                vibrar(400)
                hablar("Ya estás a " + textoDist(d) + " de " + nombreDestino())
            }
            return
        }
        if (llego) return

        if (!alarma && estuvoLejos && d <= radio) {
            dispararAlarma()
        } else if (!preAvisado && estuvoLejosPre && d <= radio * 2.5 && d > radio) {
            preAvisado = true
            vibrar(600)
            hablar("Faltan " + textoDist(d) + " para " + nombreDestino())
        }
    }

    // Durante el viaje: "Estamos en Liniers" al entrar en un lugar de paso (una vez por pasada)
    function avisarLugaresDePaso() {
        let e = enLugar
        for (let k = 0; k < lugares.length; k++) {
            if (!esLugarDePaso(k)) continue
            let l = lugares[k]
            let dl = metros(posActual.lat, posActual.lon, l.lat, l.lon)
            if (!e[l.nombre] && dl <= l.radio) {
                e[l.nombre] = true
                vibrarPatron([0, 200, 150, 200])
                hablar("Estamos en " + l.nombre)
            } else if (e[l.nombre] && dl > l.radio * 2) {
                e[l.nombre] = false
            }
        }
        enLugar = e
    }

    function iniciarViaje(i) {
        enLugar = ({})
        destino = i
        distDestino = distanciaA(i)
        distMin = 1e9
        estuvoLejos = false
        estuvoLejosPre = false
        preAvisado = false
        alarma = false
        llego = false
        pasado = false
        pasadoVisto = false
        vista = 2
        if (hayDispositivo) dispositivo.pantallaEncendida = true
        ponerBrillo(-1)
        tBrillo.restart()
        vibrar(200)
        hablar((simulando ? "Simulación. " : "") + "Viaje a " + lugares[i].nombre + ". Te aviso cuando estés cerca.")
    }

    function dispararAlarma() {
        alarma = true
        repeticiones = 0
        tBrillo.stop()
        ponerBrillo(1)
        tAlarma.start()
    }

    function pararAlarma() {
        tAlarma.stop()
        alarma = false
        llego = true
        if (hayDispositivo) dispositivo.cancelarVibracion()
        callar()
    }

    function empezarPasado() {
        tAlarma.stop()
        alarma = false
        pasado = true
        pasadoVisto = false
        repeticionesPasado = 0
        tBrillo.stop()
        ponerBrillo(1)
        tPasado.start()
    }

    function entendido() {
        tPasado.stop()
        pasadoVisto = true
        proximoAvisoPasado = distDestino + 500
        if (hayDispositivo) dispositivo.cancelarVibracion()
        callar()
        tBrillo.restart()
    }

    function terminarViaje() {
        tSim.stop()
        simulando = false
        tAlarma.stop()
        tPasado.stop()
        if (hayDispositivo) dispositivo.cancelarVibracion()
        alarma = false
        pasado = false
        tBrillo.stop()
        destino = -1
        llego = false
        vista = 0
        soltarPantalla()
        hablar("Viaje terminado")
    }

    function despertarPantalla() {
        if (vista === 2 && !alerta) {
            ponerBrillo(-1)
            tBrillo.restart()
        }
    }

    // Guarda donde estoy: abre el editor con la ubicación ya puesta
    function capturarNuevo() {
        abrirEditor(-1)
        tfNombre.text = "Lugar " + (lugares.length + 1)
        capturarEnEditor()
    }

    function capturarEnEditor() {
        editor.lat = posActual.lat
        editor.lon = posActual.lon
        vibrar(300)
        hablar("Ubicación tomada" + (precision >= 0 ? ", precisión " + Math.round(precision) + " metros" : "")
               + ". Podés cambiar el nombre y después tocá guardar.")
    }

    function pedirCaptura(modo) {
        if (esperandoCaptura !== 0) {   // segundo toque: cancelar
            esperandoCaptura = 0
            hablar("Cancelado")
            return
        }
        if (posActual && precision >= 0 && precision <= precisionCaptura) {
            if (modo === 1) capturarNuevo()
            else capturarEnEditor()
        } else {
            esperandoCaptura = modo
            hablar("Esperando el GPS")
        }
    }

    function textoCaptura(modo) {
        if (esperandoCaptura === modo)
            return "ESPERANDO GPS…" + (precision >= 0 ? " (±" + Math.round(precision) + " m)" : "") + "\nTocá para cancelar"
        return modo === 1 ? "GUARDAR DONDE ESTOY AHORA" : "USAR DONDE ESTOY AHORA"
    }

    function abrirEditor(i) {
        if (vista !== 1) vistaAnterior = vista
        editIndex = i
        let l = i >= 0 ? lugares[i] : null
        tfNombre.text = l ? l.nombre : ""
        editor.lat = l ? l.lat : NaN
        editor.lon = l ? l.lon : NaN
        editor.radio = l ? l.radio : 500
        editor.categoria = l ? l.categoria : "sitio"
        editor.confirmarBorrar = false
        editor.contentY = 0
        tfCoords.text = ""
        vista = 1
        hablar(i >= 0 ? "Editar " + l.nombre : "Nuevo lugar")
    }

    function cambiarRadio(n) {
        editor.radio = Math.max(100, Math.min(3000, editor.radio + n))
        hablar("Avisar a " + editor.radio + " metros")
    }

    // ---------- Componentes (todo negro, borde blanco de 1 px, texto blanco) ----------

    component Boton: Rectangle {
        id: b
        property string texto: ""
        property string nombreAccesible: texto.replace(/\n/g, ". ")
        property bool habilitado: true
        property real tamTexto: app.fs
        // Modo exploración
        property string voz: nombreAccesible + (habilitado ? ", botón" : ", botón. Ahora no se puede usar")
        function activar() {
            if (b.habilitado) b.click()
            else app.hablar(b.nombreAccesible + ". Ahora no se puede usar")
        }
        signal click()
        width: parent ? parent.width : 300
        height: Math.max(app.fs * 2.6, txtB.contentHeight + app.fs)
        radius: app.fs * 0.3
        color: "black"
        border.color: "white"
        border.width: 1
        Text {
            id: txtB
            anchors.centerIn: parent
            width: parent.width - app.fs
            text: b.texto
            color: "white"
            font.pixelSize: b.tamTexto
            font.bold: true
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
        }
        Accessible.role: Accessible.Button
        Accessible.name: b.nombreAccesible
        Accessible.focusable: true
        Accessible.onPressAction: if (b.habilitado) b.click()
        MouseArea {
            anchors.fill: parent
            onClicked: if (b.habilitado) b.click()
        }
    }

    // Recuadro con información (no es un botón): dice "voz" al pasar el dedo
    component Info: Rectangle {
        id: inf
        property string texto: ""
        property string voz: texto.replace(/\n/g, ". ")
        property real tamTexto: app.fs
        width: parent ? parent.width : 300
        height: Math.max(app.fs * 2.2, txtI.contentHeight + app.fs)
        radius: app.fs * 0.3
        color: "black"
        border.color: "white"
        border.width: 1
        Text {
            id: txtI
            anchors.centerIn: parent
            width: parent.width - app.fs
            text: inf.texto
            color: "white"
            font.pixelSize: inf.tamTexto
            font.bold: true
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
        }
        Accessible.role: Accessible.StaticText
        Accessible.name: inf.voz
    }

    component Campo: TextField {
        id: campo
        property string nombreCampo: ""
        property string voz: "Campo " + nombreCampo + ": " + (text !== "" ? text : "vacío") + ". Doble toque para escribir"
        function activar() {
            campo.forceActiveFocus()
            Qt.inputMethod.show()
            app.hablar("Escribí " + nombreCampo)
        }
        width: parent ? parent.width : 300
        color: "white"
        font.pixelSize: app.fs
        font.bold: true
        placeholderTextColor: "white"
        padding: app.fs * 0.5
        Accessible.name: nombreCampo
        background: Rectangle {
            color: "black"
            border.color: "white"
            border.width: 1
            radius: app.fs * 0.3
        }
    }

    // ---------- Pantallas ----------

    Item {
        id: xApp
        anchors.fill: parent

        // ---------- Vista 0: inicio ----------

        Flickable {
            id: lista
            anchors.fill: parent
            visible: app.vista === 0
            contentHeight: col0.height + app.margen * 2
            clip: true
            Column {
                id: col0
                x: app.margen
                y: app.margen
                width: parent.width - app.margen * 2
                spacing: app.fs * 0.5

                Info {
                    texto: {
                        if (app.sinGps) return "Sin GPS"
                        if (app.hayDispositivo && dispositivo.ubicacion === 2) return "Sin permiso de GPS"
                        if (!app.posActual) return app.gpsConError ? "GPS apagado" : "Buscando GPS"
                        return "GPS ±" + Math.round(app.precision) + " m"
                    }
                    voz: {
                        if (app.sinGps) return "El GPS no cargó: " + app.errorGps
                        if (app.hayDispositivo && dispositivo.ubicacion === 2) return "Sin permiso de ubicación. Activalo en los ajustes de Android"
                        if (!app.posActual) return app.gpsConError ? "El GPS no responde. Revisá que la ubicación esté prendida" : "Buscando el GPS"
                        return "GPS listo, precisión " + Math.round(app.precision) + " metros"
                    }
                }

                Boton {
                    visible: app.hayDispositivo && dispositivo.ubicacion !== 1
                    texto: "PERMISO DE GPS"
                    nombreAccesible: "Dar permiso de ubicación"
                    onClick: dispositivo.pedirUbicacion()
                }

                Boton {
                    texto: "PERFIL: " + datos.perfilActual.toUpperCase()
                    nombreAccesible: "Perfil " + datos.perfilActual
                                     + (Object.keys(app.perfiles).length > 1 ? ". Doble toque para cambiar de perfil" : "")
                    onClick: {
                        let ks = Object.keys(app.perfiles)
                        if (ks.length < 2) { app.hablar("Perfil " + datos.perfilActual + ". Por ahora es el único perfil"); return }
                        let i = (ks.indexOf(datos.perfilActual) + 1) % ks.length
                        datos.perfilActual = ks[i]
                        app.lugares = app.perfiles[ks[i]]
                        app.hablar("Perfil " + ks[i])
                    }
                }

                Boton {
                    texto: "VER SITIOS (" + app.lugares.length + ")"
                    nombreAccesible: "Ver la lista de sitios y lugares de paso. Hay " + app.lugares.length
                    onClick: app.abrirLista(false)
                }

                Boton {
                    visible: app.lugares.length < app.maxLugares
                    texto: app.esperandoCaptura === 1
                           ? "ESPERANDO GPS" + (app.precision >= 0 ? " ±" + Math.round(app.precision) + " m" : "")
                           : "GUARDAR DONDE ESTOY"
                    nombreAccesible: app.esperandoCaptura === 1
                                     ? "Esperando el GPS para guardar este lugar. Doble toque para cancelar"
                                     : "Guardar donde estoy ahora como un sitio nuevo"
                    onClick: app.pedirCaptura(1)
                }

                Boton {
                    visible: app.lugares.length < app.maxLugares
                    texto: "AGREGAR CON COORDENADAS"
                    nombreAccesible: "Agregar un sitio escribiendo o pegando sus coordenadas"
                    onClick: app.abrirEditor(-1)
                }

                Boton {
                    visible: app.cantidad("sitio") > 0
                    texto: "SIMULAR UN VIAJE"
                    nombreAccesible: "Simular un viaje. Después elegí el sitio donde te querés bajar"
                    onClick: {
                        app.mensajeSim = ""
                        app.abrirLista(true)
                    }
                }

                Boton {
                    texto: "PROBAR VIBRACIÓN"
                    nombreAccesible: "Probar la vibración"
                    onClick: {
                        app.vibrarPatron([0, 800, 300, 800])
                        app.hablar(app.hayDispositivo ? "Así te voy a avisar" : "Esta versión de Runik no puede vibrar")
                    }
                }
            }
        }

        // ---------- Vista 3: lista de sitios (pantalla completa) ----------

        Flickable {
            id: lista3
            anchors.fill: parent
            visible: app.vista === 3
            contentHeight: col3.height + app.margen * 2
            clip: true
            Column {
                id: col3
                x: app.margen
                y: app.margen
                width: parent.width - app.margen * 2
                spacing: app.fs * 0.5

                Repeater {
                    model: app.lugares.length
                    delegate: Rectangle {
                        id: fila
                        required property int index
                        property var lugar: app.lugares[index]
                        property bool dePaso: lugar.categoria === "lugar"
                        property string voz: lugar.nombre + ", " + app.nombreCategoria(lugar)
                                             + (app.posActual ? ", a " + app.textoDist(app.distanciaA(index)) : "")
                                             + ". " + (index + 1) + " de " + app.lugares.length
                                             + (dePaso ? "" : (app.modoSimular ? ". Doble toque para simular el viaje" : ". Doble toque para viajar"))
                        function activar() { app.tocarLugar(fila.index) }
                        width: col3.width
                        height: colFila.height + app.fs
                        radius: app.fs * 0.3
                        color: "black"
                        border.color: "white"
                        border.width: 1
                        Accessible.role: Accessible.Button
                        Accessible.name: voz
                        Accessible.focusable: true
                        Accessible.onPressAction: app.tocarLugar(index)
                        MouseArea {
                            anchors.fill: parent
                            onClicked: app.tocarLugar(fila.index)
                        }
                        Column {
                            id: colFila
                            x: app.fs * 0.5
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - app.fs * 1.5 - btnEditar.width
                            spacing: app.fs * 0.2
                            Text {
                                width: parent.width
                                text: fila.lugar.nombre
                                color: "white"
                                font.pixelSize: app.fs * 1.2
                                font.bold: true
                                wrapMode: Text.WordWrap
                            }
                            Text {
                                width: parent.width
                                text: (fila.dePaso ? "de paso" : "sitio") + (app.posActual ? " · " + app.textoDist(app.distanciaA(fila.index)) : "")
                                color: "white"
                                font.pixelSize: app.fs * 0.9
                                font.bold: true
                            }
                        }
                        Boton {
                            id: btnEditar
                            width: app.fs * 3.6
                            height: app.fs * 2
                            anchors.right: parent.right
                            anchors.rightMargin: app.fs * 0.4
                            anchors.verticalCenter: parent.verticalCenter
                            texto: "Editar"
                            tamTexto: app.fs * 0.85
                            nombreAccesible: "Editar " + fila.lugar.nombre
                            onClick: app.abrirEditor(fila.index)
                        }
                    }
                }

                Boton {
                    texto: app.modoSimular ? "CANCELAR" : "VOLVER"
                    nombreAccesible: app.modoSimular ? "Cancelar la simulación y volver" : "Volver al inicio"
                    onClick: { app.vista = 0; app.hablar("Inicio") }
                }
            }
        }

        // ---------- Vista 1: agregar / editar lugar ----------

        Flickable {
            id: editor
            anchors.fill: parent
            visible: app.vista === 1
            contentHeight: col1.height + app.margen * 2 + Qt.inputMethod.keyboardRectangle.height
            clip: true

            property real lat: NaN
            property real lon: NaN
            property int radio: 500
            property string categoria: "sitio"
            property bool confirmarBorrar: false
            property bool tieneUbicacion: !isNaN(lat) && !isNaN(lon)

            Column {
                id: col1
                x: app.margen
                y: app.margen
                width: parent.width - app.margen * 2
                spacing: app.fs * 0.5

                Campo {
                    id: tfNombre
                    nombreCampo: "nombre"
                    placeholderText: "Nombre"
                }

                Boton {
                    texto: editor.categoria === "lugar" ? "LUGAR DE PASO" : "SITIO"
                    nombreAccesible: (editor.categoria === "lugar"
                                      ? "Categoría lugar de paso: solo aviso cuando pasás. "
                                      : "Categoría sitio: origen o destino, aviso para bajarte. ")
                                     + "Doble toque para cambiarla"
                    onClick: {
                        editor.categoria = editor.categoria === "lugar" ? "sitio" : "lugar"
                        app.hablar(editor.categoria === "lugar" ? "Lugar de paso" : "Sitio")
                    }
                }

                Boton {
                    texto: app.esperandoCaptura === 2
                           ? "ESPERANDO GPS" + (app.precision >= 0 ? " ±" + Math.round(app.precision) + " m" : "")
                           : (editor.tieneUbicacion ? "UBICACIÓN ✓" : "USAR DONDE ESTOY")
                    nombreAccesible: app.esperandoCaptura === 2
                                     ? "Esperando el GPS. Doble toque para cancelar"
                                     : (editor.tieneUbicacion ? "Ubicación cargada. Doble toque para cambiarla por donde estás ahora"
                                                              : "Falta la ubicación. Doble toque para usar donde estás ahora")
                    onClick: app.pedirCaptura(2)
                }

                Campo {
                    id: tfCoords
                    nombreCampo: "coordenadas"
                    placeholderText: "Coordenadas"
                    inputMethodHints: Qt.ImhNoPredictiveText
                    onTextChanged: {
                        let c = app.parsearCoordenadas(text)
                        if (c) {
                            editor.lat = c.lat
                            editor.lon = c.lon
                        }
                    }
                }
                Boton {
                    visible: typeof clipboard !== "undefined"
                    texto: "PEGAR"
                    nombreAccesible: "Pegar coordenadas copiadas de Google Maps"
                    onClick: {
                        tfCoords.text = clipboard.getText()
                        app.hablar(app.parsearCoordenadas(tfCoords.text)
                                   ? "Coordenadas leídas" : "No encontré coordenadas en lo que copiaste")
                    }
                }

                Row {
                    width: col1.width
                    spacing: app.fs * 0.4
                    Boton {
                        width: app.fs * 2.6
                        texto: "−"
                        nombreAccesible: "Avisar más cerca, ahora " + editor.radio + " metros"
                        onClick: app.cambiarRadio(-100)
                    }
                    Info {
                        width: col1.width - app.fs * 6
                        height: app.fs * 2.6
                        texto: editor.radio + " m"
                        tamTexto: app.fs * 1.2
                        voz: "Avisar a " + editor.radio + " metros. Deslizá hacia arriba o hacia abajo para cambiarlo"
                        function subir() { app.cambiarRadio(100) }
                        function bajar() { app.cambiarRadio(-100) }
                    }
                    Boton {
                        width: app.fs * 2.6
                        texto: "+"
                        nombreAccesible: "Avisar más lejos, ahora " + editor.radio + " metros"
                        onClick: app.cambiarRadio(100)
                    }
                }

                Boton {
                    texto: "GUARDAR"
                    habilitado: tfNombre.text.trim() !== "" && editor.tieneUbicacion
                    nombreAccesible: habilitado ? "Guardar " + tfNombre.text.trim()
                                     : (tfNombre.text.trim() === "" ? "Guardar. Falta el nombre" : "Guardar. Falta la ubicación")
                    onClick: {
                        let l = app.lugares.slice()
                        let nuevo = { nombre: tfNombre.text.trim(), lat: editor.lat, lon: editor.lon,
                                      radio: editor.radio, categoria: editor.categoria }
                        if (app.editIndex >= 0) l[app.editIndex] = nuevo
                        else l.push(nuevo)
                        app.guardar(l)
                        app.vista = app.vistaAnterior
                        app.hablar(nuevo.nombre + " guardado")
                    }
                }

                Boton {
                    visible: app.editIndex >= 0
                    texto: editor.confirmarBorrar ? "CONFIRMAR BORRAR" : "BORRAR"
                    nombreAccesible: editor.confirmarBorrar ? "Confirmar: borrar este lugar" : "Borrar este lugar"
                    onClick: {
                        if (!editor.confirmarBorrar) {
                            editor.confirmarBorrar = true
                            app.hablar("Doble toque otra vez para borrar")
                            return
                        }
                        let l = app.lugares.slice()
                        let n = l[app.editIndex].nombre
                        l.splice(app.editIndex, 1)
                        app.guardar(l)
                        app.vista = app.vistaAnterior
                        app.hablar(n + " borrado")
                    }
                }

                Boton {
                    texto: "VOLVER"
                    nombreAccesible: "Volver sin guardar"
                    onClick: { app.vista = app.vistaAnterior; app.hablar(app.vistaAnterior === 3 ? "Lista de sitios" : "Inicio") }
                }
            }
        }

        // ---------- Vista 2: viaje ----------

        Rectangle {
            id: viaje
            anchors.fill: parent
            visible: app.vista === 2
            color: "black"

            Column {
                x: app.margen
                y: app.margen
                width: parent.width - app.margen * 2
                spacing: app.fs * 0.5

                Info {
                    texto: (app.pasado ? "¡TE PASASTE!\n" : (app.alarma ? "¡BAJATE!\n" : (app.llego ? "LLEGASTE\n" : "")))
                           + app.nombreDestino()
                    tamTexto: app.alerta ? app.fs * 1.6 : app.fs * 1.3
                    voz: app.pasado ? "Te pasaste de " + app.nombreDestino()
                         : (app.alarma ? "Bajate. Llegando a " + app.nombreDestino()
                            : (app.llego ? "Llegaste a " + app.nombreDestino()
                               : (app.simulando ? "Simulando viaje a " : "Viajando a ") + app.nombreDestino()))
                }
                Info {
                    visible: !app.llego || app.pasado
                    texto: app.posActual ? app.textoDist(app.distDestino) : "Buscando GPS"
                    tamTexto: app.fs * 2
                    voz: !app.posActual ? "Buscando el GPS"
                         : (app.pasado ? "Ya estás a " + app.textoDist(app.distDestino) + " de " + app.nombreDestino()
                                       : "Faltan " + app.textoDist(app.distDestino))
                }
                Info {
                    visible: (!app.llego || app.pasado) && app.posActual !== null
                    texto: (app.velocidad >= 0 ? Math.round(app.velocidad) + " km/h" : "")
                           + (app.velocidad >= 0 && app.precision >= 0 ? "   " : "")
                           + (app.precision >= 0 ? "±" + Math.round(app.precision) + " m" : "")
                    tamTexto: app.fs * 0.9
                    voz: (app.velocidad >= 0 ? "Velocidad " + Math.round(app.velocidad) + " kilómetros por hora. " : "")
                         + (app.precision >= 0 ? "Precisión del GPS " + Math.round(app.precision) + " metros" : "")
                }
            }

            Column {
                anchors.bottom: parent.bottom
                anchors.bottomMargin: app.margen
                x: app.margen
                width: parent.width - app.margen * 2
                spacing: app.fs * 0.5

                Boton {
                    visible: app.alarma
                    height: app.fs * 5
                    texto: "LISTO, YA ME BAJO"
                    tamTexto: app.fs * 1.2
                    onClick: app.pararAlarma()
                }

                Boton {
                    visible: app.pasado && !app.pasadoVisto
                    height: app.fs * 5
                    texto: "ENTENDIDO"
                    tamTexto: app.fs * 1.2
                    nombreAccesible: "Entendido. Corta la alarma; te sigo diciendo la distancia cada 500 metros"
                    onClick: app.entendido()
                }

                Boton {
                    visible: !app.alarma
                    texto: "TERMINAR VIAJE"
                    onClick: app.terminarViaje()
                }
            }
        }
    }

    // Modo exploración (ver Exploracion.qml), siempre activo como en hegel
    Exploracion {
        id: exploracion
        activo: true
        raiz: xApp
        principal: app
        fs: app.fs
    }
}
