import Foundation

/// Escreve números na ordem que o app do relógio (Java) espera: o byte maior primeiro.
struct Escrita {
    var b: [UInt8] = []
    mutating func byte(_ v: Int) { b.append(UInt8(truncatingIfNeeded: v)) }
    mutating func curto(_ v: Int) { byte(v >> 8); byte(v) }
    mutating func inteiro(_ v: Int) { curto(v >> 16); curto(v) }
    mutating func longo(_ v: UInt64) { inteiro(Int(truncatingIfNeeded: v >> 32)); inteiro(Int(truncatingIfNeeded: v)) }
    mutating func duplo(_ v: Double) { longo(v.bitPattern) }
    mutating func real(_ v: Float) { inteiro(Int(v.bitPattern)) }
    mutating func logico(_ v: Bool) { byte(v ? 1 : 0) }
    /// Texto com o tamanho na frente (writeUTF do Java; sem caracteres fora do plano básico).
    mutating func texto(_ s: String) {
        var u = Array(s.unicodeScalars.filter { $0.value < 0x10000 && $0.value != 0 }.map(String.init).joined().utf8)
        if u.count > 65535 { u = Array(u.prefix(65535)) }
        curto(u.count)
        b += u
    }
}

public struct Leitura {
    let b: [UInt8]
    var p = 0
    public init(_ b: [UInt8]) { self.b = b }
    public var acabou: Bool { p >= b.count }
    public mutating func ubyte() -> Int { defer { p += 1 }; return p < b.count ? Int(b[p]) : 0 }
    public mutating func byte() -> Int { Int(Int8(truncatingIfNeeded: ubyte())) }
    public mutating func curto() -> Int { let a = ubyte(), c = ubyte(); return Int(Int16(truncatingIfNeeded: a << 8 | c)) }
    public mutating func inteiro() -> Int { var v = 0; for _ in 0..<4 { v = v << 8 | ubyte() }; return Int(Int32(truncatingIfNeeded: v)) }
}

/// Math.round do Java: meio sempre sobe.
@inline(__always) func arredonda(_ v: Double) -> Int { Int((v + 0.5).rounded(.down)) }
@inline(__always) func arredonda(_ v: Float) -> Int { Int((v + 0.5).rounded(.down)) }
/// Resto sempre positivo (Math.floorMod).
@inline(__always) func resto(_ a: Int, _ b: Int) -> Int { let r = a % b; return r < 0 ? r + b : r }
@inline(__always) func rad(_ g: Double) -> Double { g * .pi / 180 }
@inline(__always) func graus(_ r: Double) -> Double { r * 180 / .pi }
