import CoreGraphics

public struct Masonry: Equatable {
    public private(set) var frames: [CGRect] = []
    public private(set) var contentHeight: CGFloat = 0

    public static func columns(for width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> Int {
        max(1, Int((width + spacing) / (minimum + spacing)))
    }

    /// Places each item in the shortest column.
    public init(heights: [CGFloat], width: CGFloat, columns: Int, spacing: CGFloat, inset: CGFloat, topInset: CGFloat? = nil) {
        let itemWidth = floor((width - inset * 2 - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        var bottoms = [CGFloat](repeating: topInset ?? inset, count: columns)
        for height in heights {
            let column = bottoms.indices.min { bottoms[$0] < bottoms[$1] }!
            frames.append(CGRect(x: inset + CGFloat(column) * (itemWidth + spacing), y: bottoms[column], width: itemWidth, height: height))
            bottoms[column] += height + spacing
        }
        contentHeight = frames.isEmpty ? 0 : bottoms.max()! - spacing + (topInset ?? inset)
    }

    public enum Direction { case up, down, left, right }

    /// The item an arrow key should land on.
    public func neighbor(of index: Int, _ direction: Direction) -> Int? {
        guard frames.indices.contains(index) else { return frames.isEmpty ? nil : 0 }
        let origin = frames[index]
        let candidates = frames.indices.filter { candidate in
            let frame = frames[candidate]
            switch direction {
            case .up: return frame.minX == origin.minX && frame.minY < origin.minY
            case .down: return frame.minX == origin.minX && frame.minY > origin.minY
            case .left: return frame.minX < origin.minX
            case .right: return frame.minX > origin.minX
            }
        }
        return candidates.min { distance(origin, frames[$0]) < distance(origin, frames[$1]) }
    }

    private func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.minX - b.minX) * 4 + abs(a.minY - b.minY)
    }
}
