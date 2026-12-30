import SwiftUI
import Nucleo

struct TelaAjustes: View {
    @EnvironmentObject private var c: Central
    @Environment(\.dismiss) private var fechar
    @AppStorage("aparencia") private var aparencia = 0
    @AppStorage("voz") private var voz = 0
    @AppStorage("gravarPasseios") private var gravar = true
    @State private var trocar = false
    @State private var caminho = NavigationPath(Cena.mapas ? ["mapas"] : [])
    @State private var registro: URL?

    var body: some View {
        NavigationStack(path: $caminho) {
            Form {
                Section("Relógio") {
                    LabeledContent { } label: { Label { VStack(alignment: .leading) { Text("Galaxy Watch"); Text(c.relogioTexto).font(.subheadline).foregroundStyle(Color.apagado) } } icon: { Image(systemName: "applewatch") } }
                    NavigationLink("Mapas no relógio") { TelaMapas().environmentObject(c) }
                    Button("Trocar relógio") { trocar = true }
                    Text("Para conectar, deixe o Copiloto aberto na tela do iPhone. Depois de conectado, pode bloquear durante a viagem.").font(.footnote).foregroundStyle(Color.apagado)
                }
                Section("Aparência") { Picker("Aparência", selection: $aparencia) { Text("Automático").tag(0); Text("Dia").tag(1); Text("Noite").tag(2) }.pickerStyle(.segmented).labelsHidden() }
                Section("Voz") {
                    Picker("Voz", selection: $voz) { Text("Com fone").tag(0); Text("Sempre").tag(1); Text("Nunca").tag(2) }.pickerStyle(.segmented).labelsHidden()
                    Button("Testar a voz") { c.voz.falar("Em 200 metros, vire à direita", urgente: true, teste: true) }
                }
                Section("Passeios") { Toggle(isOn: $gravar) { VStack(alignment: .leading) { Text("Gravar passeios sozinho"); Text("Toda saída vira um passeio, só neste iPhone").font(.footnote).foregroundStyle(Color.apagado) } }.tint(Color(UIColor(0x34B35F))) }
                Section("Mapa e avisos") {
                    NavigationLink("Minhas marcas") { Marcas().environmentObject(c) }
                    NavigationLink("Lugares salvos") { Lugares().environmentObject(c) }
                    Button("Demonstração no relógio") { fechar(); c.cerebro.encerrar(); c.cerebro.iniciar(Rota.demonstracao(), destino: nil, simular: true) }.disabled(c.cerebro.viagem != nil)
                }
                Section {
                    Button("Preparar registro para enviar") { registro = Registro.paraEnviar() }
                    if let u = registro { ShareLink("Enviar registro", item: u) }
                } header: { Text("Se algo der errado") } footer: { Text("O registro mostra o que o GPS, a rota e o relógio fizeram, com os lugares por onde você passou. Só sai do iPhone se você enviar.") }
                Section { } footer: {
                    Text("Copiloto \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") para iPhone. Rotas: OSRM. Ruas no relógio: OpenFreeMap © OpenMapTiles, dados © colaboradores do OpenStreetMap. Mapa e busca: Apple. A rota e a busca enviam o destino e a sua posição a esses serviços; passeios, marcas e lugares ficam só no iPhone.")
                }
            }
            .navigationTitle("Ajustes")
            .navigationDestination(for: String.self) { _ in TelaMapas().environmentObject(c) }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Pronto") { fechar() } } }
            .onChange(of: aparencia) { c.escolherTema() }
            .confirmationDialog("O próximo relógio que conectar passa a ser o seu.", isPresented: $trocar, titleVisibility: .visible) { Button("Trocar relógio") { c.transmissor.trocarRelogio() } }
        }
    }
}

struct Marcas: View {
    @EnvironmentObject private var c: Central
    var body: some View {
        List {
            if c.cofre.marcas.isEmpty { Text("Nada marcado. Durante a viagem, toque em + ou marque pelo relógio.").foregroundStyle(Color.apagado) }
            ForEach(Array(c.cofre.marcas.enumerated().reversed()), id: \.offset) { _, m in
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.aviso.nome + (m.limite > 0 ? ", limite \(m.limite)" : "")).font(.headline)
                    Text(c.enderecos?.perto(m.onde) ?? "\(m.onde.lat), \(m.onde.lon)").font(.subheadline).foregroundStyle(Color.apagado)
                }
            }.onDelete { s in let n = c.cofre.marcas.count; for i in s.map({ n - 1 - $0 }).sorted(by: >) { c.cofre.apagarMarca(i) }; c.mudou() }
        }.navigationTitle("Minhas marcas")
    }
}

struct Lugares: View {
    @EnvironmentObject private var c: Central
    var body: some View {
        List {
            if c.cofre.lugares.isEmpty { Text("Nenhum lugar salvo ainda.").foregroundStyle(Color.apagado) }
            ForEach(c.cofre.lugares) { l in
                VStack(alignment: .leading, spacing: 2) { Text(l.nome).font(.headline); if let p = c.enderecos?.perto(l.onde) { Text(p).font(.subheadline).foregroundStyle(Color.apagado) } }
            }.onDelete { s in for n in s.map({ c.cofre.lugares[$0].nome }) { c.cofre.apagarLugar(n) }; c.mudou() }
            if !c.cofre.recentes.isEmpty { Button("Apagar destinos recentes", role: .destructive) { c.cofre.esquecerRecentes(); c.mudou() } }
        }.navigationTitle("Lugares salvos")
    }
}
