import Foundation

/// Decide o que falar e quando. O momento depende da velocidade, para a instrução nunca chegar atrasada.
public final class Locutor {
    /// Segundos entre a posição real e a pessoa ouvir a primeira palavra (GPS + fone).
    private static let atraso = 1.5
    private var manobra = -1, etapa = 0, avisoAnterior = -1, estado: Pacote.Estado?
    private var ultimaBronca = 0.0, ultimaFora = -100.0, ultimoRecalculo = -100.0, saiu = 0.0

    public struct Fala: Equatable { public let texto: String; public let urgente: Bool }
    public init() {}

    /// Chame a cada posição nova, com a hora em segundos. Devolve nil quando não há nada a dizer.
    public func ouvir(_ p: Pacote, _ agora: Double) -> Fala? {
        let antes = estado
        estado = p.estado
        if p.estado == .livre { return avisos(p, agora, false) }
        if p.estado != .navegando {
            if p.estado == .foraDaRota {
                // Espera uns segundos, porque o caminho novo costuma chegar antes; parado, fica quieto.
                if antes != p.estado { saiu = agora; manobra = -1 }
                if agora - saiu < 6 || agora - ultimaFora < 60 || p.velocidade < 5 { return nil }
                ultimaFora = agora
                return Fala(texto: "Você saiu da rota. Ela está a \(Locutor.metros(Double(p.metros))), \(lado(p.angulo))", urgente: true)
            }
            if antes == p.estado { return nil }
            manobra = -1
            switch p.estado {
            case .recalculando:
                if agora - ultimoRecalculo < 60 { return nil }
                ultimoRecalculo = agora
                return Fala(texto: "Recalculando", urgente: true)
            case .chegou: return Fala(texto: "Você chegou", urgente: true)
            case .pausado: return Fala(texto: "Rota pausada", urgente: true)
            case .semGps: return Fala(texto: "Sem sinal de GPS", urgente: false)
            default: return nil
            }
        }
        let v = max(Double(p.velocidade) / 3.6, 4), m = Double(p.metros)
        let agir = max(30, v * 4), perto = max(130, v * 13), longe = min(1500, max(450, v * 38))
        let nova = p.manobra != manobra
        if nova { manobra = p.manobra; etapa = 0 }
        let faca = Locutor.acao(p.tipo, p.angulo, p.saida)
        if etapa < 3 && m <= agir {
            etapa = 3
            return Fala(texto: faca.prefix(1).uppercased() + faca.dropFirst() + (p.tipo == .chegada ? "" : " agora") + depois(p), urgente: true)
        }
        if etapa < 2 && m <= perto && m > agir * 1.7 {
            etapa = 2
            return Fala(texto: emMetros(p, v) + faca + na(p) + depois(p), urgente: true)
        }
        if etapa < 1 && m <= longe && m > perto * 1.4 {
            etapa = 1
            return Fala(texto: emMetros(p, v) + faca + na(p), urgente: false)
        }
        if nova && m > longe { return Fala(texto: "Siga em frente por " + Locutor.metros(m), urgente: false) }
        return avisos(p, agora, etapa < 3 && m < agir + v * 5)
    }

    private func avisos(_ p: Pacote, _ agora: Double, _ manobraLogo: Bool) -> Fala? {
        if p.aviso != .nenhum && p.avisoNumero != avisoAnterior && !manobraLogo {
            avisoAnterior = p.avisoNumero
            if p.acimaDoLimite { ultimaBronca = agora }
            let onde = p.aviso == .radar ? " em " + Locutor.metros(Double(p.avisoMetros) - max(Double(p.velocidade) / 3.6, 4) * Locutor.atraso) : " à frente"
            return Fala(texto: p.aviso.nome + onde + (p.aviso == .radar && p.avisoLimite > 0 ? ", limite \(p.avisoLimite)" : "") + (p.acimaDoLimite ? ". Reduza" : ""), urgente: false)
        }
        if p.acimaDoLimite && agora - ultimaBronca > 8 && !manobraLogo {
            ultimaBronca = agora
            return Fala(texto: "Reduza a velocidade", urgente: false)
        }
        return nil
    }

    private func emMetros(_ p: Pacote, _ v: Double) -> String { "Em " + Locutor.metros(Double(p.metros) - v * Locutor.atraso) + ", " }
    private func na(_ p: Pacote) -> String { p.tipo == .chegada || p.rua.isEmpty ? "" : ", para " + p.rua }
    private func depois(_ p: Pacote) -> String {
        guard let t = p.tipo2, t != .chegada, p.metros2 <= 130 else { return "" }
        return ". Logo depois, " + Locutor.acao(t, p.angulo2, p.saida2)
    }

    public static func acao(_ tipo: Pacote.Manobra, _ angulo: Int, _ saida: Int) -> String {
        if tipo == .chegada { return "você chega ao destino" }
        if tipo == .rotatoria {
            let n = ["", "primeira", "segunda", "terceira", "quarta", "quinta", "sexta"]
            return saida > 0 && saida < n.count ? "na rotatória, pegue a \(n[saida]) saída" : "entre na rotatória"
        }
        let a = abs(angulo), l = angulo > 0 ? "à direita" : "à esquerda"
        return a > 160 ? "faça o retorno" : a > 110 ? "faça uma curva fechada " + l : a < 60 ? "mantenha-se " + l : "vire " + l
    }

    private func lado(_ angulo: Int) -> String {
        let a = abs(angulo)
        return a < 35 ? "à frente" : a > 145 ? "atrás de você" : angulo > 0 ? "à direita" : "à esquerda"
    }

    static func metros(_ m: Double) -> String {
        if m >= 950 {
            let k = Double(arredonda(m / 100)) / 10
            let s = k == k.rounded() ? "\(Int(k))" : "\(k)".replacingOccurrences(of: ".", with: ",")
            return s + (k < 2 ? " quilômetro" : " quilômetros")
        }
        return "\(max(20, m > 150 ? arredonda(m / 50) * 50 : arredonda(m / 10) * 10)) metros"
    }
}

extension Pacote.Aviso {
    public var nome: String { ["", "Radar", "Lombada", "Posto policial", "Buraco", "Atenção"][rawValue] }
}
