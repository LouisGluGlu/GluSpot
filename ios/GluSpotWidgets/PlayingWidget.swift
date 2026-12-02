import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct GluSpotWidgets: WidgetBundle {
    var body: some Widget { PlayingActivityWidget() }
}

private extension PlayingAttributes.ContentState {
    var colour: Color { Color(red: Double(tint >> 16 & 255) / 255, green: Double(tint >> 8 & 255) / 255, blue: Double(tint & 255) / 255) }
    /// The card: deep in the song's colour; ink chosen by its brightness.
    var card: Color { colour.mix(with: .black, by: 0.52) }
    var end: Date { start.addingTimeInterval(Double(durationMs) / 1000) }
}

private struct Art: View {
    let s: PlayingAttributes.ContentState
    let size: CGFloat
    var body: some View {
        Group {
            if let d = s.cover, let i = UIImage(data: d) { Image(uiImage: i).resizable().scaledToFill() }
            else { s.colour.overlay { Image(systemName: "music.note").foregroundStyle(.white.opacity(0.8)) } }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.22, style: .continuous))
    }
}

private struct Bar: View {
    let s: PlayingAttributes.ContentState
    var body: some View {
        if s.playing, s.durationMs > 0, s.end > .now {
            ProgressView(timerInterval: s.start...s.end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear)
        } else {
            ProgressView(value: s.durationMs > 0 ? min(1, Double(s.positionMs) / Double(s.durationMs)) : 0).progressViewStyle(.linear)
        }
    }
}

private struct Controls: View {
    let s: PlayingAttributes.ContentState
    var size: CGFloat = 22
    var body: some View {
        HStack(spacing: size * 0.9) {
            Button(intent: PreviousSongIntent()) { Image(systemName: "backward.fill") }
            Button(intent: TogglePlayIntent()) { Image(systemName: s.playing ? "pause.fill" : "play.fill").font(.system(size: size * 1.3)) }
            Button(intent: NextSongIntent()) { Image(systemName: "forward.fill") }
        }
        .font(.system(size: size))
        .buttonStyle(.plain)
    }
}

struct PlayingActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PlayingAttributes.self) { ctx in
            // Lock screen: cover, song, the line being sung, the bar and the buttons.
            let s = ctx.state
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Art(s: s, size: 54)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        Text(s.artist).font(.system(size: 13)).opacity(0.7).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Controls(s: s)
                }
                if !s.line.isEmpty { Text(s.line).font(.system(size: 15, weight: .bold)).lineLimit(1).contentTransition(.opacity) }
                Bar(s: s).tint(.white)
            }
            .foregroundStyle(.white)
            .padding(16)
            .activityBackgroundTint(s.card)
            .activitySystemActionForegroundColor(.white)
            .widgetURL(URL(string: "gluspot://player"))
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Art(s: s, size: 52).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) { Controls(s: s, size: 20).padding(.trailing, 6).frame(maxHeight: .infinity) }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(s.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        if !s.line.isEmpty { Text(s.line).font(.system(size: 15, weight: .bold)).foregroundStyle(s.colour.mix(with: .white, by: 0.45)).lineLimit(1) }
                        Bar(s: s).tint(s.colour.mix(with: .white, by: 0.3))
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Art(s: s, size: 22)
            } compactTrailing: {
                // The song's colour, beating while it plays.
                Image(systemName: s.playing ? "waveform" : "pause.fill").foregroundStyle(s.colour.mix(with: .white, by: 0.35))
                    .symbolEffect(.variableColor.iterative, isActive: s.playing)
            } minimal: {
                Art(s: s, size: 22)
            }
            .keylineTint(s.colour)
            .widgetURL(URL(string: "gluspot://player"))
        }
    }
}
