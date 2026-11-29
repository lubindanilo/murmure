import AppKit
import Combine
import Foundation

/// Orchestration : touche → enregistrement → transcription → mode (scripts, IA locale, traduction) → sortie.
@MainActor
final class AppController: ObservableObject {
    static let shared = AppController()

    enum Phase: Equatable {
        case idle
        case recording(handsFree: Bool)
        case transcribing
        case polishing(String)
        case translating(String)
        case done(String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var level: Float = 0
    @Published private(set) var recordingStart: Date?
    @Published private(set) var lastText: String?
    /// Mode de la dictée en cours (affiché dans le panneau, modifiable pendant l'enregistrement).
    @Published var currentMode: Mode?

    let settings = Settings.shared
    let models = ModelManager.shared
    let ai = PostProcessor.shared
    let history = HistoryStore.shared
    let modes = ModeStore.shared
    let license = LicenseManager.shared

    private let recorder = AudioRecorder()
    private let hotkey = HotkeyMonitor()
    private var pressDate: Date?
    private var pressedKey: TriggerKey?
    private var context = DictationContext()
    /// Lecture du texte autour du curseur : faite en arrière-plan (lente dans Chrome, Slack…),
    /// la dictée l'attend seulement à la fin, pour ne pas retarder le bandeau.
    private var contextTask: Task<Void, Never>?
    /// Mode imposé pour cette dictée (choisi dans le panneau ou par un lien murmure://).
    private var forcedModeID: UUID?
    private var bag = Set<AnyCancellable>()
    private lazy var hud = HUDController(controller: self)

    private init() {}

    var selectedModel: SpeechModel {
        ModelCatalog.model(settings.selectedModelID) ?? ModelCatalog.local[0]
    }

    func start() {
        hotkey.onPress = { [weak self] key in Task { @MainActor in self?.keyPressed(key) } }
        hotkey.onRelease = { [weak self] key in Task { @MainActor in self?.keyReleased(key) } }
        hotkey.onEscape = { [weak self] in Task { @MainActor in self?.cancel() } }
        hotkey.onInterrupted = { [weak self] in Task { @MainActor in self?.interrupted() } }
        refreshKeys()
        hotkey.start()

        settings.$triggerKey.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.refreshKeys() }
        }.store(in: &bag)
        modes.$modes.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.refreshKeys() }
        }.store(in: &bag)

        Setup.shared.start()
        license.refresh()
        // Tout ce que le premier appui coûterait : fenêtre du bandeau, images du ruban, micro.
        hud.prepare()
        _ = Self.sounds
        DispatchQueue.global(qos: .userInitiated).async { _ = HUDRibbon.sprite }
        recorder.prewarm()
    }

    private func refreshKeys() {
        hotkey.keys = modes.shortcutKeys.union([settings.triggerKey])
    }

    /// Relance la surveillance du clavier (après l'octroi de l'autorisation Accessibilité).
    func restartHotkey() { hotkey.start() }

    // MARK: Touches

    private func keyPressed(_ key: TriggerKey) {
        switch phase {
        case .recording(let handsFree):
            if handsFree || settings.triggerMode == .toggle { finishRecording() }
        case .transcribing, .polishing, .translating:
            return
        default:
            pressDate = Date()
            pressedKey = key == settings.triggerKey ? nil : key
            beginRecording()
        }
    }

    private func keyReleased(_ key: TriggerKey) {
        guard case .recording(let handsFree) = phase, !handsFree, settings.triggerMode == .hold else { return }
        // Un appui bref passe en mode mains libres : on parle, puis on rappuie pour finir.
        if let pressDate, Date().timeIntervalSince(pressDate) < 0.3 {
            phase = .recording(handsFree: true)
            return
        }
        finishRecording()
    }

    /// La touche faisait partie d'un raccourci clavier (⌥+lettre) : on annule sans bruit.
    private func interrupted() {
        guard case .recording = phase, let pressDate, Date().timeIntervalSince(pressDate) < 0.6 else { return }
        cancel(silently: true)
    }

    // MARK: Liens murmure://, menu

    func toggleFromMenu(mode: UUID? = nil) {
        switch phase {
        case .recording: finishRecording()
        case .transcribing, .polishing, .translating: return
        default:
            pressDate = .distantPast
            pressedKey = nil
            forcedModeID = mode
            beginRecording(handsFree: true)
        }
    }

    func startFromLink(mode: UUID?) {
        guard case .idle = phase else { return }
        toggleFromMenu(mode: mode)
    }

    /// Change le mode de la dictée en cours (menu du panneau).
    func switchCurrentMode(to mode: Mode) {
        forcedModeID = mode.id
        currentMode = mode
    }

    // MARK: Cycle

    private func beginRecording(handsFree: Bool = false) {
        guard Setup.shared.isReady(selectedModel) else {
            fail(tr("Ramage termine son installation. Réessayez dans un instant.", "Ramage is finishing setup. Try again in a moment."))
            PanelController.shared.show(.general)
            return
        }
        guard license.canDictate else {
            fail(tr("Votre essai gratuit est terminé. Activez Ramage pour continuer à dicter.", "Your free trial has ended. Activate Ramage to keep dictating."))
            PanelController.shared.show(.license)
            return
        }
        guard AudioRecorder.permission != .denied else {
            fail(tr("Ramage n'a pas accès au micro. Autorisez-le dans Réglages Système > Confidentialité > Micro.", "Ramage can't access the microphone. Allow it in System Settings > Privacy & Security > Microphone."))
            return
        }
        DropCardController.shared.dismiss()
        // Le mode d'une touche dédiée est connu tout de suite : le bandeau l'affiche dès l'appui.
        currentMode = modes.mode(forcedModeID) ?? pressedKey.flatMap { key in modes.modes.first { $0.shortcut == key } }
        // Le bandeau d'abord : il doit apparaître à l'instant où la touche est enfoncée.
        let started = Date()
        recordingStart = started
        phase = .recording(handsFree: handsFree || settings.triggerMode == .toggle)
        hud.show()
        // Le son, lui, attend un souffle : ⌘C fait avec ⌘ droite annule avant, sans bip.
        DispatchQueue.main.asyncAfter(deadline: .now() + (handsFree ? 0 : 0.12)) { [weak self] in
            guard let self, case .recording = self.phase, self.recordingStart == started else { return }
            self.play("Tink")
        }

        context = DictationContext.frontmost()
        currentMode = resolvedMode()
        recorder.start(onLevel: { [weak self] value in
            guard let self, self.recordingStart == started, case .recording = self.phase else { return }
            // Lissage : montée rapide, descente douce.
            self.level = value > self.level ? value : self.level * 0.82 + value * 0.18
        }, onFailure: { [weak self] error in
            guard let self, self.recordingStart == started else { return }
            self.finishCapture()
            self.fail(error.localizedDescription)
        })
        contextTask = Task { [weak self] in
            let details = await Task.detached(priority: .userInitiated) { DictationContext.capture() }.value
            guard let self, self.recordingStart == started else { return }
            let url = self.context.browserURL
            self.context = details
            self.context.browserURL = url
            self.currentMode = self.resolvedMode()
        }

        // L'URL du navigateur arrive un peu plus tard (AppleScript) : le mode peut alors changer.
        let wantsURL = modes.modes.contains { !$0.websites.isEmpty || $0.includeBrowserURL }
        if wantsURL, let bundle = context.appBundleID, DictationContext.browsers[bundle] != nil {
            Task {
                let url = await DictationContext.browserURL(bundleID: bundle)
                guard self.recordingStart == started, case .recording = self.phase else { return }
                self.context.browserURL = url
                self.currentMode = self.resolvedMode()
            }
        }
    }

    private func resolvedMode() -> Mode {
        if let forced = modes.mode(forcedModeID) { return forced }
        return modes.resolve(shortcut: pressedKey, context: context)
    }

    func cancel(silently: Bool = false) {
        DropCardController.shared.dismiss()
        guard case .recording = phase else { return }
        recorder.stop()
        phase = .idle
        finishCapture()
        if !silently { play("Funk") }
        hud.hide()
    }

    func finishRecording() {
        guard case .recording = phase else { return }
        let started = recordingStart
        phase = .transcribing
        recorder.stop { [weak self] samples in
            guard let self, self.recordingStart == started, self.phase == .transcribing else { return }
            self.transcribeRecording(samples)
        }
        level = 0
        play("Pop")
    }

    private func transcribeRecording(_ samples: [Float]) {
        let duration = Double(samples.count) / AudioRecorder.sampleRate
        let mode = resolvedMode()
        let forced = forcedModeID != nil
        forcedModeID = nil
        guard duration > 0.35 else { finishQuietly(); return }
        let pending = contextTask
        contextTask = nil
        Task { [weak self] in
            await pending?.value
            guard let self else { return }
            let final = forced || !mode.isMain ? mode : self.resolvedMode()
            self.finishCapture()
            await self.run(samples: samples, duration: duration, mode: final, context: self.context)
        }
    }

    private func finishCapture() {
        recordingStart = nil
        level = 0
        forcedModeID = nil
        contextTask?.cancel()
        contextTask = nil
    }

    private func run(samples: [Float], duration: TimeInterval, mode initialMode: Mode, context: DictationContext) async {
        let started = Date()
        let model = selectedModel
        var mode = initialMode
        do {
            let engine = try await models.engine(for: model)
            let language = settings.language == "auto" || model.isEnglishOnly ? nil : settings.language
            var text = try await engine.transcribe(samples, language: language, vocabulary: settings.dictionary)
            text = TextProcessing.apply(text, replacements: [])
            license.recordUsage(seconds: duration)

            // Le mot déclencheur est prioritaire sur tout le reste.
            if let (triggered, rest) = modes.triggerMatch(in: text) {
                mode = triggered
                text = rest
                currentMode = triggered
            }
            guard !text.isEmpty else { finishQuietly(); return }

            // Transcription brute de Parakeet : l'historique la garde à côté du texte nettoyé.
            let rawText = text
            let hasInstructions = !mode.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if mode.cleanup, !hasInstructions, settings.aiEnabled {
                // Dictée simple : Murmure Cleanup 2 (0,1 à 0,3 s). Repli sur les règles s'il est absent,
                // trop lent ou si sa sortie s'éloigne du texte dicté.
                text = await CleanupModel.shared.clean(text).text
            } else if mode.cleanup || hasInstructions {
                text = TextProcessing.removeFillers(text)
            }
            guard !text.isEmpty else { finishQuietly(); return }
            // Les nouveaux modes collent par défaut. Les modes existants gardent leur sortie enregistrée.
            var output = mode.outputMode
            var skipAI = false
            let audioFile = (mode.scriptBefore.isEmpty && mode.scriptAfter.isEmpty) ? nil : saveAudio(samples)
            defer { if let audioFile { try? FileManager.default.removeItem(at: audioFile) } }

            if mode.replacementTiming != .after {
                text = TextProcessing.apply(text, replacements: settings.replacements)
            }

            // Script avant l'IA : il peut sauter l'IA, changer la sortie ou basculer de mode.
            if !mode.scriptBefore.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let r = try await ScriptRunner.run(mode.scriptBefore, input: text, context: context, mode: mode,
                                                   audioDuration: duration, audioFile: audioFile)
                guard !r.output.isEmpty else { finishQuietly(); return }
                text = r.output
                skipAI = r.skipAI
                if let name = r.switchMode, let next = modes.mode(named: name) {
                    mode = next
                    output = next.outputMode
                }
                if let o = r.outputMode { output = o }
            }

            // La dictée simple ne passe pas par le LLM généraliste (0,7 à 3 s, et il réécrivait des mots) :
            // Cleanup 2 l'a déjà nettoyée plus haut. Le LLM reste pour les modes qui ont des consignes.
            // Traduire, écrire un mail : c'est le rôle des modes, chacun sur sa touche.
            if settings.aiEnabled, hasInstructions, !skipAI {
                phase = .polishing(mode.name)
                do {
                    text = try await ai.process(text, mode: mode, context: context, settings: settings)
                } catch {
                    // L'IA n'est pas disponible : on insère quand même la transcription.
                    NSLog("Murmure IA : \(error.localizedDescription)")
                }
            }

            if let target = mode.translateTo {
                phase = .translating(Languages.name(target))
                text = try await Translator.shared.translate(text, from: settings.language, to: target)
            }

            if !mode.scriptAfter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let r = try await ScriptRunner.run(mode.scriptAfter, input: text, context: context, mode: mode,
                                                   audioDuration: duration, audioFile: audioFile)
                guard !r.output.isEmpty else { finishQuietly(); return }
                text = r.output
                if let o = r.outputMode { output = o }
            }

            if mode.replacementTiming != .before {
                text = TextProcessing.apply(text, replacements: settings.replacements)
            }

            // Aucun champ de texte sous le curseur : coller ne mènerait nulle part. Le texte est copié
            // et une carte le propose à glisser dans le champ voulu.
            let nowhere = output == .paste && TextInserter.focusedFieldAcceptsText() == false
            if nowhere { output = .copy }
            TextInserter.insert(text, mode: output, restoreClipboard: settings.restoreClipboard)
            if nowhere { DropCardController.shared.show(text) }
            lastText = text
            license.recordWords(TextProcessing.wordCount(text))
            history.add(HistoryEntry(date: Date(), text: text, rawText: text == rawText ? nil : rawText,
                                     modelName: model.name, modeName: mode.isMain ? nil : mode.name,
                                     duration: duration, processingTime: Date().timeIntervalSince(started)),
                        limit: settings.historyLimit)
            phase = .done(nowhere ? tr("À glisser", "Ready to drag") : output == .copy ? tr("Copié", "Copied") : output == .historyOnly ? tr("Enregistré", "Saved") : tr("Collé", "Pasted"))
            hud.hide(after: nowhere ? 0.5 : output == .copy || output == .historyOnly ? 1.4 : 0.5)
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func finishQuietly() {
        phase = .idle
        finishCapture()
        hud.hide()
    }

    private func saveAudio(_ samples: [Float]) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("murmure-\(UUID().uuidString).wav")
        return (try? WAV.encode(samples, sampleRate: Int(AudioRecorder.sampleRate)).write(to: url)) != nil ? url : nil
    }

    private func fail(_ message: String) {
        phase = .failed(message)
        hud.show()
        hud.hide(after: 4)
    }

    /// Captures d'écran en CI : affiche l'indicateur dans un état donné, sans enregistrer.
    func showDemoHUD(_ state: String) {
        if state == "drop" {
            DropCardController.shared.show(tr("Salut Léa, je t'envoie les photos ce soir. On se cale un appel demain, ça te va ?", "Hi Lea, I'll send you the photos tonight. Can we set up a call tomorrow?"))
            return
        }
        switch state {
        case "polishing": phase = .polishing(tr("Ton soigné", "Polished tone"))
        case "done": phase = .done(tr("Collé", "Pasted"))
        case "failed": phase = .failed(tr("Micro indisponible", "Microphone unavailable"))
        default: phase = .recording(handsFree: false); level = 0.7
        }
        hud.show()
    }

    func resetIfFinished() {
        switch phase {
        case .done, .failed: phase = .idle
        default: break
        }
    }

    /// Sons de Murmure (Resources/Sounds, synthétisés par Scripts/sounds/make-sounds.swift),
    /// chargés une fois : jouer ne coûte alors rien au moment de l'appui.
    private static let sounds: [String: NSSound] = {
        var map: [String: NSSound] = [:]
        for name in ["start", "stop", "cancel"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Sounds"),
               let sound = NSSound(contentsOf: url, byReference: false) {
                sound.volume = 0.9
                map[name] = sound
            }
        }
        return map
    }()

    private func play(_ name: String) {
        guard settings.playSounds else { return }
        // Noms historiques (sons système) vers les sons de Murmure ; repli sur le son système si absent.
        let own = ["Tink": "start", "Pop": "stop", "Funk": "cancel"][name] ?? name
        if let sound = Self.sounds[own] {
            sound.stop()
            sound.play()
        } else {
            NSSound(named: NSSound.Name(name))?.play()
        }
    }
}
