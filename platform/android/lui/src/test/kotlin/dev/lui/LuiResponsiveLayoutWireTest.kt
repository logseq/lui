package dev.lui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class LuiResponsiveLayoutWireTest {

    @Test
    fun `direct wire batch accepts and retains responsive layout properties`() {
        val batch = LuiPatchBatch.parse("""{"generation":1,"ops":[
          {"op":"create-node","id":1,"kind":"grid"},
          {"op":"set-prop","id":1,"property":"grid-template-columns","value":"auto 120px 2fr"},
          {"op":"set-prop","id":1,"property":"grid-template-rows","value":"30px auto"},
          {"op":"set-prop","id":1,"property":"container-query","value":"640:0:2,960:0:3"},
          {"op":"create-node","id":2,"kind":"column"},
          {"op":"set-prop","id":2,"property":"container-query","value":"480:0:row,800:480:column"},
          {"op":"set-prop","id":2,"property":"flex-layout","value":true},
          {"op":"create-node","id":3,"kind":"box"},
          {"op":"set-prop","id":3,"property":"flex-basis","value":0},
          {"op":"set-prop","id":3,"property":"shrink","value":2.0},
          {"op":"create-node","id":4,"kind":"text"},
          {"op":"set-prop","id":4,"property":"grid-column-span","value":2},
          {"op":"set-prop","id":4,"property":"grid-row-span","value":3}
        ]}""")
        val tree = LuiRetainedTree(LuiExtensionRegistry())
        tree.apply(batch)
        assertEquals("auto 120px 2fr", tree.node(1)!!.properties["grid-template-columns"]!!.stringValue)
        assertEquals("30px auto", tree.node(1)!!.properties["grid-template-rows"]!!.stringValue)
        assertEquals("640:0:2,960:0:3", tree.node(1)!!.properties["container-query"]!!.stringValue)
        assertEquals(true, tree.node(2)!!.properties["flex-layout"]!!.boolValue)
        assertEquals(0, tree.node(3)!!.properties["flex-basis"]!!.intValue)
        assertEquals(2.0, tree.node(3)!!.properties["shrink"]!!.doubleValue)
        assertEquals(2, tree.node(4)!!.properties["grid-column-span"]!!.intValue)
        assertEquals(3, tree.node(4)!!.properties["grid-row-span"]!!.intValue)
    }

    @Test
    fun `wire schema exposes camel-cased responsive property names`() {
        assertEquals("gridTemplateColumns", LuiProperty.gridTemplateColumns.name)
        assertEquals("gridTemplateRows", LuiProperty.gridTemplateRows.name)
        assertEquals("gridRowSpan", LuiProperty.gridRowSpan.name)
        assertEquals("flexBasis", LuiProperty.flexBasis.name)
        assertEquals("flexLayout", LuiProperty.flexLayout.name)
        assertEquals("containerQuery", LuiProperty.containerQuery.name)
        assertEquals("grid-template-columns", LuiProperty.gridTemplateColumns.wireName)
        assertEquals("grid-template-rows", LuiProperty.gridTemplateRows.wireName)
        assertEquals("grid-row-span", LuiProperty.gridRowSpan.wireName)
        assertEquals("flex-basis", LuiProperty.flexBasis.wireName)
        assertEquals("flex-layout", LuiProperty.flexLayout.wireName)
        assertEquals("container-query", LuiProperty.containerQuery.wireName)
    }

    @Test
    fun `responsive layout wire validation rejects malformed values and wrong kinds`() {
        val tooManyTracks = List(1025) { "auto" }.joinToString(" ")
        val cases = listOf(
            Case(LuiNodeKind.grid, "grid-template-columns", LuiWireValue.Str("adaptive(0)")),
            Case(LuiNodeKind.grid, "grid-template-columns", LuiWireValue.Str("1fr  2fr")),
            Case(LuiNodeKind.grid, "grid-template-columns", LuiWireValue.Str(tooManyTracks)),
            Case(LuiNodeKind.row, "grid-template-columns", LuiWireValue.Str("auto")),
            Case(LuiNodeKind.grid, "grid-template-rows", LuiWireValue.Str("auto 0fr")),
            Case(LuiNodeKind.grid, "grid-template-rows", LuiWireValue.Str("01px")),
            Case(LuiNodeKind.grid, "grid-template-rows", LuiWireValue.Str("1000001px")),
            Case(LuiNodeKind.grid, "grid-template-rows", LuiWireValue.Str("+1px")),
            Case(LuiNodeKind.text, "grid-column-span", LuiWireValue.IntValue(0)),
            Case(LuiNodeKind.text, "grid-row-span", LuiWireValue.IntValue(0)),
            Case(LuiNodeKind.text, "grid-row-span", LuiWireValue.IntValue(1025)),
            Case(LuiNodeKind.root, "grid-row-span", LuiWireValue.IntValue(1)),
            Case(LuiNodeKind.box, "flex-basis", LuiWireValue.IntValue(-1)),
            Case(LuiNodeKind.text, "flex-basis", LuiWireValue.IntValue(0)),
            Case(LuiNodeKind.row, "flex-layout", LuiWireValue.Str("true")),
            Case(LuiNodeKind.box, "flex-layout", LuiWireValue.Bool(true)),
            Case(LuiNodeKind.box, "shrink", LuiWireValue.DoubleValue(-0.1)),
            Case(LuiNodeKind.box, "shrink", LuiWireValue.DoubleValue(Double.NaN)),
            Case(LuiNodeKind.box, "shrink", LuiWireValue.DoubleValue(Double.POSITIVE_INFINITY)),
            Case(LuiNodeKind.box, "shrink", LuiWireValue.Str("0")),
            Case(LuiNodeKind.text, "shrink", LuiWireValue.DoubleValue(1.0)),
            Case(LuiNodeKind.row, "container-query", LuiWireValue.Str("320:0:column,")),
            Case(LuiNodeKind.row, "container-query", LuiWireValue.Str("1:0:2,2:0:row")),
            Case(LuiNodeKind.grid, "container-query", LuiWireValue.Str("480:0:row")),
            Case(LuiNodeKind.grid, "container-query", LuiWireValue.Str("0:0:1025")),
            Case(LuiNodeKind.box, "container-query", LuiWireValue.Str("0:0:row")),
        )
        for (case in cases) {
            val tree = LuiRetainedTree(LuiExtensionRegistry())
            assertThrows("${case.kind}.${case.property}=${case.value}", LuiBackendException::class.java) {
                tree.apply(LuiPatchBatch(1, listOf(
                    LuiPatchOp.CreateNode(1, case.kind),
                    LuiPatchOp.SetProp(1, case.property, case.value),
                )))
            }
        }
    }

    @Test
    fun `removing responsive inputs restores absent fallback`() {
        val tree = LuiRetainedTree(LuiExtensionRegistry())
        tree.apply(LuiPatchBatch(1, listOf(
            LuiPatchOp.CreateNode(1, LuiNodeKind.row),
            LuiPatchOp.SetProp(1, "container-query", LuiWireValue.Str("480:0:column")),
            LuiPatchOp.SetProp(1, "flex-layout", LuiWireValue.Bool(true)),
        )))
        tree.apply(LuiPatchBatch(2, listOf(
            LuiPatchOp.RemoveProp(1, "container-query"),
            LuiPatchOp.RemoveProp(1, "flex-layout"),
        )))
        assertFalse(tree.node(1)!!.properties.containsKey("container-query"))
        assertFalse(tree.node(1)!!.properties.containsKey("flex-layout"))
        assertThrows(LuiBackendException::class.java) {
            tree.apply(LuiPatchBatch(3, listOf(LuiPatchOp.RemoveProp(1, "container-query"))))
        }
    }

    @Test
    fun `query resolution uses inclusive bounds last match and finite positive axes`() {
        val rules = LuiLayoutWire.parseQuery("480:0:row,640:300:column")!!
        assertEquals(LuiLayoutQueryTarget.Row, LuiLayoutWire.resolveQuery(rules, 480f, 0f))
        assertEquals(null, LuiLayoutWire.resolveQuery(rules, 479.9f, 999f))
        assertEquals(LuiLayoutQueryTarget.Column, LuiLayoutWire.resolveQuery(rules, 640f, 300f))
        assertEquals(LuiLayoutQueryTarget.Row, LuiLayoutWire.resolveQuery(rules, 640f, Float.POSITIVE_INFINITY))
        assertTrue(LuiLayoutWire.parseTracks("0px 120px 2fr")!!.size == 3)
        assertEquals(LuiLayoutColumns.Adaptive(240), LuiLayoutWire.parseColumns("adaptive(240)"))
    }

    private data class Case(
        val kind: LuiNodeKind,
        val property: String,
        val value: LuiWireValue,
    )
}
