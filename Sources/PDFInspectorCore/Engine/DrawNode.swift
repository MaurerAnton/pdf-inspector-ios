// SPDX-License-Identifier: AGPL-3.0-only
// Ported from shardulvs/pdfinspector-android (commit ced9758)
// Original Copyright (c) 2026 Shardul Vikram Singh (MIT)
// Swift port Copyright (c) 2026 Anton Maurer (AGPL-3.0-only)

import Foundation

public enum NodeKind: String, Equatable, Sendable {
    case group = "GROUP"
    case text = "TEXT"
    case path = "PATH"
    case image = "IMAGE"
}

/// Reference to a PDF stream object inside a document (original or appended in incremental save).
public struct PDFStreamHandle: Equatable, Sendable {
    public let objectNumber: Int
    public var dictionary: PDFDictionary
    public var rawData: [UInt8]
    public var isNew: Bool

    public init(objectNumber: Int, dictionary: PDFDictionary, rawData: [UInt8], isNew: Bool = false) {
        self.objectNumber = objectNumber
        self.dictionary = dictionary
        self.rawData = rawData
        self.isNew = isNew
    }
}

/// Reference snapshot of a PDF page's boxes, resources, and content stream.
public struct PDFPageModel: Equatable, Sendable {
    public let index: Int
    public let reference: PDFReference
    public let dictionary: PDFDictionary
    public let resources: PDFDictionary
    public let mediaBox: Bounds
    public let cropBox: Bounds
    public let rotation: Int
    public let contentBytes: [UInt8]
    public let contentObjectNumbers: [Int]

    public init(
        index: Int,
        reference: PDFReference,
        dictionary: PDFDictionary,
        resources: PDFDictionary,
        mediaBox: Bounds,
        cropBox: Bounds,
        rotation: Int,
        contentBytes: [UInt8],
        contentObjectNumbers: [Int]
    ) {
        self.index = index
        self.reference = reference
        self.dictionary = dictionary
        self.resources = resources
        self.mediaBox = mediaBox
        self.cropBox = cropBox
        self.rotation = rotation
        self.contentBytes = contentBytes
        self.contentObjectNumbers = contentObjectNumbers
    }
}

/// One node in the inspector tree, mapped to a contiguous run of content-stream
/// tokens `[startIndex, endIndex]` so it can be highlighted, deleted, or rewritten.
/// `ctm` is the CTM active at the node, used to map page-space edits into the local
/// matrix of a `q/cm/Q` wrapper; `font` is the run's font, used to re-encode text.
public final class DrawNode: Identifiable, Equatable, @unchecked Sendable {
    public let id: Int
    public let kind: NodeKind
    public let label: String
    public let detail: String
    public let startIndex: Int
    public let endIndex: Int
    public let bounds: Bounds?
    public let colorArgb: UInt32?
    public let raw: String
    public let children: [DrawNode]
    public let text: String?
    public let ctm: Affine?
    public let font: PDFFont?
    public let fontResourceName: String?
    public let fontSize: Float
    public let colorSpace: String?

    public init(
        id: Int,
        kind: NodeKind,
        label: String,
        detail: String,
        startIndex: Int,
        endIndex: Int,
        bounds: Bounds?,
        colorArgb: UInt32?,
        raw: String,
        children: [DrawNode],
        text: String? = nil,
        ctm: Affine? = nil,
        font: PDFFont? = nil,
        fontResourceName: String? = nil,
        fontSize: Float = 0,
        colorSpace: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.detail = detail
        self.startIndex = startIndex
        self.endIndex = endIndex
        self.bounds = bounds
        self.colorArgb = colorArgb
        self.raw = raw
        self.children = children
        self.text = text
        self.ctm = ctm
        self.font = font
        self.fontResourceName = fontResourceName
        self.fontSize = fontSize
        self.colorSpace = colorSpace
    }

    public static func == (lhs: DrawNode, rhs: DrawNode) -> Bool {
        lhs.id == rhs.id &&
        lhs.kind == rhs.kind &&
        lhs.label == rhs.label &&
        lhs.startIndex == rhs.startIndex &&
        lhs.endIndex == rhs.endIndex
    }
}

public struct ParsedPage: Equatable, Sendable {
    public let tokens: [PDFObject]
    public let root: DrawNode
    public let leaves: [DrawNode]

    public init(tokens: [PDFObject], root: DrawNode, leaves: [DrawNode]) {
        self.tokens = tokens
        self.root = root
        self.leaves = leaves
    }

    public static func == (lhs: ParsedPage, rhs: ParsedPage) -> Bool {
        lhs.tokens == rhs.tokens && lhs.root == rhs.root && lhs.leaves == rhs.leaves
    }
}

public func findNode(_ node: DrawNode, id: Int?) -> DrawNode? {
    guard let id else { return nil }
    if node.id == id { return node }
    for child in node.children {
        if let found = findNode(child, id: id) { return found }
    }
    return nil
}

public func collectGroupIds(_ node: DrawNode, into set: inout Set<Int>) {
    if node.kind == .group { set.insert(node.id) }
    for child in node.children {
        collectGroupIds(child, into: &set)
    }
}

public func collectAllGroupIds(_ node: DrawNode) -> Set<Int> {
    var set = Set<Int>()
    collectGroupIds(node, into: &set)
    return set
}
