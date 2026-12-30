import Foundation

/// Caixa-preta: anota o que aconteceu na viagem, só neste iPhone. Serve para achar defeitos; só sai daqui se você enviar.
enum Registro {
    static let arquivo = pasta.appendingPathComponent("registro.txt")
    private static let relogio = pasta.appendingPathComponent("registro-relogio.txt")
    private static let pasta = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private static let fila = DispatchQueue(label: "registro", qos: .utility)
    private static let hora: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "dd/MM HH:mm:ss"; return f }()

    static func anotar(_ t: String) { let d = Date(); fila.async { juntar(Data((hora.string(from: d) + " " + t + "\n").utf8), arquivo) } }
    /// O relógio também anota e manda quando a moto para.
    static func doRelogio(_ b: ArraySlice<UInt8>) { let d = Data(b); fila.async { juntar(d, relogio) } }

    private static func juntar(_ d: Data, _ u: URL) {
        guard let h = try? FileHandle(forWritingTo: u) else { try? d.write(to: u); return }
        defer { try? h.close() }
        if h.seekToEndOfFile() > 3_000_000, let tudo = try? Data(contentsOf: u) { try? (tudo.suffix(1_500_000) + d).write(to: u); return } // guarda a metade mais nova
        h.write(d)
    }

    /// Um arquivo só, com o iPhone e o relógio.
    static func paraEnviar() -> URL {
        fila.sync {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("Copiloto registro.txt")
            var d = Data("=== iPhone ===\n".utf8) + ((try? Data(contentsOf: arquivo)) ?? Data())
            d += Data("\n=== Relogio ===\n".utf8) + ((try? Data(contentsOf: relogio)) ?? Data())
            try? d.write(to: u)
            return u
        }
    }
}
