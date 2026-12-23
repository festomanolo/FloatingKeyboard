// KeyGrid.swift
// Turns rows of KeySpecs into rectangles, and answers "which key is under this point?".
// Pure geometry, so it is unit-tested without any UI.

import CoreGraphics

struct PlacedKey: Identifiable {
    let id: String
    let spec: KeySpec
    let rect: CGRect
    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
}

struct KeyGrid {
    static let spacing: CGFloat = 5
    static let empty = KeyGrid(keys: [], reach: 0)

    let keys: [PlacedKey]
    /// How far outside its rectangle a key still answers. Half the gap on touch layouts
    /// (no dead strips between keys), zero on the others.
    let reach: CGFloat

    /// Lays rows out in `rect`; each key's width follows its `flex`, like CSS flex-grow.
    static func place(rows: [[KeySpec]], in rect: CGRect, idSuffix: String = "") -> [PlacedKey] {
        guard !rows.isEmpty, rect.width > 0, rect.height > 0 else { return [] }
        let height = max(20, (rect.height - spacing * CGFloat(rows.count - 1)) / CGFloat(rows.count))
        var placed: [PlacedKey] = []
        for (index, row) in rows.enumerated() where !row.isEmpty {
            let flex = row.reduce(0) { $0 + $1.flex }
            let unit = max(0, rect.width - spacing * CGFloat(row.count - 1)) / flex
            var x = rect.minX
            let y = rect.minY + CGFloat(index) * (height + spacing)
            for spec in row {
                let width = unit * spec.flex
                if !spec.isGap {
                    placed.append(PlacedKey(id: spec.id + idSuffix, spec: spec,
                                            rect: CGRect(x: x, y: y, width: width, height: height)))
                }
                x += width + spacing
            }
        }
        return placed
    }

    /// Like `place`, but on one shared grid: a key two units wide covers exactly two keys and the
    /// gap between them, so columns line up from row to row.
    static func placeAligned(rows: [[KeySpec]], in rect: CGRect) -> [PlacedKey] {
        let units = rows.map { $0.reduce(0) { $0 + $1.flex } }.max() ?? 0
        guard units > 0, rect.width > 0, rect.height > 0 else { return [] }
        let column = (rect.width + spacing) / units
        let line = (rect.height + spacing) / CGFloat(rows.count)
        return rows.enumerated().flatMap { index, row in
            var x = rect.minX
            return row.map { spec in
                defer { x += column * spec.flex }
                return PlacedKey(id: spec.id, spec: spec, rect: CGRect(x: x, y: rect.minY + CGFloat(index) * line,
                                                                       width: column * spec.flex - spacing, height: max(20, line - spacing)))
            }
        }
    }

    /// Two halves at the screen edges for two thumbs. The space bar is given to both.
    static func placeSplit(rows: [[KeySpec]], in rect: CGRect) -> [PlacedKey] {
        var left: [[KeySpec]] = [], right: [[KeySpec]] = []
        for row in rows {
            let middle = row.reduce(0) { $0 + $1.flex } / 2
            var x: CGFloat = 0
            var l: [KeySpec] = [], r: [KeySpec] = []
            for spec in row {
                if spec.isSpaceBar {
                    l.append(spec); r.append(spec)
                } else if x + spec.flex / 2 < middle {
                    l.append(spec)
                } else {
                    r.append(spec)
                }
                x += spec.flex
            }
            left.append(l); right.append(r)
        }
        let width = min(rect.width * 0.38, 520)
        let leftRect = CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
        let rightRect = CGRect(x: rect.maxX - width, y: rect.minY, width: width, height: rect.height)
        return place(rows: left, in: leftRect, idSuffix: "-L") + place(rows: right, in: rightRect, idSuffix: "-R")
    }

    func key(at point: CGPoint) -> PlacedKey? {
        if let exact = keys.first(where: { $0.rect.contains(point) }) { return exact }
        guard reach > 0 else { return nil }
        return keys.first { $0.rect.insetBy(dx: -reach, dy: -reach).contains(point) }
    }

    /// Typical key size, used to scale the ripple.
    var keySize: CGFloat {
        let widths = keys.map(\.rect.width).sorted()
        return widths.isEmpty ? 50 : widths[widths.count / 2]
    }
}
