import CoreGraphics
import Testing
@testable import LUIAppleBackend

@Suite("Scroll edge thresholds")
struct LUIScrollEdgeThresholdTests {
    @Test("Configured distances decide near-edge state")
    func configuredDistances() {
        #expect(LUIScrollEdgeMetrics.edges(
            visibleMinY: 199,
            visibleMaxY: 500,
            contentHeight: 1_000,
            containerHeight: 300,
            bottomInset: 0,
            startThreshold: 200,
            endThreshold: 1
        ).atStart)
        #expect(!LUIScrollEdgeMetrics.edges(
            visibleMinY: 201,
            visibleMaxY: 500,
            contentHeight: 1_000,
            containerHeight: 300,
            bottomInset: 0,
            startThreshold: 200,
            endThreshold: 1
        ).atStart)
        #expect(LUIScrollEdgeMetrics.edges(
            visibleMinY: 0,
            visibleMaxY: 989,
            contentHeight: 1_000,
            containerHeight: 300,
            bottomInset: 0,
            startThreshold: 1,
            endThreshold: 12
        ).atEnd)
        #expect(!LUIScrollEdgeMetrics.edges(
            visibleMinY: 0,
            visibleMaxY: 987,
            contentHeight: 1_000,
            containerHeight: 300,
            bottomInset: 0,
            startThreshold: 1,
            endThreshold: 12
        ).atEnd)
        #expect(LUIScrollEdgeMetrics.edges(
            visibleMinY: 0,
            visibleMaxY: 1_000,
            contentHeight: 1_000,
            containerHeight: 300,
            bottomInset: 0,
            startThreshold: 1,
            endThreshold: 12
        ).atEnd)
        #expect(!LUIScrollEdgeMetrics.edges(
            visibleMinY: 0,
            visibleMaxY: 1_080,
            contentHeight: 1_000,
            containerHeight: 300,
            bottomInset: 100,
            startThreshold: 1,
            endThreshold: 12
        ).atEnd)
        #expect(LUIScrollEdgeMetrics.edges(
            visibleMinY: 0,
            visibleMaxY: 1_095,
            contentHeight: 1_000,
            containerHeight: 300,
            bottomInset: 100,
            startThreshold: 1,
            endThreshold: 12
        ).atEnd)
        #expect(LUIScrollEdgeMetrics.edges(
            visibleMinY: 0,
            visibleMaxY: 1_100,
            contentHeight: 1_000,
            containerHeight: 300,
            bottomInset: 100,
            startThreshold: 1,
            endThreshold: 12
        ).atEnd)
    }
}
