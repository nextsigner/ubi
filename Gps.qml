import QtQuick
import QtPositioning

// GPS de ubi. Va en un archivo aparte: si el Runik instalado no trae
// QtPositioning, este archivo no carga pero main.qml abre igual y lo avisa.
PositionSource {
    id: gps
    signal fix(real lat, real lon, real precision, real velocidad)
    property bool hayError: sourceError !== PositionSource.NoError
    updateInterval: 2000
    preferredPositioningMethods: PositionSource.SatellitePositioningMethods
    onPositionChanged: {
        let p = gps.position
        if (!p.latitudeValid || !p.longitudeValid)
            return
        gps.fix(p.coordinate.latitude, p.coordinate.longitude,
                p.horizontalAccuracyValid ? p.horizontalAccuracy : -1,
                p.speedValid ? p.speed * 3.6 : -1)
    }
}
