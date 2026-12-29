import Foundation

public struct Lugar: Equatable, Codable, Identifiable {
    public var nome: String, onde: Ponto, km: Double?
    public var id: String { "\(nome)|\(onde.lat)|\(onde.lon)" }
    public init(nome: String, onde: Ponto, km: Double? = nil) { self.nome = nome; self.onde = onde; self.km = km }
    /// Dos endereços longos do mapa, a primeira parte basta como título.
    public var curto: String { partes.0 }
    public var resto: String { partes.1 }
    private var partes: (String, String) {
        guard let i = nome.firstIndex(of: ","), nome.distance(from: nome.startIndex, to: i) > 3 else { return (nome, "") }
        return (String(nome[..<i]), nome[nome.index(after: i)...].trimmingCharacters(in: .whitespaces))
    }
}

/// Ruas e lugares do Piauí e de Timon que já vêm no app: sugestão na hora, mesmo sem internet.
public final class Enderecos {
    private struct Entrada { let nome, tipo, bairro, cidade: String; let palavras, contexto: [String]; let onde: Ponto }
    private var todas: [Entrada] = []

    private static let curtas: [String: String] = ["av": "avenida", "r": "rua", "tv": "travessa", "dr": "doutor", "dra": "doutora", "prof": "professor", "profa": "professora",
        "pres": "presidente", "gov": "governador", "des": "desembargador", "cel": "coronel", "mal": "marechal", "sen": "senador", "eng": "engenheiro", "pe": "padre",
        "sto": "santo", "sta": "santa", "hosp": "hospital", "pca": "praca", "rod": "rodovia", "dep": "deputado", "ver": "vereador", "cap": "capitao", "ten": "tenente"]
    private static let vias: Set = ["rua", "avenida", "travessa", "praca", "rodovia", "alameda"]
    private static let ligacao: Set = ["de", "da", "do", "das", "dos", "e", "em", "no", "na", "n", "numero"]

    public init(_ d: Data) {
        var contextos: [String: [String]] = [:] // bairro e cidade se repetem muito
        for l in String(decoding: d, as: UTF8.self).split(separator: "\n") {
            let p = l.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard p.count >= 6, let la = Double(p[4]), let lo = Double(p[5]) else { continue }
            let k = p[2] + " " + p[3], c = contextos[k] ?? Enderecos.palavras(k)
            contextos[k] = c
            let w = Enderecos.palavras(p[0])
            if w.isEmpty { continue }
            todas.append(Entrada(nome: p[0], tipo: p[1], bairro: p[2], cidade: p[3], palavras: w, contexto: c, onde: Ponto(la / 1e5, lo / 1e5)))
        }
    }

    /// Sem acento, minúsculas e com as abreviações por extenso.
    static func palavras(_ s: String) -> [String] {
        var r: [String] = [], atual: [UInt8] = []
        func fechar() { if !atual.isEmpty { let w = String(decoding: atual, as: UTF8.self); r.append(curtas[w] ?? w); atual = [] } }
        for u in s.decomposedStringWithCanonicalMapping.unicodeScalars {
            switch u.value {
            case 48...57, 97...122: atual.append(UInt8(u.value))
            case 65...90: atual.append(UInt8(u.value + 32))
            case 0x300...0x36F: continue // acento
            default: fechar()
            }
        }
        fechar()
        return r
    }

    /// Número da casa no fim: a lista só conhece a rua.
    static func semNumero(_ q: String) -> String? {
        let p = q.trimmingCharacters(in: .whitespaces)
        var i = p.endIndex
        while i > p.startIndex, p[p.index(before: i)].isASCII, p[p.index(before: i)].isNumber { i = p.index(before: i) }
        let n = p.distance(from: i, to: p.endIndex)
        guard (1...5).contains(n), i > p.startIndex, " ,.º°".contains(p[p.index(before: i)]) else { return nil }
        var rua = String(p[..<i]).trimmingCharacters(in: CharacterSet(charactersIn: " ,.º°"))
        for f in [" n", " nº", " no"] where rua.lowercased().hasSuffix(f) { rua = String(rua.dropLast(f.count)) }
        return rua.contains(where: \.isLetter) ? rua.trimmingCharacters(in: CharacterSet(charactersIn: " ,")) : nil
    }

    public func buscar(_ texto: String, perto: Ponto?, quantos: Int) -> [Lugar] {
        let rua = Enderecos.semNumero(texto), cru = Enderecos.palavras(rua ?? texto)
        let q = cru.count == 1 ? cru : cru.filter { !Enderecos.ligacao.contains($0) }
        if q.isEmpty || q.count == 1 && q[0].count < 2 { return [] }
        var l = procurar(q, perto, quantos, false, rua != nil)
        if l.count < 3 { for x in procurar(q, perto, quantos, true, rua != nil) where l.count < quantos && !l.contains(where: { $0.nome == x.nome }) { l.append(x) } } // uma letra errada
        return l
    }

    private func procurar(_ q: [String], _ perto: Ponto?, _ quantos: Int, _ erro: Bool, _ numero: Bool) -> [Lugar] {
        var achados: [(nota: Double, e: Entrada, km: Double)] = []
        for e in todas {
            var noNome = 0, tudo = true, primeira = -1
            for t in q {
                if let onde = Enderecos.achar(e.palavras, t, erro) { noNome += 1; if primeira < 0 && !Enderecos.vias.contains(t) { primeira = onde } }
                else if Enderecos.achar(e.contexto, t, false) == nil { tudo = false; break }
            }
            if !tudo || noNome == 0 { continue }
            let inicio = e.palavras.count > 1 && Enderecos.vias.contains(e.palavras[0]) ? 1 : 0
            var nota = primeira <= inicio ? 0.0 : 6
            nota += Double((q.count - noNome) * 3) + Double(max(0, e.palavras.count - inicio - q.count)) * 0.7
            if e.palavras.count == noNome && e.tipo == "Cidade" { nota -= 1000 } // digitou a cidade inteira
            if ["estacionamento", "acesso", "saida"].contains(e.palavras[0]) { nota += 8 }
            if numero && e.tipo != "Rua" { nota += 10 } // com número, quer a rua
            let km = perto.map { Ponto.metros($0, e.onde) / 1000 } ?? 0
            achados.append((nota + min(km, 400), e, km))
        }
        var l: [Lugar] = []
        for a in achados.sorted(by: { $0.nota < $1.nota }) {
            if l.count == quantos { break }
            let e = a.e, rua = e.tipo == "Rua"
            let nome = e.nome + ", " + (rua && numero ? "rua sem o número, " : "") + (rua || e.tipo.isEmpty ? "" : e.tipo + ", ") + (e.bairro.isEmpty || e.tipo == "Cidade" || e.bairro == e.nome ? "" : e.bairro + ", ") + e.cidade
            if !l.contains(where: { $0.nome == nome }) { l.append(Lugar(nome: nome, onde: e.onde, km: perto == nil ? nil : a.km)) }
        }
        return l
    }

    private static func achar(_ onde: [String], _ t: String, _ erro: Bool) -> Int? { onde.firstIndex { $0.hasPrefix(t) || erro && t.utf8.count > 3 && parecida($0, t) } }

    /// O começo da palavra bate com, no máximo, uma letra trocada, a mais ou a menos.
    static func parecida(_ palavra: String, _ t: String) -> Bool {
        let a = Array(palavra.utf8), b = Array(t.utf8)
        var i = 0
        while i < b.count && i < a.count && a[i] == b[i] { i += 1 }
        if i == 0 { return false }
        let depois = b.dropFirst(i + 1)
        return a.dropFirst(i + 1).starts(with: depois) || a.dropFirst(i).starts(with: depois) || a.count > i && a.dropFirst(i + 1).starts(with: b.dropFirst(i))
    }

    /// O que há de conhecido ao lado do ponto, para dar nome a ele sem internet.
    public func perto(_ p: Ponto) -> String? {
        var melhor: Entrada?, d = 350.0
        for e in todas where abs(e.onde.lat - p.lat) <= 0.004 && abs(e.onde.lon - p.lon) <= 0.004 && e.tipo != "Bairro" {
            let k = Ponto.metros(p, e.onde)
            if k < d { d = k; melhor = e }
        }
        return melhor.map { "Perto de \($0.nome), " + ($0.bairro.isEmpty ? "" : $0.bairro + ", ") + $0.cidade }
    }
}
