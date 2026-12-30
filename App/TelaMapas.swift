import MapKit
import SwiftUI
import Nucleo

/// Mapas que ficam guardados no relógio, para rodar sem o iPhone.
struct TelaMapas: View {
    @EnvironmentObject private var c: Central
    @State private var novo = Cena.area

    var body: some View {
        List {
            Section {
                Button { novo = true } label: { Label("Baixar mapa de uma área", systemImage: "square.and.arrow.down") }
            } footer: { Text("O iPhone baixa o mapa e manda para o relógio por Bluetooth, em alguns minutos. Deixe o Copiloto aberto nos dois até terminar. Depois, toque na tela do relógio sem o celular e escolha \"Só rodar\".") }
            if !c.cofre.regioes.isEmpty {
                Section("Seus mapas") {
                    ForEach(c.cofre.regioes) { f in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(f.nome).font(.headline)
                            Text("\(f.raio / 1000) km em volta, \(Texto.virgula(Double(f.bytes) / 1_000_000, 1)) MB").font(.subheadline).foregroundStyle(Color.apagado)
                            if let a = c.transmissor.andamento, a.id == f.id { ProgressView(value: a.parte) { Text("Mandando para o relógio: \(Int(a.parte * 100))%").font(.subheadline) } }
                            else { Label(estado(f.id), systemImage: c.transmissor.noRelogio(f.id) ? "checkmark.circle.fill" : "clock").font(.subheadline).foregroundStyle(c.transmissor.noRelogio(f.id) ? Color.verde : .apagado) }
                        }.padding(.vertical, 2)
                    }.onDelete { s in for i in s.map({ c.cofre.regioes[$0].id }) { c.apagarArea(i) } }
                }
            }
        }
        .navigationTitle("Mapas no relógio")
        .sheet(isPresented: $novo) { NovaArea().environmentObject(c).preferredColorScheme(c.noite ? .dark : .light) }
    }

    private func estado(_ id: Int) -> String {
        if c.transmissor.noRelogio(id) { return "Guardado no relógio" }
        if !c.transmissor.conectado { return "Vai quando o relógio conectar" }
        return c.transmissor.guardaAreas ? "Na fila; vai com a viagem parada" : "Atualize o Copiloto do relógio para a versão 8"
    }
}

struct NovaArea: View {
    @EnvironmentObject private var c: Central
    @Environment(\.dismiss) private var fechar
    @State private var camera = MapCameraPosition.automatic
    @State private var centro = Ponto(-5.09, -42.80)
    @State private var raio = 12000.0
    @State private var nome = ""
    @State private var sugerido = ""
    @State private var andamento: Double?
    @State private var erro: String?
    @State private var tarefa: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Map(position: $camera) { MapCircle(center: centro.coord, radius: raio).foregroundStyle(Color.rota.opacity(0.18)).stroke(Color.rota, lineWidth: 3) }
                    .onMapCameraChange(frequency: .continuous) { q in if andamento == nil { centro = Ponto(q.region.center.latitude, q.region.center.longitude) } }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).disabled(andamento != nil)
                Escolha(opcoes: [(12000.0, "Cidade, 12 km"), (40000.0, "Região, 40 km")], valor: $raio).disabled(andamento != nil)
                Text(raio > 12000 ? "Todas as ruas em 12 km; daí até 40 km, avenidas e estradas." : "Todas as ruas em volta. Arraste o mapa para escolher o lugar.").font(.footnote).foregroundStyle(Color.apagado).frame(maxWidth: .infinity, alignment: .leading)
                TextField(sugerido.isEmpty ? "Nome do mapa" : sugerido, text: $nome).font(.headline).padding(.horizontal, 18).frame(height: 52).background(Color.texto.opacity(0.10), in: Capsule()).disabled(andamento != nil)
                if let e = erro { Text(e).font(.subheadline).foregroundStyle(Color.vermelho).frame(maxWidth: .infinity, alignment: .leading) }
                if let a = andamento {
                    ProgressView(value: a) { Text("Baixando: \(Int(a * 100))%").font(.headline) }
                    Button("Cancelar") { tarefa?.cancel(); andamento = nil }.buttonStyle(Largo(tipo: .leve))
                } else { Button { baixar() } label: { Label("Baixar e mandar", systemImage: "applewatch.radiowaves.left.and.right") }.buttonStyle(Largo()) }
            }.padding(16).background(Color.fundo).foregroundStyle(Color.texto).navigationTitle("Novo mapa").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button { tarefa?.cancel(); fechar() } label: { Image(systemName: "xmark").fontWeight(.semibold) }.accessibilityLabel("Fechar") } }
        }
        .interactiveDismissDisabled(andamento != nil)
        .onAppear { if let e = c.leitura?.onde { centro = e }; enquadrar() }
        .onChange(of: raio) { enquadrar() }
        .task(id: "\(centro.lat),\(centro.lon)") {
            try? await Task.sleep(for: .milliseconds(600))
            if Task.isCancelled { return }
            let m = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: centro.lat, longitude: centro.lon), preferredLocale: Locale(identifier: "pt_BR")).first
            if !Task.isCancelled { sugerido = m?.locality ?? m?.administrativeArea ?? "Mapa" }
        }
    }

    private func enquadrar() { withAnimation { camera = .region(MKCoordinateRegion(center: centro.coord, latitudinalMeters: raio * 2.5, longitudinalMeters: raio * 2.5)) } }

    private func baixar() {
        let digitado = nome.trimmingCharacters(in: .whitespacesAndNewlines), n = String((digitado.isEmpty ? sugerido.isEmpty ? "Mapa" : sugerido : digitado).prefix(24))
        erro = nil; andamento = 0
        tarefa = Task {
            do { try await c.baixarArea(n, centro, raio) { andamento = $0 }; fechar() }
            catch { if !Task.isCancelled { erro = "Não consegui baixar tudo. Confira a internet e tente de novo; o que já veio fica guardado." }; andamento = nil }
        }
    }
}
