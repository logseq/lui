package dev.lui

import android.os.SystemClock
import android.view.MotionEvent
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.geometry.Offset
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

    @Test fun `tapping press-detail row emits PressDetail and canceled gesture does not`() = tapAndCancel("row")
    @Test fun `tapping press-detail column emits PressDetail and canceled gesture does not`() = tapAndCancel("column")
    @Test fun `tapping press-detail box emits PressDetail and canceled gesture does not`() = tapAndCancel("box")
    @Test fun `tapping press-detail card emits PressDetail and canceled gesture does not`() = tapAndCancel("card")

    private fun tapAndCancel(kind: String) {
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
                    repeat(3) { withFrameNanos {} }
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
                    withFrameNanos {}
                    pointer(time, MotionEvent.ACTION_UP, 20)
                    repeat(3) { withFrameNanos {} }

                    val afterTap = events.count { it is LuiEvent.PressDetail && it.node == 1L }
                    assertEquals("$kind tap must emit PressDetail once", 1, afterTap)

                    assertTrue(backend.applyBatch(
                        """{"generation":2,"ops":[
                          {"op":"set-prop","id":1,"property":"style-class","value":"updated"}
                        ]}"""
                    ))
                    repeat(3) { withFrameNanos {} }
                    val second = SystemClock.uptimeMillis()
                    pointer(second, MotionEvent.ACTION_DOWN, 0)
                    withFrameNanos {}
                    pointer(second, MotionEvent.ACTION_UP, 20)
                    repeat(3) { withFrameNanos {} }
                    assertEquals("updated", events.filterIsInstance<LuiEvent.PointerDown>().last().detail.targetClass)
                    assertEquals("updated", events.filterIsInstance<LuiEvent.PointerUp>().last().detail.targetClass)

                    val cancelTime = SystemClock.uptimeMillis()
                    pointer(cancelTime, MotionEvent.ACTION_DOWN, 0)
                    withFrameNanos {}
                    pointer(cancelTime, MotionEvent.ACTION_CANCEL, 20)
                    repeat(3) { withFrameNanos {} }
                    checked = true
                }
            }
        }
        paparazzi.luiFrames(view, name = "container-press-detail-$kind", end = 900, fps = 30)

        assertTrue("$kind tap and cancel sequence must finish", checked)
        val details = events.filterIsInstance<LuiEvent.PressDetail>().filter { it.node == 1L }
        assertEquals("$kind canceled gesture must not emit additional PressDetail", 2, details.size)
        assertTrue(details[0].detail.x > 0.0)
        assertTrue(details[0].detail.y > 0.0)
        assertEquals("press-$kind", details[0].detail.targetClass)
        assertEquals("updated", details[1].detail.targetClass)
        assertEquals(2, events.count { it == LuiEvent.Press(1L) })
    }

    @Test fun `callback-only context-menu row dispatches ContextMenuPress without a menu child`() = contextMenu("row")
    @Test fun `callback-only context-menu column dispatches ContextMenuPress without a menu child`() = contextMenu("column")
    @Test fun `callback-only context-menu box dispatches ContextMenuPress without a menu child`() = contextMenu("box")
    @Test fun `callback-only context-menu card dispatches ContextMenuPress without a menu child`() = contextMenu("card")

    private fun contextMenu(kind: String) {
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
        var disabledChecked = false
        val view = ComposeView(paparazzi.context).apply {
            setContent {
                val native = LocalView.current
                LuiTheme { Box { backend.Content(1) } }
                LaunchedEffect(Unit) {
                    repeat(3) { withFrameNanos {} }
                    val target = allSemanticsNodes(semanticsOwner(native).unmergedRootSemanticsNode).first {
                        it.config.getOrNull(SemanticsActions.OnLongClick) != null
                    }
                    assertTrue(target.config.getOrNull(SemanticsActions.OnClick) == null)
                    triggered = target.config[SemanticsActions.OnLongClick].action!!.invoke()
                    // Disable the callback on the mounted node and observe recomposition.
                    assertTrue(
                        backend.applyBatch(
                            """{"generation":2,"ops":[
                              {"op":"set-prop","id":1,"property":"pointer-enabled","value":false}
                            ]}"""
                        )
                    )
                    repeat(3) { withFrameNanos {} }
                    val updated = allSemanticsNodes(semanticsOwner(native).unmergedRootSemanticsNode)
                    assertTrue(updated.any { node ->
                        node.config.getOrNull(SemanticsProperties.Text)?.any { it.text == "Context target" } == true
                    })
                    assertFalse("$kind pointer-enabled=false must suppress OnLongClick",
                        updated.any { it.config.getOrNull(SemanticsActions.OnLongClick) != null })
                    disabledChecked = true
                }
            }
        }
        paparazzi.luiFrames(view, name = "container-context-menu-$kind", end = 500, fps = 30)

        assertTrue("$kind callback-only host must expose OnLongClick", triggered)
        val contextEvents = events.filterIsInstance<LuiEvent.ContextMenuPress>()
        assertEquals(1, contextEvents.size)
        assertEquals(1L, contextEvents[0].node)
        assertEquals(2, contextEvents[0].detail.button)
        assertEquals(8, contextEvents[0].detail.modifiers)
        assertEquals("ctx-$kind", contextEvents[0].detail.targetClass)
        assertFalse(events.any { it is LuiEvent.Dismiss })
        assertTrue("$kind must check disabled semantics", disabledChecked)
    }

    @Test
    fun `declared menus only notify admitted explicit callbacks`() {
        val events = mutableListOf<LuiEvent>()
        val backend = LuiBackend(onEvent = { events.add(it) })
        val panel = LuiNode(LuiNodeKind.panel)
        panel.children.add(2L)
        panel.properties["role"] = LuiWireValue.Str("treeitem")
        panel.properties["pointer-enabled"] = LuiWireValue.Bool(true)
        backend.notifyContextMenu(panel, 1L, Offset.Zero)
        assertTrue(events.isEmpty())
        panel.properties["context-menu-enabled"] = LuiWireValue.Bool(true)
        backend.notifyContextMenu(panel, 1L, Offset.Zero)
        assertEquals(1, events.filterIsInstance<LuiEvent.ContextMenuPress>().size)
        panel.properties["pointer-enabled"] = LuiWireValue.Bool(false)
        backend.notifyContextMenu(panel, 1L, Offset.Zero)
        panel.properties.remove("pointer-enabled")
        panel.properties.remove("role")
        backend.notifyContextMenu(panel, 1L, Offset.Zero)
        assertEquals(1, events.size)
    }
}
