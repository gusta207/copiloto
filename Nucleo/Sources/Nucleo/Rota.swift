import Foundation

public struct Ponto: Equatable, Codable {
    public var lat, lon: Double
    public init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }

    public static func metros(_ a: Ponto, _ b: Ponto) -> Double {
        let x = rad(b.lon - a.lon) * cos(rad((a.lat + b.lat) / 2)), y = rad(b.lat - a.lat)
        return hypot(x, y) * 6371000
    }
    /// Direção de a para b, em graus inteiros a partir do norte.
    public static func rumo(_ a: Ponto, _ b: Ponto) -> Int {
        resto(arredonda(graus(atan2((b.lon - a.lon) * cos(rad(a.lat)), b.lat - a.lat))), 360)
    }
}

/// Traçado da rota e suas manobras, com a posição de cada uma em metros desde o início.
public final class Rota {
    public struct Manobra: Codable { public var posicao = 0.0, tipo = Pacote.Manobra.curva, angulo = 0, saida = 0, rua = ""; public init() {} }
    /// Radar, lombada, posto policial ou buraco.
    public struct Aviso: Codable { public var posicao = 0.0, tipo = Pacote.Aviso.nenhum, limite = 0; public init() {} }

    public private(set) var pontos: [Ponto] = []
    public private(set) var acumulado: [Double] = []
    public var segundos = 0.0, manobras: [Manobra] = [], avisos: [Aviso] = []
    public var total: Double { acumulado.last ?? 0 }

    public init(_ p: [Ponto] = []) { definir(p) }

    public func definir(_ p: [Ponto]) {
        pontos = p
        acumulado = []
        acumulado.reserveCapacity(p.count)
        var s = 0.0
        for i in p.indices { if i > 0 { s += Ponto.metros(p[i - 1], p[i]) }; acumulado.append(s) }
    }

    // ---- OSRM ----

    private struct Resposta: Decodable {
        struct Caminho: Decodable { let duration: Double; let legs: [Perna] }
        struct Perna: Decodable { let steps: [Passo] }
        struct Passo: Decodable { let name: String?; let ref: String?; let geometry: Geometria; let maneuver: Virada }
        struct Geometria: Decodable { let coordinates: [[Double]] }
        struct Virada: Decodable { let type: String; let modifier: String?; let exit: Int?; let bearing_after: Int?; let bearing_before: Int? }
        let routes: [Caminho]
    }

    /// Lê a resposta do OSRM (steps=true, geometries=geojson).
    public static func doOsrm(_ json: Data) throws -> [Rota] {
        try JSONDecoder().decode(Resposta.self, from: json).routes.map { r in
            var passos: [Resposta.Passo] = []
            for (i, l) in r.legs.enumerated() { // pontos de passagem não são chegada
                for (k, p) in l.steps.enumerated() where k < l.steps.count - 1 || i == r.legs.count - 1 { passos.append(p) }
            }
            let rota = Rota()
            rota.segundos = r.duration
            var pts: [Ponto] = [], soma = 0.0
            for (i, passo) in passos.enumerated() {
                for (k, c) in passo.geometry.coordinates.enumerated() where c.count >= 2 {
                    let p = Ponto(c[1], c[0])
                    if let u = pts.last {
                        let d = Ponto.metros(u, p)
                        if d < 0.01 { if k == 0 { rota.marcar(passos, i, soma) }; continue }
                        soma += d
                    }
                    pts.append(p)
                    if k == 0 { rota.marcar(passos, i, soma) }
                }
            }
            rota.definir(pts)
            return rota
        }.filter { $0.pontos.count > 1 }
    }

    private static func nome(_ p: Resposta.Passo) -> String { let n = p.name ?? ""; return n.isEmpty ? p.ref ?? "" : n }

    private func marcar(_ passos: [Resposta.Passo], _ i: Int, _ posicao: Double) {
        let m = passos[i].maneuver, lado = m.modifier ?? "straight"
        if m.type == "depart" || m.type.hasPrefix("exit ") || m.type == "new name" || m.type == "notification" { return }
        var x = Manobra()
        x.posicao = posicao
        x.rua = Rota.nome(passos[i])
        x.angulo = Rota.angulo(lado)
        if m.type == "arrive" {
            x.tipo = .chegada
            x.rua = "Destino"
        } else if m.type == "roundabout" || m.type == "rotary" {
            x.tipo = .rotatoria
            x.saida = m.exit ?? 0
            if i + 1 < passos.count, passos[i + 1].maneuver.type.hasPrefix("exit ") {
                let g = (passos[i + 1].maneuver.bearing_after ?? 0) - (m.bearing_before ?? 0)
                x.angulo = resto(g + 180, 360) - 180
                let n = Rota.nome(passos[i + 1])
                if !n.isEmpty { x.rua = n }
            }
        } else if lado == "straight" { return } // seguir reto não precisa de aviso
        manobras.append(x)
    }

    private static func angulo(_ lado: String) -> Int {
        switch lado {
        case "slight right": return 45
        case "right": return 90
        case "sharp right": return 135
        case "uturn": return -180 // retorno no Brasil é pela esquerda
        case "sharp left": return -135
        case "left": return -90
        case "slight left": return -45
        default: return 0
        }
    }

    // ---- Contas ----

    /// Distância e posição do trecho mais perto de um lugar.
    public func maisPerto(_ o: Ponto) -> (distancia: Double, posicao: Double) {
        var m = Double.greatestFiniteMagnitude, pos = 0.0
        let k = cos(rad(o.lat)) * 111195, q = 111195.0
        for i in 1..<max(1, pontos.count) {
            let a = pontos[i - 1], b = pontos[i]
            let ax = (a.lon - o.lon) * k, ay = (a.lat - o.lat) * q, vx = (b.lon - a.lon) * k, vy = (b.lat - a.lat) * q
            let c = vx * vx + vy * vy, f = c == 0 ? 0 : max(0, min(1, -(ax * vx + ay * vy) / c)), d = hypot(ax + f * vx, ay + f * vy)
            if d < m { m = d; pos = acumulado[i - 1] + f * (acumulado[i] - acumulado[i - 1]) }
        }
        return (m, pos)
    }

    /// Ponto a tantos metros do início.
    public func ponto(_ m: Double) -> Ponto {
        guard pontos.count > 1 else { return pontos.first ?? Ponto(0, 0) }
        // Busca pela metade: rotas longas têm milhares de pontos.
        var a = 1, b = pontos.count
        while a < b { let k = (a + b) / 2; if acumulado[k] >= m { b = k } else { a = k + 1 } }
        guard a < pontos.count else { return pontos[pontos.count - 1] }
        let d = acumulado[a] - acumulado[a - 1], f = d == 0 ? 0 : max(0, (m - acumulado[a - 1]) / d)
        return Ponto(pontos[a - 1].lat + f * (pontos[a].lat - pontos[a - 1].lat), pontos[a - 1].lon + f * (pontos[a].lon - pontos[a - 1].lon))
    }

    /// Trajeto inventado, para testar sem internet nem GPS.
    public static func demonstracao() -> Rota {
        let t: [(Double, Double, Pacote.Manobra, Int, Int, String)] = [
            (350, 0, .curva, 90, 0, "Rua das Mangueiras"), (0, 300, .curva, -90, 0, "Avenida Principal"), (400, 0, .rotatoria, 90, 3, "Avenida Beira-Rio"),
            (0, 350, .curva, 45, 0, "Rua da Ponte"), (-200, 200, .curva, -180, 0, "Rua da Ponte"), (200, -200, .chegada, 0, 0, "Destino")]
        var p = [Ponto(-5, -42)], ms: [Manobra] = []
        for x in t {
            let u = p[p.count - 1], la = u.lat + x.0 / 111195
            p.append(Ponto(la, u.lon + x.1 / 111195 / cos(rad(la))))
            var m = Manobra()
            m.tipo = x.2; m.angulo = x.3; m.saida = x.4; m.rua = x.5
            ms.append(m)
        }
        let r = Rota(p)
        for i in ms.indices { ms[i].posicao = r.acumulado[i + 1] }
        r.manobras = ms
        r.segundos = r.total / 11
        for (pos, tipo, limite) in [(250.0, Pacote.Aviso.lombada, 0), (900, .radar, 40), (1250, .buraco, 0), (1850, .policia, 0)] {
            var a = Aviso()
            a.posicao = pos; a.tipo = tipo; a.limite = limite
            r.avisos.append(a)
        }
        return r
    }
}
