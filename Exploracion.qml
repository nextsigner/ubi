import QtQuick

// MODO EXPLORACIÓN de ubi (copiado de hegel y adaptado).
// Con TalkBack, Runik (accesibilidad.exploracionPropia) le pasa el dedo a esta capa.
// Sin TalkBack se activa con el botón "MODO EXPLORACIÓN" de ubi.
//   - Apoyar y arrastrar un dedo (o pasar el mouse): se dice qué hay debajo.
//   - Doble toque: activa lo que está debajo (o lo último que se dijo).
//   - Arrastrar con dos dedos: desplaza la pantalla (Flickable) o recorre una lista.
//   - Deslizar RÁPIDO arriba / abajo sobre un valor: subir() / bajar().
//
// Para que el explorador encuentre un elemento, el elemento tiene que tener
//   property string voz: "Tipo, nombre, estado"
// y opcionalmente:
//   function activar() { ... }   // doble toque
//   function subir() { ... }     // deslizar rápido hacia arriba
//   function bajar() { ... }     // deslizar rápido hacia abajo
// Un Text sin "voz" se lee igual, como "Texto: ...".
//
// LISTAS (ListView): si lo que está bajo el dedo es una ListView o algo de
// adentro de una, a la descripción se le agrega cómo recorrerla según cómo se
// VE en pantalla (aunque la lista o la app estén giradas):
//   vertical   -> "deslizá con dos dedos hacia arriba o hacia abajo"
//   horizontal -> "deslizá con dos dedos hacia la izquierda o hacia la derecha"
// Y el arrastre con dos dedos la recorre de a un elemento (o más, si el
// arrastre es largo). Con TalkBack, TalkBack le pasa ese arrastre a la app
// como un arrastre de un dedo, y se toma igual.
// Si la lista tiene siguiente() / anterior() (o derecha() / izquierda() si es
// horizontal) se usan esas funciones; si no, se cambia su currentIndex.

Item {
    id: ex
    anchors.fill: parent
    z: 50
    visible: activo

    property bool activo: false
    property Item raiz: null        // dónde se buscan los elementos (xApp)
    property Item respaldo: null    // elemento que se usa si no se encuentra otro (área de reproducción)
    property Item zonaVertical: null // deslizar arriba/abajo en cualquier parte de su franja (de arriba a abajo) usa su subir()/bajar()
    property var principal: null    // objeto con la función hablar(t)
    property real fs: 16
    property string dicho: ""

    function hablar(t) { if (principal) principal.hablar(t) }
    // Avisa a la app que se tocó la pantalla (ubi sube el brillo)
    function tocado() { if (principal && typeof principal.tocado === "function") principal.tocado() }
    // Voz detallada o resumida (casilla "Voz detallada" de la app)
    function d(largo, corto) { return (principal && typeof principal.d === "function") ? principal.d(largo, corto) : largo }
    function conTalkback() { return principal !== null && principal.hayTalkback === true }

    function tieneVoz(it) { return typeof it.voz === "string" && it.voz !== "" }
    function esTexto(it) { return typeof it.text === "string" && it.text !== "" && typeof it.wrapMode !== "undefined" }
    // ---------- Listas ----------
    function esLista(it) {
        return it !== null && it !== undefined && typeof it.orientation === "number"
               && typeof it.flickableDirection === "number" && typeof it.positionViewAtIndex === "function"
    }
    // ListView que contiene al elemento (o el elemento mismo), hasta raiz
    function listaDe(it) {
        while (it) {
            if (esLista(it)) return it
            if (it === raiz) break
            it = it.parent
        }
        return null
    }
    // Flickable con más contenido que pantalla (se puede desplazar con dos dedos)
    function esDesplazable(it) {
        return it !== null && it !== undefined && !esLista(it) && typeof it.contentY === "number"
               && typeof it.flick === "function" && it.contentHeight > it.height + 1
    }
    // ListView o Flickable desplazable (el más interno) que está bajo el punto (x, y) de ex
    function listaEn(x, y) {
        if (!raiz || !dentro(raiz, x, y)) return null
        let it = raiz
        let p = raiz.mapFromItem(ex, x, y)
        let lista = null
        while (it) {
            if ((esLista(it) || esDesplazable(it)) && it.visible) lista = it
            let c = it.childAt(p.x, p.y)
            if (!c) break
            p = c.mapFromItem(it, p.x, p.y)
            it = c
        }
        return lista
    }
    // ¿El eje en el que se desplaza la lista se ve horizontal en la pantalla?
    function listaSeVeHorizontal(lista) {
        let a = lista.mapToItem(ex, 0, 0)
        let b = lista.orientation === ListView.Horizontal ? lista.mapToItem(ex, 100, 0) : lista.mapToItem(ex, 0, 100)
        return Math.abs(b.x - a.x) >= Math.abs(b.y - a.y)
    }
    function ayudaLista(lista) {
        if (!esLista(lista)) return ""
        let h = listaSeVeHorizontal(lista)
        let n = lista.count
        let cant = n === 1 ? "1 elemento" : n + " elementos"
        if (h) return d("Lista horizontal de " + cant + ". Para recorrerla, deslizá con dos dedos hacia la izquierda o hacia la derecha",
                        "Dos dedos a los costados")
        return d("Lista vertical de " + cant + ". Para recorrerla, deslizá con dos dedos hacia arriba o hacia abajo",
                 "Dos dedos arriba o abajo")
    }
    // Texto de un elemento de la lista: su voz, o los textos que tenga adentro
    function textoDe(it) {
        if (!it) return ""
        if (tieneVoz(it)) return it.voz
        let t = []
        let cola = [it]
        while (cola.length > 0 && t.length < 2) {
            let x = cola.shift()
            if (x !== it && x.visible && esTexto(x)) t.push(x.text)
            for (let i = 0; i < x.children.length; i++) cola.push(x.children[i])
        }
        return t.join(". ")
    }
    // Arrastre con dos dedos desde (x0, y0) de ex, desplazado (dx, dy).
    // Devuelve true si había una lista para recorrer.
    function desplazar(x0, y0, dx, dy) {
        let lista = listaEn(x0, y0)
        if (!lista) return false
        if (esDesplazable(lista)) {
            let q0 = lista.mapFromItem(ex, x0, y0)
            let q1 = lista.mapFromItem(ex, x0 + dx, y0 + dy)
            let maxY = Math.max(0, lista.contentHeight - lista.height)
            let antes = lista.contentY
            lista.contentY = Math.max(0, Math.min(maxY, lista.contentY - (q1.y - q0.y) * 1.5))
            if (lista.contentY === antes)
                hablar(q1.y < q0.y ? "Final de la pantalla" : "Principio de la pantalla")
            else
                hablar(q1.y < q0.y ? "Más abajo" : "Más arriba")
            area.actual = null
            return true
        }
        let p0 = lista.mapFromItem(ex, x0, y0)
        let p1 = lista.mapFromItem(ex, x0 + dx, y0 + dy)
        let horiz = lista.orientation === ListView.Horizontal
        let dd = horiz ? p1.x - p0.x : p1.y - p0.y        // a lo largo de la lista (en sus coordenadas)
        let otro = horiz ? p1.y - p0.y : p1.x - p0.x
        if (Math.abs(otro) > Math.abs(dd)) {               // se deslizó para el otro lado
            area.foco = lista; area.marcar()
            hablar(ayudaLista(lista))
            return true
        }
        let ci = lista.currentItem
        let tam = ci ? (horiz ? ci.width : ci.height) : (horiz ? lista.width : lista.height)
        let pasos = Math.max(1, Math.round(Math.abs(dd) / Math.max(1, tam)))
        moverLista(lista, dd < 0 ? pasos : -pasos)         // arrastrar hacia el principio = avanzar
        return true
    }
    function moverLista(lista, n) {
        area.foco = lista; area.actual = lista
        let horiz = lista.orientation === ListView.Horizontal
        let f = n > 0 ? "siguiente" : "anterior"
        if (typeof lista[f] !== "function" && horiz) f = n > 0 ? "derecha" : "izquierda"
        if (typeof lista[f] === "function") {
            for (let k = 0; k < Math.abs(n); k++) lista[f]()
        } else {
            let i = Math.max(0, Math.min(lista.count - 1, lista.currentIndex + n))
            if (lista.count === 0) hablar(d("La lista está vacía", "Vacía"))
            else if (i === lista.currentIndex) hablar(n > 0 ? d("Ya estás en el final de la lista", "Final") : d("Ya estás en el principio de la lista", "Principio"))
            else {
                lista.currentIndex = i
                lista.positionViewAtIndex(i, ListView.Contain)
                hablar(d("Elemento " + (i + 1) + " de " + lista.count + ". ", "") + textoDe(lista.currentItem))
            }
        }
        area.marcar()
    }

    function dentro(it, x, y) { let p = it.mapFromItem(ex, x, y); return p.x >= 0 && p.y >= 0 && p.x <= it.width && p.y <= it.height }

    // Elemento que está debajo del punto (x, y) de ex
    function itemEn(x, y) {
        if (!raiz || !dentro(raiz, x, y)) return null
        let it = raiz
        let p = raiz.mapFromItem(ex, x, y)
        let conVoz = null, texto = null, lista = null
        while (it) {
            if (tieneVoz(it)) conVoz = it
            else if (!conVoz && esTexto(it)) texto = it
            if (esLista(it) && it.visible) lista = it
            let c = it.childAt(p.x, p.y)
            if (!c) break
            p = c.mapFromItem(it, p.x, p.y)
            it = c
        }
        if (conVoz) return conVoz
        if (texto) return texto
        if (lista) return lista
        if (respaldo && respaldo.visible && dentro(respaldo, x, y)) return respaldo
        return null
    }

    function describir(it) {
        if (!it) return ""
        let t
        if (tieneVoz(it)) t = it.voz
        else if (esLista(it)) t = ""
        else t = String(it.text).replace(/\n/g, ". ")
        // Dentro de una lista: cómo recorrerla
        let lista = listaDe(it)
        if (lista && t.indexOf("dos dedos") < 0) {
            let a = ayudaLista(lista)
            t = t === "" ? a : t + ". " + a
        }
        return t
    }

    // Con TalkBack: la sombra del control avisa que TalkBack lo enfocó.
    // TalkBack ya lo lee en voz alta; acá solo se marca y se muestra el texto.
    function mostrar(it, texto) {
        area.foco = it
        area.actual = it
        dicho = texto
        area.marcar()
    }

    function activarItem(it) {
        if (!it) { hablar(d("Acá no hay nada", "Nada")); return }
        if (typeof it.activar === "function") it.activar()
        else hablar(d(describir(it) + ". No se puede activar", describir(it)))
    }

    // ¿El punto (x, y) de ex está en la franja de zonaVertical (todo el alto de raiz)?
    function enZonaVertical(x, y) {
        if (!zonaVertical || !zonaVertical.visible || !raiz) return false
        let p = raiz.mapFromItem(ex, x, y)
        let z = zonaVertical.mapToItem(raiz, 0, 0, zonaVertical.width, zonaVertical.height)
        return p.x >= z.x - zonaVertical.width * 0.5 && p.x <= z.x + z.width + zonaVertical.width * 0.5
    }

    // Deslizamiento rápido. dx, dy en coordenadas de raiz (así funciona aunque la app esté girada)
    //   arriba / abajo     -> subir() / bajar()        (volumen: en toda la franja derecha)
    //   derecha / izquierda -> derecha() / izquierda() (listas, tiempo); si no hay, adelanta / retrocede 30 s
    function gesto(x0, y0, dx, dy) {
        let it = itemEn(x0, y0)
        if (it && it.soloTocar === true && !enZonaVertical(x0, y0)) return   // ej.: barra de pausar/reproducir
        if (Math.abs(dy) > Math.abs(dx)) {
            let f = dy < 0 ? "subir" : "bajar"
            if (enZonaVertical(x0, y0)) zonaVertical[f]()
            else if (it && typeof it[f] === "function") it[f]()
            else hablar(d("Acá no hay nada para cambiar", "Nada para cambiar"))
        } else {
            let f = dx > 0 ? "derecha" : "izquierda"
            if (it && typeof it[f] === "function") it[f]()
        }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        enabled: ex.activo
        hoverEnabled: true
        property var actual: null   // elemento bajo el dedo / puntero
        property var foco: null     // último elemento que se dijo
        property real x0: 0
        property real y0: 0
        property double t0: 0
        property bool enZona: false        // el dedo se apoyó en la franja de zonaVertical (volumen)
        property bool arrastrandoZona: false
        property bool listaTb: false       // con TalkBack: arrastre (de dos dedos) que empezó sobre una lista

        function tocar(mx, my) {
            let it = ex.itemEn(mx, my)
            if (it === actual) return
            actual = it
            if (it) { foco = it; ex.hablar(ex.describir(it)) }
            marcar()
        }
        function marcar() {
            if (!foco || !ex.activo || !foco.visible) { marco.visible = false; return }
            let rc = foco.mapToItem(ex, 0, 0, foco.width, foco.height)
            marco.x = rc.x - 4; marco.y = rc.y - 4
            marco.width = rc.width + 8; marco.height = rc.height + 8
            marco.visible = true
        }

        onPressed: (m) => {
            ex.tocado()
            x0 = m.x; y0 = m.y; t0 = Date.now(); actual = null
            arrastrandoZona = false
            enZona = ex.enZonaVertical(m.x, m.y) && typeof ex.zonaVertical.arrastrar === "function"
            // Con TalkBack, los toques reales que llegan son arrastres de dos dedos
            // (o el doble toque): sobre una lista no se explora, se recorre al soltar
            listaTb = ex.conTalkback() && !enZona && ex.listaEn(m.x, m.y) !== null
            if (listaTb) return
            tocar(m.x, m.y)
        }
        onPositionChanged: (m) => {
            if (pressed && listaTb) return
            // Arrastre continuo en la franja del volumen: mueve el valor como un slider
            if (pressed && enZona && ex.raiz) {
                let p0 = ex.raiz.mapFromItem(ex, x0, y0)
                let p1 = ex.raiz.mapFromItem(ex, m.x, m.y)
                let dy = p1.y - p0.y
                if (!arrastrandoZona && Math.abs(dy) > ex.fs * 0.5) {
                    arrastrandoZona = true
                    ex.zonaVertical.empezarArrastre()
                }
                if (arrastrandoZona) {
                    let z = ex.zonaVertical.mapToItem(ex.raiz, 0, 0, ex.zonaVertical.width, ex.zonaVertical.height)
                    ex.zonaVertical.arrastrar(-dy / Math.max(1, z.height))
                    return
                }
            }
            tocar(m.x, m.y)
        }
        onExited: actual = null
        onReleased: (m) => {
            if (arrastrandoZona) {
                arrastrandoZona = false
                enZona = false
                ex.zonaVertical.terminarArrastre()
                return
            }
            enZona = false
            if (!ex.raiz) return
            if (listaTb) {
                listaTb = false
                // Si no se movió es un toque (doble toque de TalkBack): lo resuelve onClicked
                if (Math.abs(m.x - x0) + Math.abs(m.y - y0) > ex.fs) ex.desplazar(x0, y0, m.x - x0, m.y - y0)
                return
            }
            let dt = Date.now() - t0
            let p0 = ex.raiz.mapFromItem(ex, x0, y0)
            let p1 = ex.raiz.mapFromItem(ex, m.x, m.y)
            let dx = p1.x - p0.x, dy = p1.y - p0.y
            let minimo = Math.min(ex.raiz.width, ex.raiz.height) * 0.12
            if (dt < 450 && Math.max(Math.abs(dx), Math.abs(dy)) > minimo) ex.gesto(x0, y0, dx, dy)
        }
        onDoubleClicked: (m) => {
            if (ex.conTalkback()) return     // con TalkBack ya se activó en onClicked
            let it = ex.itemEn(m.x, m.y)
            ex.activarItem(it ? it : foco)   // en un lugar vacío: activa el último que se dijo
        }
        // Con TalkBack, el doble toque de TalkBack llega a la app como UN toque
        // simple en el centro del control (cuando la acción de accesibilidad no
        // lo activa). Ese toque tiene que activar, no solo describir.
        // Se descarta si el dedo se movió o tardó (exploración con dos dedos).
        onClicked: (m) => {
            if (!ex.conTalkback()) return
            let movido = Math.abs(m.x - x0) + Math.abs(m.y - y0)
            if (Date.now() - t0 > 500 || movido > ex.fs) return
            let it = ex.itemEn(m.x, m.y)
            ex.activarItem(it ? it : foco)
        }
        onEnabledChanged: { foco = null; actual = null; marcar() }
        onCanceled: { listaTb = false; enZona = false; if (arrastrandoZona) { arrastrandoZona = false; ex.zonaVertical.terminarArrastre() } }
    }

    // Sin TalkBack: arrastre con dos dedos sobre una lista -> la recorre
    DragHandler {
        id: dosDedos
        target: null
        minimumPointCount: 2
        maximumPointCount: 2
        enabled: ex.activo && !ex.conTalkback()
        property real px0: 0
        property real py0: 0
        property real ultDx: 0
        property real ultDy: 0
        onActiveTranslationChanged: { ultDx = activeTranslation.x; ultDy = activeTranslation.y }
        onActiveChanged: {
            if (active) {
                px0 = centroid.pressPosition.x; py0 = centroid.pressPosition.y
                ultDx = 0; ultDy = 0
            } else if (Math.abs(ultDx) + Math.abs(ultDy) > ex.fs) {
                if (!ex.desplazar(px0, py0, ultDx, ultDy))
                    ex.hablar(ex.d("Acá no hay ninguna lista para recorrer con dos dedos", "Sin lista"))
            }
        }
    }

    Timer { interval: 300; repeat: true; running: marco.visible; onTriggered: area.marcar() }

    // ---------- Con TalkBack: el dedo llega por Runik ----------
    // Con TalkBack prendido Android no le pasa el dedo a la app. Runik (versión
    // con accesibilidad.exploracionPropia) pone una capa encima que sí lo recibe
    // y lo manda acá: así un dedo explora y el doble toque activa, igual que sin TalkBack.
    readonly property bool runikPasaElDedo: typeof accesibilidad !== "undefined"
                                            && typeof accesibilidad.exploracionPropia !== "undefined"
    Component.onCompleted: if (runikPasaElDedo) accesibilidad.exploracionPropia = true
    Component.onDestruction: if (runikPasaElDedo) accesibilidad.exploracionPropia = false

    Connections {
        target: ex.runikPasaElDedo ? accesibilidad : null
        ignoreUnknownSignals: true
        function onExplorado(x, y, fase) {
            if (!ex.activo) return
            if (fase === 0) { area.actual = null; ex.tocado() }   // dedo nuevo: vuelve a leer
            if (fase === 2) { area.actual = null; return }
            let p = ex.mapFromGlobal(x, y)
            area.tocar(p.x, p.y)
        }
        function onDobleToque() {
            if (!ex.activo) return
            ex.activarItem(area.foco)               // lo último que se dijo (lo que está bajo el dedo)
        }
        function onAjustado(direccion) {
            if (!ex.activo) return
            // TalkBack: deslizar arriba / abajo con un dedo sobre lo último que se dijo
            let it = area.foco
            let f = direccion > 0 ? "subir" : "bajar"
            let g = direccion > 0 ? "derecha" : "izquierda"
            if (it && typeof it[f] === "function") it[f]()
            else if (it && typeof it[g] === "function") it[g]()
            else ex.hablar(ex.d("Acá no hay nada para cambiar", "Nada para cambiar"))
        }
    }

    // Marco alrededor del último elemento que se dijo
    Rectangle {
        id: marco
        visible: false
        color: "transparent"
        border.color: "#ff8800"
        border.width: 4
        radius: 6
        Accessible.ignored: true
    }

    // Lo último que se dijo (para ver qué se habría dicho si no hay voz)
    onDichoChanged: if (dicho !== "") tDicho2.restart()
    Timer { id: tDicho2; interval: 5000; onTriggered: ex.dicho = "" }
    Rectangle {
        visible: ex.dicho !== ""
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: ex.fs * 0.5
        height: tDicho.implicitHeight + ex.fs
        radius: ex.fs * 0.4
        color: "#f0202020"
        border.color: "#ff8800"
        border.width: 3
        Accessible.ignored: true
        Text {
            id: tDicho
            x: ex.fs * 0.5; y: ex.fs * 0.5
            width: parent.width - ex.fs
            wrapMode: Text.WordWrap
            text: "🔊 " + ex.dicho
            color: "white"
            font.pixelSize: ex.fs * 0.9
            font.bold: true
            Accessible.ignored: true
        }
    }
}
