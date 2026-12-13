import SwiftUI

/// 卡片长按拖动换位（额度页、组件页共用，大梁老师 2026-12-12 要的）。
///
/// 长按 0.35 秒拿起：卡片微微放大、浮起一层投影；拖到别的卡上方即与之换位，
/// 被换的卡用弹簧滑到空出的位置；松手落回新位置，顺序存进 UserDefaults。
/// 手势自绘，不走系统拖放：没有半透明虚影、全程跟手。
@MainActor
final class CardReorderModel<ID: Hashable>: ObservableObject {
    @Published var dragging: ID?
    @Published var offset: CGSize = .zero
    /// 平时实测的各卡布局位置（容器坐标系）
    var frames: [ID: CGRect] = [:]
    /// 拿起那一刻拍下的「槽位」：换位时两张卡互换槽位。
    /// 槽位只由序号决定（同序号同位置同尺寸），所以拖动中不必再量——
    /// 量的话会量到带拖动位移的位置，越拖越偏
    var slots: [ID: CGRect] = [:]
    var startCenter: CGPoint = .zero
}

/// 持久化的卡片顺序：存 rawValue 串
enum CardOrderStore {
    static func saved<K: RawRepresentable>(_ key: String) -> [K] where K.RawValue == String {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(K.init(rawValue:))
    }

    /// 按存档顺序排当前显示的卡：存档里没有的（新打开的）补到末尾
    static func merge<K: Equatable>(_ saved: [K], visible: [K]) -> [K] {
        let kept = saved.filter(visible.contains)
        return kept + visible.filter { !kept.contains($0) }
    }

    static func save<K: RawRepresentable>(_ key: String, order: [K]) where K.RawValue == String {
        // 隐藏着的卡保留在旧存档末尾，重新打开时不丢它原来的相对位置
        let old = UserDefaults.standard.stringArray(forKey: key) ?? []
        let shown = order.map(\.rawValue)
        UserDefaults.standard.set(shown + old.filter { !shown.contains($0) }, forKey: key)
    }
}

/// 两两一行的卡片排布（组件页用，大梁老师 2026-12-11 定）：单数时末行那张独占整行。
/// 用一个 Layout 而不是 VStack 套 HStack：卡片换行时视图身份不变，拖动中的手势才不会断
struct PairedRowsLayout: Layout {
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = (subviews.count + 1) / 2
        guard rows > 0 else { return }
        // 行高、列宽取整：卡片落在整点上，每张卡里的文字才按同样的方式对齐像素——
        // 落在半像素上的那一行，灰色小字会比别的行低一个像素（2026-12-12 实测）
        let rowHeight = floor((bounds.height - spacing * CGFloat(rows - 1)) / CGFloat(rows))
        let half = floor((bounds.width - spacing) / 2)
        for (i, view) in subviews.enumerated() {
            let row = i / 2
            let alone = i == subviews.count - 1 && subviews.count % 2 == 1
            let width = alone ? bounds.width : half
            let x = bounds.minX + (i % 2 == 0 ? 0 : bounds.width - half)
            let y = bounds.minY + CGFloat(row) * (rowHeight + spacing)
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: width, height: rowHeight))
        }
    }
}

extension View {
    /// 让一张卡可长按拖动换位。`space` 是容器上 `.coordinateSpace(name:)` 的名字
    func cardReorder<ID: Hashable>(_ id: ID, order: Binding<[ID]>, model: CardReorderModel<ID>,
                                   space: String, onCommit: @escaping () -> Void) -> some View {
        modifier(CardReorderModifier(id: id, order: order, model: model, space: space, onCommit: onCommit))
    }
}

private struct CardReorderModifier<ID: Hashable>: ViewModifier {
    let id: ID
    @Binding var order: [ID]
    @ObservedObject var model: CardReorderModel<ID>
    let space: String
    let onCommit: () -> Void

    func body(content: Content) -> some View {
        let active = model.dragging == id
        content
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { record(g.frame(in: .named(space))) }
                    .onChange(of: g.frame(in: .named(space))) { _, f in record(f) }
            })
            // 投影只在拿起时挂，且挂在卡片同款底板上：常挂一层透明投影，
            // 每张卡都得多一遍离屏绘制
            .background {
                if active {
                    RoundedRectangle(cornerRadius: DS.radiusCard, style: .continuous)
                        .fill(DS.card)
                        .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
                }
            }
            .scaleEffect(active ? 1.03 : 1)
            .offset(active ? model.offset : .zero)
            .zIndex(active ? 1 : 0)
            .gesture(
                LongPressGesture(minimumDuration: 0.35)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(space)))
                    .onChanged { value in
                        guard case .second(true, let drag) = value else { return }
                        if model.dragging != id { pickUp() }
                        if let drag { follow(drag.translation) }
                    }
                    .onEnded { _ in
                        guard model.dragging == id else { return }
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                            model.offset = .zero
                            model.dragging = nil
                        }
                        onCommit()
                    }
            )
    }

    /// 拖动中不记：那时量到的是带位移的位置
    private func record(_ frame: CGRect) {
        guard model.dragging == nil else { return }
        model.frames[id] = frame
    }

    private func pickUp() {
        model.slots = model.frames
        let f = model.frames[id] ?? .zero
        model.startCenter = CGPoint(x: f.midX, y: f.midY)
        model.offset = .zero
        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { model.dragging = id }
    }

    private func follow(_ t: CGSize) {
        let center = CGPoint(x: model.startCenter.x + t.width, y: model.startCenter.y + t.height)
        if let target = model.slots.first(where: { $0.key != id && $0.value.contains(center) })?.key,
           let from = order.firstIndex(of: id), let to = order.firstIndex(of: target) {
            // 互换槽位：换完手指仍落在自己的新槽位里，不会来回抖
            let mine = model.slots[id]
            model.slots[id] = model.slots[target]
            model.slots[target] = mine
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { order.swapAt(from, to) }
        }
        let slot = model.slots[id] ?? .zero
        model.offset = CGSize(width: center.x - slot.midX, height: center.y - slot.midY)
    }
}
