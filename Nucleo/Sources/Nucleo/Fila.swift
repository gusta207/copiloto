import Foundation

/// O que falta enviar a um relógio. A instrução sempre passa na frente do mapa.
public final class Fila {
    public var maximo = 20, quer = false, querMapa = false
    public private(set) var autorizado = false
    /// 0 = relógio antigo, que não diz qual formato entende.
    public private(set) var formato = 0
    private var vez = false, instrucao: [UInt8]?, mapa: [[UInt8]] = [], proxima = 0
    private static var envio = 0

    public init() {}
    public var pronto: Bool { quer && autorizado }
    public var antigo: Bool { pronto && formato == 0 }

    public func instruir(_ p: Pacote) {
        guard pronto else { return }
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
        var l = Leitura(Array(v[17..<22]))
        return l.byte() != sessao || l.inteiro() != versao
    }

    /// O próximo a enviar. `enviou` deve devolver false quando a fila do Bluetooth encheu; aí nada se perde.
    public func esvaziar(_ enviou: (_ mapa: Bool, _ b: [UInt8]) -> Bool) {
        while true {
            if let i = instrucao { if !enviou(false, i) { return }; instrucao = nil }
            else if proxima < mapa.count { if !enviou(true, mapa[proxima]) { return }; proxima += 1 }
            else { mapa = []; proxima = 0; return }
        }
    }
}
