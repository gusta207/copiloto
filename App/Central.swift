import CoreLocation
import MapKit
import Nucleo
import SwiftUI

/// Liga o cérebro ao iPhone: GPS, Bluetooth, voz, internet e telas.
@MainActor
final class Central: NSObject, ObservableObject, Aparelho, @preconcurrency CLLocationManagerDelegate {
    let cofre: Cofre, transmissor = Transmissor(), voz = Voz()
    private(set) var cerebro: Cerebro!
    private(set) var enderecos: Enderecos?
    private(set) var leitura: Leitor?
    @Published var noite = true

    private let gerente = CLLocationManager(), internet: URLSession, cache: URL
    private var mandando = false
    private var modo = ModoGps.desligado, pedindo = false, ativo = true, relogio: Timer?
    private var modelo: Task<String, Error>?

    nonisolated static func recurso(_ nome: String, _ tipo: String) -> Data { Bundle.main.url(forResource: nome, withExtension: tipo).flatMap { try? Data(contentsOf: $0) } ?? Data() }

    override init() {
        let casa = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(Cena.pasta)
        cofre = Cofre(casa)
        // Fora da pasta que o iPhone limpa sozinho: sem internet, estes blocos são o mapa.
        var pasta = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ruas"), semCopia = URLResourceValues()
        let antiga = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("mapa")
        if !FileManager.default.fileExists(atPath: pasta.path) {
            try? FileManager.default.createDirectory(at: pasta.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? FileManager.default.moveItem(at: antiga, to: pasta)) == nil { try? FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true) }
        }
        semCopia.isExcludedFromBackup = true
        try? pasta.setResourceValues(semCopia)
        cache = pasta
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 15
        c.httpAdditionalHeaders = ["User-Agent": "Copiloto/0.1 (projeto pessoal iPhone)"]
        internet = URLSession(configuration: c)
        UserDefaults.standard.register(defaults: ["gravarPasseios": true, "esconderPontas": true])
        super.init()
        let rede = Rede(baixar: { [internet] u in try await Central.baixar(internet, u) }, esperar: { s in try? await Task.sleep(for: .seconds(s)) },
                        malha: Malha { [pasta] c in (try? Data(contentsOf: pasta.appendingPathComponent(Central.arquivo(c)))).map { [UInt8]($0) } })
        cerebro = Cerebro(self, cofre: cofre, rede: rede, avisos: Central.recurso("avisos", "bin"), postos: Central.recurso("postos", "bin"))
        gerente.delegate = self
        gerente.activityType = .automotiveNavigation
        gerente.pausesLocationUpdatesAutomatically = false
        UIDevice.current.isBatteryMonitoringEnabled = true
        transmissor.aoComando = { [weak self] b in
            guard let eu = self else { return }
            guard b.first == UInt8(Pacote.Comando.passeio.rawValue) else { eu.cerebro.comando(b); return }
            guard let (r, pronto) = eu.cofre.passeioDoRelogio(b) else { return }
            eu.transmissor.responder(r)
            if pronto { Registro.anotar("passeio do relógio recebido"); eu.cerebro.responder("Passeio do relógio recebido") }
        }
        atualizarAreas()
        transmissor.mudou = { [weak self] in self?.cerebro.passo() }
        cerebro.restaurar()
        escolherTema()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.segundo() } }
        RunLoop.main.add(t, forMode: .common)
        relogio = t
        Task { let e = await Task.detached { Enderecos(Central.recurso("enderecos", "txt")) }.value; enderecos = e; mudou() }
    }

    /// Na primeira vez, as permissões são pedidas aqui.
    func comecar() {
        if gerente.authorizationStatus == .notDetermined { gerente.requestWhenInUseAuthorization() }
        transmissor.ligar()
        aplicarGps()
    }

    private static func baixar(_ s: URLSession, _ u: String) async throws -> Data {
        guard let e = URL(string: u) else { throw Rede.SemRota() }
        var q = URLRequest(url: e)
        if u.contains("/route/v1/") { q.timeoutInterval = 8 } // se um servidor de rota demora, o outro é tentado
        let (d, r) = try await s.data(for: q)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw Rede.SemRota() }
        return d
    }

    // ---- O que o cérebro pede ----

    var agora: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9 }
    var data: Date { Date() }
    var podeGps: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(gerente.authorizationStatus) }
    var gravaPasseios: Bool { UserDefaults.standard.bool(forKey: "gravarPasseios") }

    /// Mantém o app acordado durante a viagem, mesmo com a tela bloqueada.
    private var acordado: CLBackgroundActivitySession?
    func gps(_ m: ModoGps) {
        modo = m
        if m == .desligado { acordado?.invalidate(); acordado = nil } else if acordado == nil { acordado = CLBackgroundActivitySession() }
        Registro.anotar("gps \(m)")
        aplicarGps()
    }

    func anotar(_ t: String) { Registro.anotar(t) }

    private func aplicarGps() {
        guard modo != .desligado || pedindo || ativo else { gerente.stopUpdatingLocation(); return }
        gerente.desiredAccuracy = modo == .normal ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyNearestTenMeters
        if podeGps { gerente.allowsBackgroundLocationUpdates = modo != .desligado; gerente.showsBackgroundLocationIndicator = true }
        gerente.startUpdatingLocation()
    }

    func localizar() async -> Leitor? {
        pedindo = true
        aplicarGps()
        defer { pedindo = false; aplicarGps() }
        for i in 0..<24 {
            // Parado, o iPhone para de mandar posição: se nada novo chega em 3 segundos, a última ainda vale.
            if let l = leitura, Date().timeIntervalSince(l.hora) < (i < 6 ? 5 : 900), l.precisao <= 60 { return l }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return nil
    }

    nonisolated static func arquivo(_ c: Cartografo.Chave) -> String { "\(c.z)_\(c.x)_\(c.y).pbf" }
    func temBloco(_ c: Cartografo.Chave) -> Bool { FileManager.default.fileExists(atPath: cache.appendingPathComponent(Central.arquivo(c)).path) }

    func bloco(_ c: Cartografo.Chave) async throws -> [UInt8] {
        let f = cache.appendingPathComponent(Central.arquivo(c)), guardado = try? Data(contentsOf: f)
        // Depois de dois meses, com internet, troca por um mais novo; sem ela, o antigo serve.
        let idade = (try? FileManager.default.attributesOfItem(atPath: f.path)[.modificationDate] as? Date).map { Date().timeIntervalSince($0) } ?? 0
        if let d = guardado, idade < 60 * 86400 { return [UInt8](d) }
        if modelo == nil { let r = cerebro.rede; modelo = Task { try await r.modeloDosBlocos() } }
        do {
            let m = try await modelo!.value
            let d = try await Central.baixar(internet, m.replacingOccurrences(of: "{z}", with: "\(c.z)").replacingOccurrences(of: "{x}", with: "\(c.x)").replacingOccurrences(of: "{y}", with: "\(c.y)"))
            try? d.write(to: f, options: .atomic)
            return [UInt8](d)
        } catch { modelo = nil; if let d = guardado { return [UInt8](d) }; throw error }
    }

    /// Parado, o iPhone para de mandar posição; por até 4 minutos, a última é repetida para não parecer falta de sinal.
    private func segundo() {
        if modo == .normal, var l = leitura, l.velocidade ?? 0 < 1.5, (2.5..<240).contains(Date().timeIntervalSince(l.hora)) {
            l.hora = Date(); l.velocidade = 0; l.rumo = nil
            cerebro.leu(l)
        }
        cerebro.passo()
    }

    func falar(_ t: String, urgente: Bool) { voz.falar(t, urgente: urgente) }

    func enviar(_ p: Pacote) {
        var q = p
        q.bateria = max(0, Int(UIDevice.current.batteryLevel * 100))
        transmissor.enviar(q)
        let ia = transmissor.andamento != nil && transmissor.conectado
        if ia || mandando { // a tela acompanha e não apaga no meio
            if ia != mandando { mandando = ia; Registro.anotar(ia ? "mandando mapa ao relógio" : "mapa entregue ou interrompido") }
            mudou()
        }
    }

    func mapa(_ v: Viagem?, _ b: [UInt8]?) { transmissor.definir(v, b) }

    func mudou() {
        UIApplication.shared.isIdleTimerDisabled = mandando || cerebro?.viagem != nil && !cerebro.pausada
        objectWillChange.send()
    }

    // ---- Mapas para o relógio ----

    private func atualizarAreas() { transmissor.definirAreas(cofre.regioes.compactMap { f in cofre.regiao(f.id).map { Fila.Area(id: f.id, b: $0) } }, tirar: cofre.regioesFora) }
    func apagarArea(_ id: Int) { cofre.apagarRegiao(id); atualizarAreas(); mudou() }

    /// Baixa as ruas da área, guarda e deixa na fila do relógio.
    func baixarArea(_ nome: String, _ centro: Ponto, _ raio: Double, _ andou: @escaping (Double) -> Void) async throws {
        let r = Regiao(centro, raio: raio)
        var falta = r.querer[...], feitos = 0
        while !falta.isEmpty {
            let lote = Array(falta.prefix(8))
            falta = falta.dropFirst(8)
            let tarefas = lote.map { k in (k, Task { try await self.bloco(k) }) }
            for (k, t) in tarefas {
                var d = try? await t.value
                if d == nil { try await Task.sleep(for: .seconds(2)); d = try await bloco(k) } // uma segunda chance
                let b = d!
                await Task.detached(priority: .utility) { r.guardar(k, b) }.value
                feitos += 1
            }
            try Task.checkCancellation()
            andou(Double(feitos) / Double(r.querer.count))
        }
        var avisos = cerebro.avisos
        if !cerebro.fixos.contains(where: { Ponto.metros($0.onde, centro) < 30000 }) { avisos += (try? await Regiao.avisos(cerebro.rede, centro, raio)) ?? [] }
        try cofre.guardar(nome, r, avisos)
        atualizarAreas()
        mudou()
    }

    // ---- GPS ----

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) { aplicarGps(); mudou() }
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) { Registro.anotar("gps erro \((error as NSError).code)") }
    func locationManager(_ m: CLLocationManager, didUpdateLocations ls: [CLLocation]) {
        for l in ls where l.horizontalAccuracy > 0 {
            let r = Leitor(onde: Ponto(l.coordinate.latitude, l.coordinate.longitude), hora: l.timestamp, precisao: l.horizontalAccuracy,
                           velocidade: l.speed >= 0 ? l.speed : nil, erroVelocidade: l.speedAccuracy >= 0 ? l.speedAccuracy : nil,
                           rumo: l.course >= 0 ? l.course : nil, altura: l.verticalAccuracy > 0 && l.verticalAccuracy <= 25 ? l.altitude : nil)
            leitura = r
            cerebro.leu(r)
        }
        escolherTema()
        mudou()
    }

    // ---- App ----

    func apareceu(_ sim: Bool) { ativo = sim; Registro.anotar(sim ? "app na tela" : "app em segundo plano"); aplicarGps(); escolherTema(); if sim { cerebro.passo() } }

    /// Dia ou noite: pelo sol no lugar onde você está, ou pelo que foi escolhido em Ajustes.
    func escolherTema() {
        let e = UserDefaults.standard.integer(forKey: "aparencia"), alto = Sol.altura(leitura?.onde ?? Ponto(-5.09, -42.80), Date())
        // Folga entre os dois limites: perto do pôr do sol a tela não fica trocando.
        let n = e == 1 ? false : e == 2 ? true : noite ? alto < 2 : alto < 0.5
        if n != noite { noite = n }
    }

    var relogioTexto: String {
        transmissor.conectado ? transmissor.antigo ? "Relógio conectado, app antigo" : "Relógio conectado" : transmissor.erro ?? (transmissor.recusado ? "Outro relógio tentou conectar" : "Relógio desconectado")
    }

    /// Nome para um ponto tocado no mapa.
    func nome(_ p: Ponto) async -> String {
        if let m = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: p.lat, longitude: p.lon), preferredLocale: Locale(identifier: "pt_BR")).first {
            let rua = [m.thoroughfare, m.subThoroughfare].compactMap { $0 }.joined(separator: " "), partes = [rua.isEmpty ? m.name ?? "" : rua, m.subLocality ?? "", m.locality ?? ""].filter { !$0.isEmpty }
            if !partes.isEmpty { return partes.joined(separator: ", ") }
        }
        return enderecos?.perto(p) ?? "Lugar no mapa"
    }

    /// Lugares do mapa da Apple; a lista do app já apareceu antes, sem internet.
    func buscarNaApple(_ t: String) async -> [Lugar] {
        let q = MKLocalSearch.Request(), eu = leitura?.onde ?? Ponto(-5.09, -42.80)
        q.naturalLanguageQuery = t
        q.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: eu.lat, longitude: eu.lon), latitudinalMeters: 40000, longitudinalMeters: 40000)
        guard let r = try? await MKLocalSearch(request: q).start() else { return [] }
        return r.mapItems.prefix(8).map { i in
            let m = i.placemark, o = Ponto(m.coordinate.latitude, m.coordinate.longitude), rua = [m.thoroughfare, m.subThoroughfare].compactMap { $0 }.joined(separator: " ")
            var partes: [String] = []
            for s in [i.name ?? "", rua, m.subLocality ?? "", m.locality ?? ""] where !s.isEmpty && !partes.contains(s) { partes.append(s) }
            return Lugar(nome: partes.joined(separator: ", "), onde: o, km: Ponto.metros(eu, o) / 1000)
        }
    }
}
