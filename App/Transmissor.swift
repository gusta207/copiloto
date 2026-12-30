import CoreBluetooth
import Nucleo

/// Lado Bluetooth do iPhone: anuncia o mesmo serviço do app do Android, então o relógio não percebe a diferença.
@MainActor
final class Transmissor: NSObject, @preconcurrency CBPeripheralManagerDelegate {
    private var gerente: CBPeripheralManager?
    private let dados = CBMutableCharacteristic(type: CBUUID(string: Pacote.dados), properties: .notify, value: nil, permissions: [])
    private let mapa = CBMutableCharacteristic(type: CBUUID(string: Pacote.mapa), properties: .notify, value: nil, permissions: [])
    private let comando = CBMutableCharacteristic(type: CBUUID(string: Pacote.comando), properties: .write, value: nil, permissions: .writeable)
    /// Só para o relógio saber que é um iPhone e, bloqueado, procurar do jeito certo.
    private let marca = CBMutableCharacteristic(type: CBUUID(string: "7C1E0005-5A3B-4F0E-9D52-3F6B8A9C1D20"), properties: .read, value: Data([1]), permissions: .readable)
    private let servico = CBMutableService(type: CBUUID(string: Pacote.servico), primary: true)
    private static let registro = UInt8(Pacote.Comando.registro.rawValue)
    private var relogios: [UUID: (central: CBCentral, fila: Fila)] = [:]
    private var bytes: [UInt8]?, sessao = 0, versao = 0

    private(set) var erro: String?, recusado = false
    var aoComando: ([UInt8]) -> Void = { _ in }, mudou: () -> Void = {}

    var conectado: Bool { relogios.values.contains { $0.fila.pronto } }
    var antigo: Bool { relogios.values.contains { $0.fila.antigo } }

    func ligar() {
        guard gerente == nil else { return }
        servico.characteristics = [dados, mapa, comando, marca]
        gerente = CBPeripheralManager(delegate: self, queue: .main)
    }

    func trocarRelogio() { UserDefaults.standard.removeObject(forKey: "relogio"); recusado = false; relogios = [:]; mudou() }

    /// Mapas de área que devem estar no relógio.
    private var areas: [Fila.Area] = [], tirar: [Int] = []
    func definirAreas(_ a: [Fila.Area], tirar t: [Int]) { areas = a; tirar = t; for r in relogios.values { r.fila.areas = a; r.fila.tirar = t }; esvaziar() }
    var guardaAreas: Bool { relogios.values.contains { $0.fila.pronto && $0.fila.guardaAreas } }
    func noRelogio(_ id: Int) -> Bool { relogios.values.contains { $0.fila.pronto && $0.fila.tem.contains(id) } }
    var andamento: (id: Int, parte: Double)? { relogios.values.lazy.compactMap { $0.fila.pronto ? $0.fila.andamento : nil }.first }
    func responder(_ b: [UInt8]) { for r in relogios.values where r.fila.pronto { r.fila.responder(b) }; esvaziar() }

    func enviar(_ p: Pacote) { for r in relogios.values { r.fila.podeArea = [.ocioso, .encerrado, .pausado, .chegou].contains(p.estado); r.fila.maximo = r.central.maximumUpdateValueLength; r.fila.instruir(p) }; esvaziar() }

    func definir(_ v: Viagem?, _ b: [UInt8]?) {
        bytes = b; sessao = v?.sessao ?? 0; versao = v?.versao ?? 0
        for r in relogios.values { r.fila.mapear(b) }
        esvaziar()
    }

    private func esvaziar() {
        guard let g = gerente, g.state == .poweredOn else { return }
        for r in relogios.values { r.fila.esvaziar { g.updateValue(Data($1), for: $0 ? mapa : dados, onSubscribedCentrals: [r.central]) } }
    }

    private func fila(_ c: CBCentral) -> Fila {
        if let r = relogios[c.identifier] { return r.fila }
        let f = Fila()
        f.maximo = c.maximumUpdateValueLength
        f.areas = areas; f.tirar = tirar
        relogios[c.identifier] = (c, f)
        return f
    }

    func peripheralManagerDidUpdateState(_ g: CBPeripheralManager) {
        relogios = [:]
        Registro.anotar("bluetooth estado \(g.state.rawValue)")
        switch g.state {
        case .poweredOn: erro = nil; g.removeAllServices(); g.add(servico) // só anuncia depois que o serviço entrar
        case .poweredOff: erro = "Bluetooth desligado"
        case .unauthorized: erro = "Permita o Bluetooth em Ajustes"
        case .unsupported: erro = "Sem Bluetooth neste aparelho"
        default: break
        }
        mudou()
    }

    func peripheralManager(_ g: CBPeripheralManager, didAdd s: CBService, error: Error?) {
        if error != nil { erro = "O Bluetooth não iniciou"; mudou() } else if !g.isAdvertising { g.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [servico.uuid]]) }
    }

    func peripheralManager(_ g: CBPeripheralManager, central: CBCentral, didSubscribeTo c: CBCharacteristic) {
        let f = fila(central)
        Registro.anotar("relógio assinou \(c.uuid == mapa.uuid ? "mapa" : "dados"), cabem \(central.maximumUpdateValueLength)")
        if c.uuid == mapa.uuid { f.querMapa = true } else { f.quer = true }
    }

    func peripheralManager(_ g: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom c: CBCharacteristic) { Registro.anotar("relógio saiu"); relogios[central.identifier] = nil; mudou() }

    func peripheralManagerIsReady(toUpdateSubscribers g: CBPeripheralManager) { esvaziar() }

    func peripheralManager(_ g: CBPeripheralManager, didReceiveWrite pedidos: [CBATTRequest]) {
        guard let primeiro = pedidos.first else { return }
        g.respond(to: primeiro, withResult: .success)
        // Escrita longa chega em pedaços, cada um com a sua posição.
        let v = pedidos.sorted { $0.offset < $1.offset }.reduce(into: [UInt8]()) { $0 += $1.value ?? Data() }, f = fila(primeiro.central)
        if v.first == 1 {
            if f.ola(v, aceitar: aceitar, sessao: sessao, versao: versao) { f.mapear(bytes) }
            esvaziar()
            mudou()
        } else if v.first == Transmissor.registro { Registro.doRelogio(v.dropFirst()) }
        else if f.autorizado, !v.isEmpty { aoComando(v) }
    }

    /// O primeiro relógio que conectar vira o seu; outros são recusados até tocar em "Trocar relógio".
    private func aceitar(_ senha: [UInt8]) -> Bool {
        let meu = UserDefaults.standard.data(forKey: "relogio")
        if meu == nil { UserDefaults.standard.set(Data(senha), forKey: "relogio") }
        recusado = meu != nil && meu != Data(senha)
        return !recusado
    }
}
