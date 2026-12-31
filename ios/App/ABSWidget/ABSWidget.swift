import SwiftUI
import WidgetKit
import UIKit

struct ListeningEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct ListeningProvider: TimelineProvider {
    func placeholder(in context: Context) -> ListeningEntry {
        ListeningEntry(date: Date(), snapshot: .preview)
    }
    func getSnapshot(in context: Context, completion: @escaping (ListeningEntry) -> Void) {
        completion(ListeningEntry(date: Date(), snapshot: context.isPreview ? .preview : WidgetSnapshotStore.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ListeningEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshotStore.load()
        var entries = [ListeningEntry(date: now, snapshot: snapshot)]
        if let snapshot = snapshot, snapshot.isPlaying(at: now) {
            entries.append(ListeningEntry(date: snapshot.updatedAt.addingTimeInterval(60), snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(900))))
    }
}

struct ListeningView: View {
    let entry: ListeningEntry
    @Environment(\.widgetFamily) private var family

    private var background: Color { Color(red: 0.075, green: 0.085, blue: 0.10) }
    private let accent = Color(red: 1.0, green: 0.74, blue: 0.47)

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.19, green: 0.27, blue: 0.37), background],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let data = snapshot.cover, let image = UIImage(data: data) {
                        GeometryReader { proxy in
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .clipped().blur(radius: 16).scaleEffect(1.25)
                        }.clipped()
                    }
                    LinearGradient(colors: [.black.opacity(0.22), .black.opacity(0.78)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    if family == .systemSmall { small(snapshot) } else { medium(snapshot) }
                }.clipped()
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "headphones").font(.system(size: 32, weight: .medium))
                    Text("Audiobookshelf").font(.caption.bold())
                    Text("打开 App 播放一本书").font(.caption2).foregroundColor(.white.opacity(0.65)).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundColor(.white)
        .widgetURL(URL(string: "audiobookshelf-widget://open"))
        .widgetBackgroundColor(background)
    }

    private func art(_ snapshot: WidgetSnapshot, width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Color.clear
            if let data = snapshot.cover, let image = UIImage(data: data) {
                // Preserve the entire cover, including portrait book covers.
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(width: width, height: height)
            } else {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: min(width, height) * 0.32, weight: .light))
                    .foregroundColor(.white.opacity(0.55))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.32), radius: 5, y: 3)
        .accessibilityLabel(Text("书籍封面"))
    }

    private func progress(_ snapshot: WidgetSnapshot) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(accent)
                    .frame(width: geometry.size.width * CGFloat(snapshot.progress))
            }
        }
        .frame(height: 4)
        .accessibilityLabel("收听进度")
        .accessibilityValue("\(Int(snapshot.progress * 100))%")
    }

    private func controlFace(_ icon: String, primary: Bool, size: CGFloat) -> some View {
        Image(systemName: icon)
            .font(.system(size: primary ? size * 0.43 : size * 0.52, weight: .semibold))
            .foregroundColor(primary ? .black : .white)
            .frame(width: size, height: size)
            .background {
                Circle().fill(primary ? Color.white.opacity(0.96) : Color.white.opacity(0.14))
                    .overlay(Circle().stroke(Color.white.opacity(0.30), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
            }
            .contentShape(Circle())
    }

    @ViewBuilder private func control(_ snapshot: WidgetSnapshot, _ command: WidgetCommand, _ icon: String, _ label: String, primary: Bool = false, size: CGFloat = 36) -> some View {
        if #available(iOS 17.0, *) {
            Button(intent: ABSWidgetPlaybackIntent(sessionID: snapshot.sessionID, command: command)) {
                controlFace(icon, primary: primary, size: size)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(label))
        } else {
            Link(destination: URL(string: "audiobookshelf-widget://open")!) {
                controlFace(icon, primary: primary, size: size)
            }
            .accessibilityLabel(Text("打开 App"))
        }
    }

    private func playButton(_ snapshot: WidgetSnapshot, size: CGFloat) -> some View {
        let playing = snapshot.isPlaying(at: entry.date)
        return control(snapshot, .toggle, playing ? "pause.fill" : "play.fill",
                       playing ? "暂停" : "播放", primary: true, size: size)
    }

    private func small(_ snapshot: WidgetSnapshot) -> some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height - 32)
            VStack(spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    art(snapshot, width: side, height: side)
                        .frame(maxWidth: .infinity)
                    playButton(snapshot, size: 44)
                        .padding(.bottom, 2)
                }
                Text(snapshot.notice ?? snapshot.title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                progress(snapshot)
            }
        }
        .padding(11)
    }

    private func medium(_ snapshot: WidgetSnapshot) -> some View {
        GeometryReader { geometry in
            let coverSide = min(geometry.size.height, geometry.size.width * 0.415)
            HStack(spacing: 12) {
                art(snapshot, width: coverSide, height: coverSide)
                VStack(alignment: .leading, spacing: 3) {
                    Text(snapshot.title)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .lineLimit(geometry.size.height < 140 ? 1 : 2)
                        .minimumScaleFactor(0.78)
                    if !snapshot.author.isEmpty {
                        Text(snapshot.author)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.62))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 1)
                    HStack {
                        control(snapshot, .backward, "gobackward", "后退 \(snapshot.backward) 秒", size: 36)
                        Spacer(minLength: 2)
                        playButton(snapshot, size: 46)
                        Spacer(minLength: 2)
                        control(snapshot, .forward, "goforward", "前进 \(snapshot.forward) 秒", size: 36)
                    }
                    Spacer(minLength: 1)
                    progress(snapshot)
                    Text(snapshot.notice ?? "\(Int(snapshot.progress * 100))% · 剩余 \(snapshot.remainingMinutes) 分钟")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.65))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(12)
    }
}

private extension View {
    @ViewBuilder func widgetBackgroundColor(_ color: Color) -> some View {
        if #available(iOS 17.0, *) {
            self.containerBackground(color, for: .widget)
        } else {
            self.background(color)
        }
    }
}

@main
struct ABSContinueListeningWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: ListeningProvider()) { entry in
            ListeningView(entry: entry)
        }
        .configurationDisplayName("继续收听")
        .description("控制最近播放的有声书或播客。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}
