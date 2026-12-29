import Foundation

/// Radares, lombadas e postos policiais que vêm no app, e as marcas da pessoa.
public struct Marca: Equatable, Codable {
    public var tipo: Int, onde: Ponto, limite: Int
    /// Sentido em que foi marcada; nil nas que vêm no app.
    public var rumo: Int?
    public init(tipo: Int, onde: Ponto, limite: Int, rumo: Int?) { self.tipo = tipo; self.onde = onde; self.limite = limite; self.rumo = rumo }
    public var aviso: Pacote.Aviso { Pacote.Aviso(rawValue: tipo) ?? .ponto }
}

public enum Avisos {
    public static func ler(_ d: Data) -> [Marca] {
        var l = Leitura([UInt8](d)), r: [Marca] = []
        while !l.acabou { r.append(Marca(tipo: l.ubyte(), onde: Ponto(Double(l.inteiro()) / 1e6, Double(l.inteiro()) / 1e6), limite: l.ubyte(), rumo: nil)) }
        return r
    }

    static func giro(_ a: Int, _ b: Int) -> Int { abs(resto(a - b + 180, 360) - 180) }

    /// Marcar de novo no mesmo lugar corrige a anterior.
    public static func marcar(_ l: [Marca], _ m: Marca) -> [Marca] {
        guard (0...5).contains(m.tipo) else { return l }
        var r = l.filter { !(($0.tipo == m.tipo || $0.tipo == Pacote.Aviso.ponto.rawValue) && Ponto.metros($0.onde, m.onde) < 25 && giro($0.rumo ?? 0, m.rumo ?? 0) < 70) }
        if m.tipo > 0 { r.append(m) } // 0 = era engano, só apaga o ponto
        return r
    }

    /// Sem rota: o próximo aviso na direção em que a moto anda.
    public static func adiante(_ todos: [Marca], _ eu: Ponto, _ rumo: Int, _ kmh: Int) -> (aviso: Pacote.Aviso, metros: Int, limite: Int, numero: Int)? {
        let k = 111195 * cos(rad(eu.lat)), a = rad(Double(rumo)), sx = sin(a), sy = cos(a)
        var melhor: (aviso: Pacote.Aviso, metros: Int, limite: Int, numero: Int)?
        for (i, v) in todos.enumerated() {
            let y = (v.onde.lat - eu.lat) * 111195, x = (v.onde.lon - eu.lon) * k
            if abs(x) > 850 || abs(y) > 850 { continue }
            let frente = x * sx + y * sy, lado = abs(x * sy - y * sx), t = v.aviso
            let alcance = t == .radar ? (kmh > 70 ? 800.0 : 500) : t == .policia ? 400 : kmh > 60 ? 300 : 150
            // Quanto mais longe, mais a rua pode ter curva; perto, exige que esteja na mesma via.
            if frente < 0 || frente > alcance || lado > 18 + frente * 0.10 { continue }
            if let r = v.rumo, giro(r, rumo) > 60 { continue }
            if let m = melhor, !(t == .radar && m.aviso != .radar), Double(m.metros) <= frente || m.aviso == .radar && t != .radar { continue }
            melhor = (t, Int(frente), v.limite, i)
        }
        return melhor
    }

    /// Encontra o que fica em cima da rota e guarda a posição de cada um.
    public static func colocar(_ todos: [Marca], _ r: Rota) {
        let tolerancia: [Double] = [0, 25, 12, 60, 20, 25], p = r.pontos
        guard p.count > 1 else { return }
        let la1 = p.map(\.lat).min()! - 0.001, la2 = p.map(\.lat).max()! + 0.001, lo1 = p.map(\.lon).min()! - 0.001, lo2 = p.map(\.lon).max()! + 0.001
        var l: [Rota.Aviso] = []
        for a in todos where a.onde.lat >= la1 && a.onde.lat <= la2 && a.onde.lon >= lo1 && a.onde.lon <= lo2 && (1...5).contains(a.tipo) {
            let k = 111195 * cos(rad(a.onde.lat)), q = 111195.0, limite = tolerancia[a.tipo]
            var melhor = Double.greatestFiniteMagnitude, onde = 0.0
            for i in 1...p.count {
                var d = Double.greatestFiniteMagnitude, pos = 0.0
                if i < p.count {
                    let ax = (p[i - 1].lon - a.onde.lon) * k, ay = (p[i - 1].lat - a.onde.lat) * q, vx = (p[i].lon - p[i - 1].lon) * k, vy = (p[i].lat - p[i - 1].lat) * q
                    let c = vx * vx + vy * vy, f = c == 0 ? 0 : max(0, min(1, -(ax * vx + ay * vy) / c))
                    d = hypot(ax + f * vx, ay + f * vy)
                    pos = r.acumulado[i - 1] + f * (r.acumulado[i] - r.acumulado[i - 1])
                    // Marca feita indo para um lado não avisa quem vem no sentido contrário.
                    if d <= limite, let s = a.rumo, giro(s, Ponto.rumo(p[i - 1], p[i])) > 70 { d = .greatestFiniteMagnitude }
                }
                if d <= limite { if d < melhor { melhor = d; onde = pos } }
                else if melhor <= limite && (i == p.count || pos > onde + 100) { // a rota pode passar duas vezes pelo mesmo lugar
                    var x = Rota.Aviso()
                    x.posicao = onde; x.tipo = a.aviso; x.limite = a.limite
                    l.append(x)
                    melhor = .greatestFiniteMagnitude
                }
            }
        }
        // sort do Swift não garante a ordem dos empates; a do Java garante.
        let ordem = l.enumerated().sorted { $0.element.posicao == $1.element.posicao ? $0.offset < $1.offset : $0.element.posicao < $1.element.posicao }.map(\.element)
        r.avisos = []
        for x in ordem { // junta repetidos, como um radar cadastrado em cada sentido
            if let i = r.avisos.lastIndex(where: { $0.tipo == x.tipo && x.posicao - $0.posicao < (x.tipo == .radar ? 60 : 25) }) {
                if r.avisos[i].limite == 0 { r.avisos[i].limite = x.limite }
            } else { r.avisos.append(x) }
        }
    }

    /// Os postos de gasolina mais próximos em linha reta.
    public static func postos(_ d: Data, _ eu: Ponto, _ quantos: Int) -> [Ponto] {
        var l = Leitura([UInt8](d)), r: [(Double, Ponto)] = []
        while !l.acabou {
            let p = Ponto(Double(l.inteiro()) / 1e6, Double(l.inteiro()) / 1e6)
            if abs(p.lat - eu.lat) <= 1 && abs(p.lon - eu.lon) <= 1 { r.append((Ponto.metros(eu, p), p)) }
        }
        return r.sorted { $0.0 < $1.0 }.prefix(quantos).map(\.1)
    }
}
