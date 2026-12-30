import Foundation

/// Encaixa a posição na rota e diz qual é a próxima manobra.
public final class Motor {
    public let rota: Rota
    public var progresso = 0.0
    public private(set) var chegou = false, fora = false, desvio = 0.0
    public private(set) var posicao: Ponto, gps: Ponto?
    private var foraSeguidas = 0

    public init(_ r: Rota) { rota = r; posicao = r.ponto(0) }

    /// Devolve true quando a pessoa saiu mesmo da rota (4 leituras seguidas longe dela).
    public func atualizar(_ p: Ponto, _ precisao: Double) -> Bool {
        gps = p
        let limite = max(40, precisao * 1.5)
        var perto = procurar(p, progresso - 60, progresso + 500)
        if perto.d > limite { // pode ter perdido o sinal por um trecho e voltado mais à frente
            let longe = procurar(p, fora ? 0 : progresso, .greatestFiniteMagnitude)
            if longe.d < 25 { perto = longe }
        }
        desvio = perto.d
        if desvio > limite { foraSeguidas += 1; fora = foraSeguidas >= 4; return fora }
        retomar()
        progresso = perto.pos
        if rota.total - progresso < 25 { chegou = true }
        return false
    }

    /// Para que lado a rota segue aqui.
    public var rumo: Int { Ponto.rumo(rota.ponto(max(0, progresso - 3)), rota.ponto(progresso + 12)) }

    private var contrario = 0, saindo = 0
    public var contramao: Bool { contrario >= 6 }

    /// Virou para outra rua ou voltou pela mesma: o sentido da moto conta antes de ela se afastar 40 m da rota.
    public func virou(_ rumoMoto: Int?, _ velocidade: Double, _ precisao: Double) -> Bool {
        guard let r = rumoMoto, velocidade >= 4 else { contrario = 0; saindo = 0; return false }
        let g = Avisos.giro(r, rumo)
        contrario = g > 130 ? contrario + 1 : 0
        saindo = g > 45 && desvio > 15 + precisao * 0.5 ? saindo + 1 : 0
        return contrario >= 6 || saindo >= 3
    }

    /// Está em cima da rota, à frente de onde parou? Usado durante a pausa, sem mexer no progresso.
    public func seguiuEmFrente(_ p: Ponto) -> Bool {
        let r = procurar(p, progresso + 80, progresso + 1500)
        return r.d < 20 && r.pos > progresso + 100
    }

    private func procurar(_ o: Ponto, _ de: Double, _ ate: Double) -> (d: Double, pos: Double) {
        var melhor = Double.greatestFiniteMagnitude, nota = melhor, pos = progresso
        let k = cos(rad(o.lat)) * 111195, q = 111195.0
        for i in 1..<max(1, rota.pontos.count) {
            if rota.acumulado[i] < de || rota.acumulado[i - 1] > ate { continue }
            let a = rota.pontos[i - 1], b = rota.pontos[i]
            let ax = (a.lon - o.lon) * k, ay = (a.lat - o.lat) * q, bx = (b.lon - o.lon) * k, by = (b.lat - o.lat) * q
            let vx = bx - ax, vy = by - ay, c = vx * vx + vy * vy
            let f = c == 0 ? 0 : max(0, min(1, -(ax * vx + ay * vy) / c)), d = hypot(ax + f * vx, ay + f * vy)
            let onde = rota.acumulado[i - 1] + f * (rota.acumulado[i] - rota.acumulado[i - 1])
            // Em retornos, ida e volta passam pelo mesmo lugar: prefere o trecho mais perto de onde já estava e, na dúvida, o que segue em frente.
            let salto = onde - progresso, n = d + (fora ? abs(salto) * 0.02 : salto > 0 ? salto * 0.06 : -salto * 0.4)
            if n < nota { nota = n; melhor = d; pos = onde }
        }
        return (melhor, pos)
    }

    /// Esquece leituras ruins, por exemplo depois de uma pausa.
    public func retomar() { foraSeguidas = 0; fora = false }

    /// Fora da rota e sem como recalcular: mostra onde a pessoa está e a distância até a rota.
    public func pacoteFora(kmh: Int, minuto: Int, rumo: Int) -> Pacote {
        var p = pacote(kmh: kmh, minuto: minuto)
        let eu = gps ?? posicao
        p.estado = .foraDaRota
        let alvo = rota.ponto(procurar(eu, progresso, .greatestFiniteMagnitude).pos)
        p.metros = Int(Ponto.metros(eu, alvo))
        p.angulo = resto(Ponto.rumo(eu, alvo) - rumo + 180, 360) - 180
        p.tipo2 = nil
        p.aviso = .nenhum
        p.rumo = rumo
        posicao = eu
        return p
    }

    public func pacote(kmh: Int, minuto: Int) -> Pacote {
        var p = Pacote()
        p.estado = chegou ? .chegou : .navegando
        p.velocidade = kmh
        let resta = max(0, rota.total - progresso)
        p.restante = Int(resta)
        let min = rota.total == 0 ? 0 : rota.segundos * resta / rota.total / 60
        p.chegada = (minuto + Int(min.rounded(.up))) % 1440
        posicao = rota.ponto(progresso)
        p.rumo = rumo
        for (k, a) in rota.avisos.enumerated() {
            let falta = a.posicao - progresso
            let alcance = a.tipo == .radar ? (kmh > 70 ? 800 : 500) : a.tipo == .policia ? 600 : kmh > 60 ? 300 : 150
            if falta < 0 || falta > Double(alcance) || p.aviso != .nenhum && a.tipo != .radar { continue }
            p.aviso = a.tipo; p.avisoMetros = Int(falta); p.avisoLimite = a.limite; p.avisoNumero = k
            if a.tipo == .radar { break } // radar tem prioridade
        }
        if let i = rota.manobras.firstIndex(where: { $0.posicao > progresso + 3 || $0.tipo == .chegada }) {
            let m = rota.manobras[i]
            p.tipo = m.tipo; p.angulo = m.angulo; p.saida = m.saida; p.rua = m.rua
            p.metros = Int(max(0, m.posicao - progresso))
            p.manobra = i
            if i + 1 < rota.manobras.count, rota.manobras[i + 1].posicao - m.posicao < 400 {
                let d = rota.manobras[i + 1]
                p.tipo2 = d.tipo; p.angulo2 = d.angulo; p.saida2 = d.saida
                p.metros2 = Int(d.posicao - m.posicao)
            }
        }
        return p
    }
}

/// Percebe quando a moto está parada no mesmo lugar e quando voltou a andar. Tempos em segundos.
public final class Parada {
    private var onde = Ponto(0, 0), desde: Double?, ultimoDesvio = -3600.0
    public init() {}
    /// Saiu da rota há pouco: só assim vale a pausa automática, para não pausar em sinal ou engarrafamento.
    public func desviou(_ agora: Double) { ultimoDesvio = agora }
    public func parou(_ p: Ponto, _ agora: Double) -> Bool {
        if desde == nil || Ponto.metros(onde, p) > 40 { onde = p; desde = agora }
        return agora - desde! > 180 && agora - ultimoDesvio < 540
    }
    public func voltouAAndar(_ p: Ponto, _ kmh: Int) -> Bool { kmh > 10 && Ponto.metros(onde, p) > 60 }
    public func recomecar() { desde = nil }
}
