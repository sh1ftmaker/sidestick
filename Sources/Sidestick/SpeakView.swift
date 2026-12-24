import SwiftUI

struct SpeakState: Equatable {
    enum Step: Equatable { case starting, fetching, listening, writing }
    var step = Step.starting, words = "", level = 0.0
}

struct SpeakView: View {
    static let size = CGSize(width: 600, height: 168)
    let state: SpeakState

    var body: some View {
        Panel(radius: 34) {
            HStack(spacing: 22) {
                ZStack {
                    Circle().fill(Style.face[2].opacity(0.22)).scaleEffect(0.72 + state.level * 0.55)
                    Circle().fill(state.step == .listening ? Style.face[2] : Style.raised).frame(width: 68, height: 68)
                    Image(systemName: state.step == .writing ? "text.cursor" : "mic.fill").font(.system(size: 29, weight: .semibold))
                        .foregroundStyle(state.step == .listening ? Color(red: 0.16, green: 0.03, blue: 0.03) : Style.quiet)
                }.frame(width: 96, height: 96).animation(.linear(duration: 0.08), value: state.level)
                VStack(alignment: .leading, spacing: 10) {
                    Text(state.words.isEmpty ? title : state.words)
                        .font(Style.font(21, .semibold)).foregroundStyle(state.words.isEmpty ? Style.quiet : Style.text)
                        .lineLimit(2).truncationMode(.head).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                    HStack(spacing: 7) {
                        Glyph(kind: .face(1), size: 25); Text("Let go to write it").padding(.trailing, 12)
                        Glyph(kind: .face(2), size: 25); Text("Cancel")
                    }.font(Style.font(15)).foregroundStyle(Style.quiet).opacity(state.step == .writing ? 0 : 1)
                }
            }
            .padding(.leading, 26).padding(.trailing, 28)
            .frame(width: Self.size.width, height: Self.size.height)
        }
    }

    private var title: String {
        switch state.step {
        case .starting: "One moment…"
        case .fetching: "Getting the speech model. This happens once."
        case .listening: "Listening. Say what you want to write."
        case .writing: "Writing…"
        }
    }
}
