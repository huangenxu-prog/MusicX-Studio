import SwiftUI

/// Compact, dark glass selection panel. The common playback state owns the deadline.
struct MXLightSleepTimer: View {
    @Binding var deadline: Double
    let onClose: () -> Void
    private let options = [15, 30, 60, 90, 120]

    var body: some View {
        VStack(spacing: 0) {
            Text("睡眠定时").font(.system(size: 23, weight: .bold))
                .padding(.top, 18)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = max(0, Int(ceil(deadline - context.date.timeIntervalSince1970)))
                Text(seconds > 0 ? "剩余 \(seconds / 60):\(String(format: "%02d", seconds % 60))" : "定时停止播放音乐")
                    .font(.system(size: 13)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.66))
            }.padding(.top, 5).padding(.bottom, 12)
            ForEach(options, id: \.self) { minutes in
                Divider().overlay(.white.opacity(0.10))
                Button {
                    deadline = Date().addingTimeInterval(Double(minutes * 60)).timeIntervalSince1970
                    onClose()
                } label: {
                    Text("\(minutes) 分钟")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 46)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Divider().overlay(.white.opacity(0.10))
            Button {
                deadline = 0
                onClose()
            } label: {
                Text("关闭定时").frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 48).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 20).padding(.bottom, 6)
        .frame(maxWidth: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.22), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .accessibilityAddTraits(.isModal)
    }
}
