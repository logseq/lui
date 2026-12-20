package dev.lui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class LuiStoreTest {

    @Test
    fun `modal admission does not route drawers to the dialog and sheet renderer`() {
        assertTrue(LuiKindRules.isModalSurface(LuiNodeKind.drawer))
        assertFalse(LuiKindRules.usesModalSurfaceRenderer(LuiNodeKind.drawer))
        assertTrue(LuiKindRules.usesModalSurfaceRenderer(LuiNodeKind.dialog))
        assertTrue(LuiKindRules.usesModalSurfaceRenderer(LuiNodeKind.sheet))
        assertFalse(LuiKindRules.usesModalSurfaceRenderer(LuiNodeKind.box))
    }

    @Test
    fun `generated alignment and modal predicates match shared admission`() {
        for (kind in listOf(LuiNodeKind.grid, LuiNodeKind.checkbox, LuiNodeKind.radio)) {
            assertEquals(true, LuiKindRules.isMainCrossKind(kind))
            assertEquals(true, LuiKindRules.supports(kind, "main", LuiWireValue.Str("center")))
            assertEquals(true, LuiKindRules.supports(kind, "cross", LuiWireValue.Str("center")))
        }
        assertEquals(true, LuiKindRules.isModalSurface(LuiNodeKind.drawer))
        assertEquals(false, LuiKindRules.supports(LuiNodeKind.drawer, "grow", LuiWireValue.DoubleValue(1.0)))
        assertEquals(false, LuiKindRules.isMainCrossKind(LuiNodeKind.text))
    }

    @Test
    fun `refreshable list accepts a wide completion token`() {
        val token = 3_000_000_000L
        val tree = tree()
        tree.apply(batch(1,
            LuiPatchOp.CreateNode(1L, LuiNodeKind.list),
            LuiPatchOp.SetProp(1L, "change-enabled", LuiWireValue.Bool(true)),
            LuiPatchOp.SetProp(1L, "refresh-completion", LuiWireValue.IntValue(token)),
        ))
        assertEquals(LuiWireValue.IntValue(token), tree.node(1L)!!.properties["refresh-completion"])
    }

    @Test
    fun `web-only writes and removals leave native properties absent`() {
        val tree = tree()
        tree.apply(batch(1, LuiPatchOp.CreateNode(1L, LuiNodeKind.row)))
        for (property in LuiSchemaMatrix.webOnly) {
            tree.apply(batch(tree.generation + 1,
                LuiPatchOp.SetProp(1L, property, LuiWireValue.Str("ignored")),
                LuiPatchOp.RemoveProp(1L, property),
            ))
            assertEquals(false, tree.node(1L)!!.properties.containsKey(property))
        }
    }

    @Test
    fun `numeric properties clamp and size conflicts resolve before validation`() {
        val tree = tree()
        tree.apply(batch(1,
            LuiPatchOp.CreateNode(1L, LuiNodeKind.box),
            LuiPatchOp.SetProp(1L, "width", LuiWireValue.IntValue(10)),
            LuiPatchOp.SetProp(1L, "min-width", LuiWireValue.IntValue(100)),
            LuiPatchOp.SetProp(1L, "max-width", LuiWireValue.IntValue(50)),
            LuiPatchOp.SetProp(1L, "height", LuiWireValue.IntValue(-4)),
            LuiPatchOp.SetProp(1L, "padding", LuiWireValue.IntValue(-2)),
            LuiPatchOp.SetProp(1L, "opacity", LuiWireValue.DoubleValue(Double.NaN)),
        ))
        val properties = tree.node(1L)!!.properties
        assertEquals(100, properties["width"]!!.intValue)
        assertEquals(100, properties["max-width"]!!.intValue)
        assertEquals(0, properties["height"]!!.intValue)
        assertEquals(0, properties["padding"]!!.intValue)
        assertEquals(1.0, properties["opacity"]!!.doubleValue)
        tree.apply(batch(2, LuiPatchOp.SetProp(1L, "opacity", LuiWireValue.DoubleValue(-0.5))))
        assertEquals(0.0, tree.node(1L)!!.properties["opacity"]!!.doubleValue)
    }

    private fun tree() = LuiRetainedTree(LuiExtensionRegistry())

    private fun batch(generation: Int, vararg ops: LuiPatchOp) =
        LuiPatchBatch(generation, ops.toList())

    private fun withEventFlag(kind: LuiNodeKind, property: String, value: LuiWireValue) =
        tree().also {
            it.apply(batch(1,
                LuiPatchOp.CreateNode(1L, kind),
                LuiPatchOp.SetProp(1L, property, value),
            ))
        }

    @Test
    fun `focus within accepts booleans only on the declared containers`() {
        val property = "focus-within-enabled"
        for (kind in listOf(LuiNodeKind.row, LuiNodeKind.column, LuiNodeKind.box)) {
            val value = LuiWireValue.Bool(true)
            val tree = withEventFlag(kind, property, value)
            assertEquals(value, tree.node(1L)!!.properties[property])
            tree.apply(batch(2, LuiPatchOp.RemoveProp(1L, property)))
            assertFalse(tree.node(1L)!!.properties.containsKey(property))
            assertThrows(LuiBackendException::class.java) {
                withEventFlag(kind, property, LuiWireValue.Str("true"))
            }
        }
        assertThrows(LuiBackendException::class.java) {
            withEventFlag(LuiNodeKind.text, property, LuiWireValue.Bool(true))
        }
    }

    @Test
    fun `frame reporting accepts non-root booleans including restrictive kinds`() {
        val property = "frame-enabled"
        for (kind in listOf(LuiNodeKind.text, LuiNodeKind.kbd, LuiNodeKind.row)) {
            for (flag in listOf(true, false)) {
                val value = LuiWireValue.Bool(flag)
                assertEquals(value, withEventFlag(kind, property, value).node(1L)!!.properties[property])
            }
        }
        assertThrows(LuiBackendException::class.java) {
            withEventFlag(LuiNodeKind.root, property, LuiWireValue.Bool(true))
        }
        assertThrows(LuiBackendException::class.java) {
            withEventFlag(LuiNodeKind.text, property, LuiWireValue.IntValue(1))
        }
    }

    @Test
    fun `wrapping text retains pre-wrap and rejects unsupported whitespace modes`() {
        fun apply(value: LuiWireValue): LuiRetainedTree = tree().also {
            it.apply(batch(1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.text),
                LuiPatchOp.SetProp(1L, "white-space", value),
            ))
        }
        for (mode in listOf("normal", "nowrap", "pre-wrap")) {
            val value = LuiWireValue.Str(mode)
            assertEquals(value, apply(value).node(1L)!!.properties["white-space"])
        }
        for (value in listOf(
            LuiWireValue.Str("pre"),
            LuiWireValue.Str("pre-line"),
            LuiWireValue.Str("wrap"),
            LuiWireValue.IntValue(1),
        )) {
            assertThrows(LuiBackendException::class.java) { apply(value) }
        }
    }

    @Test
    fun `native menu accepts semantic label alignments and rejects invalid values`() {
        fun apply(value: LuiWireValue) {
            tree().apply(batch(1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.root),
                LuiPatchOp.CreateNode(2L, LuiNodeKind.menuTrigger),
                LuiPatchOp.InsertChild(1L, 2L, 0),
                LuiPatchOp.SetProp(2L, "text", LuiWireValue.Str("All")),
                LuiPatchOp.SetProp(2L, "text-alignment", value),
            ))
        }
        for (alignment in listOf("start", "center", "end")) apply(LuiWireValue.Str(alignment))
        assertThrows(LuiBackendException::class.java) { apply(LuiWireValue.Str("left")) }
        assertThrows(LuiBackendException::class.java) { apply(LuiWireValue.IntValue(1)) }
    }

    @Test
    fun `buttons retain custom labels alongside context menu metadata`() {
        for (kind in listOf(LuiNodeKind.button, LuiNodeKind.toggleButton)) {
            val tree = tree()
            tree.apply(batch(1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.root),
                LuiPatchOp.CreateNode(2L, kind),
                LuiPatchOp.CreateNode(3L, LuiNodeKind.row),
                LuiPatchOp.CreateNode(4L, LuiNodeKind.icon),
                LuiPatchOp.CreateNode(5L, LuiNodeKind.text),
                LuiPatchOp.CreateNode(6L, LuiNodeKind.contextMenu),
                LuiPatchOp.InsertChild(1L, 2L, 0),
                LuiPatchOp.InsertChild(2L, 3L, 0),
                LuiPatchOp.InsertChild(3L, 4L, 0),
                LuiPatchOp.InsertChild(3L, 5L, 1),
                LuiPatchOp.InsertChild(2L, 6L, 1),
                LuiPatchOp.SetProp(4L, "name", LuiWireValue.Str("app:disclosure-right")),
                LuiPatchOp.SetProp(5L, "text", LuiWireValue.Str("Results")),
            ))
            assertEquals(listOf(3L, 6L), tree.nodes[2L]!!.children)
        }
    }

    @Test
    fun `text fields still reject custom container children`() {
        assertThrows(LuiBackendException::class.java) {
            tree().apply(batch(1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.root),
                LuiPatchOp.CreateNode(2L, LuiNodeKind.textField),
                LuiPatchOp.CreateNode(3L, LuiNodeKind.row),
                LuiPatchOp.InsertChild(1L, 2L, 0),
                LuiPatchOp.InsertChild(2L, 3L, 0),
            ))
        }
    }

    @Test
    fun `applies create insert set-prop and drop in order`() {
        val tree = tree()
        tree.apply(
            batch(
                1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.root),
                LuiPatchOp.CreateNode(2L, LuiNodeKind.column),
                LuiPatchOp.InsertChild(1L, 2L, 0),
                LuiPatchOp.SetProp(2, "gap", LuiWireValue.IntValue(8)),
            ),
        )
        assertEquals(1, tree.generation)
        assertEquals(listOf(1L), tree.rootIds)
        assertEquals(listOf(2L), tree.nodes[1L]!!.children)
        assertEquals(1L, tree.nodes[2L]!!.parent)
        assertEquals(LuiWireValue.IntValue(8), tree.nodes[2L]!!.properties["gap"])

        tree.apply(
            batch(
                2,
                LuiPatchOp.CreateNode(3L, LuiNodeKind.text),
                LuiPatchOp.InsertChild(1L, 3L, 1),
                LuiPatchOp.RemoveChild(1L, 2L),
                LuiPatchOp.DropNode(2L),
            ),
        )
        assertNull(tree.nodes[2L])
        assertEquals(listOf(3L), tree.nodes[1L]!!.children)
        assertEquals(setOf(2L), tree.lastDropped)
    }

    @Test
    fun `rejects generation gaps`() {
        val tree = tree()
        tree.apply(
            batch(
                1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.root),
                LuiPatchOp.CreateNode(2L, LuiNodeKind.column),
                LuiPatchOp.InsertChild(1L, 2L, 0),
            ),
        )
        val error = assertThrows(LuiBackendException::class.java) {
            tree.apply(batch(3, LuiPatchOp.CreateNode(5L, LuiNodeKind.column)))
        }
        assertTrue(error.message!!.contains("generation 2"))
        assertNull(tree.nodes[5L])
    }

    @Test
    fun `rolls the whole batch back on failure`() {
        val tree = tree()
        tree.apply(
            batch(
                1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.root),
                LuiPatchOp.CreateNode(2L, LuiNodeKind.column),
                LuiPatchOp.InsertChild(1L, 2L, 0),
            ),
        )
        assertThrows(LuiBackendException::class.java) {
            tree.apply(
                batch(
                    2,
                    LuiPatchOp.CreateNode(3L, LuiNodeKind.text),
                    // Attach an unknown parent -> whole batch must roll back.
                    LuiPatchOp.InsertChild(99L, 3L, 0),
                ),
            )
        }
        assertEquals(1, tree.generation)
        assertNull(tree.nodes[3L])
    }

    @Test
    fun `set-prop validates against the kind matrix`() {
        val tree = tree()
        tree.apply(
            batch(
                1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.root),
                LuiPatchOp.CreateNode(2L, LuiNodeKind.text),
                LuiPatchOp.InsertChild(1L, 2L, 0),
            ),
        )
        tree.apply(
            batch(2, LuiPatchOp.SetProp(2, "text", LuiWireValue.Str("hi"))),
        )
        assertEquals(LuiWireValue.Str("hi"), tree.nodes[2L]!!.properties["text"])
    }

    @Test
    fun `move-child reorders within a parent`() {
        val tree = tree()
        tree.apply(
            batch(
                1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.root),
                LuiPatchOp.CreateNode(2L, LuiNodeKind.column),
                LuiPatchOp.CreateNode(3L, LuiNodeKind.text),
                LuiPatchOp.CreateNode(4L, LuiNodeKind.text),
                LuiPatchOp.InsertChild(1L, 2L, 0),
                LuiPatchOp.InsertChild(2L, 3L, 0),
                LuiPatchOp.InsertChild(2L, 4L, 1),
            ),
        )
        tree.apply(batch(2, LuiPatchOp.MoveChild(2L, 4L, 0)))
        assertEquals(listOf(4L, 3L), tree.nodes[2L]!!.children)
    }

    @Test
    fun `drop-node requires a detached node`() {
        val tree = tree()
        tree.apply(
            batch(
                1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.root),
                LuiPatchOp.CreateNode(2L, LuiNodeKind.column),
                LuiPatchOp.InsertChild(1L, 2L, 0),
            ),
        )
        assertThrows(LuiBackendException::class.java) {
            tree.apply(batch(2, LuiPatchOp.DropNode(2L)))
        }
        assertEquals(1, tree.generation)
    }

    @Test
    fun `insert-child rejects cycles`() {
        val tree = tree()
        tree.apply(
            batch(
                1,
                LuiPatchOp.CreateNode(1L, LuiNodeKind.root),
                LuiPatchOp.CreateNode(2L, LuiNodeKind.column),
                LuiPatchOp.CreateNode(3L, LuiNodeKind.column),
                LuiPatchOp.InsertChild(1L, 2L, 0),
                LuiPatchOp.InsertChild(2L, 3L, 0),
            ),
        )
        // Attaching the root under a descendant would create a cycle.
        assertThrows(LuiBackendException::class.java) {
            tree.apply(batch(2, LuiPatchOp.InsertChild(3L, 1L, 0)))
        }
        assertNull(tree.nodes[1L]!!.parent)
    }

    @Test
    fun `extension nodes validate fingerprint and defaults`() {
        val registry = LuiExtensionRegistry()
        registry.register(
            identifier = "chart",
            fingerprint = "fp-1",
            properties = listOf(
                LuiExtensionProperty(
                    "title",
                    LuiExtensionValueKind.STRING,
                    defaultValue = LuiWireValue.Str("untitled"),
                ),
            ),
            builder = {},
        )
        val tree = LuiRetainedTree(registry)
        assertThrows(LuiBackendException::class.java) {
            tree.apply(
                batch(1, LuiPatchOp.CreateExtension(1, "chart", "wrong-fp")),
            )
        }
        tree.apply(
            batch(
                1,
                LuiPatchOp.CreateExtension(1, "chart", "fp-1"),
            ),
        )
        assertEquals("chart", tree.extensionNodes[1]!!.identifier)
        assertEquals(
            LuiWireValue.Str("untitled"),
            tree.extensionNodes[1]!!.properties["title"],
        )

        tree.apply(
            batch(2, LuiPatchOp.SetExtensionProp(1, "title", LuiWireValue.Str("q1"))),
        )
        // apply() swaps in fresh node copies, so re-read after each batch.
        assertEquals(
            LuiWireValue.Str("q1"),
            tree.extensionNodes[1]!!.properties["title"],
        )
        // Removing restores the declared default.
        tree.apply(batch(3, LuiPatchOp.RemoveExtensionProp(1, "title")))
        assertEquals(
            LuiWireValue.Str("untitled"),
            tree.extensionNodes[1]!!.properties["title"],
        )
    }

    @Test
    fun `backend reports failure without touching state`() {
        val backend = LuiBackend()
        assertTrue(
            backend.applyBatch(
                """{"generation":1,"ops":[
                    {"op":"create-node","id":1,"kind":"root"},
                    {"op":"create-node","id":9,"kind":"column"},
                    {"op":"insert-child","parent":1,"child":9,"index":0}
                ]}""",
            ),
        )
        assertFalse(
            backend.applyBatch(
                """{"generation":5,"ops":[]}""",
            ),
        )
        // A rejected batch leaves the committed generation untouched.
        assertTrue(
            backend.applyBatch(
                """{"generation":2,"ops":[{"op":"create-node","id":2,"kind":"text"}]}""",
            ),
        )
    }
}
