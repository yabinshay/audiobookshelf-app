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

    private var background: Color { Color(red: 0.105, green: 0.115, blue: 0.125) }

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                if family == .systemSmall { small(snapshot) } else { medium(snapshot) }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "headphones").font(.system(size: 32, weight: .medium))
                    Text("Audiobookshelf").font(.caption.bold())
                    Text("打开 App 播放一本书").font(.caption2).foregroundColor(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundColor(.white)
        .widgetURL(URL(string: "audiobookshelf-widget://open"))
        .widgetBackgroundColor(background)
    }

    private func art(_ snapshot: WidgetSnapshot) -> some View {
        Group {
            if let data = snapshot.cover, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.09))
                    Image(systemName: "book.closed.fill").font(.title2).foregroundColor(.white.opacity(0.8))
                }
            }
        }.clipped().clipShape(RoundedRectangle(cornerRadius: 9))
    }
    private func progress(_ snapshot: WidgetSnapshot) -> some View {
        ProgressView(value: snapshot.progress).tint(Color.orange)
            .accessibilityLabel("收听进度")
            .accessibilityValue("\(Int(snapshot.progress * 100))%")
    }
    @ViewBuilder private func control(_ snapshot: WidgetSnapshot, _ command: WidgetCommand, _ icon: String, _ label: String) -> some View {
        if #available(iOS 17.0, *) {
            Button(intent: ABSWidgetPlaybackIntent(sessionID: snapshot.sessionID, command: command)) {
                Image(systemName: icon).font(.system(size: 22, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(Text(label))
        } else {
            Link(destination: URL(string: "audiobookshelf-widget://open")!) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 34)
            }.accessibilityLabel(Text("打开 App"))
        }
    }
    private func small(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                art(snapshot).frame(width: 54, height: 54)
                Spacer(minLength: 4)
                control(snapshot, .toggle, snapshot.isPlaying(at: entry.date) ? "pause.fill" : "play.fill", "播放或暂停")
                    .frame(width: 40)
            }
            Text(snapshot.title).font(.caption.bold()).lineLimit(2)
            Spacer(minLength: 0)
            progress(snapshot)
            Text(snapshot.notice ?? "\(Int(snapshot.progress * 100))% · 剩余 \(snapshot.remainingMinutes) 分钟")
                .font(.caption2).foregroundColor(.white.opacity(0.72)).lineLimit(1)
        }.padding(12)
    }
    private func medium(_ snapshot: WidgetSnapshot) -> some View {
        VStack(spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
                art(snapshot).frame(width: 62, height: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(snapshot.title).font(.subheadline.bold()).lineLimit(2)
                    Text(snapshot.author).font(.caption2).foregroundColor(.white.opacity(0.72)).lineLimit(1)
                    progress(snapshot)
                    Text(snapshot.notice ?? "\(Int(snapshot.progress * 100))% · 剩余 \(snapshot.remainingMinutes) 分钟")
                        .font(.caption2).foregroundColor(.white.opacity(0.72)).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                control(snapshot, .backward, "gobackward", "后退 \(snapshot.backward) 秒")
                control(snapshot, .toggle, snapshot.isPlaying(at: entry.date) ? "pause.fill" : "play.fill", "播放或暂停")
                control(snapshot, .forward, "goforward", "前进 \(snapshot.forward) 秒")
            }
        }.padding(12)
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
        let configuration = StaticConfiguration(kind: WidgetSnapshot.kind, provider: ListeningProvider()) { entry in
            ListeningView(entry: entry)
        }
        .configurationDisplayName("继续收听")
        .description("控制最近播放的有声书或播客。")
        .supportedFamilies([.systemSmall, .systemMedium])
        if #available(iOS 17.0, *) {
            configuration.contentMarginsDisabled()
        } else {
            configuration
        }
    }
}
