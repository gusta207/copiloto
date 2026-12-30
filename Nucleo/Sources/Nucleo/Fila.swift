import Foundation

/// O que falta enviar a um relógio. A instrução sempre passa na frente do mapa.
public final class Fila {
    public var maximo = 20, quer = false, querMapa = false
    public private(set) var autorizado = false
    /// 0 = relógio antigo, que não diz qual formato entende.
    public private(set) var formato = 0
    private var vez = false, instrucao: [UInt8]?, mapa: [[UInt8]] = [], proxima = 0
    private static var envio = 0

    // Mapas de área: só para relógio que diz que sabe guardar.
    public struct Area { public let id: Int, b: [UInt8]; public init(id: Int, b: [UInt8]) { self.id = id; self.b = b } }
    /// O que deve estar no relógio e o que deve sair dele.
    public var areas: [Area] = [], tirar: [Int] = []
    /// Durante a viagem, o caminho fica livre para as instruções.
    public var podeArea = true
    public private(set) var guardaAreas = false, tem: Set<Int> = []
    private var indo: (id: Int, pos: Int)?, espera = 0, respostas: [[UInt8]] = []
    public func responder(_ b: [UInt8]) { respostas.append(b) }
    /// O que está indo agora e quanto já foi, de 0 a 1.
    public var andamento: (id: Int, parte: Double)? { indo.flatMap { i in areas.first { $0.id == i.id }.map { (i.id, Double(i.pos) / Double(max(1, $0.b.count))) } } }

    private func pedaco() -> [UInt8]? {
        guard pronto, querMapa, guardaAreas, podeArea, maximo > 60 else { return nil }
        if let t = tirar.first(where: tem.contains) { tem.remove(t); return Fila.cabeca(t, 0, 0) }
        if indo == nil || !areas.contains(where: { $0.id == indo!.id }) { indo = areas.first { !tem.contains($0.id) }.map { ($0.id, 0) }; espera = 0 }
        guard let i = indo, let a = areas.first(where: { $0.id == i.id }), i.pos < a.b.count else { return nil }
        return Fila.cabeca(a.id, i.pos, a.b.count) + a.b[i.pos..<min(a.b.count, i.pos + min(maximo, 500) - 13)]
    }
    private static func cabeca(_ id: Int, _ pos: Int, _ total: Int) -> [UInt8] { var e = Escrita(); e.byte(0x80); e.inteiro(id); e.inteiro(pos); e.inteiro(total); return e.b }

    public init() {}
    public var pronto: Bool { quer && autorizado }
    public var antigo: Bool { pronto && formato == 0 }

    public func instruir(_ p: Pacote) {
        guard pronto else { return }
        // Mandou tudo e o relógio não confirmou: começa de novo.
        if let i = indo, let a = areas.first(where: { $0.id == i.id }), i.pos >= a.b.count { espera += 1; if espera > 20 { indo = (i.id, 0); espera = 0 } }
        // Relógio antigo pode ser de dois tipos e ignora o que não entende: recebe os dois formatos, um por vez.
        vez.toggle()
        instrucao = p.paraBytes(min(maximo, 180), formato: formato > 0 ? formato : vez ? Pacote.formatoAntigo : Pacote.formato)
    }

    public func mapear(_ b: [UInt8]?) {
        mapa = []; proxima = 0
        guard querMapa, autorizado, let b else { return }
        Fila.envio = (Fila.envio + 1) & 0x7F
        mapa = Viagem.pedacos(b, Fila.envio, min(maximo, 500))
    }

    /// Apresentação do relógio: senha (16), sessão, versão do mapa que já tem e, nos novos, o formato que entende.
    /// Devolve true quando falta mandar o mapa.
    public func ola(_ v: [UInt8], aceitar: ([UInt8]) -> Bool, sessao: Int, versao: Int) -> Bool {
        guard v.count >= 22 else { return false }
        autorizado = aceitar(Array(v[1..<17]))
        formato = v.count >= 23 ? min(Int(Int8(bitPattern: v[22])), Pacote.formato) : 0
        if !autorizado { if formato > 0 { instrucao = [Pacote.recusado] }; return false } // o relógio explica na tela
        guardaAreas = v.count >= 33 && v[23] == 1
        if guardaAreas {
            var m = Leitura(Array(v[24...]))
            tem = Set((0..<m.ubyte()).map { _ in m.inteiro() })
            let id = m.inteiro(), ja = m.inteiro() // o que ficou pela metade continua de onde parou
            indo = !tem.contains(id) ? areas.first { $0.id == id && ja <= $0.b.count }.map { ($0.id, ja) } : nil
            espera = 0
        }
        var l = Leitura(Array(v[17..<22]))
        return l.byte() != sessao || l.inteiro() != versao
    }

    /// O próximo a enviar. `enviou` deve devolver false quando a fila do Bluetooth encheu; aí nada se perde.
    public func esvaziar(_ enviou: (_ mapa: Bool, _ b: [UInt8]) -> Bool) {
        while true {
            if let i = instrucao { if !enviou(false, i) { return }; instrucao = nil }
            else if let r = respostas.first { if !enviou(true, r) { return }; respostas.removeFirst() }
            else if proxima < mapa.count { if !enviou(true, mapa[proxima]) { return }; proxima += 1 }
            else {
                mapa = []; proxima = 0
                guard let p = pedaco() else { return }
                let apaga = p.count == 13
                if !enviou(true, p) { if apaga { var l = Leitura(Array(p[1..<5])); tem.insert(l.inteiro()) }; return }
                if !apaga { indo!.pos += p.count - 13 }
            }
        }
    }
}
