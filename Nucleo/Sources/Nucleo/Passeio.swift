import Foundation

/// Uma leitura do GPS, sem depender do iPhone para poder ser testada.
public struct Leitor: Equatable {
    public var onde: Ponto, hora: Date, precisao: Double
    /// m/s; nil quando o GPS não mediu.
    public var velocidade: Double?, erroVelocidade: Double?, rumo: Double?, altura: Double?
    public init(onde: Ponto, hora: Date, precisao: Double, velocidade: Double?, erroVelocidade: Double? = nil, rumo: Double? = nil, altura: Double? = nil) {
        self.onde = onde; self.hora = hora; self.precisao = precisao; self.velocidade = velocidade; self.erroVelocidade = erroVelocidade; self.rumo = rumo; self.altura = altura
    }
    /// Parado: a velocidade medida é menor que o erro da medida.
    public var parado: Bool { velocidade.map { $0 < max(1, min(erroVelocidade ?? 0, 3)) } ?? false }
    public var kmh: Int { parado ? 0 : Int(((velocidade ?? 0) * 3.6).rounded()) }
}

public struct Marcado: Codable, Equatable {
    public var onde: Ponto, altura: Double?, quando: Date
    public init(onde: Ponto, altura: Double?, quando: Date) { self.onde = onde; self.altura = altura; self.quando = quando }
}

/// Uma saída gravada, com tudo que o resumo mostra.
public struct Passeio: Codable, Identifiable, Equatable {
    public var id: String, nome: String, moto = true
    public var trechos: [[Marcado]] = []
    public var metros = 0.0, andando = 0.0, maxima = 0.0 // m, s e m/s
    public init(id: String, nome: String) { self.id = id; self.nome = nome }
    public var inicio: Date { trechos.first?.first?.quando ?? Date(timeIntervalSince1970: (Double(id) ?? 0) / 1000) }
    public var fim: Date { trechos.last?.last?.quando ?? inicio }
    public var media: Double { andando < 1 ? 0 : metros / andando }
    public var decorrido: Double { max(andando, fim.timeIntervalSince(inicio)) }

    /// Altitude alisada: a do GPS treme, então cada valor é a média de uns 200 m.
    public func alturas(_ n: Int = 90) -> [(altura: Double, metros: Double, onde: Ponto)] {
        var r: [(Double, Double, Ponto)] = [], soma = 0.0, d = 0.0, s = 0.0, q = 0.0
        let parte = max(200, metros / Double(n))
        for t in trechos { for i in t.indices {
            if i > 0 { let m = Ponto.metros(t[i - 1].onde, t[i].onde); soma += m; d += m }
            if let a = t[i].altura { s += a; q += 1 }
            if d >= parte && q > 0 { r.append((s / q, soma, t[i].onde)); d = 0; s = 0; q = 0 }
        } }
        return r
    }

    /// Quanto subiu, somando só subidas de 8 m ou mais; menos que isso é tremido do GPS.
    public var ganho: Double? {
        let h = alturas(100000).map(\.altura)
        guard h.count > 1 else { return nil }
        var sobe = 0.0, base = h[0], pico = h[0]
        for x in h {
            if x > pico { pico = x } else if pico - x >= 8 { if pico - base >= 8 { sobe += pico - base }; base = x; pico = x }
            if x < base && pico - base < 8 { base = x; pico = x }
        }
        return pico - base >= 8 ? sobe + pico - base : sobe
    }

    /// Velocidade ao longo do caminho, em partes iguais.
    public func velocidades(_ n: Int = 90) -> [(kmh: Double, metros: Double, onde: Ponto)] {
        let parte = max(50, metros / Double(n))
        var r: [(Double, Double, Ponto)] = [], soma = 0.0, d = 0.0, s = 0.0
        for t in trechos { for i in t.indices.dropFirst() {
            let m = Ponto.metros(t[i - 1].onde, t[i].onde), dt = t[i].quando.timeIntervalSince(t[i - 1].quando)
            soma += m
            if dt <= 0 { continue }
            d += m
            s += min(dt, max(m, 1)) // parado no sinal não vira velocidade zero no trecho inteiro
            if d >= parte { r.append((d / s * 3.6, soma, t[i].onde)); d = 0; s = 0 }
        } }
        return r
    }

    /// Sem os primeiros e os últimos metros, para não mostrar de onde saiu nem onde parou.
    public func semPontas(_ corta: Double = 500) -> [[Ponto]] {
        let total = trechos.reduce(0.0) { s, t in s + zip(t, t.dropFirst()).reduce(0.0) { $0 + Ponto.metros($1.0.onde, $1.1.onde) } }
        let c = min(corta, total * 0.2)
        var soma = 0.0, r: [[Ponto]] = []
        for t in trechos {
            var novo: [Ponto] = []
            for i in t.indices {
                if i > 0 { soma += Ponto.metros(t[i - 1].onde, t[i].onde) }
                if soma >= c && soma <= total - c { novo.append(t[i].onde) }
            }
            if novo.count > 1 { r.append(novo) }
        }
        return r
    }

    public var gpx: String {
        func limpo(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        let f = ISO8601DateFormatter()
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"Copiloto\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n<trk><name>\(limpo(nome))</name>\n"
        for t in trechos {
            s += "<trkseg>\n"
            for p in t { s += "<trkpt lat=\"\(p.onde.lat)\" lon=\"\(p.onde.lon)\">" + (p.altura.map { "<ele>\(($0 * 10).rounded() / 10)</ele>" } ?? "") + "<time>\(f.string(from: p.quando))</time></trkpt>\n" }
            s += "</trkseg>\n"
        }
        return s + "</trk>\n</gpx>\n"
    }

    public static func nomePelaHora(_ d: Date, _ c: Calendar = .current) -> String {
        let h = c.component(.hour, from: d)
        return "Passeio " + (h < 5 ? "da madrugada" : h < 12 ? "da manhã" : h < 18 ? "da tarde" : "da noite")
    }
}

/// Grava a saída de agora. A distância vem da velocidade, que o GPS mede pelo sinal do satélite e erra bem menos que a posição.
public final class Gravador {
    public private(set) var p: Passeio
    private var antes: Date?, vAntes = 0.0, v1 = 0.0, v2 = 0.0
    private var bom: Leitor?, saltos = 0, aberto = false, ultimo: Ponto?
    private static let ponte = 900.0

    public init(_ quando: Date) { p = Passeio(id: "\(Int(quando.timeIntervalSince1970 * 1000))", nome: Passeio.nomePelaHora(quando)) }
    /// Continua uma gravação que ficou pela metade.
    public init(continuando x: Passeio) { p = x }

    public func ponto(_ l: Leitor) {
        guard l.precisao > 0, l.precisao <= 30 else { return }
        let dt = antes.map { l.hora.timeIntervalSince($0) } ?? 0
        if antes != nil && dt <= 0 { return }
        let v = max(0, l.velocidade ?? 0), velocidadeBoa = l.velocidade != nil && (l.erroVelocidade ?? 0) <= 3
        var andou = 0.0
        let usa = posicaoBoa(l, v)
        if usa {
            if let b = bom, dt > 0 {
                let d = Ponto.metros(b.onde, l.onde), s = l.hora.timeIntervalSince(b.hora)
                if saltos >= 5 || dt > 60 && d > 60 && !(dt < Gravador.ponte && d / dt < 50) { aberto = false } // mudou mesmo de lugar: sem riscar uma reta
                else if dt > 10 { // túnel ou sinal perdido: vale o quanto se deslocou
                    if d > 60 && d / s < 50 { p.metros += d }
                    if d / s > 1.5 && d / s < 50 { p.andando += dt }
                } else { andou = d }
            }
            saltos = 0
            desenhar(l, v)
            bom = l
        }
        if antes != nil && dt > 0 {
            if dt <= 3 && velocidadeBoa { if v >= 1 { p.andando += dt; p.metros += (vAntes >= 1 ? (v + vAntes) / 2 : v) * dt } }
            else if dt <= 10 && andou > max(5, l.precisao * (l.velocidade == nil ? 0.8 : 0.3)) { p.metros += andou; p.andando += dt }
        }
        // Um pico isolado é erro do GPS: só conta a velocidade que se manteve por três leituras boas seguidas.
        if l.precisao <= 15 && dt <= 3 && (l.erroVelocidade ?? 0) <= 2 { p.maxima = max(p.maxima, min(v, min(v1, v2))); v2 = v1; v1 = v } else { v1 = 0; v2 = 0 }
        antes = l.hora; vAntes = v
    }

    private func desenhar(_ l: Leitor, _ v: Double) {
        if aberto {
            if l.velocidade != nil && v < 1 { return } // moto parada não rabisca o mapa
            if let u = ultimo, Ponto.metros(u, l.onde) < 5 { return }
        } else { p.trechos.append([]); aberto = true }
        p.trechos[p.trechos.count - 1].append(Marcado(onde: l.onde, altura: l.altura, quando: l.hora))
        ultimo = l.onde
    }

    /// Entre prédios a posição às vezes pula dezenas de metros e volta. Se o pulo não cabe na velocidade, espera confirmar.
    private func posicaoBoa(_ l: Leitor, _ v: Double) -> Bool {
        guard let b = bom, l.velocidade != nil else { return true }
        let s = l.hora.timeIntervalSince(b.hora)
        if s <= 0 || s > 20 { return true }
        if Ponto.metros(b.onde, l.onde) <= max(v, vAntes) * s * 1.2 + 4 + l.precisao { return true }
        saltos += 1
        return saltos >= 5
    }

    /// Pausou: o que vier depois é outro trecho.
    public func quebrar() { antes = nil; bom = nil; saltos = 0; vAntes = 0; v1 = 0; v2 = 0; aberto = false }

    /// Fecha e decide se foi de moto. Devolve nil quando foi curto demais para guardar.
    public func terminar() -> Passeio? {
        quebrar()
        p.trechos.removeAll { $0.count < 2 }
        if p.maxima > 0 && p.maxima < 5 && p.media < 3 { p.moto = false } // nunca passou de 18 km/h: a pé ou de bicicleta
        return p.metros >= 200 && !p.trechos.isEmpty ? p : nil
    }
}

/// Totais por período.
public struct Conta {
    public enum Periodo: Int, CaseIterable { case semana, mes, ano, tudo }
    public struct Barra: Identifiable { public let id: Int; public let eixo, nome: String; public var metros = 0.0 }
    public var titulo = "", passeios: [Passeio] = [], barras: [Barra] = [], quantos = 0, metros = 0.0, andando = 0.0
    public var maior: Passeio?, demorado: Passeio?, melhorDia: (metros: Double, dia: Date)?

    public static func calendario() -> Calendar { var c = Calendar(identifier: .gregorian); c.locale = Locale(identifier: "pt_BR"); c.firstWeekday = 2; return c }

    /// atras: 0 = o período de agora, 1 = o anterior. Só os passeios de moto entram nas somas.
    public init(_ l: [Passeio], _ periodo: Periodo, _ atras: Int, _ agora: Date, _ c: Calendar = Conta.calendario()) {
        let hoje = c.startOfDay(for: agora)
        var cortes: [Date] = []
        func f(_ modelo: String, _ d: Date) -> String { let x = DateFormatter(); x.locale = Locale(identifier: "pt_BR"); x.calendar = c; x.timeZone = c.timeZone; x.dateFormat = modelo; return x.string(from: d).replacingOccurrences(of: ".", with: "") }
        switch periodo {
        case .semana:
            let segunda = c.date(byAdding: .day, value: -((c.component(.weekday, from: hoje) + 5) % 7) - 7 * atras, to: hoje)!
            cortes = (0...7).map { c.date(byAdding: .day, value: $0, to: segunda)! }
            titulo = atras == 0 ? "Esta semana" : atras == 1 ? "Semana passada" : f("d MMM", cortes[0]) + " a " + f("d MMM", cortes[6])
        case .mes:
            let um = c.date(byAdding: .month, value: -atras, to: c.date(from: c.dateComponents([.year, .month], from: hoje))!)!
            cortes = (0...c.range(of: .day, in: .month, for: um)!.count).map { c.date(byAdding: .day, value: $0, to: um)! }
            let t = f("MMMM yyyy", um)
            titulo = t.prefix(1).uppercased() + t.dropFirst()
        case .ano:
            let um = c.date(byAdding: .year, value: -atras, to: c.date(from: c.dateComponents([.year], from: hoje))!)!
            cortes = (0...12).map { c.date(byAdding: .month, value: $0, to: um)! }
            titulo = f("yyyy", um)
        case .tudo: titulo = "Desde o começo"
        }
        if cortes.count > 1 { for i in 0..<(cortes.count - 1) {
            let eixo = periodo == .semana ? ["S", "T", "Q", "Q", "S", "S", "D"][i] : periodo == .mes ? (i % 7 == 0 ? "\(i + 1)" : "") : String(f("MMM", cortes[i]).prefix(1)).uppercased()
            barras.append(Barra(id: i, eixo: eixo, nome: f(periodo == .ano ? "MMMM" : "EEE, d 'de' MMM", cortes[i])))
        } }
        var dias: [Date: Double] = [:]
        for r in l.sorted(by: { $0.inicio > $1.inicio }) {
            if let a = cortes.first, let b = cortes.last, r.inicio < a || r.inicio >= b { continue }
            passeios.append(r)
            if !r.moto { continue }
            quantos += 1; metros += r.metros; andando += r.andando
            if cortes.count > 1, let i = (0..<(cortes.count - 1)).first(where: { r.inicio >= cortes[$0] && r.inicio < cortes[$0 + 1] }) { barras[i].metros += r.metros }
            if r.metros > maior?.metros ?? 0 { maior = r }
            if r.andando > demorado?.andando ?? 0 { demorado = r }
            let d = c.startOfDay(for: r.inicio)
            dias[d, default: 0] += r.metros
            if dias[d]! > melhorDia?.metros ?? 0 { melhorDia = (dias[d]!, d) }
        }
    }
}
