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
// Accesibilidad: modo exploración igual que hegel (Exploracion.qml). Con TalkBack
// está siempre activo; sin TalkBack se prende con el botón MODO EXPLORACIÓN.
// Cada control tiene "property string voz" y "function activar()".

ApplicationWindow {
    id: app
    visible: true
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
    readonly property bool modoExploracion: hayTalkback || datos.exploracion

    property var lugares: []
    property int vista: 0          // 0 lista, 1 editar, 2 viaje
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
    property real simOrigenLat: 0
    property real simOrigenLon: 0
    property real simLargo: 0          // metros del origen al destino
    property real simRecorrido: 0      // metros recorridos
    property string mensajeSim: ""

    readonly property int maxLugares: 8
    readonly property real precisionMinima: 150   // metros: con peor precisión no se avisa

    readonly property bool fondoClaro: vista === 2 && (alarma || pasado)

    Settings {
        id: datos
        category: "ubi"
        property string lugaresJson: "[]"
        property bool exploracion: false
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
        onTriggered: if (app.vista === 2 && !app.fondoClaro) app.ponerBrillo(0.03)
    }

    onClosing: (close) => {
        if (vista !== 0) {
            close.accepted = false
            if (vista === 2) terminarViaje()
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
        if (modoExploracion) tSaludo.start()
    }

    Timer {
        id: tSaludo
        interval: 1200
        onTriggered: app.hablar("ubi. Pasá el dedo para escuchar qué hay en la pantalla. Doble toque para activar. "
                                + "Para ver más abajo, arrastrá con dos dedos.")
    }

    // ---------- Funciones ----------

    function cargar() {
        try {
            let l = JSON.parse(datos.lugaresJson)
            lugares = Array.isArray(l) ? l : []
        } catch (e) {
            lugares = []
        }
    }

    function guardar(l) {
        datos.lugaresJson = JSON.stringify(l)
        lugares = l
    }

    function vibrar(ms) { if (hayDispositivo) dispositivo.vibrar(ms) }
    function vibrarPatron(p) { if (hayDispositivo) dispositivo.vibrarPatron(p) }
    // Habla por el mejor medio: con TalkBack lo lee TalkBack, si no la voz de Runik
    function hablar(t) {
        exploracion.dicho = t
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
        if (modoSimular) iniciarSimulacion(i)
        else iniciarViaje(i)
    }

    // Arranca desde donde estoy; si no hay GPS, desde otro lugar guardado
    function iniciarSimulacion(i) {
        modoSimular = false
        let origen = null
        if (posActual) origen = { lat: posActual.lat, lon: posActual.lon }
        else {
            for (let k = 0; k < lugares.length; k++)
                if (k !== i) { origen = lugares[k]; break }
        }
        if (!origen) {
            mensajeSim = "Para simular hace falta GPS o otro lugar guardado como salida."
            hablar(mensajeSim)
            return
        }
        let d = metros(origen.lat, origen.lon, lugares[i].lat, lugares[i].lon)
        if (d <= lugares[i].radio * 1.2) {
            mensajeSim = "Estás muy cerca de " + lugares[i].nombre + " para simular el viaje."
            hablar(mensajeSim)
            return
        }
        mensajeSim = ""
        simOrigenLat = origen.lat
        simOrigenLon = origen.lon
        simLargo = d
        simRecorrido = 0
        simulando = true
        iniciarViaje(i)
        tSim.start()
    }

    // El colectivo de mentira va en línea recta y sigue de largo después del destino.
    // Si se toca LISTO antes de pasarse, se simula que te bajaste.
    function pasoSimulacion() {
        if (destino < 0) { tSim.stop(); return }
        if (llego && !pasado) {
            tSim.stop()
            hablar("Simulación: te bajaste. Tocá terminar viaje para volver.")
            return
        }
        let l = lugares[destino]
        let falta = simLargo - simRecorrido
        // Lejos va rápido; en los últimos 3 radios y después del destino va a 108 km/h
        let paso = falta > l.radio * 3 ? Math.max(150, (falta - l.radio * 3) / 8) : 30
        if (falta > 0 && paso > falta) paso = falta     // pasa justo por el destino
        simRecorrido += paso
        if (simRecorrido > simLargo + 2000) {
            tSim.stop()
            hablar("Fin de la simulación")
            return
        }
        let f = simRecorrido / simLargo
        procesarPosicion(simOrigenLat + (l.lat - simOrigenLat) * f,
                         simOrigenLon + (l.lon - simOrigenLon) * f, 5, paso * 3.6)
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

    function iniciarViaje(i) {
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
        if (vista === 2 && !fondoClaro) {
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
        editor.mensaje = "Ubicación tomada" + (precision >= 0 ? " (precisión " + Math.round(precision) + " m)" : "")
                + ". Cambiale el nombre y tocá GUARDAR."
        vibrar(300)
        hablar("Ubicación tomada. Cambiale el nombre y tocá guardar.")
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
        editIndex = i
        let l = i >= 0 ? lugares[i] : null
        tfNombre.text = l ? l.nombre : ""
        editor.lat = l ? l.lat : NaN
        editor.lon = l ? l.lon : NaN
        editor.radio = l ? l.radio : 500
        editor.confirmarBorrar = false
        editor.mensaje = ""
        editor.contentY = 0
        tfCoords.text = ""
        vista = 1
        hablar(i >= 0 ? "Editar " + l.nombre : "Nuevo lugar")
    }

    function cambiarRadio(n) {
        editor.radio = Math.max(100, Math.min(3000, editor.radio + n))
        hablar("Avisar a " + editor.radio + " metros")
    }

    // ---------- Componentes ----------

    component Boton: Rectangle {
        id: b
        property string texto: ""
        property string nombreAccesible: texto.replace(/\n/g, ". ")
        property bool principal: false
        property bool habilitado: true
        // Modo exploración
        property string voz: nombreAccesible + (habilitado ? ", botón" : ", botón deshabilitado")
        function activar() {
            if (b.habilitado) b.click()
            else app.hablar(b.nombreAccesible + ". Ahora no se puede usar")
        }
        signal click()
        width: parent ? parent.width : 300
        height: Math.max(app.fs * 2.4, txtB.contentHeight + app.fs)
        radius: app.fs * 0.4
        color: principal ? "white" : "black"
        border.color: habilitado ? "white" : "#666"
        border.width: 4
        opacity: habilitado ? 1 : 0.5
        Text {
            id: txtB
            anchors.centerIn: parent
            width: parent.width - app.fs
            text: b.texto
            color: b.principal ? "black" : "white"
            font.pixelSize: app.fs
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

    component Texto: Text {
        width: parent ? parent.width : 300
        color: "white"
        font.pixelSize: app.fs
        font.bold: true
        wrapMode: Text.WordWrap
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
        placeholderTextColor: "#999"
        padding: app.fs * 0.4
        Accessible.name: nombreCampo
        background: Rectangle {
            color: "black"
            border.color: "white"
            border.width: 3
            radius: app.fs * 0.3
        }
    }

    // ---------- Pantallas ----------

    Item {
        id: xApp
        anchors.fill: parent

        // ---------- Vista 0: lista de lugares ----------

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
                spacing: app.fs * 0.6

                Texto {
                    text: "UBI"
                    font.pixelSize: app.fs * 2
                    horizontalAlignment: Text.AlignHCenter
                    property string voz: "ubi, avisos para bajarte del colectivo"
                }

                Texto {
                    text: {
                        if (app.sinGps)
                            return "El GPS no cargó: " + app.errorGps
                                    + (app.hayDispositivo && dispositivo.fuentesGps !== undefined
                                       ? "\nFuentes de GPS: " + (dispositivo.fuentesGps.length ? dispositivo.fuentesGps.join(", ") : "ninguna") : "")
                        if (app.hayDispositivo && dispositivo.ubicacion === 2)
                            return "Sin permiso de ubicación"
                        if (!app.posActual)
                            return app.gpsConError
                                    ? "El GPS no responde. Revisá que la ubicación esté prendida."
                                    : "Buscando GPS…"
                        return "GPS listo" + (app.precision >= 0 ? " (precisión " + Math.round(app.precision) + " m)" : "")
                    }
                    color: app.posActual ? "white" : "#ffd400"
                }

                Boton {
                    visible: app.hayDispositivo && dispositivo.ubicacion !== 1
                    texto: "DAR PERMISO DE UBICACIÓN"
                    onClick: dispositivo.pedirUbicacion()
                }

                Texto {
                    visible: !app.hayDispositivo
                    text: "Esta versión de Runik no puede vibrar. Actualizá Runik."
                    color: "#ffd400"
                }

                Texto {
                    text: app.lugares.length === 0
                          ? "Todavía no hay lugares. Agregá el primero."
                          : (app.modoSimular ? "Tocá el lugar para simular el viaje:" : "Tocá el lugar donde te vas a bajar:")
                }

                Repeater {
                    model: app.lugares.length
                    delegate: Rectangle {
                        id: fila
                        required property int index
                        property var lugar: app.lugares[index]
                        property string voz: lugar.nombre
                                             + (app.posActual ? ", a " + app.textoDist(app.distanciaA(index)) : "")
                                             + ". Lugar " + (index + 1) + " de " + app.lugares.length
                                             + (app.modoSimular ? ". Doble toque para simular el viaje" : ". Doble toque para viajar")
                        function activar() { app.tocarLugar(fila.index) }
                        width: col0.width
                        height: colFila.height + app.fs
                        radius: app.fs * 0.4
                        color: "black"
                        border.color: "white"
                        border.width: 4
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
                            Texto {
                                text: fila.lugar.nombre
                                font.pixelSize: app.fs * 1.2
                            }
                            Texto {
                                text: app.posActual ? "a " + app.textoDist(app.distanciaA(fila.index)) : "aviso a " + fila.lugar.radio + " m"
                                font.pixelSize: app.fs * 0.85
                                color: "#ddd"
                            }
                        }
                        Boton {
                            id: btnEditar
                            width: app.fs * 3.6
                            height: app.fs * 1.8
                            anchors.right: parent.right
                            anchors.rightMargin: app.fs * 0.4
                            anchors.verticalCenter: parent.verticalCenter
                            texto: "Editar"
                            nombreAccesible: "Editar " + fila.lugar.nombre
                            onClick: app.abrirEditor(fila.index)
                        }
                    }
                }

                Boton {
                    visible: app.lugares.length < app.maxLugares
                    texto: app.textoCaptura(1)
                    principal: app.esperandoCaptura !== 1
                    onClick: app.pedirCaptura(1)
                }

                Boton {
                    visible: app.lugares.length < app.maxLugares
                    texto: "AGREGAR CON COORDENADAS"
                    onClick: app.abrirEditor(-1)
                }

                Boton {
                    visible: app.lugares.length > 0
                    texto: app.modoSimular ? "Tocá arriba el lugar de destino\n(o acá para cancelar)" : "SIMULAR UN VIAJE"
                    nombreAccesible: app.modoSimular ? "Cancelar la simulación" : "Simular un viaje"
                    principal: app.modoSimular
                    onClick: {
                        app.mensajeSim = ""
                        app.modoSimular = !app.modoSimular
                        app.hablar(app.modoSimular ? "Elegí arriba el lugar donde te querés bajar" : "Simulación cancelada")
                    }
                }

                Texto {
                    visible: app.mensajeSim !== ""
                    text: app.mensajeSim
                    color: "#ffd400"
                }

                Boton {
                    texto: "PROBAR VIBRACIÓN"
                    onClick: {
                        app.vibrarPatron([0, 800, 300, 800])
                        app.hablar("Así te voy a avisar")
                    }
                }

                Boton {
                    texto: app.hayTalkback ? "MODO EXPLORACIÓN: SÍ (TalkBack)"
                                           : (datos.exploracion ? "MODO EXPLORACIÓN: SÍ" : "MODO EXPLORACIÓN: NO")
                    nombreAccesible: app.hayTalkback
                                     ? "Modo exploración activado por TalkBack"
                                     : (datos.exploracion ? "Modo exploración activado. Doble toque para desactivarlo"
                                                          : "Modo exploración desactivado. Tocá para activarlo")
                    onClick: {
                        if (app.hayTalkback) {
                            app.hablar("Con TalkBack prendido, el modo exploración queda siempre activo")
                            return
                        }
                        datos.exploracion = !datos.exploracion
                        app.hablar(datos.exploracion
                                   ? "Modo exploración activado. Pasá el dedo para escuchar qué hay. Doble toque para activar. Dos dedos para desplazar"
                                   : "Modo exploración desactivado")
                    }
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
            property bool confirmarBorrar: false
            property string mensaje: ""
            property bool tieneUbicacion: !isNaN(lat) && !isNaN(lon)

            Column {
                id: col1
                x: app.margen
                y: app.margen
                width: parent.width - app.margen * 2
                spacing: app.fs * 0.6

                Texto {
                    text: app.editIndex >= 0 ? "Editar lugar" : "Nuevo lugar"
                    font.pixelSize: app.fs * 1.4
                }

                Texto { text: "Nombre:" }
                Campo {
                    id: tfNombre
                    nombreCampo: "nombre del lugar"
                    placeholderText: "Ej.: Puente La Noria"
                }

                Texto {
                    text: editor.tieneUbicacion
                          ? "Ubicación: " + editor.lat.toFixed(5) + ", " + editor.lon.toFixed(5)
                          : "Ubicación: falta"
                    property string voz: editor.tieneUbicacion ? "Ubicación cargada" : "Falta la ubicación"
                    color: editor.tieneUbicacion ? "white" : "#ffd400"
                }

                Boton {
                    texto: app.textoCaptura(2)
                    onClick: app.pedirCaptura(2)
                }

                Texto {
                    text: "O pegá las coordenadas de Google Maps:"
                    font.pixelSize: app.fs * 0.85
                }
                Campo {
                    id: tfCoords
                    nombreCampo: "coordenadas"
                    placeholderText: "-34.6037, -58.3816"
                    inputMethodHints: Qt.ImhNoPredictiveText
                    onTextChanged: {
                        let c = app.parsearCoordenadas(text)
                        if (c) {
                            editor.lat = c.lat
                            editor.lon = c.lon
                            editor.mensaje = "Coordenadas leídas"
                        }
                    }
                }
                Boton {
                    visible: typeof clipboard !== "undefined"
                    texto: "PEGAR"
                    nombreAccesible: "Pegar coordenadas"
                    onClick: {
                        tfCoords.text = clipboard.getText()
                        if (!app.parsearCoordenadas(tfCoords.text)) {
                            editor.mensaje = "No encontré coordenadas en lo que copiaste"
                            app.hablar(editor.mensaje)
                        } else {
                            app.hablar("Coordenadas leídas")
                        }
                    }
                }

                Texto {
                    visible: editor.mensaje !== ""
                    text: editor.mensaje
                    color: "#ffd400"
                    font.pixelSize: app.fs * 0.85
                }

                Texto { text: "Avisarme a esta distancia:" }
                Row {
                    width: col1.width
                    spacing: app.fs * 0.4
                    Boton {
                        width: app.fs * 2.6
                        texto: "−"
                        nombreAccesible: "Menos distancia"
                        onClick: app.cambiarRadio(-100)
                    }
                    Texto {
                        width: col1.width - app.fs * 6
                        height: app.fs * 2.4
                        text: editor.radio + " m"
                        font.pixelSize: app.fs * 1.3
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        property string voz: "Avisar a " + editor.radio + " metros. Deslizá hacia arriba o hacia abajo para cambiarlo"
                        function subir() { app.cambiarRadio(100) }
                        function bajar() { app.cambiarRadio(-100) }
                        Accessible.name: "Distancia de aviso " + editor.radio + " metros"
                    }
                    Boton {
                        width: app.fs * 2.6
                        texto: "+"
                        nombreAccesible: "Más distancia"
                        onClick: app.cambiarRadio(100)
                    }
                }
                Texto {
                    text: "Un colectivo a 40 km/h recorre unos 100 m cada 9 segundos."
                    font.pixelSize: app.fs * 0.7
                    color: "#bbb"
                }

                Boton {
                    texto: "GUARDAR"
                    principal: true
                    habilitado: tfNombre.text.trim() !== "" && editor.tieneUbicacion
                    onClick: {
                        let l = app.lugares.slice()
                        let nuevo = { nombre: tfNombre.text.trim(), lat: editor.lat, lon: editor.lon, radio: editor.radio }
                        if (app.editIndex >= 0) l[app.editIndex] = nuevo
                        else l.push(nuevo)
                        app.guardar(l)
                        app.vista = 0
                        app.hablar(nuevo.nombre + " guardado")
                    }
                }

                Boton {
                    visible: app.editIndex >= 0
                    texto: editor.confirmarBorrar ? "TOCÁ OTRA VEZ PARA BORRAR" : "BORRAR LUGAR"
                    onClick: {
                        if (!editor.confirmarBorrar) {
                            editor.confirmarBorrar = true
                            app.hablar("Tocá otra vez para borrar")
                            return
                        }
                        let l = app.lugares.slice()
                        let n = l[app.editIndex].nombre
                        l.splice(app.editIndex, 1)
                        app.guardar(l)
                        app.vista = 0
                        app.hablar(n + " borrado")
                    }
                }

                Boton {
                    texto: "VOLVER"
                    onClick: { app.vista = 0; app.hablar("Lista de lugares") }
                }
            }
        }

        // ---------- Vista 2: viaje ----------

        Rectangle {
            id: viaje
            anchors.fill: parent
            visible: app.vista === 2
            color: app.fondoClaro ? "white" : "black"
            property color tinta: app.fondoClaro ? "black" : "white"

            MouseArea {
                anchors.fill: parent
                onPressed: (mouse) => { app.despertarPantalla(); mouse.accepted = false }
            }

            Column {
                x: app.margen
                y: app.margen
                width: parent.width - app.margen * 2
                spacing: app.fs * 0.5

                Texto {
                    text: app.pasado ? "¡TE PASASTE!"
                          : (app.alarma ? "¡BAJATE!"
                             : (app.llego ? "Llegaste a" : (app.simulando ? "SIMULANDO viaje a" : "Viajando a")))
                    color: viaje.tinta
                    font.pixelSize: (app.alarma || app.pasado) ? app.fs * 2.2 : app.fs
                }
                Texto {
                    text: app.nombreDestino()
                    color: viaje.tinta
                    font.pixelSize: app.fs * 1.6
                    property string voz: app.pasado ? "Te pasaste de " + app.nombreDestino()
                                         : (app.llego ? "Llegaste a " + app.nombreDestino() : "Destino: " + app.nombreDestino())
                }
                Item { width: 1; height: app.fs * 0.5 }
                Texto {
                    visible: !app.llego || app.pasado
                    text: app.posActual ? (app.pasado ? "Ya estás a" : "Faltan") : "Buscando GPS…"
                    color: app.fondoClaro ? "black" : "#ddd"
                }
                Texto {
                    visible: (!app.llego || app.pasado) && app.posActual !== null
                    text: app.textoDist(app.distDestino)
                    color: viaje.tinta
                    font.pixelSize: app.fs * 2.2
                    property string voz: app.pasado
                                         ? "Ya estás a " + app.textoDist(app.distDestino) + " de " + app.nombreDestino()
                                         : "Faltan " + app.textoDist(app.distDestino)
                }
                Texto {
                    visible: (!app.llego || app.pasado) && app.posActual !== null
                    text: (app.velocidad >= 0 ? Math.round(app.velocidad) + " km/h   " : "")
                          + (app.precision >= 0 ? "GPS ±" + Math.round(app.precision) + " m" : "")
                    color: app.fondoClaro ? "black" : (app.precision > app.precisionMinima ? "#ffd400" : "#bbb")
                    font.pixelSize: app.fs * 0.8
                    property string voz: (app.velocidad >= 0 ? "Velocidad " + Math.round(app.velocidad) + " kilómetros por hora. " : "")
                                         + (app.precision >= 0 ? "Precisión del GPS " + Math.round(app.precision) + " metros" : "")
                }
                Texto {
                    visible: !app.fondoClaro && !app.llego
                    text: "Dejá la app abierta. La pantalla baja el brillo sola; tocala para verla."
                    color: "#999"
                    font.pixelSize: app.fs * 0.7
                }
            }

            Column {
                anchors.bottom: parent.bottom
                anchors.bottomMargin: app.margen
                x: app.margen
                width: parent.width - app.margen * 2
                spacing: app.fs * 0.5

                Rectangle {
                    id: btnListo
                    visible: app.alarma
                    width: parent.width
                    height: app.fs * 4
                    radius: app.fs * 0.4
                    color: "black"
                    property string voz: "Listo, ya me bajo, botón"
                    function activar() { app.pararAlarma() }
                    Text {
                        anchors.centerIn: parent
                        text: "LISTO, YA ME BAJO"
                        color: "white"
                        font.pixelSize: app.fs * 1.2
                        font.bold: true
                    }
                    Accessible.role: Accessible.Button
                    Accessible.name: "Listo, ya me bajo"
                    Accessible.focusable: true
                    Accessible.onPressAction: app.pararAlarma()
                    MouseArea { anchors.fill: parent; onClicked: app.pararAlarma() }
                }

                Rectangle {
                    id: btnEntendido
                    visible: app.pasado && !app.pasadoVisto
                    width: parent.width
                    height: app.fs * 4
                    radius: app.fs * 0.4
                    color: "black"
                    property string voz: "Entendido, botón. Corta la alarma; te sigo diciendo la distancia cada 500 metros"
                    function activar() { app.entendido() }
                    Text {
                        anchors.centerIn: parent
                        text: "ENTENDIDO"
                        color: "white"
                        font.pixelSize: app.fs * 1.2
                        font.bold: true
                    }
                    Accessible.role: Accessible.Button
                    Accessible.name: "Entendido"
                    Accessible.focusable: true
                    Accessible.onPressAction: app.entendido()
                    MouseArea { anchors.fill: parent; onClicked: app.entendido() }
                }

                Boton {
                    visible: !app.alarma
                    texto: "TERMINAR VIAJE"
                    principal: app.llego && !app.pasado
                    onClick: app.terminarViaje()
                }
            }
        }
    }

    // Modo exploración (ver Exploracion.qml): igual que hegel
    Exploracion {
        id: exploracion
        activo: app.modoExploracion
        raiz: xApp
        principal: app
        fs: app.fs
    }
}
