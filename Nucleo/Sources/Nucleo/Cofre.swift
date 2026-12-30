import Foundation

/// Tudo que fica guardado, só neste aparelho.
public final class Cofre {
    public let pasta: URL
    public init(_ p: URL) { pasta = p; try? FileManager.default.createDirectory(at: p.appendingPathComponent("passeios"), withIntermediateDirectories: true) }

    private func ler<T: Decodable>(_ nome: String, _ t: T.Type) -> T? { (try? Data(contentsOf: pasta.appendingPathComponent(nome))).flatMap { try? JSONDecoder().decode(t, from: $0) } }
    private func gravar<T: Encodable>(_ nome: String, _ v: T) { try? JSONEncoder().encode(v).write(to: pasta.appendingPathComponent(nome), options: .atomic) }

    // ---- Lugares e marcas ----

    public private(set) lazy var lugares: [Lugar] = ler("lugares.json", [Lugar].self) ?? []
    public private(set) lazy var recentes: [Lugar] = ler("recentes.json", [Lugar].self) ?? []
    public private(set) lazy var marcas: [Marca] = ler("marcas.json", [Marca].self) ?? []

    public func lugar(_ nome: String) -> Lugar? { lugares.first { $0.nome == nome } }
    /// Mesmo nome substitui.
    public func salvar(_ l: Lugar) { lugares.removeAll { $0.nome == l.nome }; lugares.append(Lugar(nome: l.nome, onde: l.onde)); gravar("lugares.json", lugares) }
    public func apagarLugar(_ nome: String) { lugares.removeAll { $0.nome == nome }; gravar("lugares.json", lugares) }
    public func lembrar(_ l: Lugar) { recentes = Array(([Lugar(nome: l.nome, onde: l.onde)] + recentes.filter { $0.nome != l.nome }).prefix(6)); gravar("recentes.json", recentes) }
    public func esquecerRecentes() { recentes = []; gravar("recentes.json", recentes) }
    public func marcar(_ m: Marca) { marcas = Avisos.marcar(marcas, m); gravar("marcas.json", marcas) }
    public func apagarMarca(_ i: Int) { guard marcas.indices.contains(i) else { return }; marcas.remove(at: i); gravar("marcas.json", marcas) }

    // ---- Viagem em andamento ----

    public struct Salvo: Codable {
        public var pontos: [Ponto], segundos: Double, manobras: [Rota.Manobra], avisos: [Rota.Aviso]
        public var sessao: Int, versao: Int, simulada: Bool, origem: Ponto, destino: Ponto
    }
    public struct Progresso: Codable { public var metros: Double, quando: Date, depois: Ponto? }

    func guardar(_ v: Viagem?) {
        guard let v, let r = v.rota, !v.livre else { try? FileManager.default.removeItem(at: pasta.appendingPathComponent("viagem.json")); return }
        gravar("viagem.json", Salvo(pontos: r.pontos, segundos: r.segundos, manobras: r.manobras, avisos: r.avisos, sessao: v.sessao, versao: v.versao, simulada: v.simulada, origem: v.origem, destino: v.destino))
    }
    func guardar(_ p: Progresso) { gravar("progresso.json", p) }
    func viagem(_ agora: Date) -> (Viagem, Progresso)? {
        guard let p = ler("progresso.json", Progresso.self), agora.timeIntervalSince(p.quando) < 24 * 3600, let s = ler("viagem.json", Salvo.self), s.pontos.count > 1 else { return nil }
        let v = Viagem(), r = Rota(s.pontos)
        r.segundos = s.segundos; r.manobras = s.manobras; r.avisos = s.avisos
        v.sessao = s.sessao; v.versao = s.versao; v.simulada = s.simulada; v.origem = s.origem; v.destino = s.destino; v.rota = r
        return (v, p)
    }

    // ---- Mapas para o relógio ----

    public private(set) lazy var regioes: [Regiao.Ficha] = ler("regioes.json", [Regiao.Ficha].self) ?? []
    /// Apagados aqui e que ainda podem estar no relógio.
    public private(set) lazy var regioesFora: [Int] = ler("regioes-fora.json", [Int].self) ?? []
    private func arquivoDaRegiao(_ id: Int) -> URL { pasta.appendingPathComponent("regiao-\(id).bin") }
    public func regiao(_ id: Int) -> [UInt8]? { (try? Data(contentsOf: arquivoDaRegiao(id))).map { [UInt8]($0) } }

    /// Mesmo nome substitui.
    public func guardar(_ nome: String, _ r: Regiao, _ avisos: [Marca]) throws {
        let b = r.bytes(nome, avisos), id = Int.random(in: 1...0x7FFFFFFF)
        try Data(b).write(to: arquivoDaRegiao(id), options: .atomic)
        for v in regioes where v.nome == nome { apagarRegiao(v.id) }
        regioes.append(Regiao.Ficha(id: id, nome: nome, centro: r.centro, raio: Int(r.raio), bytes: b.count)); gravar("regioes.json", regioes)
    }
    public func apagarRegiao(_ id: Int) {
        try? FileManager.default.removeItem(at: arquivoDaRegiao(id))
        regioes.removeAll { $0.id == id }; gravar("regioes.json", regioes)
        regioesFora = Array((regioesFora + [id]).suffix(50)); gravar("regioes-fora.json", regioesFora)
    }

    // ---- Passeios ----

    private var chegando: [String: [UInt8]] = [:]
    /// Saída feita só com o relógio, em pedaços: comando, número (8), posição, total e conteúdo. Devolve a confirmação e se terminou.
    public func passeioDoRelogio(_ b: [UInt8]) -> (resposta: [UInt8], pronto: Bool)? {
        guard b.count > 17 else { return nil }
        var l = Leitura(Array(b[1..<17]))
        let alto = l.inteiro(), baixo = l.inteiro(), pos = l.inteiro(), total = l.inteiro(), id = "\(alto << 32 | baixo & 0xFFFFFFFF)"
        func confirma(_ n: Int) -> [UInt8] { var e = Escrita(); e.byte(0x81); e.inteiro(alto); e.inteiro(baixo); e.inteiro(n); return e.b }
        if passeio(id) != nil { return (confirma(total), false) } // já está aqui; o relógio pode apagar
        var tem = pos == 0 ? [] : chegando[id] ?? []
        if tem.count == pos { tem += b[17...] }
        chegando[id] = tem
        guard tem.count >= total else { return (confirma(tem.count), false) }
        chegando[id] = nil
        let p = Cofre.lerPasseio(id, Data(tem))
        if !p.trechos.isEmpty { gravar(p) }
        return (confirma(total), true)
    }

    // Um arquivo por passeio, que só cresce: se o aparelho desligar no meio, perde no máximo os últimos segundos.
    // N nome | S (novo trecho) | P lat lon altura quando | E andando máxima tipo metros

    private func arquivo(_ id: String) -> URL { pasta.appendingPathComponent("passeios/\(id).txt") }

    static func linha(_ m: Marcado) -> String {
        "P\t\(Rede.n(m.onde.lat, 7))\t\(Rede.n(m.onde.lon, 7))\t" + (m.altura.map { Rede.n($0, 1) } ?? "") + "\t\(Int64(m.quando.timeIntervalSince1970 * 1000))\n"
    }
    static func totais(_ p: Passeio, _ fechado: Bool) -> String { "E\t\(Int(p.andando * 1000))\t\(Rede.n(p.maxima, 2))\t\(fechado ? p.moto ? "moto" : "outro" : "")\t\(Rede.n(p.metros, 1))\n" }

    /// Acrescenta só o que ainda não está no arquivo.
    func acrescentar(_ p: Passeio, desde: (trecho: Int, ponto: Int)) {
        var s = ""
        if !FileManager.default.fileExists(atPath: arquivo(p.id).path) { s = "N\t\(p.nome)\n" }
        for i in desde.trecho..<max(desde.trecho, p.trechos.count) {
            let inicio = i == desde.trecho ? desde.ponto : 0
            if inicio == 0 { s += "S\n" }
            for m in p.trechos[i].dropFirst(inicio) { s += Cofre.linha(m) }
        }
        s += Cofre.totais(p, false)
        if let h = try? FileHandle(forWritingTo: arquivo(p.id)) { h.seekToEndOfFile(); h.write(Data(s.utf8)); h.closeFile() }
        else { try? Data(s.utf8).write(to: arquivo(p.id)) }
    }

    public func gravar(_ p: Passeio) {
        var s = "N\t" + p.nome.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") + "\n"
        for t in p.trechos { s += "S\n"; for m in t { s += Cofre.linha(m) } }
        s += Cofre.totais(p, true)
        try? Data(s.utf8).write(to: arquivo(p.id), options: .atomic)
        guardados[p.id] = p
    }

    public static func lerPasseio(_ id: String, _ d: Data) -> Passeio {
        var p = Passeio(id: id, nome: "Passeio"), novo = true
        for l in String(decoding: d, as: UTF8.self).split(separator: "\n") {
            let c = l.split(separator: "\t", omittingEmptySubsequences: false)
            switch c[0] {
            case "N" where c.count > 1: p.nome = String(c[1])
            case "S": novo = true
            case "P" where c.count == 5:
                guard let a = Double(c[1]), let b = Double(c[2]), let q = Double(c[4]) else { continue } // linha cortada quando o aparelho desligou
                if novo { p.trechos.append([]); novo = false }
                p.trechos[p.trechos.count - 1].append(Marcado(onde: Ponto(a, b), altura: Double(c[3]), quando: Date(timeIntervalSince1970: q / 1000)))
            case "E" where c.count == 5:
                p.andando = (Double(c[1]) ?? 0) / 1000; p.maxima = Double(c[2]) ?? 0; p.metros = Double(c[4]) ?? 0
                if !c[3].isEmpty { p.moto = c[3] != "outro" }
            default: break
            }
        }
        return p
    }

    private var guardados: [String: Passeio] = [:]
    public func passeio(_ id: String) -> Passeio? {
        if let p = guardados[id] { return p }
        guard let d = try? Data(contentsOf: arquivo(id)) else { return nil }
        let p = Cofre.lerPasseio(id, d)
        guardados[id] = p
        return p
    }
    /// Do mais novo ao mais antigo; o que está sendo gravado não entra.
    public func passeios(menos: String? = nil) -> [Passeio] {
        let ids = ((try? FileManager.default.contentsOfDirectory(atPath: pasta.appendingPathComponent("passeios").path)) ?? []).filter { $0.hasSuffix(".txt") }.map { String($0.dropLast(4)) }
        return ids.filter { $0 != menos }.compactMap(passeio).filter { !$0.trechos.isEmpty }.sorted { $0.inicio > $1.inicio }
    }
    public func apagarPasseio(_ id: String) { guardados[id] = nil; try? FileManager.default.removeItem(at: arquivo(id)) }
    func esquecer(_ id: String) { guardados[id] = nil }
}
