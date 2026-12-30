import SwiftUI
import Nucleo

@main
struct CopilotoApp: App {
    @StateObject private var central = Central()
    @Environment(\.scenePhase) private var fase
    var body: some Scene {
        WindowGroup {
            Raiz().environmentObject(central).environment(\.locale, Locale(identifier: "pt_BR")).tint(.rota)
                .preferredColorScheme(central.noite ? .dark : .light)
                .onAppear { central.comecar(); Cena.montar(central) }
                .onChange(of: fase) { _, f in if f != .inactive { central.apareceu(f == .active) } }
        }
    }
}

/// A tela única: o mapa embaixo e os painéis em cima.
struct Raiz: View {
    enum Passo: Equatable { case inicio, busca(String?), alfinete(String?), previa(Lugar) }
    @EnvironmentObject private var c: Central
    @State private var passo = Passo.inicio
    @State private var passeios = false
    @State private var ajustes = false
    @State private var resumo: Resumido?
    @State private var caminhos: [Rota] = []
    @State private var escolhido = 0
    @State private var centro = Ponto(-5.09, -42.80)
    @State private var seguindo = true
    @State private var toques = 0
    @State private var inteira = 0
    @State private var topo: CGFloat = 80
    @State private var base: CGFloat = 260
    struct Resumido: Identifiable { let id: String }

    var body: some View {
        ZStack {
            mapa.ignoresSafeArea()
            Group {
                if c.cerebro.viagem != nil { TelaRota(seguindo: $seguindo, toques: toques, verInteira: { seguindo = false; toques += 1; inteira += 1 }, topo: $topo, base: $base) }
                else {
                    switch passo {
                    case .inicio: Inicio(seguindo: $seguindo, base: $base, abrir: { passo = $0 }, passeios: { passeios = true }, ajustes: { ajustes = true })
                    case .busca(let alvo): Busca(alvo: alvo, voltar: { passo = .inicio }, alfinete: { passo = .alfinete(alvo) }) { escolher($0, alvo) }
                    case .alfinete(let alvo): Alfinete(centro: centro, voltar: { passo = .busca(alvo) }) { escolher($0, alvo) }
                    case .previa(let l): Previa(lugar: l, caminhos: $caminhos, escolhido: $escolhido, topo: $topo, base: $base, voltar: { caminhos = []; passo = .inicio; seguindo = true })
                    }
                }
            }
            if case .alfinete = passo, c.cerebro.viagem == nil {
                Image(systemName: "mappin").font(.system(size: 44, weight: .bold)).foregroundStyle(Color.rota).shadow(radius: 4).offset(y: -22).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .foregroundStyle(Color.texto)
        .fullScreenCover(isPresented: $passeios) { TelaPasseios().environmentObject(c).preferredColorScheme(c.noite ? .dark : .light) }
        .sheet(isPresented: $ajustes) { TelaAjustes().environmentObject(c).preferredColorScheme(c.noite ? .dark : .light) }
        .fullScreenCover(item: $resumo) { r in NavigationStack { TelaResumo(id: r.id, fechar: { resumo = nil }) }.environmentObject(c).preferredColorScheme(c.noite ? .dark : .light) }
        .onChange(of: c.cerebro.passeioPronto) { _, id in if let id, c.cerebro.viagem == nil { c.cerebro.passeioPronto = nil; resumo = Resumido(id: id) } }
        .onChange(of: c.cerebro.viagem == nil) { _, acabou in seguindo = true; if !acabou { caminhos = []; passo = .inicio } }
        .task { if Cena.inteira { try? await Task.sleep(for: .seconds(18)); seguindo = false; toques += 1; inteira += 1 } }
        .onAppear { Cena.abrir(c, passo: { passo = $0 }, passeios: { passeios = true }, ajustes: { ajustes = true }, resumo: { resumo = Resumido(id: $0) }) }
    }

    private func escolher(_ l: Lugar, _ alvo: String?) {
        if let nome = alvo { c.cofre.salvar(Lugar(nome: nome, onde: l.onde)); c.cerebro.responder("\(nome) salvo"); passo = .inicio; return }
        c.cofre.lembrar(l)
        caminhos = []; escolhido = 0
        passo = .previa(l)
    }

    private var mapa: some View {
        var q = Quadro()
        let k = c.cerebro!
        q.topo = topo; q.base = base; q.inteira = inteira; q.avisos = k.avisos
        if let v = k.viagem {
            q.eu = v.livre ? k.posicao ?? c.leitura?.onde : k.posicao
            q.rumo = v.livre || k.motor?.fora ?? false ? k.rumo : k.ultimo?.rumo ?? 0
            q.kmh = k.kmh
            q.seguir = seguindo ? .direcao : .nao
            if let r = v.rota, !v.livre {
                q.caminhos = [r]; q.destino = r.pontos.last
                if let u = k.ultimo, u.estado == .navegando, u.tipo != .chegada, r.manobras.indices.contains(u.manobra) { q.curva = r.manobras[u.manobra].posicao }
            }
        } else {
            q.eu = c.leitura?.onde; q.rumo = Int(c.leitura?.rumo ?? 0)
            if case .previa(let l) = passo { q.caminhos = caminhos; q.escolhido = escolhido; q.destino = l.onde } else if passo == .inicio && seguindo { q.seguir = .norte }
        }
        return Mapa(q: q, mexeu: { seguindo = false; toques += 1 }, segurou: c.cerebro.viagem == nil && passo == .inicio ? { p in Task { let n = await c.nome(p); escolher(Lugar(nome: n, onde: p), nil) } } : nil, centro: { p in DispatchQueue.main.async { centro = p } })
    }
}

/// Mede quanto do mapa um painel cobre.
extension View {
    func mede(_ f: @escaping (CGFloat) -> Void) -> some View {
        background(GeometryReader { g in Color.clear.onAppear { f(g.size.height) }.onChange(of: g.size.height) { _, h in f(h) } })
    }
}

struct Inicio: View {
    @EnvironmentObject private var c: Central
    @Binding var seguindo: Bool
    @Binding var base: CGFloat
    let abrir: (Raiz.Passo) -> Void, passeios: () -> Void, ajustes: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Circle().fill(c.transmissor.conectado ? Color.verde : .apagado).frame(width: 9, height: 9)
                    Text(c.cerebro.recadoAtual.isEmpty ? c.relogioTexto : c.cerebro.recadoAtual).font(.subheadline.weight(.semibold))
                }.padding(.horizontal, 16).frame(height: 42).vidro(21)
                Spacer()
            }
            Spacer()
            HStack { Spacer(); if !seguindo { Redondo(icone: "location.fill", nome: "Voltar para onde estou") { seguindo = true }.transition(.opacity) } }
            VStack(spacing: 14) {
                Button { abrir(.busca(nil)) } label: {
                    HStack(spacing: 12) { Image(systemName: "magnifyingglass").fontWeight(.semibold); Text("Para onde?").font(.title3.weight(.semibold)); Spacer() }
                        .padding(.horizontal, 18).frame(height: 56).background(Color.texto.opacity(0.12), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain)
                HStack(spacing: 10) { atalho("Casa", "house.fill"); atalho("Trabalho", "briefcase.fill") }
                HStack {
                    acao("Só rodar", "motorcycle.fill") { c.cerebro.rodar() }
                    acao("Passeios", "chart.bar.fill", passeios)
                    acao("Ajustes", "slider.horizontal.3", ajustes)
                }
            }.padding(16).vidro(32).mede { base = $0 }
        }.padding(.horizontal, 12).padding(.vertical, 6)
            .animation(.easeOut(duration: 0.2), value: seguindo)
    }

    private func atalho(_ nome: String, _ icone: String) -> some View {
        let l = c.cofre.lugar(nome)
        return Button { abrir(l.map { .previa($0) } ?? .busca(nome)) } label: {
            HStack(spacing: 10) {
                Image(systemName: icone).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.sobreAmbar).frame(width: 40, height: 40).background(Color.ambar, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(nome).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    Text(l == nil ? "Cadastrar" : distancia(l!)).font(.footnote).foregroundStyle(Color.apagado).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(10).background(Color.texto.opacity(0.08), in: RoundedRectangle(cornerRadius: 22, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func distancia(_ l: Lugar) -> String { c.leitura.map { Texto.km(Ponto.metros($0.onde, l.onde)) + " km" } ?? "Salvo" }

    private func acao(_ nome: String, _ icone: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            VStack(spacing: 6) {
                Image(systemName: icone).font(.system(size: 20, weight: .semibold)).frame(width: 54, height: 54).background(Color.texto.opacity(0.12), in: Circle())
                Text(nome).font(.footnote.weight(.semibold)).lineLimit(1)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct Busca: View {
    @EnvironmentObject private var c: Central
    let alvo: String?, voltar: () -> Void, alfinete: () -> Void, escolheu: (Lugar) -> Void
    @State private var texto = Cena.busca
    @State private var daqui: [Lugar] = []
    @State private var daApple: [Lugar] = []
    @State private var buscando = false
    @FocusState private var foco: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button(action: voltar) { Image(systemName: "chevron.left").font(.title3.weight(.semibold)).frame(width: 40, height: 44).contentShape(Rectangle()) }.accessibilityLabel("Voltar")
                TextField(alvo.map { "Endereço de \($0.lowercased())" } ?? "Para onde?", text: $texto).font(.title3).focused($foco).submitLabel(.search).autocorrectionDisabled()
                if buscando { ProgressView() } else if !texto.isEmpty { Button { texto = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.apagado).frame(width: 40, height: 44) }.accessibilityLabel("Limpar") }
            }.padding(.horizontal, 10).frame(height: 58).background(Color.texto.opacity(0.12), in: Capsule()).padding(.horizontal, 14).padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if texto.isEmpty {
                        if !c.cofre.lugares.isEmpty { titulo("Salvos"); ForEach(c.cofre.lugares) { linha($0, $0.nome == "Casa" ? "house" : $0.nome == "Trabalho" ? "briefcase" : "star") } }
                        if !c.cofre.recentes.isEmpty { titulo("Recentes"); ForEach(c.cofre.recentes) { linha($0, "clock") } }
                    }
                    ForEach(lista) { linha($0, "mappin.circle") }
                    if !texto.isEmpty && lista.isEmpty && !buscando { Text("Nada encontrado. Você pode marcar o lugar no mapa.").foregroundStyle(Color.apagado).padding(18) }
                    Button(action: alfinete) { conteudo("Marcar no mapa", "Coloque o alfinete no lugar exato", "mappin.and.ellipse", nil, .rota) }.buttonStyle(.plain)
                }.padding(.bottom, 30)
            }.scrollDismissesKeyboard(.immediately)
        }
        .background(Color.fundo.opacity(0.9)).background(.ultraThinMaterial)
        .onAppear { foco = Cena.busca.isEmpty }
        .task(id: texto) {
            let t = Rede.coordenadas(texto).map { [Lugar(nome: texto, onde: $0)] }
            daqui = t ?? c.enderecos?.buscar(texto, perto: c.leitura?.onde, quantos: 8) ?? []
            daApple = []
            guard t == nil, texto.count > 2 else { buscando = false; return }
            buscando = true
            try? await Task.sleep(for: .milliseconds(450)) // espera parar de digitar
            if Task.isCancelled { return }
            let l = await c.buscarNaApple(texto)
            if Task.isCancelled { return }
            daApple = l; buscando = false
        }
    }

    /// Primeiro os da lista do app, que são daqui; depois os da Apple que ainda não apareceram.
    private var lista: [Lugar] { daqui.prefix(daApple.isEmpty ? 8 : 4) + daApple.filter { a in !daqui.prefix(4).contains { $0.nome == a.nome || $0.curto == a.curto && Ponto.metros($0.onde, a.onde) < 400 } } }

    private func titulo(_ t: String) -> some View { Text(t).font(.subheadline).foregroundStyle(Color.apagado).padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 4) }
    private func linha(_ l: Lugar, _ icone: String) -> some View {
        let km = c.leitura.map { Ponto.metros($0.onde, l.onde) }
        return Button { foco = false; escolheu(l) } label: { conteudo(l.curto, l.resto, icone, km.map { Texto.distancia(max(30, Int($0))) }, .texto) }.buttonStyle(.plain)
    }
    private func conteudo(_ a: String, _ b: String, _ icone: String, _ km: String?, _ cor: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icone).font(.title3).foregroundStyle(cor).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(a).font(.headline).lineLimit(1)
                if !b.isEmpty { Text(b).font(.subheadline).foregroundStyle(Color.apagado).lineLimit(1) }
            }
            Spacer(minLength: 8)
            if let km { Text(km).font(.subheadline).foregroundStyle(Color.apagado).monospacedDigit() }
        }.padding(.horizontal, 20).padding(.vertical, 11).contentShape(Rectangle())
    }
}

struct Alfinete: View {
    @EnvironmentObject private var c: Central
    let centro: Ponto, voltar: () -> Void, escolheu: (Lugar) -> Void
    @State private var nome = "Mova o mapa até o lugar"
    var body: some View {
        VStack {
            HStack { Redondo(icone: "chevron.left", nome: "Voltar", acao: voltar); Spacer() }
            Spacer()
            VStack(spacing: 14) {
                Text(nome).font(.headline).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                Button("Usar este lugar") { escolheu(Lugar(nome: nome, onde: centro)) }.buttonStyle(Largo())
            }.padding(18).vidro(32)
        }.padding(12)
            .task(id: "\(centro.lat),\(centro.lon)") { try? await Task.sleep(for: .milliseconds(500)); if !Task.isCancelled { let n = await c.nome(centro); if !Task.isCancelled { nome = n } } }
    }
}

struct Previa: View {
    @EnvironmentObject private var c: Central
    let lugar: Lugar
    @Binding var caminhos: [Rota]
    @Binding var escolhido: Int
    @Binding var topo: CGFloat
    @Binding var base: CGFloat
    let voltar: () -> Void
    @State private var problema: String?
    @State private var tentativa = 0
    @State private var salvando = false
    @State private var nome = ""

    var body: some View {
        VStack {
            HStack(spacing: 6) {
                Button(action: voltar) { Image(systemName: "chevron.left").font(.title3.weight(.semibold)).frame(width: 40, height: 44).contentShape(Rectangle()) }.accessibilityLabel("Voltar")
                Text(lugar.curto).font(.headline).lineLimit(1)
                Spacer()
            }.padding(.horizontal, 8).frame(height: 54).vidro(27).mede { topo = $0 }
            Spacer()
            VStack(spacing: 10) {
                if let p = problema {
                    Text(p).font(.headline).multilineTextAlignment(.center).padding(.vertical, 8)
                    Button("Tentar de novo") { tentativa += 1 }.buttonStyle(Largo())
                } else if caminhos.isEmpty {
                    HStack(spacing: 12) { ProgressView(); Text("Calculando os caminhos...").font(.headline) }.frame(height: 72)
                } else {
                    ForEach(caminhos.indices, id: \.self) { i in cartao(i) }
                    Text("O mapa da rota inteira vai para o relógio e funciona sem internet.").font(.footnote).foregroundStyle(Color.apagado).frame(maxWidth: .infinity, alignment: .leading)
                    Button { ir(false) } label: { Label("Navegar", systemImage: "location.north.fill") }.buttonStyle(Largo())
                    HStack(spacing: 10) {
                        Button("Simular") { ir(true) }.buttonStyle(Largo(tipo: .leve))
                        Button("Salvar lugar") { nome = lugar.curto; salvando = true }.buttonStyle(Largo(tipo: .leve))
                    }
                }
            }.padding(14).vidro(32).mede { base = $0 }
        }.padding(.horizontal, 12).padding(.vertical, 6)
            .alert("Salvar lugar", isPresented: $salvando) {
                TextField("Nome", text: $nome)
                Button("Salvar") { if !nome.trimmingCharacters(in: .whitespaces).isEmpty { c.cofre.salvar(Lugar(nome: nome, onde: lugar.onde)) } }
                Button("Casa") { c.cofre.salvar(Lugar(nome: "Casa", onde: lugar.onde)) }
                Button("Trabalho") { c.cofre.salvar(Lugar(nome: "Trabalho", onde: lugar.onde)) }
                Button("Cancelar", role: .cancel) {}
            }
            .task(id: tentativa) {
                problema = nil
                guard let l = await c.localizar() else { problema = c.podeGps ? "Sem sinal de GPS. Vá para um lugar aberto." : "Permita a localização: Ajustes do iPhone, Copiloto, Localização."; return }
                do {
                    let r = try await c.cerebro.rede.caminhos(l.onde, lugar.onde)
                    for x in r { Avisos.colocar(c.cerebro.avisos, x) }
                    escolhido = 0; caminhos = r
                    if Cena.simular { ir(true) }
                } catch { if !Task.isCancelled { problema = "Não consegui calcular. Confira a internet." } }
            }
    }

    private func ir(_ simular: Bool) { guard caminhos.indices.contains(escolhido) else { return }; c.cerebro.iniciar(caminhos[escolhido], destino: lugar.onde, simular: simular) }

    private func cartao(_ i: Int) -> some View {
        let r = caminhos[i], radares = r.avisos.filter { $0.tipo == .radar }.count, outros = r.avisos.count - radares
        let avisos = [radares > 0 ? "\(radares) radar\(radares > 1 ? "es" : "")" : "", outros > 0 ? "\(outros) aviso\(outros > 1 ? "s" : "")" : ""].filter { !$0.isEmpty }.joined(separator: " e ")
        return Button { escolhido = i } label: {
            HStack(spacing: 14) {
                Text("\(max(1, Int((r.segundos / 60).rounded()))) min").font(.title2.bold()).monospacedDigit().frame(minWidth: 84, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(i == 0 ? "Mais rápida" : "Alternativa").font(.headline)
                    Text(Texto.km(r.total) + " km, " + (avisos.isEmpty ? "sem avisos" : avisos)).font(.subheadline).foregroundStyle(Color.apagado).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 16).padding(.vertical, 11)
                .background(Color.texto.opacity(i == escolhido ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(i == escolhido ? Color.rota : .clear, lineWidth: 2)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(i == escolhido ? .isSelected : [])
    }
}
