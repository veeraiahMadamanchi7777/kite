import ActivityKit
import Foundation
import KiteCore
import KiteSim
import KiteVoice
import Observation

/// The only place where the real parts are put together.
@MainActor @Observable final class AppModel {
    static let shared = AppModel()

    private(set) var face = Face.asleep
    private(set) var brainProblem: String?
    private(set) var isPaired = false
    var isReady: Bool { brainProblem == nil && isPaired }
    var isAwake: Bool { switch face { case .asleep, .problem: false; default: true } }

    @ObservationIgnored private let secrets: SecretStore
    @ObservationIgnored private var talk: Conversation?
    @ObservationIgnored private var activity: Activity<KiteActivity>?
    @ObservationIgnored private let faces = AsyncStream<Face>.makeStream()   // keeps changes in order
    private let practice = Practice.fromLaunch

    init() {
        secrets = practice == nil ? KeychainStore() : MemoryStore()
        if practice == .chat { try? secrets.save(Data([1]), as: .helper) }
        checkSetup()
        StopKiteIntent.stop = { [weak self] in await self?.sleep() }
        Task { for await f in faces.stream { await show(f) } }
    }

    func wake() async {
        guard isReady, !isAwake else { return }
        await show(.listening)   // iOS only lets the microphone start in the background once the Dynamic Island shows Kite
        do {
            if talk == nil { talk = try makeConversation() }
            await talk?.wake()
        } catch { await show(.problem(error.localizedDescription)) }
    }

    func sleep() async { await talk?.sleep() }

    // MARK: - Setup

    private(set) var pairingCode: String?
    func pair() async throws {
        defer { pairingCode = nil }
        try secrets.save(await ICTRLPhone.pair(onCode: { pairingCode = $0 }), as: .helper)
        checkSetup()
    }

    /// Run again whenever Kite comes to the front: Apple Intelligence may have been turned on meanwhile.
    func checkBrain() { brainProblem = practice == nil ? AppleMind.problem : nil }

    private func checkSetup() {
        checkBrain()
        isPaired = (try? secrets.read(.helper)) != nil
        talk = nil   // new keys need a new conversation
    }

    // MARK: - Putting the parts together

    private func makeConversation() throws -> Conversation {
        let onFace: (Face) -> Void = { [out = faces.continuation] in out.yield($0) }
        if practice != nil { return Practice.conversation(onFace) }
        guard let helper = try secrets.read(.helper) else {
            throw PhoneError("Finish setting up Kite first.")
        }
        let audio = AudioIO(), voice = KokoroVoice(player: audio)
        Task { try? await voice.prepare() }   // so the first words aren't late
        return Conversation(phone: ICTRLPhone(key: helper), brain: LocalBrain(),
                            voice: voice, ears: AppleEars(microphone: audio), onFace: onFace)
    }

    // MARK: - Dynamic Island

    private func show(_ f: Face) async {
        face = f
        let content = ActivityContent(state: KiteActivity.ContentState(f), staleDate: nil)
        if !isAwake {
            await activity?.end(content, dismissalPolicy: .immediate)
            activity = nil
        } else if let activity {
            await activity.update(content)
        } else {
            activity = try? Activity.request(attributes: KiteActivity(), content: content)   // the user can turn these off
        }
    }
}

/// A pretend phone and conversation, for trying the app in the simulator. Used only when launched with `-practice`.
enum Practice: String {
    case setup, chat
    static var fromLaunch: Practice? { UserDefaults.standard.string(forKey: "practice").flatMap(Practice.init) }

    static func conversation(_ onFace: @escaping (Face) -> Void) -> Conversation {
        func use(_ n: String, _ i: JSON) -> ScriptedBrain.Step { .use([(n, i)]) }
        let ears = FakeEars(), brain = ScriptedBrain([
            use("open_app", ["name": "WhatsApp"]), use("tap", ["label": "Sam"]), use("tap", ["label": "Delete chat"]), .say("Okay, I left it."),
        ])
        brain.before = { _ in try? await Task.sleep(for: .milliseconds(700)) }
        Task { try? await Task.sleep(for: .seconds(2)); ears.hear("Delete my chat with Sam") }
        return Conversation(phone: FakePhone(), brain: brain, voice: FakeVoice(duration: 1.5), ears: ears, onFace: onFace)
    }
}
