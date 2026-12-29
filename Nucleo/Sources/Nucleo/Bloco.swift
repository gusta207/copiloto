import Foundation

/// Lê um bloco no formato Mapbox Vector Tile e tira dele ruas e água.
enum Bloco {
    struct Forma { let tipo: Viagem.Tipo; let xy: [Double] } // de 0 a 1 dentro do bloco

    private struct Cursor {
        let d: [UInt8]
        var p: Int, fim: Int
        mutating func varint() -> UInt64 {
            var v: UInt64 = 0, s: UInt64 = 0
            while s < 64 && p < fim { let b = d[p]; p += 1; v |= UInt64(b & 0x7F) << s; if b < 0x80 { break }; s += 7 }
            return v
        }
        mutating func dentro() -> Cursor {
            let n = Int(truncatingIfNeeded: varint()), f = max(p, min(fim, n < 0 ? p : p &+ n)), c = Cursor(d: d, p: p, fim: f)
            p = f
            return c
        }
        mutating func texto() -> String { let c = dentro(); return String(decoding: d[c.p..<c.fim], as: UTF8.self) }
        mutating func pular(_ fio: UInt64) { switch fio { case 0: _ = varint(); case 1: p += 8; case 2: _ = dentro(); default: p += 4 } }
        var tem: Bool { p < fim }
    }

    static func ler(_ dados: [UInt8]) -> [Forma] {
        var b = Cursor(d: dados, p: 0, fim: dados.count), saida: [Forma] = []
        while b.tem { let k = b.varint(); if k >> 3 == 3 { camada(b.dentro(), &saida) } else { b.pular(k & 7) } }
        return saida
    }

    private static func camada(_ inicio: Cursor, _ saida: inout [Forma]) {
        var c = inicio, nome = "", extensao = 4096.0, feicoes: [Cursor] = [], chaves: [String] = [], valores: [String?] = []
        while c.tem {
            let k = c.varint()
            switch k >> 3 {
            case 1: nome = c.texto()
            case 2: feicoes.append(c.dentro())
            case 3: chaves.append(c.texto())
            case 4:
                var v = c.dentro(), s: String?
                while v.tem { let q = v.varint(); if q >> 3 == 1 { s = v.texto() } else { v.pular(q & 7) } }
                valores.append(s)
            case 5: extensao = Double(c.varint())
            default: c.pular(k & 7)
            }
        }
        let agua = nome == "water"
        guard agua || nome == "transportation" else { return }
        for var f in feicoes {
            var geo: Cursor?, classe = "", forma: UInt64 = 0
            while f.tem {
                let k = f.varint()
                if k >> 3 == 2 {
                    var t = f.dentro()
                    while t.tem { let c = Int(t.varint()), v = Int(t.varint()); if c < chaves.count, v < valores.count, chaves[c] == "class" { classe = valores[v] ?? "" } }
                } else if k >> 3 == 3 { forma = f.varint() } else if k >> 3 == 4 { geo = f.dentro() } else { f.pular(k & 7) }
            }
            guard let tipo = agua ? Viagem.Tipo.agua : via(classe), let g = geo, forma == (agua ? 3 : 2) else { continue }
            geometria(g, tipo, extensao, &saida)
        }
    }

    private static func via(_ c: String) -> Viagem.Tipo? {
        switch c {
        case "motorway", "trunk": return .rodovia
        case "primary", "secondary", "tertiary": return .avenida
        case "minor": return .rua
        default: return nil
        }
    }

    private static func geometria(_ inicio: Cursor, _ tipo: Viagem.Tipo, _ ext: Double, _ saida: inout [Forma]) {
        var g = inicio, x = 0, y = 0, atual: [(Int, Int)] = []
        func zig(_ v: UInt64) -> Int { Int(v >> 1) ^ -Int(v & 1) }
        func fechar() {
            guard atual.count > 1 else { return }
            if tipo == .agua { // buracos (ilhas) têm área negativa
                var area = 0
                for i in 1..<atual.count { area += atual[i - 1].0 * atual[i].1 - atual[i].0 * atual[i - 1].1 }
                if area <= 0 { return }
            }
            saida.append(Forma(tipo: tipo, xy: atual.flatMap { [Double($0.0) / ext, Double($0.1) / ext] }))
        }
        while g.tem {
            let c = g.varint(), acao = c & 7
            if acao == 7 { if let a = atual.first { atual.append(a) }; continue }
            var i = c >> 3
            while i > 0 && g.tem {
                x += zig(g.varint() & 0xFFFFFFFF); y += zig(g.varint() & 0xFFFFFFFF)
                if acao == 1 { fechar(); atual = [] }
                atual.append((x, y))
                i -= 1
            }
        }
        fechar()
    }
}
