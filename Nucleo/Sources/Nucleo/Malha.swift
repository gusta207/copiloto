import Foundation

/// As ruas guardadas no aparelho, ligadas umas às outras, para calcular caminhos sem internet.
/// Cada bloco é aberto só quando a busca chega perto dele. Coordenadas: 4096 por bloco, x para leste e y para o sul.
public actor Malha {
    private struct Trecho { var a, b: Int; let pontos: [(Double, Double)]; let metros, segundos: Double; let volta: Bool, pequena: Bool, principal: Bool; let saiA, saiB: Double }
    private struct Fila { // a de menor tempo sai primeiro
        var l: [(Double, Int)] = []
        mutating func por(_ x: (Double, Int)) {
            l.append(x)
            var i = l.count - 1
            while i > 0, l[(i - 1) / 2].0 > l[i].0 { l.swapAt(i, (i - 1) / 2); i = (i - 1) / 2 }
        }
        mutating func tirar() -> (Double, Int)? {
            guard let p = l.first else { return nil }
            let u = l.removeLast()
            if l.isEmpty { return p }
            l[0] = u
            var i = 0
            while true {
                var m = i
                for f in [2 * i + 1, 2 * i + 2] where f < l.count && l[f].0 < l[m].0 { m = f }
                if m == i { return p }
                l.swapAt(i, m); i = m
            }
        }
    }

    private static let n = 16384.0 * 4096
    private static let kmh: [String: Double] = ["motorway": 95, "trunk": 75, "primary": 48, "secondary": 42, "tertiary": 36, "minor": 27, "service": 13, "track": 15]
    private static let maxBlocos = 160

    private let guardado: @Sendable (Cartografo.Chave) -> [UInt8]?
    private var abertos = Set<Cartografo.Chave>(), ausentes = Set<Cartografo.Chave>()
    private var nos: [(x: Double, y: Double)] = [], saidas: [[Int]] = [], trechos: [Trecho] = []
    private var ondeNo: [Int: [Int]] = [:], ondeTrecho: [Int: [Int]] = [:], ondeNome: [Int: [Int]] = [:]
    private var nomes: [(String, [(Double, Double)])] = []

    public init(_ guardado: @escaping @Sendable (Cartografo.Chave) -> [UInt8]?) { self.guardado = guardado }

    // ---- Contas ----

    static func xy(_ p: Ponto) -> (Double, Double) { ((p.lon + 180) / 360 * n, (1 - log(tan(.pi / 4 + rad(p.lat) / 2)) / .pi) / 2 * n) }
    static func ponto(_ x: Double, _ y: Double) -> Ponto { Ponto(graus(atan(sinh(.pi * (1 - 2 * y / n)))), x / n * 360 - 180) }
    private static func metro(_ y: Double) -> Double { 40075017 / n / cosh(.pi * (1 - 2 * y / n)) }
    private static func cel(_ x: Double, _ y: Double, _ t: Double) -> Int { Int((x / t).rounded(.down)) << 32 | Int((y / t).rounded(.down)) }
    private static func giro(_ de: Double, _ para: Double) -> Double { let g = (para - de + 540).truncatingRemainder(dividingBy: 360); return (g < 0 ? g + 360 : g) - 180 }

    /// Ponto de um trecho mais perto de um lugar: distância, índice e fração.
    private static func perto(_ x: Double, _ y: Double, _ p: [(Double, Double)]) -> (d: Double, i: Int, f: Double) {
        var m = (d: Double.greatestFiniteMagnitude, i: 1, f: 0.0)
        for i in 1..<p.count {
            let ax = p[i - 1].0 - x, ay = p[i - 1].1 - y, vx = p[i].0 - p[i - 1].0, vy = p[i].1 - p[i - 1].1, c = vx * vx + vy * vy
            let f = c == 0 ? 0 : max(0, min(1, -(ax * vx + ay * vy) / c)), d = hypot(ax + f * vx, ay + f * vy)
            if d < m.d { m = (d, i, f) }
        }
        return m
    }

    /// Rumo de quem sai pelo começo da linha, olhando uns 12 metros à frente.
    private static func rumo(_ p: [(Double, Double)], _ metro: Double) -> Double {
        var anda = 12 / metro, i = 1
        while i < p.count {
            let d = hypot(p[i].0 - p[i - 1].0, p[i].1 - p[i - 1].1)
            if d >= anda || i == p.count - 1 {
                let f = d == 0 ? 1 : min(1, anda / d), x = p[i - 1].0 + f * (p[i].0 - p[i - 1].0), y = p[i - 1].1 + f * (p[i].1 - p[i - 1].1)
                return graus(atan2(x - p[0].0, p[0].1 - y))
            }
            anda -= d; i += 1
        }
        return 0
    }

    // ---- Montagem ----

    /// O cruzamento neste lugar; lugares a menos de um metro são o mesmo.
    private func no(_ x: Double, _ y: Double) -> Int {
        let cx = Int((x / 4).rounded(.down)), cy = Int((y / 4).rounded(.down))
        var melhor = -1, d = 1.6
        for i in -1...1 { for j in -1...1 { for k in ondeNo[(cx + i) << 32 | (cy + j)] ?? [] { let e = hypot(nos[k].x - x, nos[k].y - y); if e < d { d = e; melhor = k } } } }
        if melhor >= 0 { return melhor }
        nos.append((x, y)); saidas.append([])
        ondeNo[cx << 32 | cy, default: []].append(nos.count - 1)
        return nos.count - 1
    }

    private func abrir(_ x: Double, _ y: Double, _ folga: Double) {
        for i in Int((x - folga) / 4096)...Int((x + folga) / 4096) { for j in Int((y - folga) / 4096)...Int((y + folga) / 4096) {
            let c = Cartografo.Chave(x: i, y: j)
            if abertos.contains(c) || ausentes.contains(c) { continue }
            guard let d = guardado(c) else { ausentes.insert(c); continue }
            abertos.insert(c)
            ligar(c, Bloco.vias(d))
        } }
    }

    /// Corta a linha na borda do bloco: a parte de fora vem no bloco vizinho.
    private static func aparar(_ p: [(Double, Double)]) -> [[(Double, Double)]] {
        var saida: [[(Double, Double)]] = [], atual: [(Double, Double)] = []
        for i in 1..<p.count {
            let a = p[i - 1], b = p[i], dx = b.0 - a.0, dy = b.1 - a.1
            var t0 = 0.0, t1 = 1.0
            for (q, v) in [(a.0, dx), (4096 - a.0, -dx), (a.1, dy), (4096 - a.1, -dy)] { // dentro: q + t·v >= 0
                if v == 0 { if q < 0 { t1 = -1 } } else { let t = -q / v; if v > 0 { t0 = max(t0, t) } else { t1 = min(t1, t) } }
            }
            if t0 >= t1 { if atual.count > 1 { saida.append(atual) }; atual = []; continue }
            if atual.isEmpty { atual = [(a.0 + t0 * dx, a.1 + t0 * dy)] }
            atual.append((a.0 + t1 * dx, a.1 + t1 * dy))
            if t1 < 1 { if atual.count > 1 { saida.append(atual) }; atual = [] }
        }
        if atual.count > 1 { saida.append(atual) }
        return saida
    }

    private func ligar(_ c: Cartografo.Chave, _ v: (ruas: [Bloco.Via], nomes: [Bloco.Via])) {
        struct Linha { let p: [(Double, Double)], classe: String, mao: Int, nivel: Int, terra: Bool }
        let ox = Double(c.x) * 4096, oy = Double(c.y) * 4096, metro = Malha.metro(oy + 2048)
        for x in v.nomes {
            guard let t = x.dados["name"] ?? x.dados["ref"], !t.isEmpty else { continue }
            for p in Malha.aparar(x.pontos) {
                let q = p.map { ($0.0 + ox, $0.1 + oy) }
                nomes.append((t, q))
                for k in Malha.celulas(q, 64) { ondeNome[k, default: []].append(nomes.count - 1) }
            }
        }
        var linhas: [Linha] = []
        for x in v.ruas {
            let d = x.dados, classe = d["class"] ?? ""
            guard Malha.kmh[classe] != nil, d["access"] != "no", d["access"] != "false" else { continue }
            let nivel = d["brunnel"] == "bridge" ? max(1, Int(d["layer"] ?? "") ?? 1) : d["brunnel"] == "tunnel" ? min(-1, Int(d["layer"] ?? "") ?? -1) : 0
            for p in Malha.aparar(x.pontos) { linhas.append(Linha(p: p, classe: classe, mao: Int(d["oneway"] ?? "") ?? 0, nivel: nivel, terra: d["surface"] == "unpaved")) }
        }
        // Os blocos não dizem onde as ruas se encontram: acha os cruzamentos pelo desenho.
        var cortes = linhas.map { l in [(0.0, l.p[0]), (Double(l.p.count - 1), l.p[l.p.count - 1])] }
        var grade: [Int: [(Int, Int)]] = [:]
        for (i, l) in linhas.enumerated() { for k in 1..<l.p.count { for q in Malha.celulas([l.p[k - 1], l.p[k]], 64) { grade[q, default: []].append((i, k)) } } }
        var visto = Set<Int>()
        for g in grade.values where g.count > 1 {
            for m in 1..<g.count { for o in 0..<m {
                let (i, k) = g[m], (j, h) = g[o]
                if i == j && abs(k - h) < 2 { continue }
                let A = linhas[i], B = linhas[j], a = A.p[k - 1], b = A.p[k], e = B.p[h - 1], f = B.p[h]
                if max(a.0, b.0) + 2 < min(e.0, f.0) || max(e.0, f.0) + 2 < min(a.0, b.0) || max(a.1, b.1) + 2 < min(e.1, f.1) || max(e.1, f.1) + 2 < min(a.1, b.1) { continue }
                let id = i < j || i == j && k < h ? (i << 48 | k << 36) ^ (j << 12 | h) : (j << 48 | h << 36) ^ (i << 12 | k)
                if !visto.insert(id).inserted { continue }
                let plano = A.nivel == B.nivel, ux = b.0 - a.0, uy = b.1 - a.1, wx = f.0 - e.0, wy = f.1 - e.1, det = ux * wy - uy * wx
                if plano && det != 0 {
                    let t = ((e.0 - a.0) * wy - (e.1 - a.1) * wx) / det, s = ((e.0 - a.0) * uy - (e.1 - a.1) * ux) / det
                    if t >= 0 && t <= 1 && s >= 0 && s <= 1 {
                        let p = (a.0 + t * ux, a.1 + t * uy)
                        cortes[i].append((Double(k - 1) + t, p)); cortes[j].append((Double(h - 1) + s, p))
                    }
                }
                // Uma ponta (ou, no mesmo nível, um ponto do meio) encostada na outra rua.
                for (p, de, pos, seg, na, base) in [(a, i, k - 1, [e, f], j, h - 1), (b, i, k, [e, f], j, h - 1), (e, j, h - 1, [a, b], i, k - 1), (f, j, h, [a, b], i, k - 1)] {
                    let ponta = pos == 0 || pos == linhas[de].p.count - 1
                    if !ponta && !plano { continue }
                    let r = Malha.perto(p.0, p.1, seg)
                    if r.d < (ponta ? 1.9 : 1) { cortes[na].append((Double(base) + r.f, p)); cortes[de].append((Double(pos), p)) }
                }
            } }
        }
        for (i, l) in linhas.enumerated() {
            let c = cortes[i].sorted { $0.0 < $1.0 }, pequena = l.classe == "service" || l.classe == "track", vel = Malha.kmh[l.classe]! / 3.6 * (l.terra ? 0.7 : 1)
            var antes = no(c[0].1.0 + ox, c[0].1.1 + oy), p0 = c[0].0
            for (t, q) in c.dropFirst() {
                let aqui = no(q.0 + ox, q.1 + oy)
                if aqui == antes && t - p0 < 1.01 && hypot(nos[aqui].x - q.0 - ox, nos[aqui].y - q.1 - oy) < 2, t.rounded(.down) == p0.rounded(.down) || t - p0 < 0.5 { continue }
                var p = [nos[antes]].map { ($0.x, $0.y) }, k = Int(p0.rounded(.down)) + 1
                while Double(k) < t - 1e-9 { p.append((l.p[k].0 + ox, l.p[k].1 + oy)); k += 1 }
                p.append((nos[aqui].x, nos[aqui].y))
                let metros = (1..<p.count).reduce(0.0) { $0 + hypot(p[$1].0 - p[$1 - 1].0, p[$1].1 - p[$1 - 1].1) } * metro
                if metros < 0.3 { continue }
                let r = l.mao < 0 ? p.reversed() : p, t0 = Trecho(a: l.mao < 0 ? aqui : antes, b: l.mao < 0 ? antes : aqui, pontos: r, metros: metros, segundos: metros / vel, volta: l.mao == 0,
                                pequena: pequena, principal: l.classe == "primary" || l.classe == "trunk" || l.classe == "motorway", saiA: Malha.rumo(r, metro), saiB: Malha.rumo(r.reversed(), metro))
                trechos.append(t0)
                let id = trechos.count - 1
                saidas[t0.a].append(2 * id)
                if t0.volta { saidas[t0.b].append(2 * id + 1) }
                for q in Malha.celulas(r, 128) { ondeTrecho[q, default: []].append(id) }
                antes = aqui; p0 = t
            }
        }
    }

    /// As casas da grade por onde a linha passa, com uma pequena folga.
    private static func celulas(_ p: [(Double, Double)], _ t: Double) -> Set<Int> {
        var s = Set<Int>()
        for i in 1..<p.count {
            let n = max(1, (hypot(p[i].0 - p[i - 1].0, p[i].1 - p[i - 1].1) / (t / 4)).rounded(.up))
            for k in 0...Int(n) {
                let x = p[i - 1].0 + (p[i].0 - p[i - 1].0) * Double(k) / n, y = p[i - 1].1 + (p[i].1 - p[i - 1].1) * Double(k) / n
                for (a, b) in [(-t / 8, -t / 8), (-t / 8, t / 8), (t / 8, -t / 8), (t / 8, t / 8)] { s.insert(cel(x + a, y + b, t)) }
            }
        }
        return s
    }

    // ---- Sentido ----  (trecho 2·t na direção do desenho; 2·t + 1 na contrária)

    private func fim(_ e: Int) -> Int { e & 1 == 0 ? trechos[e / 2].b : trechos[e / 2].a }
    private func sai(_ e: Int) -> Double { e & 1 == 0 ? trechos[e / 2].saiA : trechos[e / 2].saiB }
    private func chega(_ e: Int) -> Double { (e & 1 == 0 ? trechos[e / 2].saiB : trechos[e / 2].saiA) + 180 }
    private func linha(_ e: Int) -> [(Double, Double)] { e & 1 == 0 ? trechos[e / 2].pontos : trechos[e / 2].pontos.reversed() }

    private func custo(_ e: Int, _ f: Int) -> Double? {
        if f == e ^ 1 { // meia-volta na própria rua, só em último caso
            let t = trechos[e / 2]
            return saidas[fim(e)].count == 1 ? 15 : t.principal ? 90 : 40
        }
        let g = Malha.giro(chega(e), sai(f))
        return abs(g) < 30 ? 0 : abs(g) > 150 ? 20 : g > 0 ? 3 : 6
    }

    /// As ruas perto de um lugar: trecho, distância em metros e posição (índice, fração).
    private func ruas(_ x: Double, _ y: Double, _ ate: Double) -> [(t: Int, d: Double, i: Int, f: Double)] {
        let m = Malha.metro(y), r = ate / m
        abrir(x, y, r)
        var vistos = Set<Int>(), l: [(t: Int, d: Double, i: Int, f: Double)] = []
        for i in Int(((x - r) / 128).rounded(.down))...Int(((x + r) / 128).rounded(.down)) { for j in Int(((y - r) / 128).rounded(.down))...Int(((y + r) / 128).rounded(.down)) {
            for t in ondeTrecho[i << 32 | j] ?? [] where vistos.insert(t).inserted { let q = Malha.perto(x, y, trechos[t].pontos); if q.d <= r { l.append((t, q.d * m, q.i, q.f)) } }
        } }
        return l.sorted { $0.d < $1.d }
    }

    /// Metros do começo do trecho até uma posição dele.
    private func metros(_ t: Int, _ i: Int, _ f: Double) -> Double {
        let p = trechos[t].pontos
        var s = 0.0
        for k in 1..<i { s += hypot(p[k].0 - p[k - 1].0, p[k].1 - p[k - 1].1) }
        return min(trechos[t].metros, (s + f * hypot(p[i].0 - p[i - 1].0, p[i].1 - p[i - 1].1)) * Malha.metro(p[0].1))
    }

    // ---- Busca ----

    /// O melhor caminho até o destino. antes: metros em que já não dá tempo de virar. Com a rota antiga, procura também o melhor lugar para voltar a ela.
    public func rota(_ de: Ponto, _ para: Ponto, rumo: Int? = nil, evitar: [Ponto] = [], antiga: Rota? = nil, antes: Double = 0) -> Rota? {
        ausentes = [] // pode ter baixado mais desde a última vez
        if abertos.count > Malha.maxBlocos { abertos = []; nos = []; saidas = []; trechos = []; ondeNo = [:]; ondeTrecho = [:]; ondeNome = [:]; nomes = [] }
        let inicio = abertos.count, (x, y) = Malha.xy(de), (dx, dy) = Malha.xy(para)
        var perto = ruas(x, y, 60)
        if perto.isEmpty { perto = ruas(x, y, 300) }
        guard let maisPerto = perto.first?.d else { return nil }
        var tempo: [Int: (g: Double, antes: Int)] = [:], partidas: [Int: Double] = [:], fila = Fila()
        // Chegada: a rua mais perto do destino.
        var chegadas: [Int: Double] = [:] // trecho com sentido: metros andados nele
        let noFim = ruas(dx, dy, 300)
        if let m = noFim.first?.d { for r in noFim where r.d <= m + 3 {
            let k = metros(r.t, r.i, r.f)
            chegadas[2 * r.t] = k
            if trechos[r.t].volta { chegadas[2 * r.t + 1] = trechos[r.t].metros - k }
        } }
        // Rota antiga, em pontos a cada 4 metros, depois da última interdição.
        var trilho: [Int: [Double]] = [:]
        if let a = antiga, a.total > 0 {
            var m = max(0, a.maisPerto(de).posicao - 400)
            for e in evitar { let q = a.maisPerto(e); if q.distancia < 20 { m = max(m, q.posicao + 25) } }
            while m < a.total { let q = Malha.xy(a.ponto(m)); trilho[Malha.cel(q.0, q.1, 16), default: []].append(m); m += 4 }
        }
        var melhor = (total: Double.greatestFiniteMagnitude, ultimo: -1, pos: -1.0, anda: 0.0, segue: -1), limite = Double.greatestFiniteMagnitude
        let proibidos = evitar.map { Malha.xy($0) }
        func proibido(_ e: Int) -> Bool { proibidos.contains { Malha.perto($0.0, $0.1, trechos[e / 2].pontos).d * Malha.metro($0.1) < 20 } }
        func chegou(_ g: Double, _ e: Int, _ pos: Double, _ anda: Double, _ segue: Int, _ resto: Double) {
            if limite == .greatestFiniteMagnitude { limite = g * 1.5 + 90 } // achou um; procura mais um pouco por outro melhor
            if g + resto < melhor.total { melhor = (g + resto, e, pos, anda, segue) }
        }
        for r in perto.prefix(12) where r.d <= maisPerto + 12 {
            let k = metros(r.t, r.i, r.f), t = trechos[r.t]
            for s in t.volta ? [0, 1] : [0] {
                let e = 2 * r.t + s, falta = s == 0 ? t.metros - k : k
                var g = (r.d - maisPerto) * 1.0
                if let q = rumo {
                    let p = linha(e), i = s == 0 ? r.i : p.count - r.i, v = graus(atan2(p[i].0 - p[i - 1].0, p[i - 1].1 - p[i].1)), z = abs(Malha.giro(Double(q), v))
                    g += z > 120 ? 90 : z > 60 ? 20 : 0
                }
                if let c = chegadas[e], c >= t.metros - falta { chegou(g + (c - t.metros + falta) * t.segundos / max(0.1, t.metros), e, -1, c, -1, 0); if partidas[e] == nil { partidas[e] = falta } }
                g += falta * t.segundos / max(0.1, t.metros)
                if g < tempo[e]?.g ?? .greatestFiniteMagnitude { tempo[e] = (g, -1); partidas[e] = falta; fila.por((g, e)) }
            }
        }
        var fechados = Set<Int>()
        let reta = { (k: Int) in hypot(self.nos[k].x - dx, self.nos[k].y - dy) * Malha.metro(dy) / 26 } // no mínimo isto até o destino
        while let (f, e) = fila.tirar() {
            if f >= melhor.total { break }
            if !fechados.insert(e).inserted { continue }
            let g = tempo[e]!.g, o = fim(e), p = nos[o]
            if g > limite || abertos.count - inicio > Malha.maxBlocos || fechados.count > 150_000 { break }
            abrir(p.x, p.y, 4)
            if let a = antiga, !trilho.isEmpty, let (pos, s) = encontro(e, o, a, trilho) {
                chegou(g + (custo(e, s) ?? 0), e, pos, 0, s, a.segundos * (a.total - pos) / a.total)
            }
            for s in saidas[o] where !fechados.contains(s) {
                guard let c = custo(e, s), proibidos.isEmpty || !proibido(s) else { continue }
                let emCima = tempo[e]!.antes < 0 && (partidas[e] ?? 0) < antes && abs(Malha.giro(chega(e), sai(s))) > 30
                let t = trechos[s / 2], h = g + c + (emCima ? 40 : 0)
                if let m = chegadas[s] { chegou(h + m * t.segundos / max(0.1, t.metros), e, -1, m, s, 0) }
                let novo = h + t.segundos
                if novo < tempo[s]?.g ?? .greatestFiniteMagnitude { tempo[s] = (novo, e); fila.por((antiga == nil ? novo + reta(fim(s)) : novo, s)) }
            }
        }
        guard melhor.ultimo >= 0 else { return nil }
        var caminho = [melhor.ultimo], visto = Set([melhor.ultimo])
        // Chegada na própria rua da partida: um trecho só.
        if !(melhor.segue < 0 && melhor.pos < 0) { while let a = tempo[caminho.last!]?.antes, a >= 0, visto.insert(a).inserted { caminho.append(a) } }
        caminho.reverse()
        if melhor.pos < 0 && melhor.segue >= 0 { caminho.append(melhor.segue) }
        return montar(caminho, falta: partidas[caminho[0]] ?? 0, anda: melhor.pos < 0 ? melhor.anda : nil, para, melhor.pos >= 0 ? (antiga!, melhor.pos, melhor.segue) : nil, melhor.total)
    }

    /// Este cruzamento fica na rota antiga e dá para seguir por ela? Devolve a posição e a rua por onde ela segue.
    private func encontro(_ e: Int, _ o: Int, _ a: Rota, _ trilho: [Int: [Double]]) -> (Double, Int)? {
        let p = nos[o], m = Malha.metro(p.y), eu = Malha.ponto(p.x, p.y)
        var l: [Double] = []
        for i in -1...1 { for j in -1...1 { l += trilho[Malha.cel(p.x + Double(i) * 16, p.y + Double(j) * 16, 16)] ?? [] } }
        if l.isEmpty { return nil }
        var melhor: (Double, Int)?, pior = 7.0, grupo: [(Double, Double)] = []
        for q in l.sorted() + [.greatestFiniteMagnitude] { // a rota pode passar duas vezes pelo mesmo cruzamento: vale a última
            if let u = grupo.last, q - u.0 > 30 || q == .greatestFiniteMagnitude {
                let (pos, d) = grupo.min { $0.1 < $1.1 }!
                grupo = []
                if d < pior, pos + 8 < a.total {
                    let r = Double(Ponto.rumo(a.ponto(pos), a.ponto(min(a.total, pos + 14)))), g = Malha.xy(a.ponto(min(a.total, pos + 14)))
                    if let s = saidas[o].filter({ $0 != e ^ 1 && abs(Malha.giro(r, sai($0))) < 35 && Malha.perto(g.0, g.1, trechos[$0 / 2].pontos).d * m < 12 }).min(by: { abs(Malha.giro(r, sai($0))) < abs(Malha.giro(r, sai($1))) }), anel(s) == nil {
                        melhor = (pos, s); pior = 7
                    }
                }
            }
            if q != .greatestFiniteMagnitude { grupo.append((q, Ponto.metros(a.ponto(q), eu))) }
        }
        return melhor
    }

    // ---- Instruções ----

    /// Rotatória: um círculo pequeno, de mão única, girando para a esquerda.
    private func anel(_ e: Int) -> Set<Int>? {
        if trechos[e / 2].volta { return nil }
        var l = [e], metros = trechos[e / 2].metros, pontos = linha(e)
        while l.count < 24 && metros < 330 {
            let u = l.last!
            if fim(u) == (l[0] & 1 == 0 ? trechos[l[0] / 2].a : trechos[l[0] / 2].b) {
                var area = 0.0, volta = 0.0
                for i in 1..<pontos.count { area += pontos[i - 1].0 * pontos[i].1 - pontos[i].0 * pontos[i - 1].1; volta += hypot(pontos[i].0 - pontos[i - 1].0, pontos[i].1 - pontos[i - 1].1) }
                // y cresce para o sul: girar à esquerda dá área negativa. 1 é um círculo perfeito, 0,79 um quarteirão quadrado.
                return area < 0 && -area / 2 * 4 * .pi / (volta * volta) > 0.84 ? Set(l) : nil
            }
            guard let s = saidas[fim(u)].filter({ !trechos[$0 / 2].volta && $0 != u && abs(Malha.giro(chega(u), sai($0))) < 75 }).min(by: { Malha.giro(chega(u), sai($0)) < Malha.giro(chega(u), sai($1)) }) else { return nil }
            l.append(s); metros += trechos[s / 2].metros; pontos += linha(s).dropFirst()
        }
        return nil
    }

    private func nome(_ e: Int) -> String {
        let p = linha(e), i = p.count / 2, x = (p[i].0 + p[i - 1].0) / 2, y = (p[i].1 + p[i - 1].1) / 2, r = graus(atan2(p[i].0 - p[i - 1].0, p[i - 1].1 - p[i].1))
        var melhor = "", d = 3.0
        for k in ondeNome[Malha.cel(x, y, 64)] ?? [] {
            let q = Malha.perto(x, y, nomes[k].1), a = nomes[k].1[q.i - 1], b = nomes[k].1[q.i], g = abs(Malha.giro(r, graus(atan2(b.0 - a.0, a.1 - b.1))))
            if q.d < d && (g < 25 || g > 155) { d = q.d; melhor = nomes[k].0 }
        }
        return melhor
    }

    private func montar(_ c: [Int], falta: Double, anda: Double?, _ para: Ponto, _ resto: (rota: Rota, pos: Double, segue: Int)?, _ segundos: Double) -> Rota? {
        var pontos: [Ponto] = [], soma = 0.0, manobras: [Rota.Manobra] = []
        func por(_ p: Ponto) { if let u = pontos.last { let d = Ponto.metros(u, p); if d < 0.05 { return }; soma += d }; pontos.append(p) }
        func corte(_ p: [(Double, Double)], _ de: Double, _ ate: Double) { // entre tantos metros do começo
            var s = 0.0
            let m = Malha.metro(p[0].1)
            for i in 1..<p.count {
                let d = hypot(p[i].0 - p[i - 1].0, p[i].1 - p[i - 1].1) * m
                if s + d >= de && s <= ate && d > 0 { for k in [max(0, (de - s) / d), min(1, (ate - s) / d)] { por(Malha.ponto(p[i - 1].0 + k * (p[i].0 - p[i - 1].0), p[i - 1].1 + k * (p[i].1 - p[i - 1].1))) } }
                s += d
            }
        }
        var roda: (anel: Set<Int>, entrada: Double, saidas: Int, posicao: Double)?
        let tudo = c + (resto.map { [$0.segue] } ?? [])
        for (i, e) in tudo.enumerated() {
            if i > 0 {
                let u = tudo[i - 1]
                if var r = roda {
                    let fora = saidas[fim(u)].contains { !r.anel.contains($0) && $0 != u ^ 1 }
                    if fora { r.saidas += 1 }
                    roda = r
                    if !r.anel.contains(e) {
                        var m = Rota.Manobra()
                        m.posicao = r.posicao; m.tipo = .rotatoria; m.saida = r.saidas; m.angulo = Int(Malha.giro(r.entrada, sai(e))); m.rua = nome(e)
                        if r.posicao > 0 { manobras.append(m) }
                        roda = nil
                    }
                } else if let a = anel(e) { roda = (a, chega(u), 0, soma) } else if let m = virada(u, e, soma) { manobras.append(m) }
            }
            if i == c.count { break }
            let t = trechos[e / 2].metros
            corte(linha(e), i == 0 ? t - falta : 0, i == c.count - 1 ? anda ?? t : t)
        }
        if let r = resto {
            let base = soma, antes = r.rota.maisPerto(pontos.last ?? r.rota.ponto(r.pos)).distancia < 15 ? r.pos : r.pos
            for (k, m) in r.rota.acumulado.enumerated() where m > antes + 1 { por(r.rota.pontos[k]) }
            for var m in r.rota.manobras where m.posicao > antes + 6 || m.tipo == .chegada { m.posicao = min(soma, base + max(0, m.posicao - antes)); manobras.append(m) }
        } else {
            var m = Rota.Manobra()
            m.posicao = soma; m.tipo = .chegada; m.rua = "Destino"
            manobras.append(m)
        }
        guard pontos.count > 1 else { return nil }
        // Duas esquerdas seguidas para pegar a outra pista são um retorno.
        var l: [Rota.Manobra] = []
        for m in manobras {
            if let u = l.last, u.tipo == .curva, m.tipo == .curva, m.posicao - u.posicao < 40, u.angulo < 0, m.angulo < 0, u.angulo + m.angulo <= -170 { l[l.count - 1].angulo = -180; l[l.count - 1].rua = m.rua } else { l.append(m) }
        }
        let r = Rota(pontos)
        r.manobras = l
        r.segundos = segundos
        return r
    }

    /// A instrução entre duas ruas, ou nada se é só seguir.
    private func virada(_ u: Int, _ e: Int, _ onde: Double) -> Rota.Manobra? {
        let g = Malha.giro(chega(u), sai(e)), outras = saidas[fim(u)].filter { $0 != u ^ 1 && $0 != e }
        var m = Rota.Manobra()
        m.posicao = onde
        if e == u ^ 1 { m.angulo = -180; m.rua = nome(e); return m }
        let a = abs(g)
        if outras.isEmpty { return nil } // a rua só faz a curva
        if a < 30 {
            // Bifurcação: outra rua tão reta quanto esta.
            guard let o = outras.filter({ !trechos[$0 / 2].pequena || trechos[e / 2].pequena }).min(by: { abs(Malha.giro(chega(u), sai($0))) < abs(Malha.giro(chega(u), sai($1))) }) else { return nil }
            let h = Malha.giro(chega(u), sai(o)), n = nome(e)
            if abs(h) > 35 || abs(h) >= a + 12 || n == nome(u) && abs(h) >= a { return nil }
            m.angulo = g > h ? 45 : -45; m.rua = n
            return m
        }
        let n = nome(e)
        if a < 50, !n.isEmpty, n == nome(u), !outras.contains(where: { abs(Malha.giro(chega(u), sai($0))) < a }) { return nil } // a mesma rua, em curva
        let tam = a < 60 ? 45 : a < 120 ? 90 : a < 165 ? 135 : 180
        m.angulo = tam == 180 ? -180 : g > 0 ? tam : -tam
        m.rua = n
        return m
    }

    /// Para os testes: quantas ruas e cruzamentos estão abertos.
    func conta() -> (blocos: Int, nos: Int, trechos: Int) { (abertos.count, nos.count, trechos.count) }
}
