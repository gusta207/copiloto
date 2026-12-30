import Foundation

/// O que o celular manda ao relógio, uma vez por segundo. Os mesmos bytes do app do Android.
public struct Pacote: Equatable {
    public static let servico = "7C1E0001-5A3B-4F0E-9D52-3F6B8A9C1D20"
    public static let dados = "7C1E0002-5A3B-4F0E-9D52-3F6B8A9C1D20"
    public static let mapa = "7C1E0003-5A3B-4F0E-9D52-3F6B8A9C1D20"
    public static let comando = "7C1E0004-5A3B-4F0E-9D52-3F6B8A9C1D20"

    /// Comandos do relógio.
    public enum Comando: Int { case ola = 1, pausar, continuar, marcar, desfazer, encerrar, ir, salvar, interditada, musica, registro, voltar, passeio }
    public enum Estado: Int { case preparando = 0, navegando, recalculando, chegou, semGps, foraDaRota, encerrado, pausado, ocioso, livre }
    public enum Manobra: Int, Codable { case curva = 0, rotatoria, chegada, trilha, marco }
    public enum Aviso: Int, Codable, CaseIterable { case nenhum = 0, radar, lombada, policia, buraco, ponto }
    public static let formato = 6, formatoAntigo = 5, recusado: UInt8 = 0x7F

    public var estado = Estado.preparando, tipo = Manobra.curva
    public var angulo = 0, saida = 0, velocidade = 0, metros = 0, restante = 0, chegada = 0
    /// Manobra logo depois da próxima; nil quando não há.
    public var tipo2: Manobra?, angulo2 = 0, saida2 = 0
    /// Posição em metros a partir da origem da viagem, e rumo em graus (0 = norte).
    public var x = 0, y = 0, rumo = 0, sessao = 0
    public var aviso = Aviso.nenhum, avisoMetros = 0, avisoLimite = 0
    public var bateria = 0, musica = 0, andamento = -1
    public var faixa = "", rua = "", recado = ""
    /// Só para a voz, não são transmitidos.
    public var manobra = 0, avisoNumero = 0, metros2 = 0

    public init() {}

    public var acimaDoLimite: Bool { aviso == .radar && avisoLimite > 0 && velocidade > avisoLimite }

    public func paraBytes(_ maximo: Int, formato: Int = Pacote.formato) -> [UInt8] {
        let cabecalho = formato == Pacote.formatoAntigo ? 35 : 36
        let nome = Array((recado.isEmpty && faixa.isEmpty ? rua : rua + "\n" + recado + "\n" + faixa).utf8)
        var n = max(0, min(nome.count, maximo - cabecalho))
        while n > 0 && n < nome.count && nome[n] & 0xC0 == 0x80 { n -= 1 } // não corta uma letra acentuada ao meio
        var e = Escrita()
        e.byte(formato); e.byte(estado.rawValue); e.byte(tipo.rawValue); e.byte(angulo / 5); e.byte(saida)
        e.byte(min(255, velocidade)); e.inteiro(metros); e.inteiro(restante); e.curto(chegada)
        e.byte(tipo2?.rawValue ?? -1); e.byte(angulo2 / 5); e.byte(saida2); e.byte(rumo / 2); e.inteiro(x); e.inteiro(y); e.byte(sessao)
        e.byte(aviso.rawValue); e.curto(avisoMetros); e.byte(avisoLimite); e.byte(bateria); e.byte(musica)
        if formato != Pacote.formatoAntigo { e.byte(andamento) }
        return e.b + nome[0..<n]
    }
}
