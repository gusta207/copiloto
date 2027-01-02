import Foundation

public enum ModoGps { case desligado, normal, economico }

/// O que o cérebro precisa do aparelho. No teste, um aparelho de mentira faz o mesmo papel.
@MainActor
public protocol Aparelho: AnyObject {
    /// Segundos que só andam para a frente.
    var agora: Double { get }
    var data: Date { get }
    var podeGps: Bool { get }
    var gravaPasseios: Bool { get }
    func gps(_ m: ModoGps)
    func localizar() async -> Leitor?
    func bloco(_ c: Cartografo.Chave) async throws -> [UInt8]
    /// Este pedaço do mapa já está guardado?
    func temBloco(_ c: Cartografo.Chave) -> Bool
    func falar(_ t: String, urgente: Bool)
    func enviar(_ p: Pacote)
    func mapa(_ v: Viagem?, _ b: [UInt8]?)
    func mudou()
    func anotar(_ t: String)
}

/// Conduz a viagem: as mesmas regras do app do Android.
@MainActor
public final class Cerebro {
    public private(set) var viagem: Viagem?, motor: Motor?, ultimo: Pacote?
    public private(set) var pausada = false, pausaAutomatica = false, semInternet = false, recalculando = false
    public private(set) var mapaSituacao = "", recado = "", posicao: Ponto?, rumo = 0, kmh = 0, precisao = 0.0
    public private(set) var gravador: Gravador?
    /// O que acabou de ser salvo, para a tela abrir o resumo.
    public var passeioPronto: String?
    public let cofre: Cofre, rede: Rede, fixos: [Marca], postos: Data

    private unowned let a: Aparelho
    private var locutor = Locutor(), parada = Parada(), interditadas: [Interdicao] = [], depois: Ponto?
    private var fimRecado = -1.0, ultimaPosicao = 0.0, ultimoRecalculo = -100.0, recalculos = 0, recalculouEm: Ponto?, ultimoSalvo = 0.0, fim: Double?
    private var simulados = 0.0, seguindo = 0, sessao: Int
    private var centroLivre: Ponto?, baixandoLivre = false, mapaIncompleto = false, tentativaMapa = 0.0, blocosLivres = -1
    private var escrito = (trecho: 0, ponto: 0), ultimaEscrita = 0.0
    /// Velocidade da simulação, em km/h.
    public var kmhSimulado = 40

    public init(_ aparelho: Aparelho, cofre: Cofre, rede: Rede, avisos: Data, postos: Data) {
        a = aparelho; self.cofre = cofre; self.rede = rede; self.postos = postos
        fixos = Avisos.ler(avisos)
        sessao = Int(aparelho.data.timeIntervalSince1970) % 100
    }

    public var avisos: [Marca] { fixos + cofre.marcas }
    public var livre: Bool { viagem?.livre ?? false }
    public var recadoAtual: String { a.agora < fimRecado ? recado : "" }
    /// Está passando no posto antes do destino.
    public var temDepois: Bool { depois != nil }
    /// Onde a moto está, ou nil se não der para confiar.
    public var aqui: (onde: Ponto, rumo: Int)? {
        guard let v = viagem, !v.simulada, a.agora - ultimaPosicao < 5 else { return nil }
        return (v.livre ? posicao : motor?.gps ?? posicao).map { ($0, rumo) }
    }

    // ---- Viagem ----

    private func novaSessao() -> Int { sessao = sessao % 100 + 1; return sessao }

    public func iniciar(_ r: Rota, destino: Ponto?, simular: Bool) {
        guard r.pontos.count > 1 else { return }
        if simular { terminarPasseio() }
        let v = Viagem()
        v.sessao = novaSessao(); v.simulada = simular; v.origem = r.pontos[0]
        if let d = destino { v.destino = d }
        interditadas = []; depois = nil; locutor = Locutor(); fim = nil; simulados = 0
        pausada = false; pausaAutomatica = false; recalculando = false; semInternet = false
        trocarRota(v, r, demonstracao: destino == nil)
        ligarGps()
        passo()
    }

    /// Só rodar: sem destino, com mapa e avisos na direção em que a moto anda.
    public func rodar() {
        guard viagem == nil else { return }
        guard a.podeGps else { responder("Permita a localização no app"); return }
        let v = Viagem()
        v.livre = true; v.sessao = novaSessao()
        viagem = v; motor = nil; locutor = Locutor(); centroLivre = nil; blocosLivres = -1; mapaIncompleto = false
        pausada = false; pausaAutomatica = false
        mapaSituacao = "Só rodar"
        ligarGps()
        passo()
    }

    public func encerrar(_ estado: Pacote.Estado = .encerrado) {
        terminarPasseio()
        a.gps(.desligado)
        viagem = nil; motor = nil; depois = nil; fim = nil
        pausada = false; pausaAutomatica = false
        a.mapa(nil, nil)
        cofre.guardar(nil as Viagem?)
        var p = Pacote()
        p.estado = estado
        ultimo = p
        a.enviar(p)
        a.mudou()
    }

    public func pausar(_ pausa: Bool) {
        guard let v = viagem, pausa != pausada else { return }
        defer { passo() }
        if pausa { gravador?.quebrar(); escreverPasseio() }
        if v.livre { pausada = pausa; if pausa { a.gps(.economico) } else { ligarGps() }; return }
        guard let m = motor else { return }
        if !pausa, let d = depois, m.chegou { // saiu do posto: segue para o destino
            if a.agora - ultimoRecalculo < 10 { return } // sem internet, continua pausada e tenta de novo; o destino não se perde
            ultimoRecalculo = a.agora
            tracar(d, nome: "o destino")
            return
        }
        if m.chegou { return }
        pausaAutomatica = false; pausada = pausa; seguindo = 0
        if pausa { if !v.simulada { a.gps(.economico) }; salvarProgresso() } // espaçado, só para perceber se seguiu viagem e esqueceu a pausa
        else { m.retomar(); semInternet = false; ligarGps() }
    }

    private func ligarGps() {
        parada.recomecar()
        ultimaPosicao = a.agora
        a.gps(viagem?.simulada ?? true ? .desligado : .normal)
    }

    /// Publica a rota na hora, para o relógio já ter o caminho, e de novo quando as ruas chegam.
    private func trocarRota(_ base: Viagem, _ r: Rota, demonstracao: Bool = false, saltos: Int = 1) {
        let v = base.seguinte(r, saltos: saltos)
        v.ruas = demonstracao ? Cartografo.demonstracao() : []
        if !demonstracao { Avisos.colocar(avisos, r) }
        motor = Motor(r)
        parada.recomecar()
        viagem = v
        publicar(v, v.paraBytes())
        mapaSituacao = demonstracao ? "Demonstração" : "Baixando o mapa da rota..."
        if !demonstracao { baixarRuas(v, r) }
    }

    private func publicar(_ v: Viagem, _ b: [UInt8]) { a.mapa(v, b); cofre.guardar(v); salvarProgresso(); a.mudou() }

    private func salvarProgresso() {
        ultimoSalvo = a.agora
        if let m = motor { cofre.guardar(Cofre.Progresso(metros: m.progresso, quando: a.data, depois: depois)) }
    }

    private func baixarRuas(_ base: Viagem, _ r: Rota) {
        Task { [weak self] in
            let c = Cartografo(base)
            var v = base, parte = 12, falhas = 0
            while !c.faltam.isEmpty && falhas < 30 {
                guard let eu = self, eu.viagem?.rota === r else { return }
                let antes = c.prontos
                await eu.baixar(c, parte) { eu.mapaSituacao = "Baixando o mapa da rota: \($0) de \($1)"; eu.a.mudou() }
                guard eu.viagem?.rota === r else { return }
                if c.prontos == antes {
                    falhas += 1
                    eu.mapaSituacao = "Rota salva. Sem internet para o resto do mapa; tentando de novo..."
                    eu.a.mudou()
                    await eu.rede.esperar(20)
                    continue
                }
                if parte != 12 && !c.faltam.isEmpty { continue }
                parte = 1000 // primeiro as ruas do começo; depois, tudo de uma vez
                v = v.seguinte(r)
                let nova = v
                let b = await Task.detached(priority: .utility) { () -> [UInt8] in nova.ruas = c.faixa(); return nova.paraBytes() }.value
                guard eu.viagem?.rota === r else { return }
                eu.viagem = nova
                eu.publicar(nova, b)
            }
            if c.faltam.isEmpty { await self?.baixarLados(r) }
        }
    }

    /// Com a rota pronta, guarda as ruas dos lados dela: é com elas que o caminho é refeito sem internet.
    private func baixarLados(_ r: Rota) async {
        var falta = Cartografo.lados(r).filter { !a.temBloco($0) }, falhas = 0
        let total = falta.count
        while !falta.isEmpty && falhas < 30 {
            guard viagem?.rota === r else { return }
            mapaSituacao = "Mapa da rota pronto. Baixando as ruas dos lados: \(total - falta.count) de \(total)"
            a.mudou()
            let tarefas = falta.prefix(6).map { k in Task { _ = try? await a.bloco(k) } }
            for t in tarefas { await t.value }
            let antes = falta.count
            falta = falta.filter { !a.temBloco($0) }
            if falta.count == antes {
                falhas += 1
                mapaSituacao = "Mapa da rota pronto. Faltam ruas dos lados; tentando de novo..."
                a.mudou()
                await rede.esperar(20)
            }
        }
        if viagem?.rota === r { mapaSituacao = falta.isEmpty ? "Pronto para rodar sem internet" : "Mapa da rota pronto, sem todas as ruas dos lados"; a.mudou() }
    }

    /// Até tantos blocos, seis de cada vez; para no primeiro lote em que nada veio.
    private func baixar(_ c: Cartografo, _ quantos: Int, _ andou: ((Int, Int) -> Void)? = nil) async {
        var lista = Array(c.faltam.prefix(quantos))[...]
        while !lista.isEmpty {
            let lote = lista.prefix(6)
            lista = lista.dropFirst(6)
            let tarefas = lote.map { k in (k, Task { try? await a.bloco(k) }) }
            var veio = false
            for (k, t) in tarefas { if let d = await t.value { await Task.detached(priority: .utility) { c.guardar(k, d) }.value; veio = true } }
            andou?(c.prontos, c.querer.count)
            if !veio { return }
        }
    }

    /// Troca o mapa do relógio quando a moto se afasta do centro do anterior.
    private func cuidarDoMapaLivre(_ p: Ponto) {
        guard let antes = viagem, !baixandoLivre else { return }
        let andou = centroLivre.map { Ponto.metros($0, p) >= 450 } ?? true
        if !andou && !(mapaIncompleto && a.agora - tentativaMapa > 60) { return }
        baixandoLivre = true
        tentativaMapa = a.agora
        let v = antes.seguinte(Rota([p, Ponto(p.lat + 0.00001, p.lon)]))
        if antes.rota == nil { v.origem = p }
        Task { [weak self] in
            guard let eu = self else { return }
            let c = Cartografo(v)
            await eu.baixar(c, 100)
            let b = await Task.detached(priority: .utility) { () -> [UInt8] in v.ruas = c.faixa(); return v.paraBytes() }.value
            eu.baixandoLivre = false
            eu.mapaIncompleto = !c.faltam.isEmpty // sem internet, tenta de novo de minuto em minuto
            guard eu.viagem === antes, andou || c.prontos != eu.blocosLivres else { return }
            eu.blocosLivres = c.prontos
            eu.viagem = v
            eu.centroLivre = p
            eu.a.mapa(v, b)
        }
    }

    /// Se o app foi fechado no meio do caminho, a viagem volta pausada; um passeio aberto é guardado.
    public func restaurar() {
        if let id = try? String(contentsOf: cofre.pasta.appendingPathComponent("gravando"), encoding: .utf8), let p = cofre.passeio(id) {
            gravador = Gravador(continuando: p)
            escrito = (p.trechos.count, 0)
        }
        if let (v, p) = cofre.viagem(a.data), let r = v.rota {
            viagem = v; motor = Motor(r); sessao = v.sessao
            motor?.progresso = p.metros; simulados = p.metros
            depois = p.depois; pausada = true
            mapaSituacao = "Viagem anterior recuperada"
            a.mapa(v, v.paraBytes())
        } else { terminarPasseio(); passeioPronto = nil }
    }

    // ---- Passeio ----

    /// Toda saída de verdade é gravada. Começa sozinha na primeira leitura boa do GPS.
    private func rodou(_ l: Leitor) {
        guard let v = viagem, !v.simulada, !pausada || pausaAutomatica else { return }
        if gravador == nil {
            guard a.gravaPasseios, l.precisao > 0, l.precisao <= 30 else { return }
            let g = Gravador(a.data)
            gravador = g; escrito = (0, 0); ultimaEscrita = a.agora
            try? Data(g.p.id.utf8).write(to: cofre.pasta.appendingPathComponent("gravando"))
        }
        gravador?.ponto(l)
        if a.agora - ultimaEscrita > 15 { escreverPasseio() }
    }

    private func escreverPasseio() {
        guard let g = gravador else { return }
        ultimaEscrita = a.agora
        cofre.acrescentar(g.p, desde: escrito)
        if let t = g.p.trechos.last { escrito = (g.p.trechos.count - 1, t.count) }
    }

    private func terminarPasseio() {
        guard let g = gravador else { return }
        gravador = nil
        try? FileManager.default.removeItem(at: cofre.pasta.appendingPathComponent("gravando"))
        if let p = g.terminar() { cofre.gravar(p); passeioPronto = p.id } else { cofre.apagarPasseio(g.p.id) }
    }

    // ---- Uma vez por segundo ----

    public func passo() {
        guard var p = montar() else { return }
        if !recadoAtual.isEmpty { p.recado = recado }
        ultimo = p
        a.enviar(p)
        if viagem != nil { falar(p) }
        a.mudou()
    }

    private func minuto() -> Int { let c = Calendar.current.dateComponents([.hour, .minute], from: a.data); return (c.hour ?? 0) * 60 + (c.minute ?? 0) }

    private func montar() -> Pacote? {
        guard let v = viagem else { var p = Pacote(); p.estado = .ocioso; return p }
        if v.livre { return montarLivre(v) }
        guard let m = motor else { return nil }
        if v.simulada && !pausada && !m.chegou {
            kmh = kmhSimulado
            simulados += Double(kmh) / 3.6
            let p = m.rota.ponto(simulados)
            rumo = Ponto.rumo(p, m.rota.ponto(simulados + 10))
            _ = m.atualizar(p, 5)
            ultimaPosicao = a.agora
        }
        var p = m.fora && !pausada ? m.pacoteFora(kmh: kmh, minuto: minuto(), rumo: rumo) : m.pacote(kmh: pausada ? 0 : kmh, minuto: minuto())
        if pausada {
            p.estado = .pausado
            p.rua = depois != nil && m.chegou ? "Posto. À direita: seguir" : pausaAutomatica ? "Pausa automática" : ""
        } else if !m.chegou {
            if a.agora - ultimaPosicao > 8 { p.estado = .semGps } else if recalculando && !semInternet && a.agora - ultimoRecalculo > 1.5 { p.estado = .recalculando }
        }
        p.sessao = v.sessao
        p.x = arredonda(v.x(m.posicao)); p.y = arredonda(v.y(m.posicao))
        posicao = m.posicao
        if a.agora - ultimoSalvo > 10 && !pausada { salvarProgresso() }
        if m.chegou && depois != nil {
            if !pausada { pausada = true; pausaAutomatica = true; _ = parada.parou(m.posicao, a.agora); salvarProgresso() }
        } else if m.chegou {
            if fim == nil { fim = a.agora }
            if a.agora - fim! > 15 { encerrar(.chegou); return nil }
        }
        return p
    }

    private func montarLivre(_ v: Viagem) -> Pacote {
        var p = Pacote()
        p.sessao = v.sessao; p.metros = 1000000
        if let g = gravador { p.restante = Int(g.p.metros) } // o relógio mostra quanto já rodou
        if let o = posicao, v.rota != nil { p.x = arredonda(v.x(o)); p.y = arredonda(v.y(o)); p.rumo = rumo }
        if pausada { p.estado = .pausado; return p }
        guard let o = posicao, a.agora - ultimaPosicao <= 10, v.rota != nil else { p.estado = .semGps; return p }
        p.estado = .livre
        p.velocidade = kmh
        if kmh >= 5, let x = Avisos.adiante(avisos, o, rumo, kmh) { p.aviso = x.aviso; p.avisoMetros = x.metros; p.avisoLimite = x.limite; p.avisoNumero = x.numero }
        return p
    }

    /// Cada leitura do GPS.
    public func leu(_ l: Leitor) {
        if viagem != nil { a.anotar("G \(Rede.n(l.onde.lat, 5)),\(Rede.n(l.onde.lon, 5)) p\(Int(l.precisao)) v\(l.kmh) r\(l.rumo.map { "\(Int($0))" } ?? "-")" + (motor.map { " em \(Int($0.progresso)) desvio \(Int($0.desvio))\($0.fora ? " FORA" : "")" } ?? "") + (pausada ? " pausado" : "")) }
        precisao = l.precisao
        rodou(l)
        guard let v = viagem, l.precisao > 0, l.precisao <= 50 else { return }
        let anda = l.kmh
        func anotar() { ultimaPosicao = a.agora; kmh = anda; if let r = l.rumo, anda > 4 { rumo = resto(arredonda(r), 360) } }
        if v.livre {
            if pausada { return }
            anotar()
            if tremeu(l, posicao) { return }
            posicao = l.onde
            cuidarDoMapaLivre(l.onde)
            falar(montarLivre(v))
            return
        }
        guard let m = motor, !v.simulada else { return }
        if pausada && pausaAutomatica && parada.voltouAAndar(l.onde, anda) { pausar(false) }
        if pausada && !pausaAutomatica && !m.chegou && l.velocidade ?? 0 > 3 {
            // Pausou à mão e seguiu pela própria rota: três leituras à frente do ponto da pausa bastam.
            seguindo = m.seguiuEmFrente(l.onde) ? seguindo + 1 : 0
            if seguindo >= 3 { pausar(false) }
        }
        if viagem !== v || pausada || m.chegou { return }
        anotar()
        let tremor = !m.fora && tremeu(l, m.gps), longe = tremor ? false : m.atualizar(l.onde, l.precisao)
        let virou = m.virou(l.rumo.map(arredonda), l.velocidade ?? 0, l.precisao), saiu = longe || virou
        if saiu { parada.desviou(a.agora) }
        if parada.parou(l.onde, a.agora) { // no posto, por exemplo
            pausada = true; pausaAutomatica = true // o GPS continua ligado para perceber a volta
            salvarProgresso()
            return
        }
        if !saiu {
            semInternet = false
            if m.progresso > 150 { recalculos = 0 }
            // Fala na hora em que a posição chega, sem esperar o próximo segundo.
            if ultimo?.estado == .navegando, let p = montar() { falar(p) }
            return
        }
        // Parado no mesmo lugar, o caminho já mostrado continua valendo. Se a pessoa segue para outro lado de propósito, refaz com mais calma.
        if recalculando || a.agora - ultimoRecalculo < (recalculos < 3 ? 10 : 20) || anda < 4 && !semInternet && recalculouEm.map({ Ponto.metros($0, l.onde) < 30 }) ?? false { return }
        recalculando = true
        ultimoRecalculo = a.agora
        let r = kmh > 8 ? rumo : nil, evitar = interditadas
        Task { [weak self] in
            guard let eu = self else { return }
            let achou = await eu.rede.achar(l.onde, v.destino, rumo: r, evitar: evitar, antiga: m.rota, antes: anda > 8 ? Double(anda) : 0), nova = achou?.rota
            eu.recalculando = false
            eu.a.anotar(achou.map { "recalculou \(Int($0.rota.total)) m\($0.aqui ? ", sem internet" : "")" } ?? "recalcular falhou")
            guard let atual = eu.viagem, atual.sessao == v.sessao, eu.motor === m, m.fora || virou else { return } // encerrou ou voltou sozinho à rota
            eu.semInternet = nova == nil
            if let n = nova { eu.recalculos += 1; eu.recalculouEm = l.onde; eu.trocarRota(atual, n) } else if m.contramao { eu.responder("Sentido contrário. Faça o retorno") }
        }
    }

    /// Parada, a posição do GPS treme alguns metros: a moto fica onde estava, sem girar o mapa.
    private func tremeu(_ l: Leitor, _ antes: Ponto?) -> Bool { l.parado && antes.map { Ponto.metros($0, l.onde) < max(15, l.precisao * 1.5) } ?? false }

    // ---- Relógio ----

    public func comando(_ b: [UInt8]) {
        guard let c = b.first.flatMap({ Pacote.Comando(rawValue: Int($0)) }) else { return }
        a.anotar("comando do relógio \(b.prefix(2).map { "\($0)" }.joined(separator: " "))")
        func lugar(_ de: Int) -> Ponto { var l = Leitura(Array(b[de..<(de + 8)])); return Ponto(Double(l.inteiro()) / 1e6, Double(l.inteiro()) / 1e6) }
        switch c {
        case .pausar: pausar(true)
        case .continuar: pausar(false)
        case .encerrar: if viagem != nil { encerrar() }
        case .desfazer: cofre.apagarMarca(cofre.marcas.count - 1)
        case .ir: if b.count >= 2 { irPara(Int(b[1])) }
        case .interditada: interditar()
        case .salvar: if b.count >= 9 { cofre.salvar(Lugar(nome: "Lugar de " + Cerebro.hora(a.data), onde: lugar(1))) }
        case .marcar:
            guard b.count >= 12 else { return }
            if b[1] == 6 { cofre.salvar(Lugar(nome: "Ponto de " + Cerebro.hora(a.data), onde: lugar(4))) } // ponto de trilha: ainda não há trilhas no iPhone
            else { marcar(Marca(tipo: Int(b[1]), onde: lugar(4), limite: Int(b[2]), rumo: Int(b[3]) * 2)) }
        case .voltar: responder("Trilhas só no Android, por enquanto")
        case .ola, .musica, .registro, .passeio: break
        }
        a.mudou()
    }

    static func hora(_ d: Date) -> String { let f = DateFormatter(); f.locale = Locale(identifier: "pt_BR"); f.dateFormat = "dd/MM HH:mm:ss"; return f.string(from: d) }

    public func marcar(_ m: Marca) {
        cofre.marcar(m)
        if let r = viagem?.rota, !livre { Avisos.colocar(avisos, r) }
    }

    public func responder(_ t: String) { recado = t; fimRecado = a.agora + 4; a.mudou() }

    private func falar(_ p: Pacote) { if let f = locutor.ouvir(p, a.agora) { a.falar(f.texto, urgente: f.urgente) } }

    /// 1 posto, 2 casa, 3 trabalho; 4 gravar trilha.
    func irPara(_ qual: Int) {
        if viagem?.simulada ?? false { responder("Encerre a simulação antes"); return }
        switch qual {
        case Pacote.casa, Pacote.trabalho:
            let nome = qual == Pacote.casa ? "Casa" : "Trabalho"
            if let l = cofre.lugar(nome) { tracar(l.onde, nome: nome) } else { responder("Cadastre \(nome.lowercased()) no celular") }
        case Pacote.posto: buscarPosto()
        default: responder("Trilhas só no Android, por enquanto")
        }
    }

    public func buscarPosto() { tracar(nil, nome: nil, manter: true) }

    /// Marca como bloqueado o trecho logo à frente e procura outro caminho.
    public func interditar() {
        guard let v = viagem, !v.simulada, !v.livre, let m = motor else { responder("Só com rota de verdade"); return }
        let onde = min(m.progresso + 60, m.rota.total), p = m.rota.ponto(onde)
        interditadas.append(Interdicao(onde: p, rumo: Ponto.rumo(p, m.rota.ponto(onde + 15))))
        tracar(v.destino, nome: nil, manter: true)
    }

    /// Calcula do lugar atual até o destino (nil = o posto mais próximo) e troca a rota.
    public func tracar(_ para: Ponto?, nome: String?, manter: Bool = false) {
        guard a.podeGps else { responder("Permita a localização no app"); return }
        if recalculando { responder("Aguarde, calculando..."); return }
        recalculando = true
        responder(para == nil ? "Procurando posto..." : "Calculando a rota...")
        let evitar = interditadas
        Task { [weak self] in
            guard let eu = self else { return }
            guard let l = await eu.a.localizar() else { eu.recalculando = false; eu.responder("Sem sinal de GPS"); return }
            let r = l.velocidade ?? 0 > 2.5 ? l.rumo.map { resto(arredonda($0), 360) } : nil
            var melhor: Rota?, destino = para
            if let p = para { melhor = await eu.rede.achar(l.onde, p, rumo: r, evitar: evitar, prazo: 6)?.rota }
            else {
                for p in Avisos.postos(eu.postos, l.onde, 3) { // o mais perto em linha reta pode estar do outro lado do rio
                    if melhor != nil { await eu.rede.esperar(1) }
                    guard let x = await eu.rede.achar(l.onde, p, rumo: r, evitar: evitar)?.rota else { continue }
                    if x.segundos < melhor?.segundos ?? .infinity { melhor = x; destino = p }
                }
            }
            eu.recalculando = false
            guard let rota = melhor, let d = destino else { eu.responder(para == nil ? "Não achei um posto por perto" : "Sem internet e sem o mapa daqui"); return }
            if let v = eu.viagem, !v.livre {
                if !manter { eu.depois = nil } else if para == nil && eu.depois == nil { eu.depois = v.destino }
                v.destino = d
                eu.fim = nil; eu.semInternet = false; eu.pausada = false; eu.pausaAutomatica = false
                eu.trocarRota(v, rota, saltos: 100)
                eu.ligarGps()
            } else { eu.iniciar(rota, destino: d, simular: false) }
            eu.responder(para == nil ? "Posto a " + Texto.distancia(max(25, Int(rota.total))) : nome.map { "Indo para " + $0 } ?? "Rota nova pronta")
        }
    }
}

extension Pacote { static let posto = 1, casa = 2, trabalho = 3 }

/// Como números aparecem na tela.
public enum Texto {
    public static func distancia(_ m: Int) -> String { m < 25 ? "Agora" : m < 995 ? "\((m + 5) / 10 * 10) m" : km(Double(m)) + " km" }
    public static func km(_ m: Double) -> String { virgula(m / 1000, m < 99950 ? 1 : 0) }
    public static func virgula(_ v: Double, _ casas: Int) -> String { Rede.n(v, casas).replacingOccurrences(of: ".", with: ",") }
    public static func tempo(_ s: Double) -> String { let s = Int(s); return s < 60 ? "\(s) s" : s < 3600 ? "\(s / 60) min" : "\(s / 3600)h" + String(format: "%02d", s / 60 % 60) }
    public static func relogio(_ s: Double) -> String { let s = Int(s); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
    public static func hora(_ minuto: Int) -> String { String(format: "%02d:%02d", minuto / 60 % 24, minuto % 60) }
}
