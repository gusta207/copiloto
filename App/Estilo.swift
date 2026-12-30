import SwiftUI
import Nucleo

extension UIColor {
    convenience init(_ hex: UInt32, _ a: CGFloat = 1) { self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }
    static func par(_ noite: UInt32, _ dia: UInt32) -> UIColor { UIColor { UIColor($0.userInterfaceStyle == .dark ? noite : dia) } }
    static let rota = par(0x2F8CFF, 0x1477F2), ambar = UIColor(0xFFB020), sobreAmbar = UIColor(0x241600)
}

extension Color {
    static let ambar = Color(UIColor.ambar), sobreAmbar = Color(UIColor.sobreAmbar), rota = Color(UIColor.rota)
    static let fundo = Color(UIColor.par(0x111315, 0xF2F1EC)), grupo = Color(UIColor.par(0x1F2225, 0xFFFFFF))
    static let texto = Color(UIColor.par(0xFFFFFF, 0x0E0F11)), apagado = Color(UIColor.par(0xC3C6CC, 0x4A4D53)), inverso = Color(UIColor.par(0x0E0F11, 0xFFFFFF))
    static let vermelho = Color(UIColor.par(0xFF8A80, 0xC4231A)), verde = Color(UIColor.par(0x6FE39A, 0x16803F))
}

extension View {
    /// O vidro dos painéis: o de verdade no iOS 26, o fosco nos anteriores.
    @ViewBuilder func vidro(_ raio: CGFloat = 28) -> some View {
        let forma = RoundedRectangle(cornerRadius: raio, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26, *) { glassEffect(.regular, in: forma) } else { fosco(forma) }
        #else
        fosco(forma)
        #endif
    }
    private func fosco(_ f: RoundedRectangle) -> some View {
        background(.regularMaterial, in: f).overlay(f.strokeBorder(.white.opacity(0.16), lineWidth: 0.7)).shadow(color: .black.opacity(0.18), radius: 14, y: 5)
    }
    func cartao(_ raio: CGFloat = 22) -> some View { background(Color.grupo, in: RoundedRectangle(cornerRadius: raio, style: .continuous)) }
}

/// Botão largo: o principal é cheio; o secundário, discreto.
struct Largo: ButtonStyle {
    enum Tipo { case cheio, leve, perigo }
    var tipo = Tipo.cheio
    @Environment(\.isEnabled) private var ligado
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.headline).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 54).padding(.horizontal, 10)
            .foregroundStyle(tipo == .cheio ? Color.inverso : tipo == .perigo ? .vermelho : .texto)
            .background(tipo == .cheio ? Color.texto : Color.texto.opacity(0.12), in: Capsule())
            .opacity(!ligado ? 0.4 : c.isPressed ? 0.7 : 1).contentShape(Capsule())
    }
}

/// Botão redondo flutuante.
struct Redondo: View {
    let icone: String, nome: String, acao: () -> Void
    var body: some View {
        Button(action: acao) { Image(systemName: icone).font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.texto).frame(width: 54, height: 54).contentShape(Circle()) }
            .buttonStyle(.plain).vidro(27).accessibilityLabel(nome)
    }
}

struct Escolha<T: Hashable>: View {
    let opcoes: [(T, String)]
    @Binding var valor: T
    @Namespace private var espaco
    var body: some View {
        HStack(spacing: 0) {
            ForEach(opcoes, id: \.0) { o in
                Button { withAnimation(.snappy(duration: 0.25)) { valor = o.0 } } label: {
                    Text(o.1).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(valor == o.0 ? Color.inverso : .texto)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background { if valor == o.0 { Capsule().fill(Color.texto).matchedGeometryEffect(id: "escolhida", in: espaco) } }.contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(valor == o.0 ? .isSelected : [])
            }
        }.padding(4).background(Color.texto.opacity(0.10), in: Capsule())
    }
}

struct Numero: View {
    let valor: String, nome: String
    var body: some View {
        VStack(spacing: 1) {
            Text(valor).font(.system(size: 26, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(nome).font(.footnote).foregroundStyle(Color.apagado).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity)
    }
}

/// A seta da manobra, desenhada pelo ângulo real da curva e ajustada para ocupar o espaço todo.
struct Seta: Shape {
    var angulo: Int
    func path(in q: CGRect) -> Path {
        var linha = Path(), fim = CGPoint(x: 0, y: -0.45), a: CGFloat = 0
        linha.move(to: CGPoint(x: 0, y: 1))
        if abs(angulo) > 160 { // retorno
            let s: CGFloat = angulo > 0 ? 1 : -1
            linha.addLine(to: .zero)
            linha.addCurve(to: CGPoint(x: s * 0.8, y: 0), control1: CGPoint(x: 0, y: -0.53), control2: CGPoint(x: s * 0.8, y: -0.53))
            fim = CGPoint(x: s * 0.8, y: 0.3); a = .pi
        } else if angulo != 0 {
            a = CGFloat(max(-135, min(135, angulo))) * .pi / 180 // mais fechada que isso, a ponta encostaria na haste
            let d = CGPoint(x: sin(a), y: -cos(a)), g = abs(angulo), l: CGFloat = g < 100 ? 0.62 : g < 118 ? 0.74 : 0.98, r = min(0.24 * tan(abs(a) / 2), l * 0.6)
            linha.addLine(to: CGPoint(x: 0, y: r))
            linha.addQuadCurve(to: CGPoint(x: d.x * r, y: d.y * r), control: .zero)
            fim = CGPoint(x: d.x * l, y: d.y * l)
        }
        linha.addLine(to: fim)
        func v(_ giro: CGFloat, _ k: CGFloat) -> CGPoint { CGPoint(x: fim.x + sin(a + giro) * k, y: fim.y - cos(a + giro) * k) }
        var ponta = Path()
        ponta.move(to: v(0, 0.42)); ponta.addLine(to: v(2.05, 0.40)); ponta.addLine(to: v(-2.05, 0.40)); ponta.closeSubpath()
        // Unir de verdade: só sobrepor deixava um buraco onde a ponta cobre a haste.
        let p = linha.strokedPath(StrokeStyle(lineWidth: 0.27, lineCap: .round, lineJoin: .round)).union(ponta).union(ponta.strokedPath(StrokeStyle(lineWidth: 0.07, lineJoin: .round)))
        let b = p.boundingRect, e = min(q.width / b.width, q.height / b.height, q.height / 1.75)
        return p.applying(CGAffineTransform(translationX: q.midX, y: q.midY).scaledBy(x: e, y: e).translatedBy(x: -b.midX, y: -b.midY))
    }
}

struct Manobra: View {
    let p: Pacote
    var body: some View {
        switch p.tipo {
        case .chegada: Image(systemName: "flag.checkered").resizable().scaledToFit().padding(8)
        case .rotatoria:
            ZStack {
                Image(systemName: "arrow.triangle.2.circlepath").resizable().scaledToFit().padding(4).fontWeight(.semibold)
                Text(p.saida > 0 ? "\(p.saida)" : "").font(.system(size: 20, weight: .heavy))
            }
        default: Seta(angulo: p.angulo)
        }
    }
}

/// Miniatura do caminho.
struct Risco: View {
    let trechos: [[Ponto]]
    var espessura: CGFloat = 2.5
    var body: some View {
        Canvas { g, t in
            let todos = trechos.flatMap { $0 }
            guard let a = todos.first else { return }
            let k = cos(a.lat * .pi / 180), xs = todos.map { $0.lon * k }, ys = todos.map(\.lat)
            let x0 = xs.min()!, x1 = xs.max()!, y0 = ys.min()!, y1 = ys.max()!, folga = espessura * 1.5
            let e = min((t.width - 2 * folga) / max(x1 - x0, 1e-6), (t.height - 2 * folga) / max(y1 - y0, 1e-6))
            for l in trechos {
                var p = Path()
                for (i, o) in l.enumerated() where i % max(1, l.count / 200) == 0 || i == l.count - 1 {
                    let q = CGPoint(x: t.width / 2 + (o.lon * k - (x0 + x1) / 2) * e, y: t.height / 2 - (o.lat - (y0 + y1) / 2) * e)
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                g.stroke(p, with: .color(.rota), style: StrokeStyle(lineWidth: espessura, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

enum Data_ {
    static func f(_ modelo: String, _ d: Date) -> String {
        let x = DateFormatter()
        x.locale = Locale(identifier: "pt_BR"); x.dateFormat = modelo
        let s = x.string(from: d).replacingOccurrences(of: ".", with: "")
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}
