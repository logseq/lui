package dev.lui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.unit.dp
import app.cash.paparazzi.DeviceConfig
import app.cash.paparazzi.Paparazzi
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class LuiResponsiveLayoutBehaviorTest {
    @get:Rule val paparazzi = Paparazzi(deviceConfig = DeviceConfig.PIXEL_5.copy(softButtons = false, screenWidth = 1600))

    private data class Frame(val x: Double, val y: Double, val width: Double, val height: Double)

    private fun capture(
        backend: LuiBackend,
        events: MutableList<LuiEvent>,
        width: Int,
        name: String,
    ): Map<Long, Frame> {
        val view = ComposeView(paparazzi.context).apply {
            setContent {
                LuiTheme {
                    Box { Box(Modifier.width(width.dp)) { backend.Content(1) } }
                }
            }
        }
        try {
            paparazzi.snapshot(view, name = name)
            return events.filterIsInstance<LuiEvent.FrameChanged>()
                .associate { it.node to Frame(it.x, it.y, it.width, it.height) }
        } finally {
            view.disposeComposition()
        }
    }

    private fun backend(events: MutableList<LuiEvent>, ops: List<String>): LuiBackend {
        val backend = LuiBackend(onEvent = { events += it })
        check(backend.applyBatch("""{"generation":1,"ops":[${ops.joinToString(",")}]}""")) {
            backend.lastError.orEmpty()
        }
        return backend
    }

    private fun boxOps(id: Int, parent: Int, index: Int, height: Int?, extra: List<String> = emptyList()): List<String> =
        listOfNotNull(
            """{"op":"create-node","id":$id,"kind":"box"}""",
            """{"op":"insert-child","parent":$parent,"child":$id,"index":$index}""",
            height?.let { """{"op":"set-prop","id":$id,"property":"height","value":$it}""" },
            """{"op":"set-prop","id":$id,"property":"frame-enabled","value":true}""",
        ) + extra.map {
            val parts = it.split("=", limit = 2)
            """{"op":"set-prop","id":$id,"property":"${parts[0]}","value":${parts[1]}}"""
        }

    private fun assertClose(expected: Double, actual: Double, label: String) =
        assertEquals(label, expected, actual, 0.75)

    @Test fun adaptiveColumnsUseInclusiveWidthThresholdAndKeepTrackWidthsInPartialRows() {
        fun make(): Pair<LuiBackend, MutableList<LuiEvent>> {
            val events = mutableListOf<LuiEvent>()
            val ops = mutableListOf(
                """{"op":"create-node","id":1,"kind":"grid"}""",
                """{"op":"set-prop","id":1,"property":"grid-template-columns","value":"adaptive(240)"}""",
                """{"op":"set-prop","id":1,"property":"gap","value":10}""",
            )
            for (id in 2..4) ops += boxOps(id, 1, id - 2, 20)
            return backend(events, ops) to events
        }
        val (narrowBackend, narrowEvents) = make()
        val narrow = capture(narrowBackend, narrowEvents, 489, "responsive-adaptive-489")
        assertClose(489.0, narrow.getValue(2).width, "489dp produces one adaptive column")
        assertClose(30.0, narrow.getValue(3).y, "single-column second item y")

        val (wideBackend, wideEvents) = make()
        val wide = capture(wideBackend, wideEvents, 490, "responsive-adaptive-490")
        assertClose(240.0, wide.getValue(2).width, "490dp produces two 240dp columns")
        assertClose(250.0, wide.getValue(3).x, "second column x includes the gap")
        assertClose(0.0, wide.getValue(3).y, "second item stays on first line")
        assertClose(240.0, wide.getValue(4).width, "partial final row keeps track width")
        assertClose(0.0, wide.getValue(4).x, "partial final row starts in first track")
        assertClose(30.0, wide.getValue(4).y, "partial final row y")
    }

    @Test fun mixedTracksAndIntersectingSpansReserveGapsAndCreateImplicitRows() {
        val events = mutableListOf<LuiEvent>()
        val ops = mutableListOf(
            """{"op":"create-node","id":1,"kind":"grid"}""",
            """{"op":"set-prop","id":1,"property":"grid-template-columns","value":"100px 100px 100px"}""",
            """{"op":"set-prop","id":1,"property":"grid-template-rows","value":"30px 30px"}""",
            """{"op":"set-prop","id":1,"property":"gap","value":10}""",
        )
        ops += boxOps(2, 1, 0, null, listOf("grid-column-span=2", "grid-row-span=2"))
        ops += boxOps(3, 1, 1, 20, listOf("grid-column-span=2"))
        ops += boxOps(4, 1, 2, 20)
        val frames = capture(backend(events, ops), events, 320, "responsive-grid-spans")
        assertClose(210.0, frames.getValue(2).width, "two-column span includes the inner gap")
        assertClose(70.0, frames.getValue(2).height, "two-row span includes the inner gap")
        assertClose(220.0, frames.getValue(4).x, "single item follows the span on the implicit row")
        assertClose(80.0, frames.getValue(4).y, "later items do not fill earlier holes")
        assertClose(0.0, frames.getValue(3).x, "wide item starts in the first implicit-row cell")
        assertClose(210.0, frames.getValue(3).width, "clamped two-column span width")
        assertClose(80.0, frames.getValue(3).y, "implicit row starts after explicit rows and gaps")
    }

    @Test fun flexLayoutGrowsAndShrinkFreezesAtMinimumThenRedistributes() {
        val events = mutableListOf<LuiEvent>()
        val ops = mutableListOf(
            """{"op":"create-node","id":1,"kind":"column"}""",
            """{"op":"create-node","id":2,"kind":"row"}""",
            """{"op":"set-prop","id":2,"property":"width","value":200}""",
            """{"op":"insert-child","parent":1,"child":2,"index":0}""",
            """{"op":"create-node","id":3,"kind":"box"}""",
            """{"op":"insert-child","parent":2,"child":3,"index":0}""",
            """{"op":"set-prop","id":3,"property":"height","value":20}""",
            """{"op":"set-prop","id":3,"property":"frame-enabled","value":true}""",
            """{"op":"set-prop","id":3,"property":"flex-basis","value":150}""",
            """{"op":"set-prop","id":3,"property":"shrink","value":1.0}""",
            """{"op":"set-prop","id":3,"property":"min-width","value":140}""",
            """{"op":"create-node","id":4,"kind":"box"}""",
            """{"op":"insert-child","parent":2,"child":4,"index":1}""",
            """{"op":"set-prop","id":4,"property":"height","value":20}""",
            """{"op":"set-prop","id":4,"property":"frame-enabled","value":true}""",
            """{"op":"set-prop","id":4,"property":"flex-basis","value":150}""",
            """{"op":"set-prop","id":4,"property":"shrink","value":3.0}""",
            """{"op":"create-node","id":5,"kind":"row"}""",
            """{"op":"set-prop","id":5,"property":"width","value":300}""",
            """{"op":"insert-child","parent":1,"child":5,"index":1}""",
            """{"op":"set-prop","id":5,"property":"flex-layout","value":true}""",
            """{"op":"create-node","id":6,"kind":"box"}""",
            """{"op":"insert-child","parent":5,"child":6,"index":0}""",
            """{"op":"set-prop","id":6,"property":"grow","value":1}""",
            """{"op":"set-prop","id":6,"property":"height","value":20}""",
            """{"op":"set-prop","id":6,"property":"frame-enabled","value":true}""",
            """{"op":"create-node","id":7,"kind":"box"}""",
            """{"op":"insert-child","parent":5,"child":7,"index":1}""",
            """{"op":"set-prop","id":7,"property":"width","value":100}""",
            """{"op":"set-prop","id":7,"property":"height","value":20}""",
            """{"op":"set-prop","id":7,"property":"frame-enabled","value":true}""",
        )
        val frames = capture(backend(events, ops), events, 300, "responsive-flex-shrink")
        assertClose(140.0, frames.getValue(3).width, "first shrink item freezes at min-width")
        assertClose(60.0, frames.getValue(4).width, "remaining deficit is redistributed")
        assertClose(140.0, frames.getValue(4).x, "shrunk item follows frozen item")
        assertClose(200.0, frames.getValue(6).width, "explicit flex-layout grow fills surplus")
        assertClose(200.0, frames.getValue(7).x, "fixed item follows grown item")
    }

    @Test fun wrappingBreaksBeforeDistributionAndZeroBasisOverridesIntrinsicWidth() {
        val events = mutableListOf<LuiEvent>()
        val ops = mutableListOf(
            """{"op":"create-node","id":1,"kind":"row"}""",
            """{"op":"set-prop","id":1,"property":"flex-wrap","value":"wrap"}""",
            """{"op":"set-prop","id":1,"property":"gap","value":10}""",
        )
        ops += boxOps(2, 1, 0, 20, listOf("flex-basis=120"))
        ops += boxOps(3, 1, 1, 20, listOf("flex-basis=120"))
        ops += boxOps(4, 1, 2, 20, listOf("width=50", "flex-basis=0"))
        val frames = capture(backend(events, ops), events, 200, "responsive-flex-wrap")
        assertClose(120.0, frames.getValue(2).width, "first line item width")
        assertClose(0.0, frames.getValue(3).x, "second 120dp item wraps before distribution")
        assertClose(30.0, frames.getValue(3).y, "second item starts a wrapped line")
        assertClose(130.0, frames.getValue(4).x, "zero-basis item follows the line gap")
        assertClose(0.0, frames.getValue(4).width, "explicit zero basis is definite")
    }

    @Test fun hiddenSlotsAndUnsizedListsInBothLayoutModes() {
        for (kind in listOf("grid", "row")) {
            val events = mutableListOf<LuiEvent>()
            val setting = if (kind == "grid") """"grid-template-columns","value":"1fr 1fr"""" else """"flex-layout","value":true"""
            val ops = mutableListOf(
                """{"op":"create-node","id":1,"kind":"$kind"}""",
                """{"op":"set-prop","id":1,"property":$setting}""",
                """{"op":"set-prop","id":1,"property":"height","value":120}""",
                """{"op":"set-prop","id":1,"property":"gap","value":8}""",
            )
            ops += boxOps(2, 1, 0, 20, listOf("display=\"none\"", "width=30"))
            ops += boxOps(3, 1, 1, 20, listOf("width=40"))
            ops += listOf(
                """{"op":"create-node","id":4,"kind":"list"}""",
                """{"op":"insert-child","parent":1,"child":4,"index":2}""",
                """{"op":"set-prop","id":4,"property":"frame-enabled","value":true}""",
            )
            ops += boxOps(5, 4, 0, 24)
            val frames = capture(backend(events, ops), events, 320, "visible-$kind")
            assertClose(0.0, frames.getValue(3).x, "hidden slot consumes no space")
            check(frames.getValue(4).height > 0) { "$kind: $frames" }
        }
    }

    @Test fun listsUnderScrollContributeTheirContentHeight() {
        for (kind in listOf("grid", "column", "row")) {
            val events = mutableListOf<LuiEvent>()
            val setting = if (kind == "grid") """"grid-template-columns","value":"1fr"""" else """"flex-layout","value":true"""
            val ops = mutableListOf(
                """{"op":"create-node","id":1,"kind":"scroll"}""",
                """{"op":"set-prop","id":1,"property":"height","value":120}""",
                """{"op":"create-node","id":2,"kind":"$kind"}""",
                """{"op":"set-prop","id":2,"property":$setting}""",
                """{"op":"insert-child","parent":1,"child":2,"index":0}""",
                """{"op":"create-node","id":3,"kind":"list"}""",
                """{"op":"insert-child","parent":2,"child":3,"index":0}""",
                """{"op":"set-prop","id":3,"property":"frame-enabled","value":true}""",
            )
            ops += boxOps(4, 3, 0, 24)
            ops += boxOps(5, 3, 1, 36)
            val frames = capture(backend(events, ops), events, 320, "scroll-$kind")
            assertClose(60.0, frames.getValue(3).height, "$kind keeps both rows")
        }
    }

    @Test fun adaptiveThresholdAtFractionalDensity() {
        assertEquals(2, adaptiveCount(525, 2.625f, 100, 0))
        assertEquals(1, adaptiveCount(522, 2.625f, 100, 0))
        assertEquals(2, adaptiveCount(546, 2.625f, 100, 8))
    }

    @Test fun spanningItemOnlyAddsTheMissingWidth() {
        val events = mutableListOf<LuiEvent>()
        val ops = mutableListOf(
            """{"op":"create-node","id":1,"kind":"grid"}""",
            """{"op":"set-prop","id":1,"property":"grid-template-columns","value":"auto auto 1fr"}""",
        )
        ops += boxOps(2, 1, 0, 20, listOf("width=160"))
        ops += boxOps(3, 1, 1, 20)
        ops += boxOps(4, 1, 2, 20)
        ops += boxOps(5, 1, 3, 20, listOf("width=180", "grid-column-span=2"))
        val frames = capture(backend(events, ops), events, 320, "span-deficit")
        assertClose(180.0, frames.getValue(4).x, "span shares only the deficit")
    }
}
