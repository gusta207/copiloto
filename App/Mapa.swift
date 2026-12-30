import MapKit
import Nucleo
import SwiftUI

extension Ponto { var coord: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) } }

private final class Linha: MKPolyline { var cor = UIColor.rota, largura: CGFloat = 7 }
private final class Marcador: NSObject, MKAnnotation {
    enum Tipo: Equatable { case eu, destino, inicio, fim, cursor, aviso(Marca) }
    @objc dynamic var coordinate: CLLocationCoordinate2D
    let tipo: Tipo
    init(_ t: Tipo, _ c: Ponto) { tipo = t; coordinate = c.coord }
}

/// O que o mapa mostra agora.
struct Quadro {
    enum Seguir { case nao, norte, direcao }
    var eu: Ponto?, rumo = 0, kmh = 0, seguir = Seguir.nao
    var caminhos: [Rota] = [], escolhido = 0, destino: Ponto?
    /// Próxima curva, em branco sobre a rota: posição em metros.
    var curva: Double?
    /// Quanto da rota já foi andado: essa parte some.
    var feito = 0.0
    var tracado: [[Ponto]] = [], cursor: Ponto?
    var avisos: [Marca] = []
    /// Espaço coberto pelos painéis.
    var topo: CGFloat = 80, base: CGFloat = 80
}

struct Mapa: UIViewRepresentable {
    let q: Quadro
    var mexeu: () -> Void = {}
    var segurou: ((Ponto) -> Void)?
    var centro: ((Ponto) -> Void)?

    func makeCoordinator() -> Dono { Dono() }

    func makeUIView(context c: Context) -> MKMapView {
        let m = MKMapView()
        let f = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        f.pointOfInterestFilter = MKPointOfInterestFilter(including: [.gasStation, .hospital, .police])
        m.preferredConfiguration = f
        m.showsCompass = false
        m.delegate = c.coordinator
        m.setRegion(MKCoordinateRegion(center: (q.eu ?? Ponto(-5.09, -42.80)).coord, latitudinalMeters: 1500, longitudinalMeters: 1500), animated: false)
        let g = UILongPressGestureRecognizer(target: c.coordinator, action: #selector(Dono.segurou(_:)))
        m.addGestureRecognizer(g)
        // Qualquer toque de mexer solta o mapa na hora, junto com os gestos do próprio mapa.
        let dois = UITapGestureRecognizer(target: c.coordinator, action: #selector(Dono.mexeu(_:)))
        dois.numberOfTapsRequired = 2
        for x in [UIPanGestureRecognizer(target: c.coordinator, action: #selector(Dono.mexeu(_:))), UIPinchGestureRecognizer(target: c.coordinator, action: #selector(Dono.mexeu(_:))), UIRotationGestureRecognizer(target: c.coordinator, action: #selector(Dono.mexeu(_:))), dois] {
            x.delegate = c.coordinator; x.cancelsTouchesInView = false
            m.addGestureRecognizer(x)
        }
        if Cena.medir { c.coordinator.medir(m) }
        return m
    }

    func updateUIView(_ m: MKMapView, context c: Context) { c.coordinator.dono = self; c.coordinator.atualizar(m, q) }

    @MainActor final class Dono: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var dono: Mapa?
        private var eu: Marcador?, desenho = "", enquadrado = "", feitos: [Marcador] = [], cursor: Marcador?, avisos: [Marca] = [], visiveis: [Marcador] = [], rumo = 0, alvo: [Double] = [], longe = false, medio = false, seguia = false, tocando = false, curvaFeita: Double?, curva: Linha?

        func medir(_ m: MKMapView) {
            let t0 = Date()
            Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self, weak m] _ in MainActor.assumeIsolated {
                guard let m, let eu = self?.eu, let v = m.view(for: eu), self?.seguia == true else { return }
                let l = v.layer.presentation() ?? v.layer, y = (v.superview?.layer.convert(l.position, to: m.layer) ?? .zero).y, c = m.camera, a = c.heading * .pi / 180, o = c.centerCoordinate
                let atras = CLLocationCoordinate2D(latitude: o.latitude - cos(a) * 50 / 111195, longitude: o.longitude - sin(a) * 50 / 111195 / cos(o.latitude * .pi / 180))
                Cena.anotar(String(format: "%.1f moto %.1f conta %.1f meio %.1f atras50 %.1f d %.0f alt %.0f H %.0f margem %.0f %.0f seguro %.0f", -t0.timeIntervalSinceNow, y, m.convert(eu.coordinate, toPointTo: m).y, m.convert(o, toPointTo: m).y, m.convert(atras, toPointTo: m).y, c.centerCoordinateDistance, c.altitude, m.bounds.height, m.layoutMargins.top, m.layoutMargins.bottom, m.safeAreaInsets.bottom))
            } }
        }

        @objc func mexeu(_ g: UIGestureRecognizer) {
            guard let m = g.view as? MKMapView else { return }
            tocando = g.state == .began || g.state == .changed
            if g.state == .began || g.state == .ended {
                if seguia { seguia = false; m.layer.removeAllAnimations(); m.setCamera(m.camera, animated: false) } // para a animação que estava no meio
                dono?.mexeu()
            }
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

        @objc func segurou(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let m = g.view as? MKMapView else { return }
            let c = m.convert(g.location(in: m), toCoordinateFrom: m)
            dono?.segurou?(Ponto(c.latitude, c.longitude))
        }

        func atualizar(_ m: MKMapView, _ novo: Quadro) {
            var q = novo
            if tocando { q.seguir = .nao }
            let borda = UIEdgeInsets(top: q.seguir == .direcao ? 100 : q.topo, left: 12, bottom: q.base + 8, right: 12) // o nome do mapa fica acima do painel
            if m.layoutMargins != borda { m.insetsLayoutMarginsFromSafeArea = false; m.layoutMargins = borda }
            desenhar(m, q)
            if q.avisos.count != avisos.count || q.avisos.last != avisos.last { avisos = q.avisos; mostrarAvisos(m) }
            guard let p = q.eu else { return }
            rumo = q.rumo
            let primeira = eu == nil
            if primeira { let e = Marcador(.eu, p); eu = e; m.addAnnotation(e) }
            let salto = Ponto.metros(p, Ponto(eu!.coordinate.latitude, eu!.coordinate.longitude))
            if q.kmh > (longe ? 64 : 70) { longe = true } else { longe = false }
            if q.kmh > (medio ? 39 : 45) { medio = true } else { medio = false }
            // Só mexe se algo mudou de verdade; parado, a tela fica imóvel mesmo atualizando várias vezes por segundo.
            let novoAlvo = [p.lat, p.lon, q.seguir == .nao ? 0 : 1, Double(q.rumo), longe ? 2 : medio ? 1 : 0, Double(q.base), Double(q.topo), Double(m.bounds.height)]
            let comecou = q.seguir != .nao && !seguia
            if primeira || comecou || novoAlvo != alvo {
                // Um segundo de animação, o intervalo do GPS: a moto desliza em vez de pular.
                let anda = { self.eu!.coordinate = p.coord; if q.seguir != .nao { m.camera = self.camera(q, p, m) } }
                if primeira || comecou || salto > 400 { anda() } else { UIView.animate(withDuration: 1, delay: 0, options: [.curveLinear, .allowUserInteraction, .beginFromCurrentState], animations: anda) }
                alvo = novoAlvo
            }
            seguia = q.seguir != .nao && m.bounds.height > 100
            girar(m)
        }

        private func camera(_ q: Quadro, _ p: Ponto, _ m: MKMapView) -> MKMapCamera {
            let h = Double(max(100, m.bounds.height)), foco = h / 2 / tan(15 * .pi / 180) // a lente do mapa abre 30 graus
            if q.seguir == .norte {
                return MKMapCamera(lookingAtCenter: p.coord, fromDistance: 1500, pitch: 0, heading: 0) // as margens já põem o centro no meio da parte livre
            }
            // Quanto olhar à frente para a moto cair logo acima do painel, em qualquer iPhone. É conta de perspectiva, sem medir a tela:
            // medir com o mapa andando dá a posição atrasada, e a correção faz o mapa balançar.
            let d = longe ? 900.0 : medio ? 650 : 480, a = Double(q.rumo) * .pi / 180, inclina = 50 * Double.pi / 180
            // Metros no chão entre o eixo da lente, que fica no meio da tela, e um ponto y pontos abaixo dele.
            func chao(_ y: Double) -> Double { y * d / (foco * cos(inclina) + y * sin(inclina)) }
            let centro = (Double(m.layoutMargins.top) - Double(m.layoutMargins.bottom)) / 2, moto = h / 2 - Double(m.safeAreaInsets.bottom) - 6 - Double(q.base) - 52
            let frente = chao(moto) - chao(centro)
            return MKMapCamera(lookingAtCenter: Ponto(p.lat + cos(a) * frente / 111195, p.lon + sin(a) * frente / 111195 / cos(p.lat * .pi / 180)).coord, fromDistance: d, pitch: 50, heading: Double(q.rumo))
        }

        private func desenhar(_ m: MKMapView, _ q: Quadro) {
            let id = q.caminhos.map { "\(ObjectIdentifier($0))" }.joined() + "|\(q.escolhido)|\(q.tracado.count)|\(q.tracado.last?.count ?? 0)|\(q.destino.map { "\($0.lat),\($0.lon)" } ?? "")"
            if id != desenho {
                desenho = id
                m.removeOverlays(m.overlays); m.removeAnnotations(feitos)
                feitos = []; curva = nil; curvaFeita = nil
                func risca(_ p: [Ponto], _ cor: UIColor, _ l: CGFloat) { let c = p.map(\.coord), x = Linha(coordinates: c, count: c.count); x.cor = cor; x.largura = l; viva.append(x); m.addOverlay(x, level: .aboveRoads) }
                let ordem = q.caminhos.indices.filter { $0 != q.escolhido } + q.caminhos.indices.filter { $0 == q.escolhido }
                viva = []
                for i in ordem { let s = i == q.escolhido; if s { risca(q.caminhos[i].pontos, UIColor(0x0B4FA8), 11) }; risca(q.caminhos[i].pontos, s ? .rota : .systemGray, s ? 7.5 : 6) }
                for t in q.tracado { risca(t, UIColor(0x0B4FA8), 9); risca(t, .rota, 6) }
                if let d = q.destino { feitos.append(Marcador(.destino, d)) }
                if let a = q.tracado.first?.first, let b = q.tracado.last?.last { feitos += [Marcador(.inicio, a), Marcador(.fim, b)] }
                m.addAnnotations(feitos)
                if q.seguir == .nao && id != enquadrado { enquadrado = id; enquadrar(m, q) }
            }
            apagarFeito(m, q)
            if q.curva != curvaFeita {
                curvaFeita = q.curva
                if let c = curva { m.removeOverlay(c); curva = nil }
                if let c = q.curva, let r = q.caminhos.first {
                    let p = stride(from: max(0, c - 35), through: min(r.total, c + 35), by: 5).map { r.ponto($0).coord }
                    if p.count > 1 { let x = Linha(coordinates: p, count: p.count); x.cor = .white; x.largura = 4.5; curva = x; m.addOverlay(x, level: .aboveRoads) }
                }
            }
            if let c = q.cursor { if let k = cursor { k.coordinate = c.coord } else { let k = Marcador(.cursor, c); cursor = k; m.addAnnotation(k) } }
            else if let k = cursor { m.removeAnnotation(k); cursor = nil }
        }

        private var viva: [Linha] = [], fracao: CGFloat = 0

        /// O caminho feito some atrás da moto.
        private func apagarFeito(_ m: MKMapView, _ q: Quadro) {
            guard let r = q.caminhos.first, q.caminhos.count == 1, let l = viva.last, l.pointCount == r.pontos.count else { fracao = 0; return }
            let k = r.acumulado.firstIndex { $0 > q.feito } ?? r.pontos.count - 1
            var f: CGFloat = 0
            if q.feito > 0, k > 0 {
                let a = l.location(atPointIndex: k - 1), b = l.location(atPointIndex: k), d = r.acumulado[k] - r.acumulado[k - 1]
                f = a + (b - a) * CGFloat(d > 0 ? min(1, (q.feito - r.acumulado[k - 1]) / d) : 1)
            }
            guard f != fracao else { return }
            fracao = f
            for x in viva { if let d = m.renderer(for: x) as? MKPolylineRenderer { d.strokeStart = f; d.setNeedsDisplay() } }
        }

        private func enquadrar(_ m: MKMapView, _ q: Quadro) {
            let p = (q.caminhos.flatMap(\.pontos) + q.tracado.flatMap { $0 }).map { MKMapPoint($0.coord) }
            guard let a = p.first else { return }
            let r = p.reduce(MKMapRect(origin: a, size: MKMapSize(width: 1, height: 1))) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 1, height: 1))) }
            // Depois que o mapa tiver tamanho; antes disso o enquadramento sai errado.
            DispatchQueue.main.async { m.setVisibleMapRect(r, edgePadding: UIEdgeInsets(top: q.topo + 30, left: 36, bottom: q.base + 24, right: 36), animated: false) }
        }

        /// Só os que cabem na tela, e com o mapa aproximado.
        private func mostrarAvisos(_ m: MKMapView) {
            let r = m.region
            var quer: [Marca] = []
            if r.span.latitudeDelta < 0.045 {
                quer = Array(avisos.lazy.filter { abs($0.onde.lat - r.center.latitude) < r.span.latitudeDelta * 0.6 && abs($0.onde.lon - r.center.longitude) < r.span.longitudeDelta * 0.6 }.prefix(60))
            }
            let sai = visiveis.filter { v in !quer.contains { v.tipo == .aviso($0) } }
            m.removeAnnotations(sai)
            visiveis.removeAll { v in sai.contains { $0 === v } }
            let entra = quer.filter { a in !visiveis.contains { $0.tipo == .aviso(a) } }.map { Marcador(.aviso($0), $0.onde) }
            visiveis += entra
            m.addAnnotations(entra)
        }

        private func girar(_ m: MKMapView) { if let e = eu { m.view(for: e)?.transform = CGAffineTransform(rotationAngle: (Double(rumo) - m.camera.heading) * .pi / 180) } }

        func mapViewDidChangeVisibleRegion(_ m: MKMapView) { girar(m) }
        func mapView(_ m: MKMapView, regionDidChangeAnimated a: Bool) {
            mostrarAvisos(m)
            dono?.centro?(Ponto(m.centerCoordinate.latitude, m.centerCoordinate.longitude))
        }

        func mapView(_ m: MKMapView, rendererFor o: MKOverlay) -> MKOverlayRenderer {
            guard let l = o as? Linha else { return MKOverlayRenderer(overlay: o) }
            let r = MKPolylineRenderer(polyline: l)
            r.strokeColor = l.cor; r.lineWidth = l.largura; r.lineCap = .round; r.lineJoin = .round
            if viva.contains(where: { $0 === l }) { r.strokeStart = fracao }
            return r
        }

        func mapView(_ m: MKMapView, viewFor a: MKAnnotation) -> MKAnnotationView? {
            guard let k = a as? Marcador else { return nil }
            let v = MKAnnotationView(annotation: a, reuseIdentifier: nil)
            v.image = Desenho.marcador(k.tipo)
            v.displayPriority = .required
            v.isEnabled = false
            switch k.tipo {
            case .eu: v.zPriority = .max
            case .destino: v.centerOffset = CGPoint(x: 0, y: -22); v.zPriority = .defaultSelected
            case .aviso: v.zPriority = .min
            default: v.zPriority = .defaultSelected
            }
            return v
        }
    }

    @MainActor private enum Desenho {
        static func figura(_ t: CGSize, _ f: @escaping (CGContext) -> Void) -> UIImage { UIGraphicsImageRenderer(size: t).image { f($0.cgContext) } }
        static func simbolo(_ n: String, _ tam: CGFloat, _ cor: UIColor) -> UIImage? {
            UIImage(systemName: n, withConfiguration: UIImage.SymbolConfiguration(pointSize: tam, weight: .bold))?.withTintColor(cor, renderingMode: .alwaysOriginal)
        }
        static func bola(_ t: CGFloat, _ cor: UIColor, _ borda: CGFloat = 3, _ dentro: UIImage? = nil) -> UIImage {
            figura(CGSize(width: t + 6, height: t + 6)) { g in
                let r = CGRect(x: 3, y: 3, width: t, height: t)
                g.setShadow(offset: .zero, blur: 3, color: UIColor.black.withAlphaComponent(0.4).cgColor)
                UIColor.white.setFill(); g.fillEllipse(in: r)
                g.setShadow(offset: .zero, blur: 0)
                cor.setFill(); g.fillEllipse(in: r.insetBy(dx: borda, dy: borda))
                if let d = dentro { d.draw(at: CGPoint(x: r.midX - d.size.width / 2, y: r.midY - d.size.height / 2)) }
            }
        }
        static func marcador(_ t: Marcador.Tipo) -> UIImage {
            switch t {
            case .eu: return bola(42, .ambar, 3.5, simbolo("location.north.fill", 21, .sobreAmbar))
            case .inicio: return bola(20, UIColor(0x34B35F))
            case .fim: return bola(20, UIColor(0xE5484D))
            case .cursor: return bola(20, .ambar)
            case .destino:
                return figura(CGSize(width: 40, height: 48)) { g in
                    let p = UIBezierPath(arcCenter: CGPoint(x: 20, y: 19), radius: 16, startAngle: .pi * 0.85, endAngle: .pi * 0.15, clockwise: true)
                    p.addQuadCurve(to: CGPoint(x: 20, y: 46), controlPoint: CGPoint(x: 27, y: 37))
                    p.addQuadCurve(to: CGPoint(x: 20 - 16 * cos(.pi * 0.15), y: 19 + 16 * sin(.pi * 0.15)), controlPoint: CGPoint(x: 13, y: 37)); p.close()
                    UIColor.rota.setFill(); p.fill(); UIColor.white.setStroke(); p.lineWidth = 2.5; p.stroke()
                    UIColor.white.setFill(); g.fillEllipse(in: CGRect(x: 14, y: 13, width: 12, height: 12))
                }
            case .aviso(let m):
                switch m.aviso {
                case .radar:
                    let s = NSAttributedString(string: m.limite > 0 ? "\(m.limite)" : "", attributes: [.font: UIFont.systemFont(ofSize: 11, weight: .heavy), .foregroundColor: UIColor.black])
                    return figura(CGSize(width: 30, height: 30)) { g in
                        UIColor(0xD92D20).setFill(); g.fillEllipse(in: CGRect(x: 2, y: 2, width: 26, height: 26))
                        UIColor.white.setFill(); g.fillEllipse(in: CGRect(x: 5.5, y: 5.5, width: 19, height: 19))
                        if m.limite > 0 { s.draw(at: CGPoint(x: 15 - s.size().width / 2, y: 15 - s.size().height / 2)) }
                        else if let i = simbolo("camera.fill", 9, .black) { i.draw(at: CGPoint(x: 15 - i.size.width / 2, y: 15 - i.size.height / 2)) }
                    }
                case .policia: return bola(22, UIColor(0x1F4FBF), 2, simbolo("shield.fill", 10, .white))
                default:
                    return figura(CGSize(width: 24, height: 24)) { g in // losango de atenção
                        let p = UIBezierPath(); p.move(to: CGPoint(x: 12, y: 1)); p.addLine(to: CGPoint(x: 23, y: 12)); p.addLine(to: CGPoint(x: 12, y: 23)); p.addLine(to: CGPoint(x: 1, y: 12)); p.close()
                        UIColor(m.aviso == .buraco ? 0xFF8A1F : 0xFFC400).setFill(); p.fill()
                        if let i = simbolo(m.aviso == .lombada ? "chevron.up" : m.aviso == .buraco ? "circle.dotted" : "exclamationmark", 8.5, .black) { i.draw(at: CGPoint(x: 12 - i.size.width / 2, y: 12 - i.size.height / 2)) }
                    }
                }
            }
        }
    }
}
