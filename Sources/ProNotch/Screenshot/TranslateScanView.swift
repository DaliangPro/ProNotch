import AppKit
import QuartzCore

/// 截图翻译进行中的「宽光带」扫描动画：一条柔和的光带从选区顶部匀速扫到底部，循环往复，
/// 让人明确感到「正在读这块内容」。只盖选区（视图 frame 即选区、裁掉越界部分），不碰工具栏。
///
/// 选型：大梁老师 2026-12-10 在「A 细亮线+拖尾 / B 宽光带 / C 细线无拖尾」离屏对比后拍板 B
///（对比视频见 docs/design/2026-12-10-截图翻译扫描动画候选.mp4）：带高 = 选区 35%，中间最亮 24%，2.4 秒/趟。
///
/// 全程 Core Animation：逐帧合成交给渲染服务，主线程只负责挂上与摘下——
/// 文字识别刚挪出主线程（冷编译曾卡住主线程 34 秒），动画不能再把主线程占回来。
final class TranslateScanView: NSView {
    static let period: CFTimeInterval = 2.4
    static let bandRatio: CGFloat = 0.35
    static let peakAlpha: CGFloat = 0.24

    private let band = CAGradientLayer()

    init(frame: NSRect, color: NSColor) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        band.colors = [color.withAlphaComponent(0).cgColor,
                       color.withAlphaComponent(Self.peakAlpha).cgColor,
                       color.withAlphaComponent(0).cgColor]
        band.startPoint = CGPoint(x: 0.5, y: 0)
        band.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.addSublayer(band)
        restartSweep()
    }

    required init?(coder: NSCoder) { nil }

    /// 纯装饰，点击穿透给下面的截图视图
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        restartSweep()
    }

    /// 按当前尺寸摆好光带并重挂动画：从选区上沿外整条移入，到下沿外整条移出（视图不翻转，y 向上）
    private func restartSweep() {
        let h = max(bounds.height * Self.bandRatio, 1)
        let top = bounds.height + h / 2, bottom = -h / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        band.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        band.position = CGPoint(x: bounds.midX, y: top)
        CATransaction.commit()
        let sweep = CABasicAnimation(keyPath: "position.y")
        sweep.fromValue = top
        sweep.toValue = bottom
        sweep.duration = Self.period
        sweep.timingFunction = CAMediaTimingFunction(name: .linear)
        sweep.repeatCount = .infinity
        band.add(sweep, forKey: "sweep")
    }
}
