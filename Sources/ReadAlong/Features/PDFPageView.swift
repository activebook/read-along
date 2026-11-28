import AppKit
import PDFKit
import SwiftUI
import ReadAlongCore

/// Native `PDFView` wrapper preserving original PDF rendering (`ADR-002`) with bidirectional page sync (`LINK-01`).
struct PDFPageView: NSViewRepresentable {
    let document: PDFDocument
    let zoomMode: ZoomMode
    /// 1-based physical page number managed by `ReadingSession`.
    let page: Int
    let onPageChanged: (Int) -> Void
    let onScaleChanged: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PagePDFView {
        let view = PagePDFView()
        view.document = document
        view.displayDirection = .vertical
        view.backgroundColor = .clear
        view.pageShadowsEnabled = false
        view.displaysPageBreaks = false
        view.minScaleFactor = 0.2
        view.maxScaleFactor = 8
        context.coordinator.onPageChanged = onPageChanged
        context.coordinator.onScaleChanged = onScaleChanged
        view.onLayout = { [weak coordinator = context.coordinator] size in
            coordinator?.handleLayout(size: size)
        }
        view.onMoveToWindow = { [weak coordinator = context.coordinator] hasWindow in
            coordinator?.handleMoveToWindow(hasWindow: hasWindow)
        }
        view.onUserScroll = { [weak coordinator = context.coordinator] in
            coordinator?.handleUserScroll()
        }
        context.coordinator.observe(view)
        context.coordinator.apply(zoomMode, to: view)
        context.coordinator.show(page: page, in: view)
        return view
    }

    func updateNSView(_ view: PagePDFView, context: Context) {
        context.coordinator.onPageChanged = onPageChanged
        context.coordinator.onScaleChanged = onScaleChanged
        if view.document !== document {
            view.document = document
            context.coordinator.resetForNewDocument(page: page, zoomMode: zoomMode, in: view)
            return
        }
        context.coordinator.apply(zoomMode, to: view)
        context.coordinator.show(page: page, in: view)
    }

    static func dismantleNSView(_ view: PagePDFView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator {
        var onPageChanged: ((Int) -> Void)?
        var onScaleChanged: ((Double) -> Void)?
        private var zoomMode: ZoomMode?
        private var desiredPage: Int = 1
        private var appliedPage: Int?
        private var pendingTargetPage: Int?
        private var lastLayoutSize: CGSize = .zero
        private var hasSettledInitialPage = false
        private var isApplyingProgrammaticScroll = false
        private var observers: [NSObjectProtocol] = []
        private var scrollObserver: NSObjectProtocol?
        private weak var observedScrollView: NSScrollView?
        private var pendingReport: Task<Void, Never>?
        private var scrollTask: Task<Void, Never>?
        private weak var view: PDFView?

        func observe(_ view: PDFView) {
            self.view = view
            let center = NotificationCenter.default
            observers.append(center.addObserver(
                forName: .PDFViewPageChanged, object: view, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.pageChanged() }
            })
            observers.append(center.addObserver(
                forName: .PDFViewScaleChanged, object: view, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scaleChanged() }
            })
            attachScrollObserverIfNeeded(to: view)
        }

        func stop() {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers.removeAll()
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
            scrollObserver = nil
            observedScrollView = nil
            pendingReport?.cancel()
            pendingReport = nil
            scrollTask?.cancel()
            scrollTask = nil
        }

        func resetForNewDocument(page: Int, zoomMode: ZoomMode, in view: PDFView) {
            pendingReport?.cancel()
            pendingReport = nil
            scrollTask?.cancel()
            scrollTask = nil
            self.zoomMode = nil
            hasSettledInitialPage = false
            appliedPage = nil
            pendingTargetPage = page
            desiredPage = page
            lastLayoutSize = view.bounds.size
            isApplyingProgrammaticScroll = false
            attachScrollObserverIfNeeded(to: view)
            apply(zoomMode, to: view)
            show(page: page, in: view)
        }

        func apply(_ mode: ZoomMode, to view: PDFView) {
            guard mode != zoomMode else { return }
            zoomMode = mode
            view.autoScales = false
            switch mode {
            case .fitWidth:
                view.displayMode = .singlePageContinuous
                view.autoScales = true
            case .fitPage:
                view.displayMode = .singlePage
                view.autoScales = true
            case .custom(let scale):
                view.displayMode = .singlePageContinuous
                view.scaleFactor = scale
            }
            if hasSettledInitialPage, visiblePage(in: view) != desiredPage {
                pendingTargetPage = desiredPage
                schedulePendingScroll(immediate: false)
            }
        }

        func show(page: Int, in view: PDFView) {
            desiredPage = page
            if !hasSettledInitialPage || view.window == nil || view.bounds.width <= 0 || view.bounds.height <= 0 {
                let targetChanged = pendingTargetPage != page
                pendingTargetPage = page
                if view.window != nil, view.bounds.width > 0, view.bounds.height > 0,
                   targetChanged || scrollTask == nil {
                    schedulePendingScroll(immediate: false)
                }
                return
            }
            if page == appliedPage, pendingTargetPage == nil { return }
            if visiblePage(in: view) == page, pendingTargetPage == nil {
                appliedPage = page
                return
            }
            pendingTargetPage = page
            schedulePendingScroll(immediate: true)
        }

        func handleMoveToWindow(hasWindow: Bool) {
            guard hasWindow, let view else { return }
            attachScrollObserverIfNeeded(to: view)
            guard !hasSettledInitialPage || pendingTargetPage != nil else { return }
            pendingTargetPage = pendingTargetPage ?? desiredPage
            if scrollTask == nil {
                schedulePendingScroll(immediate: false)
            }
        }

        /// Re-applies the target page when the view first receives non-zero layout bounds or resizes (`READ-05`).
        func handleLayout(size: CGSize) {
            guard size.width > 0, size.height > 0, let view else { return }
            let sizeChanged = size != lastLayoutSize
            let wasZero = lastLayoutSize == .zero
            if sizeChanged { lastLayoutSize = size }

            if !hasSettledInitialPage || pendingTargetPage != nil {
                pendingTargetPage = pendingTargetPage ?? desiredPage
                if sizeChanged || scrollTask == nil {
                    schedulePendingScroll(immediate: false)
                }
                return
            }

            if sizeChanged, !wasZero, visiblePage(in: view) != desiredPage {
                pendingTargetPage = desiredPage
                schedulePendingScroll(immediate: false)
            }
        }

        /// Cancels any pending programmatic auto-scroll so user trackpad/wheel input takes immediate priority.
        func handleUserScroll() {
            guard scrollTask != nil || pendingTargetPage != nil || isApplyingProgrammaticScroll else { return }
            scrollTask?.cancel()
            scrollTask = nil
            pendingTargetPage = nil
            hasSettledInitialPage = true
            isApplyingProgrammaticScroll = false
        }

        private func attachScrollObserverIfNeeded(to view: PDFView) {
            let scrollView = view.documentView?.enclosingScrollView
                ?? view.subviews.compactMap { $0 as? NSScrollView }.first
            guard let scrollView, observedScrollView !== scrollView else { return }
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
            observedScrollView = scrollView
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleUserScroll() }
            }
        }

        private func schedulePendingScroll(immediate: Bool) {
            guard let view,
                  view.window != nil,
                  view.bounds.width > 0,
                  view.bounds.height > 0,
                  let targetPage = pendingTargetPage
            else { return }

            pendingReport?.cancel()
            pendingReport = nil
            scrollTask?.cancel()
            isApplyingProgrammaticScroll = true

            if immediate {
                _ = performScroll(to: targetPage, in: view)
                appliedPage = targetPage
            }

            scrollTask = Task { @MainActor [weak self] in
                if immediate {
                    try? await Task.sleep(for: .milliseconds(60))
                    guard !Task.isCancelled, let self, let view = self.view, self.pendingTargetPage == targetPage else {
                        return
                    }
                    if self.visiblePage(in: view) != targetPage {
                        _ = self.performScroll(to: targetPage, in: view)
                    }
                    self.finishPendingScroll(targetPage: targetPage)
                    return
                }

                // Wait one frame for AppKit's in-flight layout, safe-area insets, and autoScales pass.
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, let self, let view = self.view, self.pendingTargetPage == targetPage else {
                    return
                }

                for delayMs in [40, 100, 180] {
                    if self.visiblePage(in: view) != targetPage {
                        _ = self.performScroll(to: targetPage, in: view)
                    }
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled, let view = self.view, self.pendingTargetPage == targetPage else {
                        return
                    }
                    if self.visiblePage(in: view) == targetPage {
                        break
                    }
                }

                if self.visiblePage(in: view) != targetPage {
                    _ = self.performScroll(to: targetPage, in: view)
                }
                self.finishPendingScroll(targetPage: targetPage)
            }
        }

        private func finishPendingScroll(targetPage: Int) {
            appliedPage = targetPage
            pendingTargetPage = nil
            hasSettledInitialPage = true
            isApplyingProgrammaticScroll = false
            scrollTask = nil
        }

        @discardableResult
        private func performScroll(to pageNumber: Int, in view: PDFView) -> Bool {
            guard let target = view.document?.page(at: pageNumber - 1) else { return false }
            view.layoutSubtreeIfNeeded()
            if view.displayMode == .singlePage {
                view.go(to: target)
            } else {
                let bounds = target.bounds(for: view.displayBox)
                let destination = PDFDestination(page: target, at: CGPoint(x: bounds.minX, y: bounds.maxY))
                view.go(to: destination)
            }
            view.layoutSubtreeIfNeeded()
            return visiblePage(in: view) == pageNumber
        }

        private func pageChanged() {
            guard !isApplyingProgrammaticScroll, pendingTargetPage == nil, hasSettledInitialPage else { return }
            pendingReport?.cancel()
            pendingReport = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                self?.reportVisiblePage()
            }
        }

        private func reportVisiblePage() {
            guard let view, let page = visiblePage(in: view) else { return }
            desiredPage = page
            appliedPage = page
            onPageChanged?(page)
        }

        private func scaleChanged() {
            guard let view else { return }
            onScaleChanged?(view.scaleFactor)
            if (!hasSettledInitialPage || pendingTargetPage != nil), scrollTask == nil {
                pendingTargetPage = pendingTargetPage ?? desiredPage
                schedulePendingScroll(immediate: false)
            }
        }

        /// Selects the page covering the largest area of the viewport.
        private func visiblePage(in view: PDFView) -> Int? {
            let visible = view.visiblePages
            guard !visible.isEmpty, let document = view.document else { return nil }
            let viewport = view.bounds
            var best: (page: PDFPage, area: CGFloat)?
            for page in visible {
                let frame = view.convert(page.bounds(for: view.displayBox), from: page)
                let overlap = viewport.intersection(frame)
                let area = overlap.isNull ? 0 : overlap.width * overlap.height
                if best.map({ area > $0.area }) ?? true { best = (page, area) }
            }
            guard let best else { return nil }
            return document.index(for: best.page) + 1
        }
    }
}

/// Requests first-responder focus on window attachment so text selection (`READ-04`) works immediately.
final class PagePDFView: PDFView {
    var onLayout: ((CGSize) -> Void)?
    var onMoveToWindow: ((Bool) -> Void)?
    var onUserScroll: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { window.makeFirstResponder(self) }
        onMoveToWindow?(window != nil)
    }

    override func layout() {
        super.layout()
        onLayout?(bounds.size)
    }

    override func scrollWheel(with event: NSEvent) {
        onUserScroll?()
        super.scrollWheel(with: event)
    }
}
