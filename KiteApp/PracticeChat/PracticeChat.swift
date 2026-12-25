import SwiftUI

/// A pretend chat app, because WhatsApp isn't in the simulator. Nothing leaves it.
@main struct PracticeChat: App {
    var body: some Scene { WindowGroup { Chats() } }
}

struct Chats: View {
    private let chats = [("Sam", "Are we still on for 7?"), ("Mom", "Call me when you're free")]
    var body: some View {
        NavigationStack {
            List(chats, id: \.0) { name, message in
                NavigationLink { Chat(name: name, first: message) } label: {
                    VStack(alignment: .leading) { Text(name).font(.headline); Text(message).foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(message), 1 unread message")
            }
            .navigationTitle("Chats")
        }
    }
}

struct Chat: View {
    let name: String, first: String
    @State private var draft = ""
    @State private var sent: [String] = []
    var body: some View {
        List {
            Text(first)
            ForEach(sent, id: \.self) { Text("You: \($0)") }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                TextField("Message", text: $draft).textFieldStyle(.roundedBorder)
                Button("Send", systemImage: "paperplane.fill") { sent.append(draft); draft = "" }.labelStyle(.iconOnly).disabled(draft.isEmpty)
            }.padding().background(.bar)
        }
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
    }
}
