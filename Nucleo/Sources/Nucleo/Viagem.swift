import Foundation
#if canImport(Compression)
import Compression
#endif

/// A viagem completa: rota, manobras e ruas em volta. É o que o relógio salva para seguir sem o celular.
public final class Viagem {
    public enum Tipo: Int { case rota = 0, rua, avenida, rodovia, agua, caminho, riacho, rastro }
    /// Linha do mapa, em metros a partir da origem (x = leste, y = norte), em pares.
    public struct Linha { public let tipo: Tipo; public let xy: [Float]; public init(_ t: Tipo, _ xy: [Float]) { tipo = t; self.xy = xy } }

    public var sessao = 0, versao = 0, simulada = false, livre = false
    public var origem = Ponto(0, 0), destino = Ponto(0, 0)
    public var rota: Rota?
    public var ruas: [Linha] = []
    public init() {}

    public func x(_ p: Ponto) -> Double { (p.lon - origem.lon) * 111195 * cos(rad(origem.lat)) }
    public func y(_ p: Ponto) -> Double { (p.lat - origem.lat) * 111195 }

    /// Outra versão da mesma viagem.
    public func seguinte(_ r: Rota?, saltos: Int = 1) -> Viagem {
        let v = Viagem()
        v.sessao = sessao; v.versao = versao + saltos; v.simulada = simulada; v.livre = livre; v.origem = origem; v.destino = destino
        v.rota = r
        return v
    }

    public func paraBytes() -> [UInt8] {
        let r = rota ?? Rota()
        var o = Escrita()
        o.byte(6); o.byte(sessao); o.inteiro(versao); o.logico(simulada); o.logico(livre); o.logico(false)
        o.duplo(origem.lat); o.duplo(origem.lon); o.duplo(destino.lat); o.duplo(destino.lon)
        o.real(Float(r.segundos))
        o.inteiro(r.pontos.count)
        for p in r.pontos { o.inteiro(arredonda(p.lat * 1e6)); o.inteiro(arredonda(p.lon * 1e6)) }
        o.curto(r.manobras.count)
        for m in r.manobras { o.duplo(m.posicao); o.byte(m.tipo.rawValue); o.byte(m.angulo / 5); o.byte(m.saida); o.texto(m.rua) }
        o.curto(r.avisos.count)
        for a in r.avisos { o.duplo(a.posicao); o.byte(a.tipo.rawValue); o.byte(a.limite) }
        for l in ruas where l.tipo != .rota && l.xy.count >= 2 {
            let n = min(65535, l.xy.count / 2)
            var px = arredonda(l.xy[0]), py = arredonda(l.xy[1])
            o.byte(l.tipo.rawValue); o.curto(n); o.inteiro(px); o.inteiro(py)
            for i in 1..<max(1, n) {
                let dx = max(-32000, min(32000, arredonda(l.xy[2 * i]) - px)), dy = max(-32000, min(32000, arredonda(l.xy[2 * i + 1]) - py))
                o.curto(dx); o.curto(dy)
                px += dx; py += dy
            }
        }
        o.byte(-1)
        return Viagem.comprimir(o.b)
    }

    /// Formato zlib, que o relógio abre com o InflaterInputStream do Java.
    static func comprimir(_ d: [UInt8]) -> [UInt8] {
        var s: [UInt8] = [0x78, 0x9C]
        #if canImport(Compression)
        var saida = [UInt8](repeating: 0, count: d.count + d.count / 100 + 1024)
        let n = compression_encode_buffer(&saida, saida.count, d, d.count, nil, COMPRESSION_ZLIB)
        if n > 0 { s += saida[0..<n] } else { s += guardar(d) }
        #else
        s += guardar(d)
        #endif
        var a: UInt32 = 1, b: UInt32 = 0
        for v in d { a = (a + UInt32(v)) % 65521; b = (b + a) % 65521 }
        var e = Escrita()
        e.inteiro(Int(b << 16 | a))
        return s + e.b
    }

    /// Blocos sem compressão, válidos em qualquer leitor: a reserva quando não há compressor.
    private static func guardar(_ d: [UInt8]) -> [UInt8] {
        var s: [UInt8] = [], i = 0
        repeat {
            let n = min(65535, d.count - i)
            s.append(i + n >= d.count ? 1 : 0)
            s += [UInt8(n & 255), UInt8(n >> 8), UInt8(~n & 255), UInt8((~n >> 8) & 255)]
            s += d[i..<(i + n)]
            i += n
        } while i < d.count
        return s
    }

    /// Divide em pedaços do Bluetooth: número do envio (1), índice (2), total (2), conteúdo.
    public static func pedacos(_ d: [UInt8], _ id: Int, _ maximo: Int) -> [[UInt8]] {
        let util = maximo - 5, total = (d.count + util - 1) / util
        guard util > 0, total < 65536 else { return [] }
        return (0..<total).map { i in
            var e = Escrita()
            e.byte(id); e.curto(i); e.curto(total)
            return e.b + d[(i * util)..<min(d.count, (i + 1) * util)]
        }
    }

    /// Menos pontos, mesmo desenho (Douglas-Peucker sem recursão).
    static func simplificar(_ a: [Float], _ tolerancia: Double) -> [Float] {
        let n = a.count / 2
        if n < 3 { return a }
        var fica = [Bool](repeating: false, count: n), pilha = [(0, n - 1)]
        fica[0] = true; fica[n - 1] = true
        while let s = pilha.popLast() {
            var pior = tolerancia, qual = -1
            let ax = Double(a[2 * s.0]), ay = Double(a[2 * s.0 + 1]), vx = Double(a[2 * s.1]) - ax, vy = Double(a[2 * s.1 + 1]) - ay, c = vx * vx + vy * vy
            var i = s.0 + 1
            while i < s.1 {
                let wx = Double(a[2 * i]) - ax, wy = Double(a[2 * i + 1]) - ay, f = c == 0 ? 0 : max(0, min(1, (wx * vx + wy * vy) / c))
                let d = hypot(wx - f * vx, wy - f * vy)
                if d > pior { pior = d; qual = i }
                i += 1
            }
            if qual > 0 { fica[qual] = true; pilha.append((s.0, qual)); pilha.append((qual, s.1)) }
        }
        var r: [Float] = []
        for i in 0..<n where fica[i] { r.append(a[2 * i]); r.append(a[2 * i + 1]) }
        return r
    }
}
