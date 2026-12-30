import SwiftUI
import Nucleo

/// Durante a viagem: a manobra em cima, os números embaixo e poucos botões, todos grandes.
struct TelaRota: View {
    @EnvironmentObject private var c: Central
    @Binding var seguindo: Bool
    let toques: Int, verInteira: () -> Void
    @Binding var topo: CGFloat
    @Binding var base: CGFloat
    @State private var marcar = false
    @State private var sair = false

    private var k: Cerebro { c.cerebro }
    private var p: Pacote { k.ultimo ?? Pacote() }

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 8) {
                if !k.livre { manobra }
                if p.aviso != .nenhum && !k.pausada { aviso }
                if !k.recadoAtual.isEmpty { faixa(k.recadoAtual) }
            }.mede { topo = $0 }
            Spacer()
            HStack(alignment: .bottom) {
                if !k.pausada {
                    VStack(spacing: -2) { Text("\(k.kmh)").font(.system(size: 32, weight: .bold)).monospacedDigit(); Text("km/h").font(.caption).foregroundStyle(p.acimaDoLimite ? .white : Color.apagado) }
                        .foregroundStyle(p.acimaDoLimite ? .white : Color.texto).frame(width: 84, height: 84)
                        .background { if p.acimaDoLimite { RoundedRectangle(cornerRadius: 42).fill(Color(UIColor(0xD92D20))) } }.vidro(42)
                }
                Spacer()
                VStack(spacing: 10) {
                    if !seguindo { Redondo(icone: "location.fill", nome: "Seguir a moto") { seguindo = true } } else if !k.livre { Redondo(icone: "map.fill", nome: "Ver a rota inteira", acao: verInteira) }
                    Redondo(icone: "plus", nome: "Marcar ou pedir") { marcar = true }
                }
            }
            painel.mede { base = $0 }
        }.padding(.horizontal, 12).padding(.vertical, 6)
            .task(id: toques) { // volta sozinho para a moto, mas só andando e um tempo depois do último toque
                guard !seguindo else { return }
                try? await Task.sleep(for: .seconds(15))
                while !Task.isCancelled && (k.kmh < 5 || k.pausada) { try? await Task.sleep(for: .seconds(2)) }
                if !Task.isCancelled { seguindo = true }
            }
            .sheet(isPresented: $marcar) { Marcar().environmentObject(c).presentationDetents([.height(k.livre ? 330 : 430)]).presentationDragIndicator(.visible).preferredColorScheme(c.noite ? .dark : .light) }
            .confirmationDialog(k.livre ? "Encerrar o passeio?" : "Encerrar a rota?", isPresented: $sair, titleVisibility: .visible) { Button("Encerrar", role: .destructive) { k.encerrar() }; Button("Continuar", role: .cancel) {} }
    }

    private func faixa(_ t: String) -> some View { Text(t).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center).padding(.horizontal, 18).padding(.vertical, 11).vidro(21) }

    @ViewBuilder private var manobra: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                switch p.estado {
                case .navegando:
                    Manobra(p: p).frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Texto.distancia(p.metros)).font(.system(size: 42, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        Text(p.rua.isEmpty ? "Siga a rota" : p.rua).font(.title3.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
                    }
                case .foraDaRota:
                    Image(systemName: "location.north.fill").font(.system(size: 40, weight: .bold)).foregroundStyle(Color.ambar).rotationEffect(.degrees(Double(p.angulo))).frame(width: 64, height: 64)
                    dois("Rota a \(Texto.distancia(max(30, p.metros)))", "Sem internet para recalcular. Siga a seta.")
                case .pausado: icone("pause.fill"); dois("Rota pausada", p.rua.isEmpty ? "O GPS descansa até você continuar" : k.temDepois ? "Você está no posto" : "Volta sozinha quando você andar")
                case .recalculando: ProgressView().controlSize(.large).frame(width: 64, height: 64); dois("Recalculando", "Procurando outro caminho")
                case .semGps: icone("location.slash.fill"); dois("Sem sinal de GPS", "Procurando satélites")
                case .chegou: icone("flag.checkered"); dois("Você chegou", "")
                default: icone("location.fill"); dois("Preparando", "")
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 20).padding(.vertical, 14)
            if p.estado == .navegando, let t = p.tipo2, t != .chegada {
                Divider().padding(.horizontal, 20)
                HStack(spacing: 10) {
                    Text("Depois").foregroundStyle(Color.apagado)
                    if t == .rotatoria { Image(systemName: "arrow.triangle.2.circlepath") } else { Seta(angulo: p.angulo2).frame(width: 26, height: 26) }
                    Text("em \(Texto.distancia(max(30, p.metros2)))").monospacedDigit()
                }.font(.subheadline.weight(.semibold)).padding(.horizontal, 20).padding(.vertical, 9)
            }
        }.vidro(32).accessibilityElement(children: .combine)
    }

    private func icone(_ n: String) -> some View { Image(systemName: n).font(.system(size: 36, weight: .bold)).frame(width: 64, height: 64) }
    private func dois(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(a).font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.8); if !b.isEmpty { Text(b).font(.subheadline).foregroundStyle(Color.apagado).lineLimit(2) } }
    }

    private var aviso: some View {
        HStack(spacing: 10) {
            Image(systemName: p.aviso == .radar ? "camera.fill" : p.aviso == .policia ? "shield.fill" : "exclamationmark.triangle.fill")
            Text("\(p.aviso.nome) em \(Texto.distancia(max(30, p.avisoMetros)))").monospacedDigit()
            if p.avisoLimite > 0 { Text("\(p.avisoLimite)").font(.headline.weight(.heavy)).foregroundStyle(.black).frame(width: 36, height: 36).background(.white, in: Circle()).overlay(Circle().strokeBorder(Color(UIColor(0xD92D20)), lineWidth: 4)) }
        }.font(.headline).foregroundStyle(p.acimaDoLimite ? .white : Color.sobreAmbar).padding(.leading, 18).padding(.trailing, p.avisoLimite > 0 ? 8 : 18).frame(minHeight: 50)
            .background(p.acimaDoLimite ? Color(UIColor(0xD92D20)) : .ambar, in: Capsule())
    }

    private var painel: some View {
        VStack(spacing: 12) {
            Text(k.viagem?.simulada ?? false ? "Simulação" : k.livre || k.mapaSituacao.isEmpty || !c.transmissor.conectado ? c.relogioTexto : k.mapaSituacao.hasPrefix("Mapa completo") ? "Relógio conectado, com o mapa completo" : k.mapaSituacao).font(.footnote).foregroundStyle(Color.apagado).lineLimit(1)
            HStack {
                if k.livre {
                    Numero(valor: Texto.km(k.gravador?.p.metros ?? 0), nome: "km rodados")
                    Numero(valor: Texto.relogio(k.gravador?.p.andando ?? 0), nome: "andando")
                    Numero(valor: "\(Int((k.gravador?.p.maxima ?? 0) * 3.6))", nome: "máxima, km/h")
                } else {
                    Numero(valor: Texto.hora(p.chegada), nome: "chegada")
                    Numero(valor: minutos, nome: "minutos")
                    Numero(valor: Texto.km(Double(p.restante)), nome: "km")
                }
            }
            HStack(spacing: 10) {
                Button { k.pausar(!k.pausada) } label: { Label(k.pausada ? "Continuar" : "Pausar", systemImage: k.pausada ? "play.fill" : "pause.fill") }.buttonStyle(Largo())
                Button { sair = true } label: { Label("Sair", systemImage: "xmark") }.buttonStyle(Largo(tipo: .perigo)).frame(width: 128)
            }
        }.padding(16).vidro(32)
    }

    private var minutos: String { guard let r = k.motor?.rota, r.total > 0 else { return "0" }; return "\(max(1, Int((r.segundos * Double(p.restante) / r.total / 60).rounded(.up))))" }
}

/// Marcar algo onde a moto está, ou pedir posto e desvio. Um toque só.
struct Marcar: View {
    @EnvironmentObject private var c: Central
    @Environment(\.dismiss) private var fechar
    private let colunas = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Marcar aqui").font(.title3.bold())
            LazyVGrid(columns: colunas, spacing: 10) {
                marca("Radar", "camera.fill", .radar); marca("Lombada", "chevron.up.2", .lombada); marca("Buraco", "circle.dotted", .buraco)
                marca("Polícia", "shield.fill", .policia); marca("Atenção", "exclamationmark.triangle.fill", .ponto)
                botao("Salvar lugar", "star.fill") { if let a = c.cerebro.aqui { c.cofre.salvar(Lugar(nome: "Lugar de " + Data_.f("dd/MM HH:mm:ss", Date()), onde: a.onde)); return "Lugar salvo" }; return "Sem sinal de GPS" }
            }
            if !c.cerebro.livre {
                Text("Mudar o caminho").font(.title3.bold())
                HStack(spacing: 10) {
                    botao("Posto mais perto", "fuelpump.fill") { c.cerebro.buscarPosto(); return nil }
                    botao("Rua interditada", "road.lanes") { c.cerebro.interditar(); return nil }
                }
            }
        }.padding(18).padding(.top, 10).foregroundStyle(Color.texto)
    }
    private func marca(_ n: String, _ i: String, _ t: Pacote.Aviso) -> some View {
        botao(n, i) { guard let a = c.cerebro.aqui else { return "Sem sinal de GPS" }; c.cerebro.marcar(Marca(tipo: t.rawValue, onde: a.onde, limite: 0, rumo: a.rumo)); return "\(n): marcado" }
    }
    private func botao(_ n: String, _ i: String, _ f: @escaping () -> String?) -> some View {
        Button { if let r = f() { c.cerebro.responder(r) }; fechar() } label: {
            VStack(spacing: 8) { Image(systemName: i).font(.system(size: 24, weight: .semibold)).frame(height: 28); Text(n).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75) }
                .frame(maxWidth: .infinity).frame(height: 88).background(Color.texto.opacity(0.10), in: RoundedRectangle(cornerRadius: 20, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
