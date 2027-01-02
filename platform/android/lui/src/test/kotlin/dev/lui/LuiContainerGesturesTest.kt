package dev.lui

import android.os.SystemClock
import android.view.MotionEvent
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsOwner
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import app.cash.paparazzi.Paparazzi
import app.cash.paparazzi.Snapshot
import app.cash.paparazzi.SnapshotHandler
import java.awt.image.BufferedImage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class LuiContainerGesturesTest {
    @get:Rule
    val paparazzi = Paparazzi(snapshotHandler = object : SnapshotHandler {
        override fun newFrameHandler(snapshot: Snapshot, frameCount: Int, fps: Int) =
            object : SnapshotHandler.FrameHandler {
                override fun handle(image: BufferedImage) {}
                override fun close() {}
            }

        override fun close() {}
    })

    private fun allSemanticsNodes(root: SemanticsNode): List<SemanticsNode> =
        listOf(root) + root.children.flatMap(::allSemanticsNodes)

    private fun semanticsOwner(view: android.view.View): SemanticsOwner =
        view.javaClass.methods.first { it.name == "getSemanticsOwner" }.invoke(view) as SemanticsOwner

    @Test
    fun `tapping press-detail container emits PressDetail and canceled gesture does not`() {
        for (kind in listOf("row", "column", "box", "card")) {
            val events = mutableListOf<LuiEvent>()
            val backend = LuiBackend(onEvent = { events.add(it) })
            assertTrue(
                backend.applyBatch(
                    """{"generation":1,"ops":[
                      {"op":"create-node","id":1,"kind":"$kind"},
                      {"op":"set-prop","id":1,"property":"width","value":200},
                      {"op":"set-prop","id":1,"property":"height","value":80},
                      {"op":"set-prop","id":1,"property":"press-enabled","value":true},
                      {"op":"set-prop","id":1,"property":"pointer-enabled","value":true},
                      {"op":"set-prop","id":1,"property":"style-class","value":"press-$kind"},
                      {"op":"create-node","id":2,"kind":"text"},
                      {"op":"set-prop","id":2,"property":"text","value":"Tap target"},
                      {"op":"insert-child","parent":1,"child":2,"index":0}
                    ]}"""
                )
            )
            var checked = false
            lateinit var view: ComposeView
            view = ComposeView(paparazzi.context).apply {
                setContent {
                    val native = LocalView.current
                    LuiTheme { Box { backend.Content(1) } }
                    LaunchedEffect(Unit) {
                        repeat(5) { withFrameNanos {} }
                        val target = allSemanticsNodes(semanticsOwner(native).unmergedRootSemanticsNode).first {
                            it.config.getOrNull(SemanticsProperties.Text)
                                ?.any { text -> text.text == "Tap target" } == true
                        }
                        val x = target.boundsInRoot.center.x
                        val y = target.boundsInRoot.center.y
                        val time = SystemClock.uptimeMillis()
                        fun pointer(downTime: Long, action: Int, dt: Long, px: Float = x, py: Float = y) {
                            val event = MotionEvent.obtain(downTime, downTime + dt, action, px, py, 0)
                            try { view.dispatchTouchEvent(event) } finally { event.recycle() }
                        }

                        pointer(time, MotionEvent.ACTION_DOWN, 0)
                        repeat(2) { withFrameNanos {} }
                        pointer(time, MotionEvent.ACTION_UP, 20)
                        repeat(3) { withFrameNanos {} }

                        val afterTap = events.count { it is LuiEvent.PressDetail && it.node == 1L }
                        assertEquals("$kind tap must emit PressDetail once", 1, afterTap)

                        val cancelTime = time + 40
                        pointer(cancelTime, MotionEvent.ACTION_DOWN, 0)
                        repeat(2) { withFrameNanos {} }
                        pointer(cancelTime, MotionEvent.ACTION_CANCEL, 20)
                        repeat(3) { withFrameNanos {} }
                        checked = true
                    }
                }
            }
            paparazzi.luiFrames(view, name = "container-press-detail-$kind", end = 500, fps = 30)

            assertTrue(checked)
            val details = events.filterIsInstance<LuiEvent.PressDetail>().filter { it.node == 1L }
            assertEquals("$kind canceled gesture must not emit additional PressDetail", 1, details.size)
            assertTrue(details[0].detail.x > 0.0)
            assertTrue(details[0].detail.y > 0.0)
            assertEquals("press-$kind", details[0].detail.targetClass)
            assertTrue(events.any { it == LuiEvent.Press(1L) })
        }
    }

    @Test
    fun `callback-only context-menu container dispatches ContextMenuPress without a menu child`() {
        for (kind in listOf("row", "column", "box", "card")) {
            val events = mutableListOf<LuiEvent>()
            val backend = LuiBackend(onEvent = { events.add(it) })
            assertTrue(
                backend.applyBatch(
                    """{"generation":1,"ops":[
                      {"op":"create-node","id":1,"kind":"$kind"},
                      {"op":"set-prop","id":1,"property":"width","value":200},
                      {"op":"set-prop","id":1,"property":"height","value":80},
                      {"op":"set-prop","id":1,"property":"context-menu-enabled","value":true},
                      {"op":"set-prop","id":1,"property":"style-class","value":"ctx-$kind"},
                      {"op":"create-node","id":2,"kind":"text"},
                      {"op":"set-prop","id":2,"property":"text","value":"Context target"},
                      {"op":"insert-child","parent":1,"child":2,"index":0}
                    ]}"""
                )
            )
            var triggered = false
            val view = ComposeView(paparazzi.context).apply {
                setContent {
                    val native = LocalView.current
                    LuiTheme { Box { backend.Content(1) } }
                    LaunchedEffect(Unit) {
                        repeat(5) { withFrameNanos {} }
                        val target = allSemanticsNodes(semanticsOwner(native).unmergedRootSemanticsNode).first {
                            it.config.getOrNull(SemanticsActions.OnLongClick) != null
                        }
                        triggered = target.config[SemanticsActions.OnLongClick].action!!.invoke()
                    }
                }
            }
            paparazzi.luiFrames(view, name = "container-context-menu-$kind", end = 300, fps = 30)

            assertTrue("$kind callback-only host must expose OnLongClick", triggered)
            val contextEvents = events.filterIsInstance<LuiEvent.ContextMenuPress>()
            assertEquals(1, contextEvents.size)
            assertEquals(1L, contextEvents[0].node)
            assertEquals(2, contextEvents[0].detail.button)
            assertEquals(8, contextEvents[0].detail.modifiers)
            assertEquals("ctx-$kind", contextEvents[0].detail.targetClass)
            assertFalse(events.any { it is LuiEvent.Dismiss })

            // Explicit pointer-enabled=false suppresses callback-only context menu.
            assertTrue(
                backend.applyBatch(
                    """{"generation":2,"ops":[
                      {"op":"set-prop","id":1,"property":"pointer-enabled","value":false}
                    ]}"""
                )
            )
            var hasLongClickAfterDisable = true
            val disabledView = ComposeView(paparazzi.context).apply {
                setContent {
                    val native = LocalView.current
                    LuiTheme { Box { backend.Content(1) } }
                    LaunchedEffect(Unit) {
                        repeat(5) { withFrameNanos {} }
                        hasLongClickAfterDisable = allSemanticsNodes(
                            semanticsOwner(native).unmergedRootSemanticsNode
                        ).any { it.config.getOrNull(SemanticsActions.OnLongClick) != null }
                    }
                }
            }
            paparazzi.luiFrames(disabledView, name = "container-context-menu-disabled-$kind", end = 300, fps = 30)
            assertFalse("$kind pointer-enabled=false must suppress OnLongClick", hasLongClickAfterDisable)
        }
    }
}
