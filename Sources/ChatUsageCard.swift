import SwiftUI

extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 255)/255, green: Double((rgb >> 8) & 255)/255,
                  blue: Double(rgb & 255)/255, opacity: 1)
    }
}

struct ChatUsageRing: View {
    let remaining: Int
    let diameter: CGFloat
    var body: some View {
        ZStack {
            Circle().strokeBorder(.white.opacity(0.16),lineWidth:diameter*0.076)
            Circle().inset(by:diameter*0.038).trim(from:0,to:CGFloat(remaining)/100)
                .stroke(Color(rgb:0x62E8BA),style:StrokeStyle(lineWidth:diameter*0.076,lineCap:.round))
                .rotationEffect(.degrees(-90))
            VStack(spacing:0) {
                Text("\(remaining)%").font(.system(size:diameter*0.269,weight:.bold))
                Text("left").font(.system(size:diameter*0.208,weight:.medium)).opacity(0.76)
            }
        }.frame(width:diameter,height:diameter)
    }
}

struct ChatUsageCard: View {
    let usage: ChatUsage
    let status: String
    @Environment(\.colorScheme) private var scheme

    private func meter(_ window: ChatUsage.Window) -> some View {
        let mint = Color(rgb:scheme == .dark ? 0x65E6B8 : 0x087C64)
        let color = window.remaining <= 10 ? Color.red : window.remaining <= 25 ? .orange : mint
        return VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.firstTextBaseline) {
                Text(window.name + " limit").font(.system(size:14,weight:.semibold))
                Spacer()
                Text("\(window.remaining)% left").font(.system(size:15,weight:.bold)).foregroundStyle(color)
            }
            GeometryReader { box in
                ZStack(alignment:.leading) {
                    Capsule().fill(.primary.opacity(0.10))
                    Capsule().fill(color.gradient).frame(width:box.size.width*CGFloat(window.remaining)/100)
                }
            }.frame(height:7)
            HStack {
                Text("\(window.used)% used")
                Spacer()
                if let reset = window.resetLabel { Text("Resets " + reset) }
            }.font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.82)
        }
    }

    private func stat(_ title: String, _ amount: Int64) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(title).font(.system(size:11)).foregroundStyle(.secondary)
            Text(amount.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))))
                .font(.system(size:16,weight:.semibold,design:.rounded)).monospacedDigit()
        }.lineLimit(1).minimumScaleFactor(0.8)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Label("Codex usage",systemImage:"chart.bar.fill").font(.system(size:12,weight:.semibold))
                Spacer()
                Text(status).font(.system(size:11)).foregroundStyle(.secondary)
            }
            ForEach(usage.windows.indices,id:\.self) { i in meter(usage.windows[i]) }
            if usage.windows.isEmpty {
                Text("No limit reported. Check that Codex is signed in to ChatGPT.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if usage.latest != nil || usage.lifetime != nil || usage.streak != nil {
                Divider()
                HStack(spacing:12) {
                    if let day = usage.latest { stat(day.label+" tokens",day.tokens) }
                    Spacer(minLength:0)
                    if let n = usage.lifetime { stat("Total tokens",n) }
                    if let n = usage.streak {
                        Spacer(minLength:0)
                        stat("Day streak",Int64(n))
                    }
                }
            }
        }
        .padding(.horizontal,16).padding(.vertical,12).frame(width:324)
        .accessibilityElement(children:.combine)
    }

    func menuItem() -> NSMenuItem {
        let host = NSHostingView(rootView:self)
        host.frame.size = host.fittingSize
        let card = NSMenuItem()
        card.view = host
        return card
    }
}
