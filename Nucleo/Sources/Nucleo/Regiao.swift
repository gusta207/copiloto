import Foundation

/// Mapa de uma área: baixado aqui e guardado no relógio, para rodar sem o iPhone.
public final class Regiao {
    public struct Ficha: Codable, Identifiable, Equatable {
        public var id: Int, nome: String, centro: Ponto, raio: Int, bytes: Int
        public init(id: Int, nome: String, centro: Ponto, raio: Int, bytes: Int) { self.id = id; self.nome = nome; self.centro = centro; self.raio = raio; self.bytes = bytes }
    }
    /// Até aqui, todas as ruas; além, só avenidas e estradas.
    static let detalhe = 12000.0
    private static let maxPontos = 300000

    public let centro: Ponto, raio: Double
    public let querer: [Cartografo.Chave]
    private let v = Viagem()
    private var linhas: [Viagem.Linha] = []

    public init(_ c: Ponto, raio r: Double) {
        centro = c; raio = r
        v.livre = true; v.origem = c; v.destino = c
        v.rota = Rota([c, Ponto(c.lat + 0.00001, c.lon)])
        querer = Regiao.blocos(c, min(r, Regiao.detalhe), 14) + (r > Regiao.detalhe ? Regiao.blocos(c, r, 12) : [])
    }

    static func blocos(_ c: Ponto, _ r: Double, _ z: Int) -> [Cartografo.Chave] {
        let dy = r / 111195, dx = dy / cos(rad(c.lat)), a = Cartografo.bloco(Ponto(c.lat + dy, c.lon - dx), z), b = Cartografo.bloco(Ponto(c.lat - dy, c.lon + dx), z), n = Double(1 << z)
        let lado = 40075017 / n * cos(rad(c.lat)), mx = (c.lon + 180) / 360 * n, my = (1 - log(tan(.pi / 4 + rad(c.lat) / 2)) / .pi) / 2 * n
        var l: [Cartografo.Chave] = []
        for y in a.y...b.y { for x in a.x...b.x {
            let px = max(Double(x), min(mx, Double(x + 1))), py = max(Double(y), min(my, Double(y + 1)))
            if hypot(px - mx, py - my) * lado <= r { l.append(Cartografo.Chave(x: x, y: y, z: z)) } // sem os cantos
        } }
        return l
    }

    public func guardar(_ c: Cartografo.Chave, _ dados: [UInt8]) {
        for l in Cartografo.linhas(c, dados, v) {
            if c.z < 14, l.tipo == .rua || dentro(l) { continue } // perto, o bloco detalhado já trouxe
            linhas.append(l)
        }
    }

    private func dentro(_ l: Viagem.Linha) -> Bool { stride(from: 0, to: l.xy.count, by: 2).allSatisfy { hypot(Double(l.xy[$0]), Double(l.xy[$0 + 1])) < Regiao.detalhe } }

    /// Formato 1 do relógio: nome, centro, raio, avisos e uma viagem livre com as ruas.
    public func bytes(_ nome: String, _ avisos: [Marca]) -> [UInt8] {
        // Se passar do teto, saem primeiro as ruas pequenas mais longe do centro.
        func peso(_ l: Viagem.Linha) -> Double { (l.tipo == .rua || l.tipo == .caminho ? 1e6 : 0) + hypot(Double(l.xy[0]), Double(l.xy[1])) }
        var pontos = 0
        v.ruas = linhas.map { ($0, peso($0)) }.sorted { $0.1 < $1.1 }.map(\.0).prefix { pontos += $0.xy.count / 2 + 2; return pontos <= Regiao.maxPontos }
        var o = Escrita()
        o.byte(1); o.texto(nome); o.duplo(centro.lat); o.duplo(centro.lon); o.inteiro(Int(raio))
        let a = avisos.filter { Ponto.metros($0.onde, centro) < raio && (1...5).contains($0.tipo) }.prefix(20000)
        o.curto(a.count)
        for m in a { o.byte(m.tipo); o.inteiro(arredonda(m.onde.lat * 1e6)); o.inteiro(arredonda(m.onde.lon * 1e6)); o.byte(m.limite); o.curto(m.rumo ?? -1) }
        return o.b + v.paraBytes()
    }

    /// Radares, lombadas e postos policiais do OpenStreetMap em volta de um lugar que o app não traz pronto.
    public static func avisos(_ r: Rede, _ c: Ponto, _ raio: Double) async throws -> [Marca] {
        let onde = "(around:\(Int(raio)),\(Rede.n(c.lat, 5)),\(Rede.n(c.lon, 5)))"
        let q = "[out:json][timeout:25];(node\(onde)[highway=speed_camera];node\(onde)[traffic_calming~\"bump|hump|table|cushion\"];nwr\(onde)[amenity=police];);out center;"
        struct R: Decodable { struct E: Decodable { struct C: Decodable { let lat, lon: Double }; let lat, lon: Double?; let center: C?; let tags: [String: String]? }; let elements: [E] }
        let u = "https://overpass-api.de/api/interpreter?data=" + (q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        return try JSONDecoder().decode(R.self, from: try await r.baixar(u)).elements.compactMap { e in
            guard let la = e.lat ?? e.center?.lat, let lo = e.lon ?? e.center?.lon else { return nil }
            let g = e.tags ?? [:], t = g["highway"] == "speed_camera" ? Pacote.Aviso.radar : g["amenity"] == "police" ? .policia : .lombada
            return Marca(tipo: t.rawValue, onde: Ponto(la, lo), limite: t == .radar ? min(255, Int(g["maxspeed"] ?? "") ?? 0) : 0, rumo: nil)
        }
    }
}
