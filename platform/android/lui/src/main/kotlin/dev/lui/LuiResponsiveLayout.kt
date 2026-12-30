package dev.lui

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.IntrinsicMeasurable
import androidx.compose.ui.layout.IntrinsicMeasureScope
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasurePolicy
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.ParentDataModifierNode
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt

internal sealed class LuiLayoutTrack {
    object Auto : LuiLayoutTrack()
    data class Px(val value: Int) : LuiLayoutTrack()
    data class Fr(val value: Int) : LuiLayoutTrack()
}

internal sealed class LuiLayoutColumns {
    data class Adaptive(val minimum: Int) : LuiLayoutColumns()
    data class Tracks(val tracks: List<LuiLayoutTrack>) : LuiLayoutColumns()
}

internal sealed class LuiLayoutQueryTarget {
    object Row : LuiLayoutQueryTarget()
    object Column : LuiLayoutQueryTarget()
    data class Columns(val count: Int) : LuiLayoutQueryTarget()
}

internal data class LuiLayoutQueryRule(
    val minWidth: Int,
    val minHeight: Int,
    val target: LuiLayoutQueryTarget,
)

/** Canonical wire parser for the ADR 0015 layout grammars. */
internal object LuiLayoutWire {
    private const val MaxMagnitude = 1_000_000
    private const val MaxItems = 1024
    private const val MaxPayloadLength = 24_576

    private fun number(
        source: String,
        minimum: Int = 0,
        maximum: Int = MaxMagnitude,
    ): Int? {
        if (source.isEmpty() || source.length > 7) return null
        if (source.length > 1 && source[0] == '0') return null
        if (source.any { it !in '0'..'9' }) return null
        val value = source.toIntOrNull() ?: return null
        return if (value in minimum..maximum) value else null
    }

    private fun parseList(
        source: String,
        separator: Char,
        parse: (String) -> LuiLayoutQueryRule?,
    ): List<LuiLayoutQueryRule>? {
        if (source.length > MaxPayloadLength) return null
        val tokens = source.split(separator)
        if (tokens.isEmpty() || tokens.size > MaxItems) return null
        return tokens.map(parse).takeIf { parsed -> parsed.all { it != null } }
            ?.filterNotNull()
    }

    private fun parseTrack(token: String): LuiLayoutTrack? {
        if (token == "auto") return LuiLayoutTrack.Auto
        if (token.endsWith("px")) {
            return number(token.dropLast(2))?.let(LuiLayoutTrack::Px)
        }
        if (token.endsWith("fr")) {
            return number(token.dropLast(2), minimum = 1)?.let(LuiLayoutTrack::Fr)
        }
        return null
    }

    fun parseTracks(source: String): List<LuiLayoutTrack>? {
        if (source.length > MaxPayloadLength) return null
        val tokens = source.split(' ')
        if (tokens.isEmpty() || tokens.size > MaxItems) return null
        val parsed = tokens.map(::parseTrack)
        return if (parsed.all { it != null }) parsed.filterNotNull() else null
    }

    fun parseColumns(source: String): LuiLayoutColumns? {
        if (source.startsWith("adaptive(") && source.endsWith(")")) {
            val magnitude = source.substring(9, source.length - 1)
            return number(magnitude, minimum = 1)?.let(LuiLayoutColumns::Adaptive)
        }
        return parseTracks(source)?.let(LuiLayoutColumns::Tracks)
    }

    private fun parseRule(token: String): LuiLayoutQueryRule? {
        val parts = token.split(':')
        if (parts.size != 3) return null
        val target = when (parts[2]) {
            "row" -> LuiLayoutQueryTarget.Row
            "column" -> LuiLayoutQueryTarget.Column
            else -> number(parts[2], minimum = 1, maximum = MaxItems)
                ?.let(LuiLayoutQueryTarget::Columns)
        } ?: return null
        val minWidth = number(parts[0]) ?: return null
        val minHeight = number(parts[1]) ?: return null
        return LuiLayoutQueryRule(minWidth, minHeight, target)
    }

    fun parseQuery(source: String): List<LuiLayoutQueryRule>? =
        parseList(source, ',', ::parseRule)

    fun resolveQuery(
        rules: List<LuiLayoutQueryRule>,
        width: Float,
        height: Float,
    ): LuiLayoutQueryTarget? {
        fun matches(bound: Float, minimum: Int): Boolean =
            minimum == 0 || (bound.isFinite() && bound >= minimum)
        return rules.lastOrNull { matches(width, it.minWidth) && matches(height, it.minHeight) }?.target
    }
}

// A height ceiling on a wrap-content stack is not an assigned height.
// Round once in dp to absorb padding rounding at fractional display densities.
private fun MeasureScope.queryTarget(
    rules: List<LuiLayoutQueryRule>?,
    borderWidth: Int,
    constraints: Constraints,
): LuiLayoutQueryTarget? {
    if (rules == null) return null
    fun logical(px: Int) = ((px / density).roundToInt() - 2f * borderWidth).coerceAtLeast(0f)
    return LuiLayoutWire.resolveQuery(
        rules,
        if (constraints.hasBoundedWidth) logical(constraints.maxWidth) else 0f,
        if (constraints.hasFixedHeight) logical(constraints.maxHeight) else 0f,
    )
}

private data class LuiLayoutItemData(
    val hidden: Boolean = false,
    val grow: Double = 0.0,
    val shrink: Double? = null,
    val flexBasis: Int? = null,
    val fullWidth: Boolean = false,
    val width: Int? = null,
    val height: Int? = null,
    val minWidth: Int? = null,
    val maxWidth: Int? = null,
    val minHeight: Int? = null,
    val maxHeight: Int? = null,
    val gridColumnSpan: Int = 1,
    val gridRowSpan: Int = 1,
)

private data class LuiLayoutItemElement(
    val data: LuiLayoutItemData,
) : ModifierNodeElement<LuiLayoutItemNode>() {
    override fun create() = LuiLayoutItemNode(data)

    override fun update(node: LuiLayoutItemNode) {
        node.data = data
    }
}

private class LuiLayoutItemNode(
    var data: LuiLayoutItemData,
) : Modifier.Node(), ParentDataModifierNode {
    override fun Density.modifyParentData(parentData: Any?): Any = data
}

private fun Modifier.luiLayoutItem(data: LuiLayoutItemData): Modifier =
    this then LuiLayoutItemElement(data)

private fun layoutItemData(node: LuiNodeLike?): LuiLayoutItemData {
    val properties = node?.properties.orEmpty()
    fun intProp(name: String): Int? = properties[name]?.intValue
    return LuiLayoutItemData(
        hidden = properties["display"]?.stringValue == "none" ||
            (node?.kind == LuiNodeKind.virtualList && properties["selected"]?.boolValue == false),
        grow = properties["grow"]?.numberValue ?: 0.0,
        shrink = properties["shrink"]?.numberValue,
        flexBasis = intProp("flex-basis"),
        fullWidth = properties["width"]?.stringValue == "100%",
        width = intProp("width"),
        height = intProp("height"),
        minWidth = intProp("min-width"),
        maxWidth = intProp("max-width"),
        minHeight = intProp("min-height"),
        maxHeight = intProp("max-height"),
        gridColumnSpan = intProp("grid-column-span")?.coerceAtLeast(1) ?: 1,
        gridRowSpan = intProp("grid-row-span")?.coerceIn(1, 1024) ?: 1,
    )
}

@Composable
private fun LuiLayoutChild(backend: LuiBackend, childId: Long, content: LuiLayoutContent) {
    val child = backend.node(childId)
    val item = Modifier.luiLayoutItem(layoutItemData(child))
    // The outer box owns the slot in the container's coordinate system.
    val modifier = if (child == null) item else item.luiFrameReport(backend, child, childId)
    Box(modifier, propagateMinConstraints = true) {
        content(true)
    }
}

// Leave hidden children composed, but exclude them from tracks, basis and gaps.
private fun <T : IntrinsicMeasurable> List<T>.visibleItems(): List<T> =
    if (any { it.layoutItem().hidden }) filterNot { it.layoutItem().hidden } else this

// Lazy lists and other SubcomposeLayout descendants cannot report intrinsics.
// Offer the available viewport for their real (single) measurement.
private inline fun intrinsicOrViewport(limit: Int = 0, measure: () -> Int): Int =
    try {
        measure()
    } catch (error: IllegalStateException) {
        if (error.message?.contains("SubcomposeLayout") != true) throw error
        if (limit == Constraints.Infinity) 0 else limit
    }

private fun IntrinsicMeasurable.layoutItem(): LuiLayoutItemData =
    parentData as? LuiLayoutItemData ?: LuiLayoutItemData()

private fun roundDistributed(values: DoubleArray): IntArray {
    val result = IntArray(values.size) { floor(values[it]).toInt() }
    var residual = values.sum().roundToInt() - result.sum()
    if (residual <= 0) return result
    val order = values.indices.sortedWith(
        compareByDescending<Int> { values[it] - floor(values[it]) }.thenBy { it },
    )
    var cursor = 0
    while (residual > 0 && order.isNotEmpty()) {
        result[order[cursor % order.size]] += 1
        cursor += 1
        residual -= 1
    }
    return result
}

private fun allocateWeighted(total: Int, weights: List<Int>): IntArray {
    val weightTotal = weights.sumOf { it.toDouble() }
    if (total <= 0 || weightTotal <= 0.0) return IntArray(weights.size)
    return roundDistributed(DoubleArray(weights.size) { total.toDouble() * weights[it] / weightTotal })
}

private enum class LuiFlexAxis {
    horizontal,
    vertical,
}

/** Measure policy for the opt-in ADR flex mode. Ordinary rows and columns keep
 * their stock Compose/custom renderers unless a responsive input engages this mode. */
private class LuiFlexMeasurePolicy(
    private val baseAxis: LuiFlexAxis,
    private val wrap: Boolean,
    private val gap: Int,
    private val main: String?,
    private val cross: String?,
    private val borderWidth: Int,
    private val queryRules: List<LuiLayoutQueryRule>?,
) : MeasurePolicy {

    override fun MeasureScope.measure(
        measurables: List<Measurable>,
        constraints: Constraints,
    ): MeasureResult = measureVisible(measurables.visibleItems(), constraints)

    private fun MeasureScope.measureVisible(
        measurables: List<Measurable>,
        constraints: Constraints,
    ): MeasureResult {
        if (measurables.isEmpty()) {
            return layout(constraints.minWidth, constraints.minHeight) {}
        }
        val axis = effectiveAxis(constraints)
        val horizontal = axis == LuiFlexAxis.horizontal
        val gapPx = gap.dp.roundToPx()
        val count = measurables.size
        val items = measurables.map { it.layoutItem() }
        val mainMax = if (horizontal) constraints.maxWidth else constraints.maxHeight
        val crossMax = if (horizontal) constraints.maxHeight else constraints.maxWidth
        val mainBounded = if (horizontal) constraints.hasBoundedWidth else constraints.hasBoundedHeight
        val minMain = if (horizontal) constraints.minWidth else constraints.minHeight
        val minCross = if (horizontal) constraints.minHeight else constraints.minWidth
        val maxCross = crossMax

        val placeables = arrayOfNulls<Placeable>(count)
        val basis = DoubleArray(count)
        val minimum = DoubleArray(count)
        val maximum = DoubleArray(count)
        for (index in 0 until count) {
            val data = items[index]
            val measurable = measurables[index]
            val authoredMain = if (horizontal) data.width else data.height
            basis[index] = when {
                data.flexBasis != null -> data.flexBasis.dp.roundToPx().toDouble()
                authoredMain != null -> authoredMain.dp.roundToPx().toDouble()
                horizontal && mainBounded && data.fullWidth -> mainMax.toDouble()
                !horizontal && !mainBounded -> {
                    // With no height budget there is no flex distribution. Measure
                    // content once, including lists that defer composition.
                    val fill = (cross == "stretch" || data.fullWidth) && constraints.hasBoundedWidth
                    measurable.measure(Constraints(minWidth = if (fill) maxCross else 0, maxWidth = maxCross))
                        .also { placeables[index] = it }.height.toDouble()
                }
                horizontal -> intrinsicOrViewport(mainMax) { measurable.maxIntrinsicWidth(maxCross) }.toDouble()
                else -> intrinsicOrViewport(mainMax) { measurable.maxIntrinsicHeight(maxCross) }.toDouble()
            }
            val minLogical = if (horizontal) data.minWidth else data.minHeight
            val maxLogical = if (horizontal) data.maxWidth else data.maxHeight
            minimum[index] = (minLogical ?: 0).dp.roundToPx().toDouble()
            maximum[index] = (maxLogical?.dp?.roundToPx()?.toDouble()
                ?: Constraints.Infinity.toDouble()).coerceAtLeast(minimum[index])
        }

        val clampedBasis = DoubleArray(count) {
            basis[it].coerceIn(minimum[it], maximum[it])
        }
        val lines = breakLines(clampedBasis, gapPx, mainBounded, mainMax)
        val resolved = DoubleArray(count)
        for (line in lines) {
            distributeLine(
                line = line,
                basis = clampedBasis,
                minimum = minimum,
                maximum = maximum,
                items = items,
                available = if (mainBounded) mainMax else Constraints.Infinity,
                bounded = mainBounded,
                gapPx = gapPx,
                output = resolved,
            )
        }
        val mainSizes = IntArray(count)
        for (line in lines) {
            val rounded = roundDistributed(DoubleArray(line.size) { resolved[line[it]] })
            line.forEachIndexed { i, child -> mainSizes[child] = rounded[i] }
        }

        val crossSizes = IntArray(count)
        for (index in 0 until count) {
            val mainSize = mainSizes[index].coerceIn(0, Constraints.Infinity)
            crossSizes[index] = placeables[index]?.width ?: if (horizontal && !constraints.hasBoundedHeight) {
                measurables[index].measure(Constraints.fixedWidth(mainSize))
                    .also { placeables[index] = it }.height
            } else if (horizontal) {
                intrinsicOrViewport(maxCross) { measurables[index].maxIntrinsicHeight(mainSize) }
            } else {
                val item = items[index]
                if (item.fullWidth && constraints.hasBoundedWidth) {
                    val max = item.maxWidth?.dp?.roundToPx() ?: maxCross
                    maxCross.coerceAtMost(max).coerceAtLeast(item.minWidth?.dp?.roundToPx() ?: 0)
                } else intrinsicOrViewport(maxCross) { measurables[index].maxIntrinsicWidth(mainSize) }
            }.coerceAtMost(maxCross)
        }

        val lineCross = IntArray(lines.size) { lineIndex ->
            lines[lineIndex].maxOfOrNull { crossSizes[it] } ?: 0
        }
        val stretch = cross == "stretch"
        for (lineIndex in lines.indices) {
            for (index in lines[lineIndex]) {
                if (placeables[index] != null) continue
                val mainSize = mainSizes[index].coerceIn(0, Constraints.Infinity)
                val lineSize = lineCross[lineIndex]
                val measureConstraints = if (horizontal) {
                    Constraints(
                        minWidth = mainSize,
                        maxWidth = mainSize,
                        minHeight = if (stretch) lineSize else 0,
                        maxHeight = lineSize,
                    )
                } else {
                    Constraints(
                        minWidth = if (stretch) lineSize else 0,
                        maxWidth = lineSize,
                        minHeight = mainSize,
                        maxHeight = mainSize,
                    )
                }
                placeables[index] = measurables[index].measure(measureConstraints)
            }
        }

        val lineMainUsed = lines.map { line ->
            line.sumOf { mainSizes[it] } + if (line.size > 1) gapPx * (line.size - 1) else 0
        }
        val contentMain = lineMainUsed.maxOrNull() ?: 0
        val contentCross = lineCross.sum() + if (lines.size > 1) gapPx * (lines.size - 1) else 0
        val hasGrow = items.any { it.grow > 0.0 }
        val fillMain = mainBounded && (hasGrow || main == "space_between")
        var layoutMain = if (fillMain) mainMax else contentMain
        layoutMain = layoutMain.coerceIn(minMain, mainMax)
        val layoutCross = contentCross.coerceIn(minCross, maxCross)
        val layoutWidth = if (queryRules != null && constraints.hasBoundedWidth) {
            constraints.maxWidth
        } else if (horizontal) layoutMain else layoutCross
        val layoutHeight = if (horizontal) layoutCross else layoutMain

        return layout(layoutWidth, layoutHeight) {
            var lineCrossOffset = 0
            lines.forEachIndexed { lineIndex, line ->
                val used = line.sumOf { mainSizes[it] } + if (line.size > 1) gapPx * (line.size - 1) else 0
                val extra = (layoutMain - used).coerceAtLeast(0)
                val startOffset = when (main) {
                    "center" -> extra / 2.0
                    "end" -> extra.toDouble()
                    else -> 0.0
                }
                val betweenExtra = if (main == "space_between" && line.size > 1) {
                    extra.toDouble() / (line.size - 1)
                } else {
                    0.0
                }
                var cursor = startOffset
                for (index in line) {
                    val placeable = placeables[index]!!
                    val itemMain = if (horizontal) placeable.width else placeable.height
                    val itemCross = if (horizontal) placeable.height else placeable.width
                    val crossInLine = crossOffset(
                        horizontal = horizontal,
                        alignment = cross,
                        child = itemCross,
                        line = lineCross[lineIndex],
                        layoutDirection = layoutDirection,
                    )
                    val logicalMain = cursor.roundToInt()
                    val x: Int
                    val y: Int
                    if (horizontal) {
                        x = if (layoutDirection == LayoutDirection.Rtl) {
                            layoutWidth - logicalMain - itemMain
                        } else {
                            logicalMain
                        }
                        y = lineCrossOffset + crossInLine
                    } else {
                        x = lineCrossOffset + crossInLine
                        y = logicalMain
                    }
                    placeable.place(x, y)
                    cursor += mainSizes[index] + gapPx + betweenExtra
                }
                lineCrossOffset += lineCross[lineIndex] + gapPx
            }
        }
    }

    private fun MeasureScope.effectiveAxis(constraints: Constraints): LuiFlexAxis {
        val target = queryTarget(queryRules, borderWidth, constraints)
        return when (target) {
            LuiLayoutQueryTarget.Row -> LuiFlexAxis.horizontal
            LuiLayoutQueryTarget.Column -> LuiFlexAxis.vertical
            else -> baseAxis
        }
    }

    private fun breakLines(
        basis: DoubleArray,
        gapPx: Int,
        bounded: Boolean,
        available: Int,
    ): List<MutableList<Int>> {
        val lines = mutableListOf<MutableList<Int>>()
        var current = mutableListOf<Int>()
        var used = 0.0
        for (index in basis.indices) {
            val item = ceil(basis[index]).toInt()
            val needed = item + if (current.isEmpty()) 0 else gapPx
            if (wrap && bounded && current.isNotEmpty() && used + needed > available) {
                lines.add(current)
                current = mutableListOf(index)
                used = item.toDouble()
            } else {
                current.add(index)
                used += needed
            }
        }
        if (current.isNotEmpty()) lines.add(current)
        return lines
    }

    private fun distributeLine(
        line: List<Int>,
        basis: DoubleArray,
        minimum: DoubleArray,
        maximum: DoubleArray,
        items: List<LuiLayoutItemData>,
        available: Int,
        bounded: Boolean,
        gapPx: Int,
        output: DoubleArray,
    ) {
        for (index in line) output[index] = basis[index]
        if (!bounded) return
        val gaps = if (line.size > 1) gapPx * (line.size - 1) else 0
        val target = (available - gaps).coerceAtLeast(0).toDouble()
        var remaining = target - line.sumOf { output[it] }
        val growing = remaining > 0
        fun weight(i: Int) = if (growing) items[i].grow else (items[i].shrink ?: 1.0) * basis[i]
        var active = line.filter { weight(it) > 0 }
        // Each pass either consumes the remaining space or freezes at least one item.
        while (active.isNotEmpty() && kotlin.math.abs(remaining) > 0.0001) {
            val totalWeight = active.sumOf { weight(it) }
            val next = active.filter { i ->
                val proposed = output[i] + remaining * (weight(i) / totalWeight)
                output[i] = proposed.coerceIn(minimum[i], maximum[i])
                output[i] == proposed
            }
            if (next.size == active.size) break
            active = next
            remaining = target - line.sumOf { output[it] }
        }
    }

    private fun crossOffset(
        horizontal: Boolean,
        alignment: String?,
        child: Int,
        line: Int,
        layoutDirection: LayoutDirection,
    ): Int {
        if (horizontal) {
            return when (alignment) {
                "center" -> ((line - child) / 2).coerceAtLeast(0)
                "end" -> (line - child).coerceAtLeast(0)
                else -> 0
            }
        }
        val horizontalAlignment = when (alignment) {
            "center" -> Alignment.CenterHorizontally
            "end" -> Alignment.End
            else -> Alignment.Start
        }
        return horizontalAlignment.align(child, line, layoutDirection)
    }

    override fun IntrinsicMeasureScope.minIntrinsicWidth(
        measurables: List<IntrinsicMeasurable>,
        height: Int,
    ): Int = intrinsicWidth(measurables.visibleItems(), height, min = true)

    override fun IntrinsicMeasureScope.maxIntrinsicWidth(
        measurables: List<IntrinsicMeasurable>,
        height: Int,
    ): Int = intrinsicWidth(measurables.visibleItems(), height, min = false)

    override fun IntrinsicMeasureScope.minIntrinsicHeight(
        measurables: List<IntrinsicMeasurable>,
        width: Int,
    ): Int = intrinsicHeight(measurables.visibleItems(), width, min = true)

    override fun IntrinsicMeasureScope.maxIntrinsicHeight(
        measurables: List<IntrinsicMeasurable>,
        width: Int,
    ): Int = intrinsicHeight(measurables.visibleItems(), width, min = false)

    private fun IntrinsicMeasureScope.intrinsicWidth(
        measurables: List<IntrinsicMeasurable>,
        width: Int,
        min: Boolean,
    ): Int {
        val gapPx = gap.dp.roundToPx()
        fun value(child: IntrinsicMeasurable) =
            intrinsicOrViewport { if (min) child.minIntrinsicWidth(width) else child.maxIntrinsicWidth(width) }
        return if (baseAxis == LuiFlexAxis.horizontal) {
            if (wrap) {
                measurables.maxOfOrNull { value(it) } ?: 0
            } else {
                measurables.sumOf { value(it) } + if (measurables.size > 1) gapPx * (measurables.size - 1) else 0
            }
        } else {
            measurables.maxOfOrNull { value(it) } ?: 0
        }
    }

    private fun IntrinsicMeasureScope.intrinsicHeight(
        measurables: List<IntrinsicMeasurable>,
        width: Int,
        min: Boolean,
    ): Int {
        val gapPx = gap.dp.roundToPx()
        fun value(child: IntrinsicMeasurable) =
            intrinsicOrViewport { if (min) child.minIntrinsicHeight(width) else child.maxIntrinsicHeight(width) }
        return if (baseAxis == LuiFlexAxis.vertical) {
            measurables.sumOf { value(it) } + if (measurables.size > 1) gapPx * (measurables.size - 1) else 0
        } else {
            measurables.maxOfOrNull { value(it) } ?: 0
        }
    }
}

@Composable
internal fun LuiResponsiveFlex(
    backend: LuiBackend,
    node: LuiNodeLike,
    modifier: Modifier,
    children: List<Long>,
    contents: Map<Long, LuiLayoutContent>,
    horizontal: Boolean,
) {
    val query = node.propString("container-query")
    val queryRules = remember(query) { query?.let(LuiLayoutWire::parseQuery) }
    val policy = LuiFlexMeasurePolicy(
        baseAxis = if (horizontal) LuiFlexAxis.horizontal else LuiFlexAxis.vertical,
        wrap = node.propString("flex-wrap") == "wrap",
        gap = gapOf(node),
        main = node.propString("main"),
        cross = node.propString("cross"),
        borderWidth = node.propInt("border-width"),
        queryRules = queryRules,
    )
    Layout(
        content = {
            children.forEachNode { childId -> LuiLayoutChild(backend, childId, contents.getValue(childId)) }
        },
        modifier = modifier,
        measurePolicy = policy,
    )
}

internal fun usesResponsiveFlex(
    backend: LuiBackend,
    node: LuiNodeLike,
    children: List<Long>,
): Boolean {
    if (node.kind != LuiNodeKind.row && node.kind != LuiNodeKind.column) return false
    if (node.propBool("flex-layout") || node.propString("flex-wrap") == "wrap" ||
        node.prop("container-query") != null
    ) {
        return true
    }
    return children.any { childId ->
        val properties = backend.node(childId)?.properties.orEmpty()
        properties.containsKey("flex-basis") || properties.containsKey("shrink")
    }
}

private data class LuiGridPlacement(
    val index: Int,
    val row: Int,
    val column: Int,
    val rowSpan: Int,
    val columnSpan: Int,
)

// Round the offered width once, never each track independently.
internal fun adaptiveCount(widthPx: Int, density: Float, minimum: Int, gap: Int): Int =
    floor(((widthPx / density).roundToInt() + gap.toDouble()) / (minimum.toDouble() + gap))
        .toInt().coerceIn(1, 1_000_000)

private class LuiGridMeasurePolicy(
    private val requestedColumns: Int,
    private val gap: Int,
    private val templateColumns: LuiLayoutColumns?,
    private val templateRows: List<LuiLayoutTrack>?,
    private val borderWidth: Int,
    private val queryRules: List<LuiLayoutQueryRule>?,
) : MeasurePolicy {

    override fun MeasureScope.measure(
        measurables: List<Measurable>,
        constraints: Constraints,
    ): MeasureResult = measureVisible(measurables.visibleItems(), constraints)

    private fun MeasureScope.measureVisible(
        measurables: List<Measurable>,
        constraints: Constraints,
    ): MeasureResult {
        if (measurables.isEmpty()) {
            return layout(constraints.minWidth, constraints.minHeight) {}
        }
        val items = measurables.map { it.layoutItem() }
        val gapPx = gap.dp.roundToPx()
        val columnTracks = columnTracks(measurables.size, constraints)
        val columnCount = columnTracks.size
        val placements = placeItems(items, columnCount)

        val columnFixed = columnTracks.map { track ->
            (track as? LuiLayoutTrack.Px)?.value?.dp?.roundToPx() ?: 0
        }
        val columnContributions = IntArray(columnCount)
        for (placement in placements.sortedBy { it.columnSpan }) {
            if (!needsIntrinsicSize(columnTracks, placement.column, placement.columnSpan, constraints.hasBoundedWidth)) continue
            addTrackContribution(
                contribution = items[placement.index].width?.dp?.roundToPx()
                    ?: intrinsicOrViewport(constraints.maxWidth) { measurables[placement.index].maxIntrinsicWidth(Constraints.Infinity) },
                contributions = columnContributions,
                tracks = columnTracks,
                fixedTrackPx = columnFixed,
                start = placement.column,
                span = placement.columnSpan,
                gapPx = gapPx,
            )
        }
        val columnWidths = sizeTracks(
            tracks = columnTracks,
            contributions = columnContributions,
            available = constraints.maxWidth,
            bounded = constraints.hasBoundedWidth,
            gapPx = gapPx,
        )

        val explicitRows = templateRows.orEmpty()
        val occupiedRows = placements.maxOfOrNull { it.row + it.rowSpan } ?: 0
        val rowCount = maxOf(explicitRows.size, occupiedRows)
        val rowTracks = List(rowCount) { index -> explicitRows.getOrNull(index) ?: LuiLayoutTrack.Auto }
        val rowFixed = rowTracks.map { track ->
            (track as? LuiLayoutTrack.Px)?.value?.dp?.roundToPx() ?: 0
        }
        val placeables = arrayOfNulls<Placeable>(measurables.size)
        val rowContributions = IntArray(rowCount)
        for (placement in placements.sortedBy { it.rowSpan }) {
            if (!needsIntrinsicSize(rowTracks, placement.row, placement.rowSpan, constraints.hasFixedHeight)) continue
            val item = items[placement.index]
            val width = item.width?.dp?.roundToPx() ?: spanSize(columnWidths, placement.column, placement.columnSpan, gapPx)
            val contribution = item.height?.dp?.roundToPx() ?: if (constraints.hasBoundedHeight) {
                intrinsicOrViewport(constraints.maxHeight) { measurables[placement.index].maxIntrinsicHeight(width) }
            } else {
                measurables[placement.index].measure(Constraints.fixedWidth(width))
                    .also { placeables[placement.index] = it }.height
            }
            addTrackContribution(
                contribution = contribution,
                contributions = rowContributions,
                tracks = rowTracks,
                fixedTrackPx = rowFixed,
                start = placement.row,
                span = placement.rowSpan,
                gapPx = gapPx,
            )
        }
        val rowHeights = sizeTracks(
            tracks = rowTracks,
            contributions = rowContributions,
            available = constraints.maxHeight,
            bounded = constraints.hasFixedHeight,
            gapPx = gapPx,
        )

        for (placement in placements) {
            if (placeables[placement.index] != null) continue
            val item = items[placement.index]
            val width = item.width?.dp?.roundToPx() ?: spanSize(columnWidths, placement.column, placement.columnSpan, gapPx)
            val height = item.height?.dp?.roundToPx() ?: spanSize(rowHeights, placement.row, placement.rowSpan, gapPx)
            placeables[placement.index] = measurables[placement.index].measure(
                Constraints(
                    minWidth = width,
                    maxWidth = width,
                    minHeight = height,
                    maxHeight = height,
                ),
            )
        }

        val columnsWidth = columnWidths.sum() + if (columnCount > 1) gapPx * (columnCount - 1) else 0
        val rowsHeight = rowHeights.sum() + if (rowCount > 1) gapPx * (rowCount - 1) else 0
        val hasFractionalColumns = columnTracks.any { it is LuiLayoutTrack.Fr }
        val hasFractionalRows = rowTracks.any { it is LuiLayoutTrack.Fr }
        val width = if (constraints.hasBoundedWidth && (hasFractionalColumns || queryRules != null)) {
            constraints.maxWidth
        } else {
            columnsWidth
        }.coerceIn(constraints.minWidth, constraints.maxWidth)
        val height = if (constraints.hasFixedHeight && hasFractionalRows) {
            constraints.maxHeight
        } else {
            rowsHeight
        }.coerceIn(constraints.minHeight, constraints.maxHeight)

        val columnOffsets = offsets(columnWidths, gapPx)
        val rowOffsets = offsets(rowHeights, gapPx)
        return layout(width, height) {
            for (placement in placements) {
                val placeable = placeables[placement.index]!!
                val logicalX = columnOffsets[placement.column]
                val x = if (layoutDirection == LayoutDirection.Rtl) {
                    width - logicalX - placeable.width
                } else {
                    logicalX
                }
                placeable.place(x, rowOffsets[placement.row])
            }
        }
    }

    private fun MeasureScope.columnTracks(
        childCount: Int,
        constraints: Constraints,
    ): List<LuiLayoutTrack> {
        val queryTarget = queryTarget(queryRules, borderWidth, constraints)
        val queryColumns = (queryTarget as? LuiLayoutQueryTarget.Columns)?.count
        val fallbackCount = if (requestedColumns > 0) minOf(requestedColumns, 1_000_000) else maxOf(childCount, 1)
        val policy = if (queryColumns != null) {
            LuiLayoutColumns.Tracks(List(queryColumns) { LuiLayoutTrack.Fr(1) })
        } else {
            templateColumns ?: LuiLayoutColumns.Tracks(List(fallbackCount) { LuiLayoutTrack.Fr(1) })
        }
        return when (policy) {
            is LuiLayoutColumns.Tracks -> policy.tracks
            is LuiLayoutColumns.Adaptive -> {
                val count = if (constraints.hasBoundedWidth) {
                    adaptiveCount(constraints.maxWidth, density, policy.minimum, gap)
                } else 1
                List(count) { LuiLayoutTrack.Fr(1) }
            }
        }
    }

    private fun placeItems(
        items: List<LuiLayoutItemData>,
        columnCount: Int,
    ): List<LuiGridPlacement> {
        // Sparse placement never moves backward, so one end row per column suffices.
        val freeAt = IntArray(columnCount)
        var row = 0
        var column = 0
        return items.mapIndexed { index, data ->
            val span = data.gridColumnSpan.coerceIn(1, columnCount)
            val rows = data.gridRowSpan
            while (true) {
                if (column + span > columnCount) {
                    row++
                    column = 0
                }
                val blocked = (column until column + span).firstOrNull { freeAt[it] > row } ?: break
                column = blocked + 1
            }
            freeAt.fill(row + rows, column, column + span)
            val placement = LuiGridPlacement(index, row, column, rows, span)
            column += span
            placement
        }
    }

    private fun needsIntrinsicSize(tracks: List<LuiLayoutTrack>, start: Int, span: Int, bounded: Boolean): Boolean {
        var needsSize = false
        for (i in start until start + span) {
            when (tracks[i]) {
                is LuiLayoutTrack.Px -> Unit
                LuiLayoutTrack.Auto -> needsSize = true
                is LuiLayoutTrack.Fr -> if (bounded) return false else needsSize = true
            }
        }
        return needsSize
    }

    private fun addTrackContribution(
        contribution: Int,
        contributions: IntArray,
        tracks: List<LuiLayoutTrack>,
        fixedTrackPx: List<Int>,
        start: Int,
        span: Int,
        gapPx: Int,
    ) {
        val end = minOf(tracks.size, start + span)
        if (start >= end) return
        val innerGaps = gapPx * (span - 1)
        val fixed = (start until end).sumOf { index -> fixedTrackPx[index] }
        val flexible = (start until end).filter { tracks[it] !is LuiLayoutTrack.Px }
        if (flexible.isEmpty()) return
        val existing = flexible.sumOf { contributions[it] }
        val deficit = (contribution - innerGaps - fixed - existing).coerceAtLeast(0)
        flexible.forEachIndexed { offset, index ->
            contributions[index] += deficit / flexible.size + if (offset < deficit % flexible.size) 1 else 0
        }
    }

    private fun MeasureScope.sizeTracks(
        tracks: List<LuiLayoutTrack>,
        contributions: IntArray,
        available: Int,
        bounded: Boolean,
        gapPx: Int,
    ): IntArray {
        val sizes = IntArray(tracks.size)
        var fixed = 0
        var automatic = 0
        val weights = tracks.mapIndexed { index, track ->
            when (track) {
                is LuiLayoutTrack.Px -> {
                    sizes[index] = track.value.dp.roundToPx()
                    fixed += sizes[index]
                    0
                }
                LuiLayoutTrack.Auto -> {
                    sizes[index] = contributions.getOrElse(index) { 0 }
                    automatic += sizes[index]
                    0
                }
                is LuiLayoutTrack.Fr -> track.value
            }
        }
        if (tracks.any { it is LuiLayoutTrack.Fr }) {
            val fractional = if (bounded) {
                val gaps = if (tracks.size > 1) gapPx * (tracks.size - 1) else 0
                allocateWeighted(
                    (available - gaps - fixed - automatic).coerceAtLeast(0),
                    weights,
                )
            } else {
                IntArray(tracks.size) { contributions.getOrElse(it) { 0 } }
            }
            for (index in tracks.indices) {
                if (tracks[index] is LuiLayoutTrack.Fr) sizes[index] = fractional[index]
            }
        }
        return sizes
    }

    private fun spanSize(sizes: IntArray, start: Int, span: Int, gapPx: Int): Int {
        val end = minOf(sizes.size, start + span)
        if (start >= end) return 0
        return (start until end).sumOf { sizes[it] } + gapPx * (span - 1)
    }

    private fun offsets(sizes: IntArray, gapPx: Int): IntArray {
        val result = IntArray(sizes.size)
        var cursor = 0
        for (index in sizes.indices) {
            result[index] = cursor
            cursor += sizes[index] + gapPx
        }
        return result
    }

    override fun IntrinsicMeasureScope.minIntrinsicWidth(
        measurables: List<IntrinsicMeasurable>,
        height: Int,
    ): Int = measurables.visibleItems().maxOfOrNull { intrinsicOrViewport { it.minIntrinsicWidth(height) } } ?: 0

    override fun IntrinsicMeasureScope.maxIntrinsicWidth(
        measurables: List<IntrinsicMeasurable>,
        height: Int,
    ): Int = measurables.visibleItems().sumOf { intrinsicOrViewport { it.maxIntrinsicWidth(height) } }

    override fun IntrinsicMeasureScope.minIntrinsicHeight(
        measurables: List<IntrinsicMeasurable>,
        width: Int,
    ): Int = measurables.visibleItems().sumOf { intrinsicOrViewport { it.minIntrinsicHeight(width) } }

    override fun IntrinsicMeasureScope.maxIntrinsicHeight(
        measurables: List<IntrinsicMeasurable>,
        width: Int,
    ): Int = measurables.visibleItems().sumOf { intrinsicOrViewport { it.maxIntrinsicHeight(width) } }
}

@Composable
internal fun LuiResponsiveGrid(
    backend: LuiBackend,
    node: LuiNodeLike,
    modifier: Modifier,
    children: List<Long>,
    contents: Map<Long, LuiLayoutContent>,
) {
    val columnsValue = node.propString("grid-template-columns")
    val rowsValue = node.propString("grid-template-rows")
    val query = node.propString("container-query")
    val templateColumns = remember(columnsValue) { columnsValue?.let(LuiLayoutWire::parseColumns) }
    val templateRows = remember(rowsValue) { rowsValue?.let(LuiLayoutWire::parseTracks) }
    val queryRules = remember(query) { query?.let(LuiLayoutWire::parseQuery) }
    val policy = LuiGridMeasurePolicy(
        requestedColumns = node.propInt("columns"),
        gap = gapOf(node),
        templateColumns = templateColumns,
        templateRows = templateRows,
        borderWidth = node.propInt("border-width"),
        queryRules = queryRules,
    )
    Layout(
        content = {
            children.forEachNode { childId -> LuiLayoutChild(backend, childId, contents.getValue(childId)) }
        },
        modifier = modifier,
        measurePolicy = policy,
    )
}
