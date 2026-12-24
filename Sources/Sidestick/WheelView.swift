import SidestickCore
import SwiftUI

struct WheelState: Equatable { var page = 0, slot: Int?, volume: Int? }

struct WheelView: View {
    static let size = CGSize(width: 520, height: 584)
    let state: WheelState

    var body: some View {
        let commands = Wheel.pages[state.page].commands
        VStack(spacing: 16) {
            Panel(radius: 23) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").foregroundStyle(Style.quiet).padding(.horizontal, 6)
                    ForEach(0..<Wheel.pages.count, id: \.self) { i in
                        Text(Wheel.pages[i].name).font(Style.font(16, i == state.page ? .bold : .medium))
                            .foregroundStyle(i == state.page ? Style.text : Style.quiet)
                            .padding(.horizontal, 14).frame(height: 34)
                            .background(i == state.page ? Style.raised : .clear, in: Capsule())
                    }
                    Image(systemName: "chevron.right").foregroundStyle(Style.quiet).padding(.horizontal, 6)
                }.font(.system(size: 13, weight: .bold)).padding(6)
            }
            ZStack {
                Circle().fill(Style.panel)
                Circle().strokeBorder(Style.line)
                if let s = state.slot { Wedge(index: s, inner: 98, outer: 246).fill(Style.accent) }
                ForEach(0..<8, id: \.self) { i in
                    let on = state.slot == i
                    VStack(spacing: 7) {
                        Image(systemName: commands[i].symbol).font(.system(size: 25, weight: .semibold)).frame(height: 30)
                        Text(commands[i].title).font(Style.font(14, .semibold)).multilineTextAlignment(.center).lineLimit(2)
                            .frame(width: 88).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(on ? Color(red: 0.04, green: 0.07, blue: 0.13) : Style.text)
                    .offset(Style.offset(i, 178))
                }
                Circle().strokeBorder(Style.line, lineWidth: 1.5).frame(width: 176, height: 176)
                centre(commands)
            }.frame(width: 500, height: 500)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func centre(_ commands: [Command]) -> some View {
        if let v = state.volume {
            VStack(spacing: 6) {
                Image(systemName: v == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 26)).foregroundStyle(Style.accent)
                Text("\(v)%").font(Style.font(24, .bold)).monospacedDigit().foregroundStyle(Style.text)
            }
        } else if let s = state.slot {
            VStack(spacing: 7) {
                Text("Let go to").font(Style.font(14)).foregroundStyle(Style.quiet)
                Text(commands[s].title).font(Style.font(20, .bold)).foregroundStyle(Style.text).multilineTextAlignment(.center)
                HStack(spacing: 5) { Glyph(kind: .face(3), size: 21); Text("repeat").font(Style.font(13)).foregroundStyle(Style.quiet) }
            }.frame(width: 140)
        } else {
            VStack(spacing: 8) {
                Text("Tilt a stick").font(Style.font(18, .bold)).foregroundStyle(Style.text)
                HStack(spacing: 5) { Image(systemName: "dpad.left.filled"); Image(systemName: "dpad.right.filled"); Text("page") }
                HStack(spacing: 5) { Image(systemName: "dpad.up.filled"); Image(systemName: "dpad.down.filled"); Text("volume") }
            }.font(Style.font(14)).foregroundStyle(Style.quiet)
        }
    }
}

/// A short message near the top of the screen.
struct Notice: Equatable { var symbol: String, title: String, detail: String? }

struct NoticeView: View {
    let notice: Notice
    var body: some View {
        Panel(radius: 26) {
            HStack(spacing: 13) {
                Image(systemName: notice.symbol).font(.system(size: 21, weight: .semibold)).foregroundStyle(Style.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.title).font(Style.font(17, .bold)).foregroundStyle(Style.text)
                    if let d = notice.detail { Text(d).font(Style.font(14)).foregroundStyle(Style.quiet) }
                }
            }.padding(.horizontal, 21).padding(.vertical, 12)
        }.fixedSize()
    }
}

/// A ring that closes on the pointer so it can be found again.
struct PingView: View {
    @State private var small = false
    var body: some View {
        Circle().strokeBorder(Style.accent, lineWidth: 5).shadow(color: .black.opacity(0.5), radius: 3)
            .scaleEffect(small ? 0.18 : 1).opacity(small ? 0.2 : 1)
            .onAppear { withAnimation(.easeIn(duration: 0.38)) { small = true } }
            .padding(6)
    }
}
