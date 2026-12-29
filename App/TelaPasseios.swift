import Charts
import MapKit
import PhotosUI
import SwiftUI
import Nucleo

struct TelaPasseios: View {
    @EnvironmentObject private var c: Central
    @Environment(\.dismiss) private var fechar
    @State private var periodo = Cena.periodo
    @State private var atras = 0
    @State private var lista: [Passeio] = []
    @State private var barra: Int?
    @State private var conta = Conta([], .semana, 0, Date())

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Escolha(opcoes: [(.semana, "Semana"), (.mes, "Mês"), (.ano, "Ano"), (.tudo, "Tudo")], valor: $periodo)
                    totais
                    if periodo == .tudo && conta.quantos > 0 { recordes }
                    if conta.passeios.isEmpty {
                        Text(lista.isEmpty ? "Nenhum passeio ainda. Toque em \"Só rodar\" ou siga uma rota: cada saída é gravada sozinha, e o resumo aparece quando você encerrar." : "Nenhum passeio neste período.").foregroundStyle(Color.apagado).padding(.horizontal, 4)
                    } else {
                        Text("\(conta.passeios.count) passeio\(conta.passeios.count == 1 ? "" : "s")").font(.subheadline).foregroundStyle(Color.apagado).padding(.horizontal, 18)
                        LazyVStack(spacing: 0) {
                            ForEach(conta.passeios) { p in
                                NavigationLink { TelaResumo(id: p.id) } label: { linha(p) }.buttonStyle(.plain)
                                if p.id != conta.passeios.last?.id { Divider().padding(.leading, 76) }
                            }
                        }.cartao()
                    }
                }.padding(.horizontal, 16).padding(.bottom, 30)
            }
            .background(Color.fundo).foregroundStyle(Color.texto).navigationTitle("Passeios")
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button { fechar() } label: { Image(systemName: "chevron.left").fontWeight(.semibold) }.accessibilityLabel("Voltar") } }
            .onAppear { lista = c.cofre.passeios(menos: c.cerebro.gravador?.p.id); contar() }
            .onChange(of: periodo) { atras = 0; barra = nil; contar() }
            .onChange(of: atras) { barra = nil; contar() }
        }
    }

    private func contar() { conta = Conta(lista, periodo, atras, Date()) }

    private var totais: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(conta.titulo).font(.headline)
                Spacer()
                if periodo != .tudo {
                    seta("chevron.left", "Período anterior", conta.barras.isEmpty) { atras += 1 }
                    seta("chevron.right", "Próximo período", atras == 0) { atras -= 1 }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) { Text(Texto.km(conta.metros)).font(.system(size: 54, weight: .bold)).monospacedDigit(); Text("km").font(.title2.weight(.semibold)).foregroundStyle(Color.apagado) }
            HStack(alignment: .top) {
                dado("\(conta.quantos)", conta.quantos == 1 ? "passeio" : "passeios"); dado(Texto.tempo(conta.andando), "andando"); dado("\(conta.andando < 1 ? 0 : Int((conta.metros / conta.andando * 3.6).rounded()))", "km/h em média")
            }
            if !conta.barras.isEmpty { grafico }
        }.padding(18).cartao(26)
    }

    private func seta(_ i: String, _ n: String, _ fim: Bool, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: i).font(.subheadline.weight(.bold)).frame(width: 44, height: 44).background(Color.texto.opacity(0.10), in: Circle()) }.buttonStyle(.plain).disabled(fim).opacity(fim ? 0.35 : 1).accessibilityLabel(n)
    }
    private func dado(_ v: String, _ n: String) -> some View { VStack(alignment: .leading, spacing: 1) { Text(v).font(.title3.bold()).monospacedDigit(); Text(n).font(.footnote).foregroundStyle(Color.apagado) }.frame(maxWidth: .infinity, alignment: .leading) }

    private var grafico: some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart(conta.barras) { b in
                BarMark(x: .value("Dia", b.id), y: .value("km", b.metros / 1000), width: periodo == .mes ? .fixed(6.5) : .ratio(0.55))
                    .foregroundStyle(Color.rota.opacity(barra == nil || barra == b.id ? 1 : 0.4)).clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
            }
            .chartXScale(domain: -0.6...(Double(conta.barras.count) - 0.4))
            .chartYScale(domain: 0...max(1, (conta.barras.map(\.metros).max() ?? 0) / 1000 * 1.1))
            .chartXAxis { AxisMarks(values: conta.barras.filter { !$0.eixo.isEmpty }.map(\.id)) { v in AxisValueLabel { if let i = v.as(Int.self), conta.barras.indices.contains(i) { Text(conta.barras[i].eixo).font(.caption).foregroundStyle(Color.apagado) } } } }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine().foregroundStyle(Color.texto.opacity(0.14)); AxisValueLabel { if let k = v.as(Double.self) { Text(Texto.virgula(k, k == k.rounded() ? 0 : 1) + (v.index == v.count - 1 ? " km" : "")).font(.caption).foregroundStyle(Color.apagado) } } } }
            .chartXSelection(value: Binding(get: { barra }, set: { if let n = $0 { barra = min(max(0, n), conta.barras.count - 1) } }))
            .frame(height: 150)
            Text(barra.flatMap { conta.barras.indices.contains($0) ? "\(conta.barras[$0].nome.prefix(1).uppercased() + conta.barras[$0].nome.dropFirst()): \(Texto.km(conta.barras[$0].metros)) km" : nil } ?? (conta.metros > 0 ? "Toque numa barra para ver o \(periodo == .ano ? "mês" : "dia")" : " ")).font(.footnote).foregroundStyle(Color.apagado)
        }
    }

    private var recordes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recordes").font(.subheadline).foregroundStyle(Color.apagado).padding(.horizontal, 18)
            VStack(spacing: 0) {
                if let p = conta.maior { NavigationLink { TelaResumo(id: p.id) } label: { recorde("motorcycle", "Maior passeio", Texto.km(p.metros) + " km", p.inicio, true) }.buttonStyle(.plain); Divider().padding(.leading, 60) }
                if let p = conta.demorado { NavigationLink { TelaResumo(id: p.id) } label: { recorde("clock", "Mais tempo andando", Texto.tempo(p.andando), p.inicio, true) }.buttonStyle(.plain); Divider().padding(.leading, 60) }
                if let d = conta.melhorDia { recorde("star", "Dia com mais quilômetros", Texto.km(d.metros) + " km", d.dia, false) }
            }.cartao()
        }
    }
    private func recorde(_ i: String, _ a: String, _ b: String, _ d: Date, _ abre: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: i).font(.title3).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) { Text(a).font(.headline); Text("\(b), \(Data_.f("d 'de' MMMM 'de' yyyy", d))").font(.subheadline).foregroundStyle(Color.apagado) }
            Spacer(minLength: 0)
            if abre { Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.apagado) }
        }.padding(.horizontal, 18).padding(.vertical, 13).contentShape(Rectangle())
    }

    private func linha(_ p: Passeio) -> some View {
        HStack(spacing: 12) {
            Risco(trechos: p.trechos.map { $0.map(\.onde) }, espessura: 2.2).padding(7).frame(width: 48, height: 48).background(Color.texto.opacity(0.10), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 2) { Text(p.nome).font(.headline).lineLimit(1); Text(Data_.f("EEE, d MMM, HH:mm", p.inicio) + (p.moto ? "" : ", não conta")).font(.subheadline).foregroundStyle(Color.apagado).lineLimit(1) }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) { Text(Texto.km(p.metros) + " km").font(.headline).monospacedDigit(); Text(Texto.tempo(p.andando)).font(.subheadline).foregroundStyle(Color.apagado) }
        }.padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
    }
}

struct TelaResumo: View {
    @EnvironmentObject private var c: Central
    @Environment(\.dismiss) private var volta
    let id: String
    var fechar: (() -> Void)?
    @State private var p: Passeio?
    @State private var analise = Cena.analise
    @State private var onde: Double?
    @State private var enviar = Cena.enviar
    @State private var renomear = false
    @State private var nome = ""
    @State private var apagar = false

    var body: some View {
        VStack(spacing: 0) {
            if let p {
                Mapa(q: quadro(p)).overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 1) { Text(p.nome).font(.headline); Text(Data_.f("EEE, d 'de' MMM 'de' yyyy, HH:mm", p.inicio)).font(.footnote).foregroundStyle(Color.apagado) }.padding(.horizontal, 16).padding(.vertical, 10).vidro(20).padding(12)
                }
                ScrollView { if analise { graficos(p) } else { numeros(p) } }.frame(height: analise ? 370 : 270).scrollBounceBehavior(.basedOnSize)
                HStack(spacing: 10) {
                    Button(analise ? "Ver resumo" : "Ver análise") { withAnimation(.easeOut(duration: 0.2)) { analise.toggle(); onde = nil } }.buttonStyle(Largo())
                    Button { enviar = true } label: { Label("Enviar", systemImage: "square.and.arrow.up") }.buttonStyle(Largo(tipo: .leve))
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
        .background(Color.fundo).foregroundStyle(Color.texto).navigationTitle("Passeio").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button(action: sair) { Image(systemName: fechar == nil ? "chevron.left" : "xmark").fontWeight(.semibold) }.accessibilityLabel("Fechar") }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Mudar o nome", systemImage: "pencil") { nome = p?.nome ?? ""; renomear = true }
                    Button(p?.moto ?? true ? "Não foi de moto" : "Foi de moto", systemImage: "motorcycle") { muda { $0.moto.toggle() } }
                    if let p { ShareLink(item: Gpx(p: p), preview: SharePreview(p.nome)) { Label("Exportar GPX", systemImage: "doc") } }
                    Button("Apagar passeio", systemImage: "trash", role: .destructive) { apagar = true }
                } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Mais")
            }
        }
        .alert("Nome do passeio", isPresented: $renomear) { TextField("Nome", text: $nome); Button("Salvar") { let n = nome.trimmingCharacters(in: .whitespaces); if !n.isEmpty { muda { $0.nome = n } } }; Button("Cancelar", role: .cancel) {} }
        .confirmationDialog("Apagar este passeio? Não dá para recuperar.", isPresented: $apagar, titleVisibility: .visible) { Button("Apagar", role: .destructive) { c.cofre.apagarPasseio(id); sair() } }
        .sheet(isPresented: $enviar) { if let p { TelaEnvio(p: p).environmentObject(c).preferredColorScheme(c.noite ? .dark : .light) } }
        .onAppear { p = c.cofre.passeio(id) }
    }

    private func sair() { if let f = fechar { f() } else { volta() } }
    private func muda(_ f: (inout Passeio) -> Void) { guard var x = p else { return }; f(&x); p = x; c.cofre.gravar(x) }

    private func quadro(_ p: Passeio) -> Quadro {
        var q = Quadro()
        q.tracado = p.trechos.map { $0.map(\.onde) }; q.topo = 70; q.base = 10
        if let o = onde { q.cursor = p.velocidades().min { abs($0.metros - o * 1000) < abs($1.metros - o * 1000) }?.onde }
        return q
    }

    private func numeros(_ p: Passeio) -> some View {
        let g = p.ganho
        return Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow { celula("Distância", Texto.km(p.metros) + " km"); celula("Ganho de elevação", g.map { "≈ \(Int($0)) m" } ?? "sem dados") }
            Divider()
            GridRow { celula("Tempo andando", Texto.relogio(p.andando)); celula("Velocidade média", "\(Int((p.media * 3.6).rounded())) km/h") }
            Divider()
            GridRow { celula("Tempo parado", Texto.relogio(max(0, p.decorrido - p.andando))); celula("Velocidade máxima", "\(Int((p.maxima * 3.6).rounded())) km/h") }
        }.padding(.horizontal, 16).padding(.vertical, 6)
    }
    private func celula(_ n: String, _ v: String) -> some View { VStack(spacing: 2) { Text(n).font(.footnote).foregroundStyle(Color.apagado); Text(v).font(.title2.bold()).monospacedDigit() }.frame(maxWidth: .infinity).padding(.vertical, 13) }

    private func graficos(_ p: Passeio) -> some View {
        let v = p.velocidades().map { ($0.metros / 1000, $0.kmh) }, h = p.alturas().map { ($0.metros / 1000, $0.altura) }
        return VStack(spacing: 14) {
            curva("Velocidade", "km/h", v, true)
            if h.count > 2 { curva("Altitude", "m", h, false) }
        }.padding(.horizontal, 16).padding(.top, 12)
    }

    private func curva(_ titulo: String, _ unidade: String, _ d: [(Double, Double)], _ doZero: Bool) -> some View {
        let perto = onde.flatMap { o in d.min { abs($0.0 - o) < abs($1.0 - o) } }
        let y = d.map(\.1), alto = (y.max() ?? 1) * (doZero ? 1.12 : 1) + (doZero ? 0 : 5), baixo = doZero ? 0 : max(0, (y.min() ?? 0) - 15)
        return VStack(alignment: .leading, spacing: 6) {
            HStack { Text(titulo).font(.headline); Spacer(); Text(perto.map { "\(Int($0.1.rounded())) \(unidade) no km \(Texto.virgula($0.0, 1))" } ?? unidade).font(.subheadline).foregroundStyle(perto == nil ? Color.apagado : .texto).monospacedDigit() }
            Chart {
                ForEach(d.indices, id: \.self) { i in
                    AreaMark(x: .value("km", d[i].0), yStart: .value("base", baixo), yEnd: .value(titulo, d[i].1)).foregroundStyle(Color.rota.opacity(0.18))
                    LineMark(x: .value("km", d[i].0), y: .value(titulo, d[i].1)).foregroundStyle(Color.rota).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
                if let k = perto { RuleMark(x: .value("km", k.0)).foregroundStyle(Color.texto.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1)); PointMark(x: .value("km", k.0), y: .value(titulo, k.1)).foregroundStyle(Color.ambar).symbolSize(90) }
            }
            .chartXSelection(value: $onde).chartXScale(domain: 0...max(0.1, d.last?.0 ?? 1)).chartYScale(domain: baixo...max(baixo + 1, alto))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in AxisValueLabel { if let k = v.as(Double.self) { Text(Texto.virgula(k, k == k.rounded() ? 0 : 1)).font(.caption).foregroundStyle(Color.apagado) } } } }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine().foregroundStyle(Color.texto.opacity(0.14)); AxisValueLabel { if let k = v.as(Double.self) { Text("\(Int(k))").font(.caption).foregroundStyle(Color.apagado) } } } }
            .frame(height: 118)
        }
    }
}

struct Gpx: Transferable {
    let p: Passeio
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .xml) { g in
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("Copiloto \(Data_.f("yyyy-MM-dd HHmm", g.p.inicio)).gpx")
            try Data(g.p.gpx.utf8).write(to: u)
            return SentTransferredFile(u)
        }
    }
}

/// Imagem para mandar aos amigos: com mapa, sobre uma foto, ou só os números com fundo transparente.
struct TelaEnvio: View {
    enum Tipo { case mapa, foto, numeros }
    @EnvironmentObject private var c: Central
    @Environment(\.dismiss) private var fechar
    let p: Passeio
    @State private var tipo = Tipo.mapa
    @State private var fundo: UIImage?
    @State private var foto: UIImage?
    @State private var item: PhotosPickerItem?
    @State private var pontos: [[CGPoint]] = []
    @State private var pronta: URL?
    @AppStorage("esconderPontas") private var esconder = true

    private var trechos: [[Ponto]] { esconder ? p.semPontas() : p.trechos.map { $0.map(\.onde) } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Escolha(opcoes: [(.mapa, "Mapa"), (.foto, "Minha foto"), (.numeros, "Só números")], valor: $tipo)
                GeometryReader { g in
                    let e = min(g.size.width / 360, g.size.height / 450)
                    imagem.background { if tipo == .numeros { Color.gray.opacity(0.35) } }.clipShape(RoundedRectangle(cornerRadius: 18)).scaleEffect(e).frame(width: g.size.width, height: g.size.height)
                }
                if tipo == .foto { PhotosPicker(selection: $item, matching: .images) { Label(foto == nil ? "Escolher foto" : "Trocar foto", systemImage: "photo") }.buttonStyle(Largo(tipo: .leve)) }
                Toggle(isOn: $esconder) { VStack(alignment: .leading, spacing: 1) { Text("Esconder começo e fim").font(.headline); Text("Não mostra de onde você saiu nem onde parou").font(.footnote).foregroundStyle(Color.apagado) } }.tint(Color(UIColor(0x34B35F))).padding(.horizontal, 4)
                if let u = pronta { ShareLink(item: u) { Label("Enviar imagem", systemImage: "square.and.arrow.up") }.buttonStyle(Largo()) } else { Button("Preparando...") {}.buttonStyle(Largo()).disabled(true) }
            }.padding(16).background(Color.fundo).foregroundStyle(Color.texto).navigationTitle("Enviar passeio").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button { fechar() } label: { Image(systemName: "xmark").fontWeight(.semibold) }.accessibilityLabel("Fechar") } }
                .task(id: esconder) { await fotografarMapa(); gerar() }
                .onChange(of: tipo) { gerar() }
                .onChange(of: item) { _, i in Task { if let d = try? await i?.loadTransferable(type: Data.self), let u = UIImage(data: d) { foto = u; gerar() } } }
        }
    }

    private var imagem: some View {
        ZStack(alignment: .bottom) {
            switch tipo {
            case .mapa:
                if let f = fundo { Image(uiImage: f).resizable().scaledToFill() } else { Color(UIColor(0x14171A)) }
                Path { a in for t in pontos { a.addLines(t) } }.stroke(Color(UIColor(0x2F8CFF)), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            case .foto: if let f = foto { Image(uiImage: f).resizable().scaledToFill() } else { Color(UIColor(0x2A2E33)) }
            case .numeros: Color.clear
            }
            if tipo != .numeros { LinearGradient(colors: [.clear, .black.opacity(0.88)], startPoint: UnitPoint(x: 0.5, y: 0.42), endPoint: .bottom) }
            VStack(alignment: .leading, spacing: 12) {
                if tipo != .mapa { Risco(trechos: trechos, espessura: 4).frame(width: 110, height: 90) }
                HStack(alignment: .firstTextBaseline) { VStack(alignment: .leading, spacing: 1) { Text(p.nome).font(.system(size: 20, weight: .bold)); Text(Data_.f("d 'de' MMMM 'de' yyyy", p.inicio)).font(.system(size: 12)) }; Spacer(); Text("COPILOTO").font(.system(size: 12, weight: .heavy)) }
                HStack { n("Distância", Texto.km(p.metros) + " km"); n("Tempo", Texto.tempo(p.andando)); n("Média", "\(Int((p.media * 3.6).rounded())) km/h") }
            }.padding(20).padding(.bottom, tipo == .mapa ? 14 : 0).foregroundStyle(.white).shadow(color: .black.opacity(tipo == .mapa ? 0 : 0.6), radius: 3)
        }.frame(width: 360, height: 450).clipped()
    }
    private func n(_ a: String, _ b: String) -> some View { VStack(alignment: .leading, spacing: 1) { Text(a).font(.system(size: 12)); Text(b).font(.system(size: 21, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7) }.frame(maxWidth: .infinity, alignment: .leading) }

    private func fotografarMapa() async {
        let todos = trechos.flatMap { $0 }.map { MKMapPoint($0.coord) }
        guard let a = todos.first else { return }
        let r = todos.reduce(MKMapRect(origin: a, size: MKMapSize(width: 1, height: 1))) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 1, height: 1))) }
        // O caminho fica na parte de cima; embaixo vão os números.
        let e = max(r.width / 290, r.height / 250, 1), o = MKMapSnapshotter.Options()
        o.mapRect = MKMapRect(x: r.midX - 180 * e, y: r.midY - 165 * e, width: 360 * e, height: 450 * e)
        o.size = CGSize(width: 360, height: 450)
        o.traitCollection = UITraitCollection { $0.userInterfaceStyle = .dark; $0.displayScale = 3 }
        o.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
        guard let f = try? await MKMapSnapshotter(options: o).start() else { return }
        fundo = f.image
        pontos = trechos.map { t in t.enumerated().filter { $0.offset % max(1, t.count / 800) == 0 || $0.offset == t.count - 1 }.map { f.point(for: $0.element.coord) } }
    }

    private func gerar() {
        pronta = nil
        let r = ImageRenderer(content: imagem)
        r.scale = 3
        r.isOpaque = tipo != .numeros
        guard let d = r.uiImage?.pngData() else { return }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Copiloto \(Data_.f("yyyy-MM-dd HHmmss", Date())).png")
        try? d.write(to: u)
        pronta = u
    }
}
