import ActivityKit
import DesignSystem
import SwiftUI
import WidgetKit

@main
struct IronGuardWidgets: WidgetBundle {
    var body: some Widget {
        LockWidget()
        JourneyWidget()
        LockLiveActivity()
    }
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snap: WidgetSnapshot?
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: .now, snap: nil) }
    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: .now, snap: IGShared.read(WidgetSnapshot.self, .widgetSnapshot)))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let e = SnapshotEntry(date: .now, snap: IGShared.read(WidgetSnapshot.self, .widgetSnapshot))
        // Countdowns render with Text(timerInterval:) so one entry per hour is enough.
        completion(Timeline(entries: [e], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ig.lock", provider: SnapshotProvider()) { entry in
            LockWidgetView(entry: entry).containerBackground(IG.Palette.canvas, for: .widget)
        }
        .configurationDisplayName("widget.lock.name")
        .description("widget.lock.desc")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryCircular])
    }
}

struct LockWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        if let end = entry.snap?.lockEndsAt.map({ Date(timeIntervalSince1970: $0) }), end > entry.date {
            switch family {
            case .accessoryCircular:
                ZStack { IGIcon.lock.view(size: 14, color: .primary).offset(y: -10); Text(end, style: .relative).font(.caption2).multilineTextAlignment(.center) }
            default:
                VStack(alignment: .leading, spacing: 6) {
                    HStack { IGIcon.checkShield.view(size: 18, color: IG.Palette.guardTeal); Text(LocalizedStringKey(entry.snap?.statusKey ?? "status.protected")).font(.caption.bold()) }
                    Text("widget.lock.until").font(.caption2).foregroundStyle(.secondary)
                    Text(end, format: .dateTime.day().month().hour().minute()).font(.headline)
                    Text(timerInterval: entry.date...end, countsDown: true).font(.caption.monospacedDigit())
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                IGIcon.lock.view(size: 18, color: IG.Palette.inkMuted)
                Text("widget.lock.none").font(.caption)
            }
        }
    }
}

struct JourneyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ig.journey", provider: SnapshotProvider()) { entry in
            JourneyWidgetView(entry: entry).containerBackground(IG.Palette.canvas, for: .widget)
        }
        .configurationDisplayName("widget.journey.name")
        .description("widget.journey.desc")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct JourneyWidgetView: View {
    let entry: SnapshotEntry
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if let since = entry.snap?.gamblingFreeSince {
                    let days = max(0, Int(entry.date.timeIntervalSince1970 - since) / 86_400)
                    Text("\(days)").font(IG.Font.bigNumber).foregroundStyle(IG.Palette.guardTeal)
                    Text("widget.journey.days").font(.caption)
                } else {
                    Text("widget.journey.start").font(.caption)
                }
            }
            if let p = entry.snap?.goalPercentX100, let name = entry.snap?.goalName {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressRing(progress: Double(p) / 10_000, lineWidth: 6).frame(width: 44, height: 44)
                    Text(name).font(.caption2).lineLimit(1)
                }
            }
        }
    }
}

struct LockLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LockActivityAttributes.self) { ctx in
            HStack {
                IGIcon.checkShield.view(size: 24, color: IG.Palette.guardTeal)
                VStack(alignment: .leading) {
                    Text(LocalizedStringKey(ctx.state.statusKey)).font(.headline)
                    Text(timerInterval: Date.now...max(ctx.state.endsAt, .now), countsDown: true).monospacedDigit()
                }
                Spacer()
            }
            .padding()
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { IGIcon.checkShield.view(size: 22, color: IG.Palette.guardTeal) }
                DynamicIslandExpandedRegion(.center) { Text(LocalizedStringKey(ctx.state.statusKey)) }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(timerInterval: Date.now...max(ctx.state.endsAt, .now), countsDown: true).monospacedDigit()
                }
            } compactLeading: {
                IGIcon.lock.view(size: 14, color: IG.Palette.guardTeal)
            } compactTrailing: {
                Text(ctx.state.endsAt, style: .relative).monospacedDigit().frame(maxWidth: 56)
            } minimal: {
                IGIcon.lock.view(size: 14, color: IG.Palette.guardTeal)
            }
        }
    }
}
