import SwiftUI
import UIKit

// MARK: - 致谢蜂窝（Apple Watch 式）
///
/// 为什么上一版非常卡：
/// 拖动、缩放时每一帧都改 @State，SwiftUI 整棵视图树重新布局——
/// 14 个 AsyncImage 按钮重新算位置、重新画阴影，每帧都来一遍。
/// 阴影（.shadow）+ 每帧布局是已知的卡顿组合。
///
/// 这一版直接按社区两个原始项目的做法写（Hexacon + WatchSpringboard 原型）：
/// - 一个 UIScrollView + 一个 contentView，图标位置只算一次，写死成
///   view.center，滚动、缩放时再也不算位置；
/// - 滚动、缩放只改每个图标的 CGAffineTransform（缩放 + 往里挪一点），
///   transform 不触发布局，系统在渲染层直接做，最快；
/// - 缩放用 UIScrollView 自带的双指缩放（硬件加速），不用 SwiftUI 的
///   .scaleEffect；头像图片只下载一次，缓存在内存里，不用 AsyncImage。
///
/// 为什么上一版看着是“平面”的，没有 Apple Watch 那种立体感：
/// 1. 没有阴影——上一版为了不卡，把阴影全删了，只剩描边；
///    Watch 的立体感一半来自每个图标下面的投影。
/// 2. 没有往里挪——上一版只缩放不平移；Watch 上图标越小越往屏幕
///    中心靠，像贴在一个球面上，缩放 + 平移才是鱼眼的感觉。
/// 3. 背景是系统灰——Watch 是纯黑底 + 中心微微亮，图标才“浮”起来。
///
/// 这一版把三样都补上，而且不卡：
/// - 阴影画在外层容器上（内层只负责把图片裁成圆形——masksToBounds 会
///   把阴影裁掉，所以必须分两层），shadowPath 是写死的圆形路径，
///   不用每帧重新算，再加 shouldRasterize 缓存，滚动时不重新画；
/// - 往里挪按 WatchSpringboard 的做法：按（1 - scale）往视口中心拉；
/// - 背景改成纯黑 + 中心一点径向亮光；边缘图标缩得更小（最小 0.45）。
///
/// 布局算法还是六边形坐标系：axial 坐标（q, r），图标按环一圈圈往外排，
/// 中心 1 个，第一环 6 个，第二环 12 个……；屏幕坐标
/// x = spacing × (q + r/2)，y = spacing × (√3/2 × r)。
/// 参考：gautier-gdx/Hexacon（MIT）、lmmenge/WatchSpringboard-Prototype。
struct CreditsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selected: CreditedProject?
    @State private var resetSignal = 0

    var body: some View {
        NavigationStack {
            ZStack {
                // 纯黑底 + 中心一点亮光：图标才“浮”起来（Watch 的底就是纯黑）。
                Color.black.ignoresSafeArea()
                RadialGradient(
                    gradient: Gradient(colors: [.white.opacity(0.10), .clear]),
                    center: .center, startRadius: 0, endRadius: 320
                )
                .ignoresSafeArea()
                HoneycombScrollView(projects: creditedProjects, resetSignal: $resetSignal) { project in
                    selected = project
                }
                .ignoresSafeArea()

                VStack {
                    Spacer()
                    Text("拖动平移 · 双指缩放 · 点头像放大查看\n只收录我们真正用到的项目")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 12)
                }
            }
            .navigationTitle("致谢与参考项目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("复位") { resetSignal += 1 }
                }
            }
            .sheet(item: $selected) { project in
                CreditDetailView(project: project)
            }
        }
    }
}

/// 蜂窝滚动视图：UIScrollView 包装。
/// 位置只算一次；滚动/缩放只改 transform；图片只下载一次。
private struct HoneycombScrollView: UIViewRepresentable {
    let projects: [CreditedProject]
    @Binding var resetSignal: Int
    let onSelect: (CreditedProject) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(projects: projects, onSelect: onSelect)
    }

    func makeUIView(context: Context) -> UIScrollView {
        context.coordinator.buildScrollView()
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        // 首次有尺寸时缩放到刚好装下整个蜂窝（build 时可能还没尺寸）。
        if !context.coordinator.didInitialShowAll {
            context.coordinator.didInitialShowAll = true
            context.coordinator.showAll(animated: false)
        }
        // 复位信号变了 = 用户点了“复位”：缩放到刚好装下整个蜂窝。
        if context.coordinator.lastResetSignal != resetSignal {
            context.coordinator.lastResetSignal = resetSignal
            context.coordinator.showAll(animated: true)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        private let projects: [CreditedProject]
        private let onSelect: (CreditedProject) -> Void
        private var scrollView: UIScrollView?
        private var contentView: UIView?
        /// 外层容器（带阴影）+ 内层图片（裁成圆形），一一对应。
        private var itemViews: [UIView] = []
        private var imageViews: [UIImageView] = []
        private var imageCache: [String: UIImage] = [:]
        private var loading: Set<String> = []
        private var zoomScaleCache: CGFloat = 1
        fileprivate var lastResetSignal = 0
        fileprivate var didInitialShowAll = false

        private let itemSize: CGFloat = 64
        private let spacing: CGFloat = 78
        private let minScale: CGFloat = 0.45

        init(projects: [CreditedProject], onSelect: @escaping (CreditedProject) -> Void) {
            self.projects = projects
            self.onSelect = onSelect
        }

        // MARK: 搭建：位置只算一次

        func buildScrollView() -> UIScrollView {
            let scrollView = UIScrollView()
            scrollView.delaysContentTouches = false
            scrollView.showsHorizontalScrollIndicator = false
            scrollView.showsVerticalScrollIndicator = false
            scrollView.alwaysBounceHorizontal = true
            scrollView.alwaysBounceVertical = true
            scrollView.decelerationRate = .fast
            scrollView.delegate = self
            scrollView.minimumZoomScale = 0.2
            scrollView.maximumZoomScale = 2.0

            let contentView = UIView()
            scrollView.addSubview(contentView)

            // 位置：axial 环形布局，一次算完，写死成 center。
            let positions = honeycombPositions(count: projects.count)
            let extent = (positions.map { max(abs($0.x), abs($0.y)) }.max() ?? 0) + itemSize
            let contentSize = CGSize(width: extent * 2 + 160, height: extent * 2 + 160)
            contentView.frame = CGRect(origin: .zero, size: contentSize)
            scrollView.contentSize = contentSize
            let center = CGPoint(x: contentSize.width / 2, y: contentSize.height / 2)

            for (index, project) in projects.enumerated() {
                // 外层容器：只负责阴影。阴影不能和圆形裁剪放同一层——
                // masksToBounds = true 会把阴影一起裁掉。
                // shadowPath 是写死的圆形路径（不用每帧算）+ shouldRasterize
                // 缓存，滚动、缩放时不重新画阴影，所以不卡。
                let container = UIView(frame: CGRect(x: 0, y: 0, width: itemSize, height: itemSize))
                container.center = CGPoint(x: center.x + positions[index].x, y: center.y + positions[index].y)
                container.layer.shadowColor = UIColor.black.cgColor
                container.layer.shadowOpacity = 0.5
                container.layer.shadowRadius = 8
                container.layer.shadowOffset = CGSize(width: 0, height: 4)
                container.layer.shadowPath = UIBezierPath(
                    ovalIn: CGRect(x: 0, y: 0, width: itemSize, height: itemSize)
                ).cgPath
                container.layer.shouldRasterize = true
                container.layer.rasterizationScale = container.traitCollection.displayScale > 0 ? container.traitCollection.displayScale : 3.0
                container.isUserInteractionEnabled = false

                // 内层图片：裁成圆形 + 一圈淡淡的光边（像镜片）。
                let imageView = UIImageView(image: placeholderImage(for: project))
                imageView.frame = container.bounds
                imageView.layer.cornerRadius = itemSize / 2
                imageView.layer.masksToBounds = true
                imageView.layer.borderWidth = 1
                imageView.layer.borderColor = UIColor.white.withAlphaComponent(0.25).cgColor
                container.addSubview(imageView)

                contentView.addSubview(container)
                itemViews.append(container)
                imageViews.append(imageView)
                loadAvatar(for: project, into: imageView)
            }

            let tap = UITapGestureRecognizer(target: self, action: #selector(didTap(_:)))
            scrollView.addGestureRecognizer(tap)

            self.scrollView = scrollView
            self.contentView = contentView
            return scrollView
        }

        // MARK: 滚动 / 缩放：只改 transform，不重新布局

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            applyTransforms()
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            zoomScaleCache = scrollView.zoomScale
            applyTransforms()
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            contentView
        }

        /// Hexacon 的 transformView + WatchSpringboard 的往里挪：
        /// 离屏幕边缘越近图标越小（曲线是 1 - (1 - t)² 缓出，边缘最小 0.45），
        /// 同时越小越往视口中心靠（按 1 - scale 拉过去），像贴在一个球面上——
        /// 这就是 Apple Watch 蜂窝的“鱼眼 / 立体感”，只缩放不平移看着就是平的。
        /// 平移量要除以 zoomScale：transform 是在 content 坐标系里算的，
        /// 屏幕上看到的位移会被缩放放 大 zoomScale 倍。
        private func applyTransforms() {
            guard let scrollView, let contentView else { return }
            let size = scrollView.bounds.size
            let distanceToBeOffset = spacing * zoomScaleCache
            let pull: CGFloat = 0.35
            for view in itemViews {
                // 先换算到 scrollView 坐标系，再减去 contentOffset，
                // 得到图标在当前可见视口里的位置（Hexacon 的做法）。
                var frame = scrollView.convert(view.frame, from: contentView)
                frame.origin.x -= scrollView.contentOffset.x
                frame.origin.y -= scrollView.contentOffset.y
                let center = CGPoint(x: frame.midX, y: frame.midY)
                let left = center.x
                let top = center.y
                let right = size.width - center.x
                let bottom = size.height - center.y
                let distanceToBorder = min(min(left, top), min(right, bottom)) * 2
                if distanceToBorder < distanceToBeOffset * 2 {
                    var scale = max(distanceToBorder / (distanceToBeOffset * 2), 0)
                    scale = 1 - pow(1 - scale, 2)
                    scale = scale * (1 - minScale) + minScale
                    let dx = (size.width / 2 - center.x) * (1 - scale) * pull / zoomScaleCache
                    let dy = (size.height / 2 - center.y) * (1 - scale) * pull / zoomScaleCache
                    view.transform = CGAffineTransform(translationX: dx, y: dy)
                        .scaledBy(x: scale, y: scale)
                } else {
                    view.transform = .identity
                }
            }
        }

        /// 复位：缩放到刚好装下整个蜂窝，居中。
        func showAll(animated: Bool) {
            guard let scrollView, let contentView else { return }
            let size = scrollView.bounds.size
            guard size.width > 0, size.height > 0 else { return }
            let fit = min(size.width / contentView.bounds.width, size.height / contentView.bounds.height)
            let zoom = max(scrollView.minimumZoomScale, min(fit, scrollView.maximumZoomScale))
            scrollView.setZoomScale(zoom, animated: animated)
            let offset = CGPoint(
                x: max((scrollView.contentSize.width - size.width) / 2, 0),
                y: max((scrollView.contentSize.height - size.height) / 2, 0)
            )
            scrollView.setContentOffset(offset, animated: animated)
            applyTransforms()
        }

        @objc private func didTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView, let contentView else { return }
            let point = gesture.location(in: contentView)
            // 命中离点击处最近的图标中心（在图标半径内才算点中）。
            var best: (index: Int, distance: CGFloat)?
            for (index, view) in itemViews.enumerated() {
                let d = hypot(view.center.x - point.x, view.center.y - point.y)
                if d < itemSize * 0.75, best == nil || d < best!.distance {
                    best = (index, d)
                }
            }
            if let best { onSelect(projects[best.index]) }
        }

        // MARK: 头像：只下载一次，缓存

        private func loadAvatar(for project: CreditedProject, into view: UIImageView) {
            let key = project.author
            if let cached = imageCache[key] {
                view.image = cached
                return
            }
            guard !loading.contains(key),
                  let url = URL(string: "https://github.com/\(key).png") else { return }
            loading.insert(key)
            URLSession.shared.dataTask(with: url) { [weak self, weak view] data, _, _ in
                guard let self, let data, let image = UIImage(data: data) else { return }
                DispatchQueue.main.async {
                    self.imageCache[key] = image
                    view?.image = image
                }
            }.resume()
        }

        /// 占位图：彩色圆 + 首字母，头像下好之前先顶着。
        private func placeholderImage(for project: CreditedProject) -> UIImage {
            let size = CGSize(width: 128, height: 128)
            let letter = String(project.author.prefix(1)).uppercased()
            let colors: [UIColor] = [.systemBlue, .systemGreen, .systemOrange, .systemPurple, .systemPink, .systemTeal]
            let color = colors[abs(project.author.hashValue) % colors.count]
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                color.setFill()
                ctx.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 56, weight: .semibold),
                    .foregroundColor: UIColor.white,
                ]
                let text = NSAttributedString(string: letter, attributes: attrs)
                let textSize = text.size()
                text.draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2))
            }
        }

        /// axial 环形布局：中心 1 个，第 k 环 6k 个。
        private func honeycombPositions(count: Int) -> [CGPoint] {
            let directions = [(1, 0), (1, -1), (0, -1), (-1, 0), (-1, 1), (0, 1)]
            var coords: [(Int, Int)] = [(0, 0)]
            var ring = 1
            while coords.count < count {
                var coord = (-ring, ring)
                for (dq, dr) in directions {
                    for _ in 0..<ring {
                        if coords.count >= count { break }
                        coords.append(coord)
                        coord = (coord.0 + dq, coord.1 + dr)
                    }
                }
                ring += 1
            }
            let h = sqrt(3.0) / 2.0
            return coords.map { coord in
                CGPoint(x: spacing * (CGFloat(coord.0) + CGFloat(coord.1) / 2),
                        y: spacing * CGFloat(h) * CGFloat(coord.1))
            }
        }
    }
}

/// 点头像后放大的详情页。
private struct CreditDetailView: View {
    let project: CreditedProject
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                AsyncImage(url: project.authorAvatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(.secondary.opacity(0.2))
                }
                .frame(width: 120, height: 120)
                .clipShape(Circle())
                .overlay(Circle().stroke(.separator, lineWidth: 1))

                VStack(spacing: 6) {
                    Text(project.title).font(.title3).fontWeight(.semibold)
                    Text(project.repo).font(.subheadline).foregroundStyle(.secondary)
                    Text(project.whatWeBorrowed)
                        .font(.body)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                Text("许可证：\(project.license)")
                    .font(.footnote).foregroundStyle(.secondary)

                Button {
                    openURL(URL(string: "https://github.com/\(project.repo)")!)
                } label: {
                    Label("在 GitHub 上打开", systemImage: "arrow.up.forward.app")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal)

                Spacer()
            }
            .padding(.top, 32)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
