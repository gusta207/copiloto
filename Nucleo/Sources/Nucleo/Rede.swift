import Foundation

public struct Interdicao: Equatable { public var onde: Ponto, rumo: Int }

/// Serviços públicos do OpenStreetMap: OSRM (rota) e OpenFreeMap (ruas para o relógio). Uso pessoal e leve.
public struct Rede {
    public struct SemRota: Error { public init() {} }
    public let baixar: (String) async throws -> Data
    public let esperar: (Double) async -> Void
    /// As ruas guardadas no aparelho, para calcular sem internet.
    public let malha: Malha?
    public init(baixar: @escaping (String) async throws -> Data, esperar: @escaping (Double) async -> Void, malha: Malha? = nil) { self.baixar = baixar; self.esperar = esperar; self.malha = malha }

    public static func n(_ v: Double, _ casas: Int) -> String { String(format: "%.\(casas)f", locale: Locale(identifier: "en_US_POSIX"), v) }

    /// Coordenadas copiadas de outro app: "-5.0892, -42.8016".
    public static func coordenadas(_ t: String) -> Ponto? {
        let p = t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard p.count == 2, p.allSatisfy({ $0.contains(".") && $0.allSatisfy { "-0123456789.".contains($0) } }), let a = Double(p[0]), let b = Double(p[1]), abs(a) <= 90, abs(b) <= 180 else { return nil }
        return Ponto(a, b)
    }

    // ---- Rota ----

    static func livre(_ r: Rota, _ b: [Interdicao]) -> Bool { b.allSatisfy { r.maisPerto($0.onde).distancia >= 20 } }

    /// rumo: sentido em que a moto anda, para não mandar voltar de cara (nil = tanto faz).
    public func rota(_ de: Ponto, _ para: Ponto, rumo: Int? = nil, evitar: [Interdicao] = []) async throws -> Rota {
        let l = try await pedir([de, para], rumo, !evitar.isEmpty)
        if let r = l.first(where: { Rede.livre($0, evitar) }) { return r }
        guard let b = evitar.last, let primeira = l.first else { throw SemRota() }
        // Todas passam na interdição: contorna por um lado ou por outro.
        let k = cos(rad(b.onde.lat))
        var melhor: Rota?
        for m in [250.0, 600, 1500] {
            for lado in [-90, 90] {
                let a = rad(Double(b.rumo + lado))
                await esperar(1) // o servidor público pede no máximo uma consulta por segundo
                let meio = Ponto(b.onde.lat + m * cos(a) / 111195, b.onde.lon + m * sin(a) / 111195 / k)
                if let r = try? await pedir([de, meio, para], rumo, false).first, Rede.livre(r, evitar), r.segundos < melhor?.segundos ?? .infinity { melhor = r }
            }
            if let r = melhor { return r }
        }
        return primeira
    }

    /// A rota da internet ou, se ela não responder logo, a calculada aqui mesmo.
    public func achar(_ de: Ponto, _ para: Ponto, rumo: Int? = nil, evitar: [Interdicao] = [], antiga: Rota? = nil, antes: Double = 0, prazo: Double = 4) async -> (rota: Rota, aqui: Bool)? {
        let rede = Task { try? await rota(de, para, rumo: rumo, evitar: evitar) }
        guard let m = malha else { return await rede.value.map { ($0, false) } }
        let local = Task { await m.rota(de, para, rumo: rumo, evitar: evitar.map(\.onde), antiga: antiga, antes: antes) }
        let (respostas, aviso) = AsyncStream<Rota?>.makeStream(), espera = esperar
        Task { aviso.yield(await rede.value) }
        Task { await espera(prazo); aviso.yield(nil) }
        for await r in respostas { if let r { return (r, false) }; break }
        if let r = await local.value { rede.cancel(); return (r, true) }
        return await rede.value.map { ($0, false) }
    }

    /// Até 3 caminhos para a prévia, do mais rápido ao mais lento. Sem internet, um só.
    public func caminhos(_ de: Ponto, _ para: Ponto) async throws -> [Rota] {
        do { return Array(try await pedir([de, para], nil, true).sorted { $0.segundos < $1.segundos }.prefix(3)) }
        catch { if let r = await malha?.rota(de, para) { return [r] }; throw error }
    }

    private func pedir(_ p: [Ponto], _ rumo: Int?, _ alternativas: Bool) async throws -> [Rota] {
        let u = "/route/v1/driving/" + p.map { Rede.n($0.lon, 6) + "," + Rede.n($0.lat, 6) }.joined(separator: ";")
            + "?steps=true&geometries=geojson&overview=false" + (alternativas ? "&alternatives=3" : "")
        // Dois servidores: se um demorar ou falhar, o outro responde. O sentido da moto é tentado primeiro.
        for fim in (rumo.map { ["&bearings=\($0),60" + String(repeating: ";", count: p.count - 1)] } ?? []) + [""] {
            for servidor in ["https://router.project-osrm.org", "https://routing.openstreetmap.de/routed-car"] {
                if let d = try? await baixar(servidor + u + fim), let l = try? Rota.doOsrm(d), !l.isEmpty { return l }
            }
        }
        throw SemRota()
    }

    /// Endereço dos blocos de mapa, que muda quando o OpenFreeMap atualiza os dados.
    public func modeloDosBlocos() async throws -> String {
        struct T: Decodable { let tiles: [String] }
        guard let s = try JSONDecoder().decode(T.self, from: try await baixar("https://tiles.openfreemap.org/planet")).tiles.first else { throw SemRota() }
        return s
    }
}

public enum Sol {
    /// Altura do sol em graus. Erra menos de um grau, de sobra para escolher a cor da tela.
    public static func altura(_ p: Ponto, _ quando: Date) -> Double {
        let d = quando.timeIntervalSince1970 / 86400 - 10957.5, g = rad(357.529 + 0.98560028 * d), q = 280.459 + 0.98564736 * d
        let l = rad(q + 1.915 * sin(g) + 0.020 * sin(2 * g)), e = rad(23.439)
        let ra = atan2(cos(e) * sin(l), cos(l)), dec = asin(sin(e) * sin(l))
        let hora = rad((18.697374558 + 24.06570982441908 * d) * 15 + p.lon) - ra, f = rad(p.lat)
        return graus(asin(sin(f) * sin(dec) + cos(f) * cos(dec) * cos(hora)))
    }
}
