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
            bottomInset: 0,
            containerHeight: 300,
            startThreshold: 200,
            endThreshold: 1
        ).atStart)
        #expect(!LUIScrollEdgeMetrics.edges(
            visibleMinY: 201,
            visibleMaxY: 500,
            contentHeight: 1_000,
            bottomInset: 0,
            containerHeight: 300,
            startThreshold: 200,
            endThreshold: 1
        ).atStart)
        #expect(LUIScrollEdgeMetrics.edges(
            visibleMinY: 0,
            visibleMaxY: 989,
            contentHeight: 1_000,
            bottomInset: 0,
            containerHeight: 300,
            startThreshold: 1,
            endThreshold: 12
        ).atEnd)
        #expect(!LUIScrollEdgeMetrics.edges(
            visibleMinY: 0,
            visibleMaxY: 987,
            contentHeight: 1_000,
            bottomInset: 0,
            containerHeight: 300,
            startThreshold: 1,
            endThreshold: 12
        ).atEnd)
        #expect(LUIScrollEdgeMetrics.edges(
            visibleMinY: 0,
            visibleMaxY: 999,
            contentHeight: 1_000,
            bottomInset: 10,
            containerHeight: 300,
            startThreshold: 1,
            endThreshold: 12
        ).atEnd)
    }
}
