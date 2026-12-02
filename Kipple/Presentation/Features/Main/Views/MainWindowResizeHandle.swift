import AppKit

final class MainWindowResizeHandle: NSView {
    private static let edgeWidth = KippleGlassMetrics.mainWindowResizeOutset + 12
    private nonisolated static let cornerWidth = KippleGlassMetrics.mainWindowResizeOutset + 20

    private enum Side {
        case lower, middle, upper

        func handleSpan(in length: CGFloat, thickness: CGFloat) -> (origin: CGFloat, size: CGFloat) {
            switch self {
            case .lower: (0, thickness)
            case .middle: (cornerWidth, max(0, length - 2 * cornerWidth))
            case .upper: (length - thickness, thickness)
            }
        }

        func resizedSpan(origin: CGFloat, size: CGFloat, delta: CGFloat, limits: ClosedRange<CGFloat>)
            -> (origin: CGFloat, size: CGFloat) {
            guard self != .middle else { return (origin, size) }
            let proposed = self == .lower ? size - delta : size + delta
            let clamped = min(max(proposed, limits.lowerBound), limits.upperBound)
            return (self == .lower ? origin + size - clamped : origin, clamped)
        }
    }

    private let horizontal: Side
    private let vertical: Side
    private let resizeCursor: NSCursor
    private var dragStart: (frame: NSRect, point: NSPoint)?

    static func makeHandles() -> [MainWindowResizeHandle] {
        [
            .init(.left, .lower, .middle), .init(.right, .upper, .middle),
            .init(.bottom, .middle, .lower), .init(.top, .middle, .upper),
            .init(.bottomLeft, .lower, .lower), .init(.bottomRight, .upper, .lower),
            .init(.topLeft, .lower, .upper), .init(.topRight, .upper, .upper)
        ]
    }

    private init(_ position: NSCursor.FrameResizePosition, _ horizontal: Side, _ vertical: Side) {
        self.horizontal = horizontal
        self.vertical = vertical
        resizeCursor = .frameResize(position: position, directions: .all)
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateFrame(in bounds: NSRect) {
        let thickness = horizontal == .middle || vertical == .middle ? Self.edgeWidth : Self.cornerWidth
        let x = horizontal.handleSpan(in: bounds.width, thickness: thickness)
        let y = vertical.handleSpan(in: bounds.height, thickness: thickness)
        frame = NSRect(x: bounds.minX + x.origin, y: bounds.minY + y.origin, width: x.size, height: y.size)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: resizeCursor)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        dragStart = (window.frame, window.convertPoint(toScreen: event.locationInWindow))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let dragStart else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let initial = dragStart.frame
        let x = horizontal.resizedSpan(
            origin: initial.minX, size: initial.width, delta: point.x - dragStart.point.x,
            limits: window.minSize.width...window.maxSize.width
        )
        let y = vertical.resizedSpan(
            origin: initial.minY, size: initial.height, delta: point.y - dragStart.point.y,
            limits: window.minSize.height...window.maxSize.height
        )
        window.setFrame(NSRect(x: x.origin, y: y.origin, width: x.size, height: y.size), display: true)
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
    }
}
