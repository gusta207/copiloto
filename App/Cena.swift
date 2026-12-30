import Foundation
import Nucleo

/// Cenas prontas para fotografar as telas no simulador: "-cena previa". Na versão de instalar não existem.
@MainActor
enum Cena {
    #if DEBUG
    private static let nome = UserDefaults.standard.string(forKey: "cena") ?? ""
    nonisolated static var pasta: String { UserDefaults.standard.string(forKey: "cena") == nil ? "copiloto" : "cena" }
    static var busca: String { nome == "busca" ? "avenida frei" : "" }
    static var simular: Bool { nome == "rota" }
    static var medir: Bool { ["parada", "andando"].contains(nome) }
    /// Anota de 0,1 em 0,1 segundo onde a moto apareceu na tela.
    static func anotar(_ t: String) {
        let f = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("camera-\(nome).txt")
        if let h = try? FileHandle(forWritingTo: f) { h.seekToEndOfFile(); h.write(Data((t + "\n").utf8)); try? h.close() } else { try? Data((t + "\n").utf8).write(to: f) }
    }
    static var area: Bool { nome == "area" }
    static var mapas: Bool { nome == "area" || nome == "mapas" }
    static var analise: Bool { nome == "analise" }
    static var enviar: Bool { nome == "enviar" }
    static var periodo: Conta.Periodo { nome == "tudo" ? .tudo : nome == "ano" ? .ano : .mes }

    /// Passeios inventados sobre um caminho de verdade.
    static func montar(_ c: Central) {
        if !nome.isEmpty, c.cerebro.viagem != nil { c.cerebro.encerrar(); c.cerebro.passeioPronto = nil }
        if nome == "mapas", c.cofre.regioes.isEmpty {
            Task {
                for (n, p, r) in [("Teresina", Ponto(-5.0892, -42.8016), 12000.0), ("Fortaleza", Ponto(-3.7600, -38.5300), 40000.0)] {
                    let t = Date()
                    do { try await c.baixarArea(n, p, r) { _ in } } catch { print("AREA \(n) falhou \(error)"); continue }
                    print("AREA \(n) \(c.cofre.regioes.last?.bytes ?? 0) bytes em \(Int(-t.timeIntervalSinceNow)) s")
                }
                let quantos = (try? await Regiao.avisos(c.cerebro.rede, Ponto(-3.7600, -38.5300), 40000))?.count ?? -1
                try? c.cofre.guardar("Fortaleza, \(quantos) avisos", Regiao(Ponto(-3.76, -38.53), raio: 1000), [])
                c.mudou()
            }
        }
        guard ["passeios", "tudo", "ano", "resumo", "analise", "enviar", "inicio"].contains(nome), c.cofre.passeios().isEmpty else { return }
        c.cofre.salvar(Lugar(nome: "Casa", onde: Ponto(-5.0712, -42.7785)))
        Task {
            guard let r = try? await c.cerebro.rede.caminhos(Ponto(-5.0892, -42.8016), Ponto(-5.1712, -42.7785)).first else { return }
            for i in 0..<34 { c.cofre.gravar(inventar(i, r)) }
        }
    }

    private static func inventar(_ i: Int, _ r: Rota) -> Passeio {
        let atras: Double = 86400 * 1.7 * Double(i) + 3600 * Double(i * 5 % 9), quando = Date().addingTimeInterval(-atras)
        var p = Passeio(id: "\(Int(quando.timeIntervalSince1970 * 1000))", nome: Passeio.nomePelaHora(quando))
        var t: [Marcado] = [], m = 0.0, s = 0.0, k = 0.0
        let ate: Double = r.total * (i % 3 == 0 ? 1 : 0.45)
        while m < ate {
            let v: Double = 8 + 7 * abs(sin(k / 23)) + 2 * sin(k / 5)
            m += v * 3; s += 3; k += 1
            t.append(Marcado(onde: r.ponto(m), altura: 70 + 14 * sin(m / 1300), quando: quando.addingTimeInterval(s)))
        }
        p.trechos = [t]; p.metros = ate; p.andando = s; p.maxima = 16.4
        return p
    }

    static func abrir(_ c: Central, passo: @escaping (Raiz.Passo) -> Void, passeios: @escaping () -> Void, ajustes: @escaping () -> Void, resumo: @escaping (String) -> Void) {
        let shopping = Lugar(nome: "Teresina Shopping, Avenida Raul Lopes, Teresina", onde: Ponto(-5.0853, -42.7780))
        Task {
            try? await Task.sleep(for: .seconds(5))
            switch nome {
            case "busca": passo(.busca(nil))
            case "alfinete": passo(.alfinete(nil))
            case "previa", "rota": passo(.previa(shopping))
            case "livre": c.cerebro.rodar()
            case "parada", "andando":
                c.cerebro.rodar()
                while true { try? await Task.sleep(for: .milliseconds(230)); c.mudou() } // Bluetooth, GPS e relógio atualizam a tela várias vezes por segundo
            case "passeios", "tudo", "ano": passeios()
            case "ajustes", "area", "mapas": ajustes()
            case "resumo", "analise", "enviar": if let p = c.cofre.passeios().first { resumo(p.id) }
            default: break
            }
        }
    }
    #else
    nonisolated static let pasta = "copiloto"
    static let busca = "", simular = false, area = false, mapas = false, medir = false, analise = false, enviar = false, periodo = Conta.Periodo.semana
    static func montar(_ c: Central) {}
    static func anotar(_ t: String) {}
    static func abrir(_ c: Central, passo: (Raiz.Passo) -> Void, passeios: () -> Void, ajustes: () -> Void, resumo: (String) -> Void) {}
    #endif
}
