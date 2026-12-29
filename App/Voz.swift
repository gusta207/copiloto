import AVFoundation

/// Fala pelo iPhone, que é onde o fone está conectado. Abaixa a música enquanto fala.
@MainActor
final class Voz: NSObject, AVSpeechSynthesizerDelegate {
    enum Modo: Int { case comFone, sempre, nunca }
    private let voz = AVSpeechSynthesizer(), sessao = AVAudioSession.sharedInstance()
    private let pessoa = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "pt-BR" }.max { $0.quality.rawValue < $1.quality.rawValue }

    override init() {
        super.init()
        voz.delegate = self
        try? sessao.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
    }

    private var fone: Bool { sessao.currentRoute.outputs.contains { [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio, .carAudio].contains($0.portType) } }

    func falar(_ t: String, urgente: Bool, teste: Bool = false) {
        let modo = Modo(rawValue: UserDefaults.standard.integer(forKey: "voz")) ?? .comFone
        if !teste && (modo == .nunca || modo == .comFone && !fone) { return }
        if urgente && voz.isSpeaking { voz.stopSpeaking(at: .immediate) }
        try? sessao.setActive(true)
        let f = AVSpeechUtterance(string: t)
        f.voice = pessoa ?? AVSpeechSynthesisVoice(language: "pt-BR")
        f.rate = 0.53
        if !voz.isSpeaking { f.preUtteranceDelay = 0.25 } // o fone Bluetooth "acorda" e não engole a primeira palavra
        voz.speak(f)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish f: AVSpeechUtterance) { Task { @MainActor in soltar() } }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel f: AVSpeechUtterance) { Task { @MainActor in soltar() } }
    private func soltar() { if !voz.isSpeaking { try? sessao.setActive(false, options: .notifyOthersOnDeactivation) } } // a música volta ao volume
}
