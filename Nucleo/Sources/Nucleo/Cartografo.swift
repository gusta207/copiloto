import Foundation

/// Junta as ruas em volta da rota para o relógio desenhar, mesmo sem internet.
public final class Cartografo {
    public struct Chave: Hashable { public let x: Int, y: Int; public var z = 14 }
    public static let zoom = 14
    private static let maxBlocos = 200, celula = 200.0
    /// Teto do mapa enviado ao relógio, em pontos: numa viagem longa, ficam as vias principais e as ruas mais próximas.
    private static let maxPontos = 90000

    private let v: Viagem, rota: Rota
    /// Os blocos que cobrem a rota, do começo ao fim.
    public private(set) var querer: [Chave] = []
    private var blocos: [Chave: [Viagem.Linha]] = [:]

    public init(_ viagem: Viagem) {
        v = viagem
        rota = viagem.rota ?? Rota()
        let dy = 700 / 111195.0, dx = dy / cos(rad(v.origem.lat))
        var tem = Set<Chave>(), m = 0.0
        while m < rota.total + 400 && querer.count < Cartografo.maxBlocos {
            let p = rota.ponto(m)
            for i in -1...1 { for j in -1...1 {
                let c = Cartografo.bloco(Ponto(p.lat + Double(i) * dy, p.lon + Double(j) * dx))
                if tem.insert(c).inserted { querer.append(c) }
            } }
            m += 400
        }
    }

    static func bloco(_ p: Ponto, _ z: Int = zoom) -> Chave {
        let n = Double(1 << z)
        return Chave(x: Int(((p.lon + 180) / 360 * n).rounded(.down)), y: Int(((1 - log(tan(.pi / 4 + rad(p.lat) / 2)) / .pi) / 2 * n).rounded(.down)), z: z)
    }

    /// As ruas dos lados, para recalcular sem internet: 3 km de cada lado da rota e 6 km em volta da saída e do destino.
    static func lados(_ r: Rota) -> [Chave] {
        var tem = Set<Chave>(), l: [Chave] = [], m = 0.0
        func por(_ p: Ponto, _ raio: Double) { for c in Regiao.blocos(p, raio, zoom) where tem.insert(c).inserted { l.append(c) } }
        por(r.ponto(0), 6000); por(r.ponto(r.total), 6000)
        while m < r.total && l.count < 500 { por(r.ponto(m), 3000); m += 1500 }
        return l
    }

    public var faltam: [Chave] { querer.filter { blocos[$0] == nil } }
    public var prontos: Int { blocos.count }

    public func guardar(_ c: Chave, _ dados: [UInt8]) { blocos[c] = Cartografo.linhas(c, dados, v) }

    static func linhas(_ c: Chave, _ dados: [UInt8], _ v: Viagem) -> [Viagem.Linha] {
        let n = Double(1 << c.z)
        return Bloco.ler(dados).map { f in
            var xy = [Float](repeating: 0, count: f.xy.count), i = 0
            while i < xy.count {
                let p = Ponto(graus(atan(sinh(.pi * (1 - 2 * (Double(c.y) + f.xy[i + 1]) / n)))), (Double(c.x) + f.xy[i]) / n * 360 - 180)
                xy[i] = Float(v.x(p)); xy[i + 1] = Float(v.y(p))
                i += 2
            }
            return Viagem.Linha(f.tipo, Viagem.simplificar(xy, f.tipo == .agua ? 6 : 2.5))
        }
    }

    private static func cel(_ x: Double, _ y: Double) -> Int { Int((x / celula).rounded(.down)) << 32 | (Int((y / celula).rounded(.down)) & 0xFFFFFFFF) }

    /// Ruas a até uns 700 m da rota, da mais à menos importante.
    public func faixa() -> [Viagem.Linha] {
        var colada = Set<Int>(), larga = Set<Int>(), m = 0.0
        while m <= rota.total + 100 {
            let p = rota.ponto(m), x = v.x(p), y = v.y(p)
            for i in -4...4 { for j in -4...4 {
                let c = Cartografo.cel(x + Double(i) * Cartografo.celula, y + Double(j) * Cartografo.celula)
                larga.insert(c)
                if abs(i) < 2 && abs(j) < 2 { colada.insert(c) }
            } }
            m += 100
        }
        var ordem = [[Viagem.Linha]](repeating: [], count: 5)
        for c in querer { for l in blocos[c] ?? [] {
            if l.tipo == .agua { if Cartografo.toca(l.xy, 0, l.xy.count, larga) { ordem[2].append(l) }; continue }
            var inicio = -1, i = 0
            while i + 3 < l.xy.count {
                let t = Cartografo.toca(l.xy, i, i + 4, larga)
                if t && inicio < 0 { inicio = i }
                if inicio >= 0 && (!t || i + 5 >= l.xy.count) {
                    let x = Viagem.Linha(l.tipo, Array(l.xy[inicio..<(t ? i + 4 : i + 2)]))
                    ordem[l.tipo == .rodovia ? 0 : l.tipo == .avenida ? 1 : Cartografo.toca(x.xy, 0, x.xy.count, colada) ? 3 : 4].append(x)
                    inicio = -1
                }
                i += 2
            }
        } }
        var saida: [Viagem.Linha] = [], pontos = 0
        for g in ordem { for l in g { pontos += l.xy.count / 2 + 2; if pontos > Cartografo.maxPontos { return saida }; saida.append(l) } }
        return saida
    }

    private static func toca(_ a: [Float], _ de: Int, _ ate: Int, _ onde: Set<Int>) -> Bool {
        var i = de
        while i + 3 < ate {
            let x = Double(a[i]), y = Double(a[i + 1]), dx = Double(a[i + 2]) - x, dy = Double(a[i + 3]) - y, n = max(1, (hypot(dx, dy) / 150).rounded(.up))
            var k = 0.0
            while k <= n { if onde.contains(cel(x + dx * k / n, y + dy * k / n)) { return true }; k += 1 }
            i += 2
        }
        return false
    }

    /// Ruas inventadas em volta da rota de demonstração.
    public static func demonstracao() -> [Viagem.Linha] {
        var l: [Viagem.Linha] = []
        for i in -10...20 {
            let t: Viagem.Tipo = i % 4 == 0 ? .avenida : .rua, k = Float(i * 100)
            l.append(Viagem.Linha(t, [-1200, k - 50, 1800, k - 50]))
            l.append(Viagem.Linha(t, [k, -1200, k, 2000]))
        }
        l.append(Viagem.Linha(.agua, [-1200, 850, 300, 900, 1800, 1060, 1800, 1180, 300, 1010, -1200, 960, -1200, 850]))
        return l
    }
}
