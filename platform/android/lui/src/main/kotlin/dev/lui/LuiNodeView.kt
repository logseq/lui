package dev.lui

import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateIntOffsetAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Card
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenuPopup
import androidx.compose.material3.DropdownMenuGroup
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.SelectableDropdownMenuItem
import androidx.compose.material3.MenuAnchorPosition
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.HorizontalFloatingToolbar
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.OutlinedIconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.PrimaryTabRow
import androidx.compose.material3.PrimaryScrollableTabRow
import androidx.compose.material3.Tab
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.rememberDrawerState
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Slider
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TooltipBox
import androidx.compose.material3.TooltipDefaults
import androidx.compose.material3.VerticalDivider
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.rememberTooltipState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.key
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.layout.ContentScale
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
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import kotlin.math.roundToLong
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.CollectionInfo
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.collectionInfo
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.PopupProperties

/**
 * Renders one node of the retained tree plus its subtree. Ported from the
 * Flutter backend's `_buildNode` so event dispatch and visual defaults
 * match the mobile reference behavior.
 */
private val LocalHorizontalScrollGesture = androidx.compose.runtime.staticCompositionLocalOf<(Boolean) -> Unit> { {} }
private val LocalNavigationDrawerContent = compositionLocalOf { false }
private val LocalButtonTextAlignment = compositionLocalOf { "start" }

@Composable
fun LuiNodeView(backend: LuiBackend, id: Long) {
    LuiNodeView(backend, id, frameReportedByParent = false)
}

@Composable
internal fun LuiNodeView(backend: LuiBackend, id: Long, frameReportedByParent: Boolean) {
    val node = backend.node(id)
    if (node == null) {
        LuiExtensionView(backend, id)
        return
    }
    if (node.propBool("environment-enabled")) {
        val window = androidx.compose.ui.platform.LocalWindowInfo.current
        val width = (window.containerSize.width / LocalDensity.current.density).toDouble()
        val dark = LocalLuiHostPalette.current?.effectiveDark ?: androidx.compose.foundation.isSystemInDarkTheme()
        LaunchedEffect(backend, id, width, dark) {
            backend.emit(LuiEvent.EnvironmentChanged(id, width, dark))
        }
    }
    LuiThemeScope(node) {
        LuiAppear(backend, node, id)
        when {
            node.kind == LuiNodeKind.root ->
                node.children.firstOrNull()?.let { LuiNodeView(backend, it) }
            LuiKindRules.usesModalSurfaceRenderer(node.kind) -> LuiModalSurface(backend, node, id)
            else -> LuiChromeSurface(backend, node, id, frameReportedByParent)
        }
    }
}

/**
 * Applies the shared chrome (sizing/background/border/padding/gestures)
 * around the kind-specific content, and renders an attached context-menu
 * child as a popup anchored to the long-press point.
 */
@Composable
private fun LuiChromeSurface(backend: LuiBackend, node: LuiNodeLike, id: Long, frameReportedByParent: Boolean) {
    val contextMenuId =
        node.children.firstOrNull { backend.nodeKind(it) == LuiNodeKind.contextMenu }
    val hidden = node.propString("display") == "none" ||
        (node.kind == LuiNodeKind.virtualList && node.prop("selected")?.boolValue == false)
    val retainedVisibility = if (hidden) {
        Modifier.layout { measurable, constraints ->
            val measured = measurable.measure(constraints)
            layout(0, 0) { }
        }
    } else Modifier
    val frameModifier = if (frameReportedByParent) Modifier else Modifier.luiFrameReport(backend, node, id)
    if (contextMenuId == null) {
        val contextMenuCallback: (() -> Unit)? =
            if (node.isEnabled() && node.propBool("context-menu-enabled")
                && node.prop("pointer-enabled")?.boolValue != false) {
                {
                    backend.emit(
                        LuiEvent.ContextMenuPress(
                            id,
                            LuiPointerDetail(
                                modifiers = 8,
                                button = 2,
                                targetClass = node.propString("style-class") ?: "",
                            ),
                        ),
                    )
                }
            } else null
        val modifier = retainedVisibility
            .luiInspection(backend, id)
            .then(frameModifier)
            .luiChrome(node)
            .luiGestures(backend, node, id) {}
        if (node.kind == LuiNodeKind.popover) {
            Box(propagateMinConstraints = true) {
                LuiNodeContent(backend, node, id, modifier, onContextMenu = contextMenuCallback)
            }
        } else {
            LuiNodeContent(backend, node, id, modifier, onContextMenu = contextMenuCallback)
        }
        return
    }
    var contextMenuAt by remember(id) { mutableStateOf(Offset.Zero) }
    var contextMenuOpen by remember(id) { mutableStateOf(false) }
    val modifier = retainedVisibility
        .luiInspection(backend, id)
        .then(frameModifier)
        .luiChrome(node)
        .luiGestures(backend, node, id) { offset ->
            contextMenuAt = offset
            contextMenuOpen = true
        }

    Box(propagateMinConstraints = true) {
        LuiNodeContent(backend, node, id, modifier,
            onContextMenu = {
                contextMenuAt = Offset.Zero
                contextMenuOpen = true
                backend.emit(LuiEvent.ContextMenuPress(id, LuiPointerDetail()))
            })
        val anchor = contextMenuAt
        val menu = backend.node(contextMenuId)
        if (menu != null) {
            LuiMenuPopup(
                expanded = contextMenuOpen,
                onDismissRequest = {
                    contextMenuOpen = false
                    backend.emit(LuiEvent.Dismiss(contextMenuId))
                },
                offset = with(LocalDensity.current) { DpOffset(anchor.x.toDp(), 0.dp) },
                backend = backend,
                menu = menu,
                menuId = contextMenuId,
                onSelect = { contextMenuOpen = false },
            )
        }
    }
}

/**
 * Renders an extension node through its registered Composable builder;
 * tweaks use the same path (their registration wraps the single child).
 */
@Composable
private fun LuiExtensionView(backend: LuiBackend, id: Long) {
    val node = backend.extensionNode(id) ?: return
    val builder = backend.extensions.registration(node.identifier)?.builder ?: return
    val context = LuiExtensionContext(
        backend = backend,
        nodeId = id,
        identifier = node.identifier,
        properties = node.properties,
        children = node.children,
        renderChild = { childId -> LuiNodeView(backend, childId) },
    )
    context.builder()
}

/** Child position published by container renderers so children that need
 * their index/count (step, table-row) skip an O(C) scan of the parent's
 * child list — O(C) per child adds up to O(C²) per row. */
private data class LuiChildSlot(val index: Int, val count: Int)

private val LocalLuiChildSlot = compositionLocalOf<LuiChildSlot?> { null }

internal fun gapOf(node: LuiNodeLike): Int =
    node.prop("gap")?.intValue ?: if (LuiKindRules.isHorizontalGroupKind(node.kind)) {
        LuiKindRules.horizontalGroupDefaultGap(node.kind)
    } else if (node.kind == LuiNodeKind.card || node.kind == LuiNodeKind.panel) {
        12
    } else {
        0
    }

private fun emitValueChange(backend: LuiBackend, node: LuiNodeLike, id: Long, value: Double) {
    if (!node.isEnabled()) return
    val emitted = when (node.kind) {
        LuiNodeKind.numberStepper -> {
            val min = node.propDouble("min")
            val max = node.propDouble("max", Double.MAX_VALUE)
            value.coerceIn(min, if (max < min) min else max)
        }
        else -> value.coerceIn(0.0, 1.0)
    }
    backend.emit(LuiEvent.ValueChanged(id, emitted))
}

// Changing the parent layout must not replace a child's remembered state.
internal typealias LuiLayoutContent = @Composable (Boolean) -> Unit

@Composable
private fun layoutContents(backend: LuiBackend, children: List<Long>): Map<Long, LuiLayoutContent> {
    val contents = HashMap<Long, LuiLayoutContent>(children.size)
    for (childId in children) key(childId) {
        contents[childId] = remember(backend, childId) {
            androidx.compose.runtime.movableContentOf { reported: Boolean ->
                LuiNodeView(backend, childId, frameReportedByParent = reported)
            }
        }
    }
    return contents
}

/** Applies `grow` to a child inside a Row. */
@Composable
private fun RowScope.GrowChildRow(backend: LuiBackend, childId: Long, stretch: Boolean = false,
    content: @Composable () -> Unit = { LuiNodeView(backend, childId) },
) {
    val grow = backend.node(childId)?.prop("grow")?.numberValue ?: 0.0
    if (grow > 0 || stretch) {
        val sizing = if (grow > 0) Modifier.weight(grow.toFloat().coerceAtLeast(0.001f)) else Modifier
        Box(if (stretch) sizing.fillMaxHeight() else sizing, propagateMinConstraints = true) {
            content()
        }
    } else {
        content()
    }
}

/** Applies `grow` to a child inside a [LuiColumn]. */
@Composable
private fun GrowChildColumn(backend: LuiBackend, childId: Long, stretch: Boolean = false,
    content: @Composable () -> Unit = { LuiNodeView(backend, childId) },
) {
    val child = backend.node(childId)
    val grow = child?.prop("grow")?.numberValue ?: 0.0
    val fillWidth = stretch && child?.prop("width") == null && child?.prop("max-width") == null
    if (grow > 0 || stretch) {
        val sizing = if (grow > 0) Modifier.luiColumnGrow(grow.toFloat().coerceAtLeast(0.001f)) else Modifier
        Box(if (fillWidth) sizing.fillMaxWidth() else sizing, propagateMinConstraints = true) {
            content()
        }
    } else {
        content()
    }
}

private class LuiColumnGrow(val weight: Float)

private data class LuiColumnGrowElement(val weight: Float) : ModifierNodeElement<LuiColumnGrowNode>() {
    override fun create() = LuiColumnGrowNode(weight)
    override fun update(node: LuiColumnGrowNode) {
        node.weight = weight
    }
}

private class LuiColumnGrowNode(var weight: Float) : Modifier.Node(), ParentDataModifierNode {
    override fun Density.modifyParentData(parentData: Any?): Any = LuiColumnGrow(weight)
}

private fun Modifier.luiColumnGrow(weight: Float): Modifier = this then LuiColumnGrowElement(weight)

/**
 * Lays out children vertically. Growing children share the remaining height only when it is
 * bounded; otherwise they keep their natural height. Deciding this at measure time keeps one
 * composition shape for every child, so a column never needs subcomposition and supports
 * intrinsic measurement.
 */
private class LuiColumnMeasurePolicy(
    private val verticalArrangement: Arrangement.Vertical,
    private val horizontalAlignment: Alignment.Horizontal,
) : MeasurePolicy {
    override fun MeasureScope.measure(measurables: List<Measurable>, constraints: Constraints): MeasureResult {
        val count = measurables.size
        val placeables = arrayOfNulls<Placeable>(count)
        val spacing = verticalArrangement.spacing.roundToPx()
        val bounded = constraints.hasBoundedHeight
        val weights = FloatArray(count) { (measurables[it].parentData as? LuiColumnGrow)?.weight ?: 0f }
        val totalWeight = if (bounded) weights.sum() else 0f
        val totalSpacing = if (count > 1) spacing.toLong() * (count - 1) else 0L
        var fixedHeight = 0L
        var fixedSpace = 0L
        var width = 0
        for (index in 0 until count) {
            if (totalWeight > 0f && weights[index] > 0f) continue
            val remaining = if (bounded) (constraints.maxHeight - fixedSpace).coerceAtLeast(0L) else 0L
            val maxHeight = if (bounded) remaining.coerceAtMost(Int.MAX_VALUE.toLong()).toInt() else Constraints.Infinity
            val placeable = measurables[index].measure(Constraints(maxWidth = constraints.maxWidth, maxHeight = maxHeight))
            placeables[index] = placeable
            fixedHeight += placeable.height
            fixedSpace += placeable.height + if (bounded) minOf(spacing.toLong(), (remaining - placeable.height).coerceAtLeast(0L)) else 0L
            width = maxOf(width, placeable.width)
        }
        if (totalWeight > 0f) {
            var remaining = (constraints.maxHeight - fixedHeight - totalSpacing).coerceAtLeast(0L)
            var remainingWeight = totalWeight
            for (index in 0 until count) {
                val weight = weights[index]
                if (weight <= 0f) continue
                val height = if (remainingWeight <= weight) remaining
                    else (remaining * (weight / remainingWeight)).roundToLong().coerceIn(0L, remaining)
                remaining -= height
                remainingWeight -= weight
                val size = height.toInt()
                val placeable = measurables[index].measure(
                    Constraints(maxWidth = constraints.maxWidth, minHeight = size, maxHeight = size),
                )
                placeables[index] = placeable
                width = maxOf(width, placeable.width)
            }
        }
        val heights = IntArray(count) { placeables[it]!!.height }
        val contentHeight = (heights.sum().toLong() + totalSpacing).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        val layoutHeight = if (totalWeight > 0f) constraints.maxHeight
            else contentHeight.coerceIn(constraints.minHeight, constraints.maxHeight)
        val layoutWidth = width.coerceIn(constraints.minWidth, constraints.maxWidth)
        val positions = IntArray(count)
        with(verticalArrangement) { arrange(layoutHeight, heights, positions) }
        return layout(layoutWidth, layoutHeight) {
            placeables.forEachIndexed { index, placeable ->
                placeable!!.place(horizontalAlignment.align(placeable.width, layoutWidth, layoutDirection), positions[index])
            }
        }
    }

    override fun IntrinsicMeasureScope.minIntrinsicHeight(measurables: List<IntrinsicMeasurable>, width: Int): Int =
        intrinsicHeight(measurables) { it.minIntrinsicHeight(width) }

    override fun IntrinsicMeasureScope.maxIntrinsicHeight(measurables: List<IntrinsicMeasurable>, width: Int): Int =
        intrinsicHeight(measurables) { it.maxIntrinsicHeight(width) }

    /** Growing children need enough height that each one's weighted share fits its content. */
    private fun IntrinsicMeasureScope.intrinsicHeight(
        measurables: List<IntrinsicMeasurable>,
        height: (IntrinsicMeasurable) -> Int,
    ): Int {
        var fixed = 0L
        var totalWeight = 0f
        var heightPerWeight = 0f
        measurables.forEach { child ->
            val weight = (child.parentData as? LuiColumnGrow)?.weight ?: 0f
            if (weight > 0f) {
                totalWeight += weight
                heightPerWeight = maxOf(heightPerWeight, height(child) / weight)
            } else {
                fixed += height(child)
            }
        }
        val spacing = if (measurables.size > 1) verticalArrangement.spacing.roundToPx().toLong() * (measurables.size - 1) else 0L
        val total = (fixed + spacing + (heightPerWeight * totalWeight).roundToLong()).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        // Parents such as IntrinsicSize.Min turn this into a fixed-height constraint, so a tiny
        // grow weight must not request more height than Constraints can encode.
        return Constraints.fitPrioritizingHeight(0, Constraints.Infinity, total, total).maxHeight
    }
}

@Composable
private fun LuiColumn(
    modifier: Modifier = Modifier,
    verticalArrangement: Arrangement.Vertical = Arrangement.Top,
    horizontalAlignment: Alignment.Horizontal = Alignment.Start,
    content: @Composable () -> Unit,
) {
    val measurePolicy = remember(verticalArrangement, horizontalAlignment) {
        LuiColumnMeasurePolicy(verticalArrangement, horizontalAlignment)
    }
    Layout(content, modifier, measurePolicy)
}

/**
 * The kind-specific rendering of a node. `modifier` carries the shared
 * chrome computed by [LuiChromeSurface].
 */
@Composable
private fun LuiNodeContent(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    modifier: Modifier,
    onContextMenu: (() -> Unit)?,
) {
    val rawChildren = node.children
    val hasAuxChild = rawChildren.any { childId ->
        val kind = backend.nodeKind(childId)
        kind == LuiNodeKind.contextMenu || kind == LuiNodeKind.swipeActions
    }
    val children = if (!hasAuxChild) rawChildren else rawChildren.filter { childId ->
        val kind = backend.nodeKind(childId)
        kind != LuiNodeKind.contextMenu && kind != LuiNodeKind.swipeActions
    }
    val enabled = node.isEnabled()

    when (node.kind) {
        LuiNodeKind.root -> children.firstOrNull()?.let { LuiNodeView(backend, it) }

        LuiNodeKind.row -> {
            val contents = layoutContents(backend, children)
            val responsive = usesResponsiveFlex(backend, node, children)
            if (responsive) {
                LuiResponsiveFlex(backend, node, modifier, children, contents, horizontal = true)
            } else {
                Row(
                    modifier = modifier
                        .then(if (node.propString("main") == "space_between") Modifier.fillMaxWidth() else Modifier)
                        .then(if (node.propString("cross") == "stretch") Modifier.height(IntrinsicSize.Min) else Modifier),
                    horizontalArrangement = if (node.propString("main") == "space_between") Arrangement.SpaceBetween else Arrangement.spacedBy(
                        gapOf(node).dp,
                        alignment = mainHorizontalAlignment(node.propString("main")),
                    ),
                    verticalAlignment = when (node.propString("cross")) {
                        "start" -> Alignment.Top
                        "end" -> Alignment.Bottom
                        else -> Alignment.CenterVertically
                    },
                ) {
                    children.forEachNode { childId ->
                        GrowChildRow(backend, childId, node.propString("cross") == "stretch") {
                            contents.getValue(childId)(false)
                        }
                    }
                }
            }
        }

        LuiNodeKind.column -> {
            val contents = layoutContents(backend, children)
            val responsive = usesResponsiveFlex(backend, node, children)
            if (responsive) {
                LuiResponsiveFlex(backend, node, modifier, children, contents, horizontal = false)
            } else {
                LuiColumn(
                    modifier = modifier,
                    verticalArrangement = Arrangement.spacedBy(
                        gapOf(node).dp,
                        alignment = mainVerticalAlignment(node.propString("main")),
                    ),
                    horizontalAlignment = crossHorizontalAlignment(node.propString("cross")),
                ) {
                    children.forEachNode { childId ->
                        GrowChildColumn(backend, childId, node.propString("cross") == "stretch") {
                            contents.getValue(childId)(false)
                        }
                    }
                }
            }
        }

        LuiNodeKind.listSection,
        LuiNodeKind.listSectionHeader,
        LuiNodeKind.listSectionFooter,
        LuiNodeKind.swipeActions,
        LuiNodeKind.link,
        LuiNodeKind.tree,
        LuiNodeKind.timeline,
        -> LuiColumn(
            modifier = modifier,
            verticalArrangement = Arrangement.spacedBy(
                gapOf(node).dp,
                alignment = mainVerticalAlignment(node.propString("main")),
            ),
            horizontalAlignment = crossHorizontalAlignment(node.propString("cross")),
        ) {
            children.forEachNode { childId -> GrowChildColumn(backend, childId, node.propString("cross") == "stretch") }
        }

        LuiNodeKind.list -> {
            val rows = children.flatMap { childId ->
                if (backend.node(childId)?.kind == LuiNodeKind.listSection) {
                    backend.node(childId)?.children.orEmpty()
                } else listOf(childId)
            }
            val arrangement = Arrangement.spacedBy(gapOf(node).dp,
                alignment = mainVerticalAlignment(node.propString("main")))
            val alignment = crossHorizontalAlignment(node.propString("cross"))
            BoxWithConstraints(modifier = modifier, propagateMinConstraints = true) {
                if (constraints.hasBoundedHeight) {
                    LazyColumn(verticalArrangement = arrangement, horizontalAlignment = alignment) {
                        rows.forEach { childId -> item(key = childId) { LuiNodeView(backend, childId) } }
                    }
                } else {
                    // An ordinary list may participate in its parent's intrinsic
                    // content flow; only a bounded viewport can own lazy scrolling.
                    Column(Modifier.semantics { collectionInfo = CollectionInfo(rows.size, 1) },
                        verticalArrangement = arrangement, horizontalAlignment = alignment) {
                        rows.forEachNode { LuiNodeView(backend, it) }
                    }
                }
            }
        }

        LuiNodeKind.table -> LuiColumn(
            modifier = modifier,
            verticalArrangement = Arrangement.spacedBy(
                gapOf(node).dp,
                alignment = mainVerticalAlignment(node.propString("main")),
            ),
            horizontalAlignment = crossHorizontalAlignment(node.propString("cross")),
        ) {
            children.forEachIndexedNode { index, childId ->
                CompositionLocalProvider(
                    LocalLuiChildSlot provides LuiChildSlot(index, children.size),
                ) {
                    GrowChildColumn(backend, childId)
                }
            }
        }

        LuiNodeKind.virtualList -> LuiVirtualList(backend, node, id, modifier)

        LuiNodeKind.grid -> LuiGrid(backend, node, modifier, children)

        LuiNodeKind.stack,
        LuiNodeKind.bottomTab,
        LuiNodeKind.panel,
        LuiNodeKind.card,
        LuiNodeKind.resizable,
        LuiNodeKind.filePicker,
        -> LuiStackLike(backend, node, modifier, children)

        LuiNodeKind.edgeInset -> LuiEdgeInset(backend, node, modifier, children)

        LuiNodeKind.overlay -> LuiOverlay(backend, node, modifier, children)

        LuiNodeKind.popover -> {
            // Popup content can outlive the retained node during dismissal.
            val spacing = gapOf(node).dp
            DropdownMenuPopup(
                expanded = true,
                onDismissRequest = { backend.emit(LuiEvent.Dismiss(id)) },
                popupPositionProvider = MenuDefaults.rememberDropdownMenuPopupPositionProvider(
                    menuAnchorPosition(node),
                    DpOffset(node.propDouble("x").dp, node.propDouble("y").dp),
                ),
            ) {
                LuiVirtualPortalLifetime()
                Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                    Column(modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(spacing)) {
                        children.forEachNode { LuiNodeView(backend, it) }
                    }
                }
            }
        }

        LuiNodeKind.viewThatFits -> Box(modifier) {
            children.firstOrNull()?.let { LuiNodeView(backend, it) }
        }

        LuiNodeKind.alert -> Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (node.text().isNotEmpty()) {
                Text(node.text(), style = MaterialTheme.typography.titleSmall.luiInherited())
            }
            Box { children.forEachNode { LuiNodeView(backend, it) } }
        }

        LuiNodeKind.bubble -> LuiBubble(backend, node, modifier, children)

        LuiNodeKind.box -> LuiColumn(modifier) {
            children.forEachNode { childId -> GrowChildColumn(backend, childId) }
        }

        LuiNodeKind.text,
        LuiNodeKind.paragraph,
        LuiNodeKind.label,
        -> Text(
            if (node.text().isEmpty() && node.propString("style-class").orEmpty().split(' ').contains("navigation-title"))
                LocalLuiSectionTitle.current.orEmpty() else node.text(),
            modifier = modifier,
            color = luiThemeColor(node.propString("foreground"), foreground = true)
                ?: Color.Unspecified,
            textAlign = textAlignment(node.propString("text-alignment") ?: LocalButtonTextAlignment.current),
            maxLines = if (node.propString("white-space") == "nowrap" || LuiTypography.singleLine(node.propString("style-class"))) 1
                else node.propInt("line-clamp", Int.MAX_VALUE),
            softWrap = node.propString("white-space") !in setOf("nowrap", "pre") && !LuiTypography.singleLine(node.propString("style-class")),
            overflow = if (node.propString("text-overflow") == "ellipsis" || LuiTypography.singleLine(node.propString("style-class"))) TextOverflow.Ellipsis
                else TextOverflow.Clip,
            style = LuiTypography.textStyle(
                node.propString("size"),
                node.propString("style-class"),
            ),
        )

        LuiNodeKind.heading -> Text(
            node.text(),
            modifier = modifier,
            color = luiThemeColor(node.propString("foreground"), foreground = true)
                ?: Color.Unspecified,
            style = LuiTypography.headingStyle(node.propInt("heading-level", 1), node.propString("style-class")),
            maxLines = if (LuiTypography.singleLine(node.propString("style-class"))) 1 else node.propInt("line-clamp", Int.MAX_VALUE),
            overflow = if (LuiTypography.singleLine(node.propString("style-class"))) TextOverflow.Ellipsis else TextOverflow.Clip,
        )

        LuiNodeKind.button -> LuiButton(backend, node, id, modifier, children)

        LuiNodeKind.toggleButton -> LuiToggleButton(backend, node, id, modifier)

        LuiNodeKind.toggle -> FilterChip(
            selected = node.propBool("checked"),
            onClick = {
                backend.emit(LuiEvent.ToggleChanged(id, !node.propBool("checked")))
            },
            label = { Text(node.text()) },
            modifier = modifier,
            enabled = enabled,
        )

        LuiNodeKind.radioGroup -> Row(modifier.selectableGroup()) {
            children.forEachNode { LuiNodeView(backend, it) }
        }

        LuiNodeKind.radio -> Row(
            modifier.selectable(
                selected = node.propBool("checked"),
                enabled = enabled,
                role = Role.RadioButton,
                onClick = {
                    if (node.propBool("change-enabled")) {
                        backend.emit(LuiEvent.Change(id))
                    } else if (node.propBool("toggle-enabled")) {
                        backend.emit(LuiEvent.ToggleChanged(id, true))
                    } else {
                        backend.emit(LuiEvent.Press(id))
                    }
                },
            ).minimumInteractiveComponentSize(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RadioButton(
                selected = node.propBool("checked"),
                onClick = null,
                enabled = enabled,
            )
            Text(node.text(), Modifier.alpha(node.propDouble("label-opacity", 1.0).toFloat()))
        }

        LuiNodeKind.slider -> {
            val minimum = node.propDouble("min", 0.0)
            val maximum = node.propDouble("max", 1.0).coerceAtLeast(minimum)
            val snapStep = if (node.prop("step") == null) 0.0 else node.propDouble("step")
            val keyboardStep = node.propDouble("step", 0.05)
            val current = node.propDouble("value").coerceIn(minimum, maximum)
            val layoutDirection = LocalLayoutDirection.current

            fun sliderValue(rawValue: Double): Double {
                val stepped = if (snapStep > 0.0) {
                    minimum + kotlin.math.round((rawValue - minimum) / snapStep) * snapStep
                } else {
                    rawValue
                }
                return stepped.coerceIn(minimum, maximum)
            }

            fun emitSliderValue(rawValue: Double) {
                backend.emit(LuiEvent.ValueChanged(id, sliderValue(rawValue)))
            }

            fun adjacentSliderValue(direction: Double): Double {
                val stepped = if (snapStep > 0.0) {
                    val rawIndex = (current - minimum) / snapStep
                    val roundedIndex = kotlin.math.round(rawIndex)
                    val tolerance = 1e-9 * maxOf(1.0, kotlin.math.abs(rawIndex))
                    val index = if (kotlin.math.abs(rawIndex - roundedIndex) <= tolerance) {
                        roundedIndex
                    } else {
                        rawIndex
                    }
                    val nextIndex = if (direction > 0.0) {
                        kotlin.math.floor(index) + 1.0
                    } else {
                        kotlin.math.ceil(index) - 1.0
                    }
                    minimum + nextIndex * snapStep
                } else {
                    current + direction * keyboardStep
                }
                return stepped.coerceIn(minimum, maximum)
            }

            fun emitKeyboardSliderValue(direction: Double) {
                backend.emit(LuiEvent.ValueChanged(id, adjacentSliderValue(direction)))
            }

            val sliderModifier = Modifier.onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) {
                    false
                } else {
                    val rtl = layoutDirection == LayoutDirection.Rtl
                    val direction = when (event.key) {
                        Key.DirectionLeft -> if (rtl) 1.0 else -1.0
                        Key.DirectionRight -> if (rtl) -1.0 else 1.0
                        Key.DirectionDown -> -1.0
                        Key.DirectionUp -> 1.0
                        else -> 0.0
                    }
                    if (!enabled || direction == 0.0) {
                        false
                    } else {
                        emitKeyboardSliderValue(direction)
                        true
                    }
                }
            }
            val range = maximum - minimum
            val fraction = if (range > 0.0) {
                ((current - minimum) / range).coerceIn(0.0, 1.0).toFloat()
            } else {
                0.0f
            }
            Box(
                modifier.clearAndSetSemantics {
                    node.propString("accessibility-label")?.let { contentDescription = it }
                    if (!enabled) disabled()
                    if (minimum < 0.0) stateDescription = current.toString()
                    setProgress(
                        action = { targetValue ->
                            if (!enabled) {
                                false
                            } else {
                                val requested = targetValue.toDouble()
                                var target = sliderValue(requested)
                                if (target == current && requested != current && snapStep > 0.0) {
                                    target = adjacentSliderValue(
                                        if (requested > current) 1.0 else -1.0,
                                    )
                                }
                                if (target == current) {
                                    false
                                } else {
                                    backend.emit(LuiEvent.ValueChanged(id, target))
                                    true
                                }
                            }
                        }
                    )
                    progressBarRangeInfo = ProgressBarRangeInfo(
                        current.toFloat().coerceIn(minimum.toFloat(), maximum.toFloat()),
                        minimum.toFloat()..maximum.toFloat(),
                        0,
                    )
                },
                propagateMinConstraints = true,
            ) {
                Slider(
                    value = fraction,
                    onValueChange = { value ->
                        if (enabled) {
                            emitSliderValue(minimum + value.toDouble() * range)
                        }
                    },
                    modifier = sliderModifier,
                    enabled = enabled,
                    valueRange = 0.0f..1.0f,
                )
            }
        }

        LuiNodeKind.numberStepper -> Row(
            modifier,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(node.text())
            val step = node.propDouble("step", 1.0)
            val current = node.propDouble("value")
            IconButton(
                onClick = { emitValueChange(backend, node, id, current - step) },
                enabled = enabled,
            ) { Icon(Icons.Filled.Remove, contentDescription = "Decrease") }
            IconButton(
                onClick = { emitValueChange(backend, node, id, current + step) },
                enabled = enabled,
            ) { Icon(Icons.Filled.Add, contentDescription = "Increase") }
        }

        LuiNodeKind.textField,
        LuiNodeKind.secureField,
        LuiNodeKind.input,
        LuiNodeKind.searchField,
        LuiNodeKind.textarea,
        LuiNodeKind.combobox,
        -> LuiTextControl(backend, node, id, modifier)

        LuiNodeKind.checkbox -> Row(
            modifier.toggleable(
                value = node.propBool("checked"),
                enabled = enabled,
                role = Role.Checkbox,
                onValueChange = { backend.emit(LuiEvent.ToggleChanged(id, it)) },
            ).minimumInteractiveComponentSize(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Checkbox(
                checked = node.propBool("checked"),
                onCheckedChange = null,
                enabled = enabled,
                colors = luiThemeColor(node.propString("foreground"), foreground = true)?.let { foreground ->
                    CheckboxDefaults.colors(
                        checkedColor = foreground,
                        uncheckedColor = foreground,
                    )
                } ?: CheckboxDefaults.colors(),
            )
            Text(node.text(), Modifier.alpha(node.propDouble("label-opacity", 1.0).toFloat()))
        }

        LuiNodeKind.switchControl -> Row(
            modifier.then(if (node.text().isNotEmpty()) Modifier.fillMaxWidth() else Modifier).toggleable(
                value = node.propBool("checked"),
                enabled = enabled,
                role = Role.Switch,
                onValueChange = { backend.emit(LuiEvent.ToggleChanged(id, it)) },
            ).minimumInteractiveComponentSize(),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (node.text().isNotEmpty()) Text(node.text(), Modifier.weight(1f))
            Switch(
                checked = node.propBool("checked"),
                onCheckedChange = null,
                enabled = enabled,
            )
        }

        LuiNodeKind.progress -> LinearProgressIndicator(
            progress = { node.propDouble("value").toFloat().coerceIn(0f, 1f) },
            modifier = modifier,
        )

        LuiNodeKind.paint -> {
            val operations = (node.prop("paint-ops") as? LuiWireValue.PaintOps)?.operations.orEmpty()
            val colors = operations.map { operation ->
                luiThemeColor(operation.color) ?: Color.Transparent
            }
            Canvas(modifier.clipToBounds()) {
                operations.forEachIndexed { index, operation ->
                    val path = Path()
                    operation.commands.forEach { command ->
                        when (command) {
                            is LuiPaintCommand.MoveTo -> path.moveTo(command.x.dp.toPx(), command.y.dp.toPx())
                            is LuiPaintCommand.LineTo -> path.lineTo(command.x.dp.toPx(), command.y.dp.toPx())
                            is LuiPaintCommand.CubicTo -> path.cubicTo(
                                command.x1.dp.toPx(), command.y1.dp.toPx(),
                                command.x2.dp.toPx(), command.y2.dp.toPx(),
                                command.x.dp.toPx(), command.y.dp.toPx(),
                            )
                            LuiPaintCommand.Close -> path.close()
                        }
                    }
                    when (operation) {
                        is LuiPaintOperation.FillPath ->
                            drawPath(path, colors[index], style = Fill)
                        is LuiPaintOperation.StrokePath ->
                            drawPath(
                                path,
                                colors[index],
                                style = Stroke(
                                    width = operation.width.dp.toPx(),
                                    cap = when (operation.cap) {
                                        "round" -> StrokeCap.Round
                                        "square" -> StrokeCap.Square
                                        else -> StrokeCap.Butt
                                    },
                                    join = when (operation.join) {
                                        "round" -> StrokeJoin.Round
                                        "bevel" -> StrokeJoin.Bevel
                                        else -> StrokeJoin.Miter
                                    },
                                ),
                            )
                    }
                }
            }
        }

        LuiNodeKind.divider -> if (node.propString("orientation") == "vertical") {
            VerticalDivider(modifier.width(1.dp).fillMaxHeight())
        } else {
            HorizontalDivider(modifier)
        }

        LuiNodeKind.scroll -> {
            val horizontal = node.propString("orientation") == "horizontal"
            Box(
                modifier = modifier.then(
                    if (horizontal) {
                        val report = LocalHorizontalScrollGesture.current
                        Modifier.pointerInput(report) {
                            awaitEachGesture {
                                awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                                report(true)
                                try {
                                    do { val event = awaitPointerEvent(PointerEventPass.Initial) }
                                    while (event.changes.any { it.pressed })
                                } finally { report(false) }
                            }
                        }.horizontalScroll(rememberScrollState())
                    } else {
                        Modifier.verticalScroll(rememberScrollState())
                    },
                ),
            ) {
                children.forEachNode { LuiNodeView(backend, it) }
            }
        }

        LuiNodeKind.tabs -> {
            if (children.isNotEmpty()) {
                val selectedIndex = children.indexOfFirst { backend.node(it)?.propBool("selected") == true }
                    .coerceAtLeast(0)
                if (node.propString("style-class").orEmpty().split(' ').contains("scrollable")) {
                    PrimaryScrollableTabRow(selectedTabIndex = selectedIndex, modifier = modifier, edgePadding = 0.dp) {
                        children.forEachNode { LuiNodeView(backend, it) }
                    }
                } else {
                    PrimaryTabRow(selectedTabIndex = selectedIndex, modifier = modifier) {
                        children.forEachNode { LuiNodeView(backend, it) }
                    }
                }
            }
        }

        LuiNodeKind.buttonGroup,
        LuiNodeKind.toggleGroup,
        LuiNodeKind.breadcrumb,
        LuiNodeKind.pagination,
        -> Row(
            modifier = modifier,
            horizontalArrangement = Arrangement.spacedBy(
                gapOf(node).dp,
                alignment = mainHorizontalAlignment(node.propString("main")),
            ),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            children.forEachNode { childId -> GrowChildRow(backend, childId) }
        }

        LuiNodeKind.bottomTabs -> LuiBottomTabs(backend, node, modifier)

        LuiNodeKind.spacer -> Spacer(modifier.size(1.dp))

        LuiNodeKind.spinner -> CircularProgressIndicator(
            modifier = modifier
                .then(
                    node.propString("accessibility-label")?.let { label ->
                        Modifier.semantics { contentDescription = label }
                    } ?: Modifier,
                )
                .size(
                    when (node.propString("size")) {
                        "sm" -> 16.dp
                        "lg" -> 24.dp
                        else -> 20.dp
                    },
                ),
            strokeWidth = 2.dp,
            color = luiThemeColor(node.propString("foreground"), foreground = true)
                ?: MaterialTheme.colorScheme.primary,
        )

        LuiNodeKind.icon -> backend.icons.icon(node.propString("name") ?: "")?.let { vector ->
            Icon(
                vector,
                contentDescription = node.propString("accessibility-label"),
                modifier = modifier.size(
                    when (node.propString("size")) {
                        "sm" -> 16.dp
                        "lg", "icon" -> 24.dp
                        else -> 18.dp
                    },
                ),
                tint = luiThemeColor(node.propString("foreground"), foreground = true)
                    ?: MaterialTheme.colorScheme.onSurface,
            )
        }

        LuiNodeKind.select -> LuiSelect(backend, node, id, modifier)

        LuiNodeKind.dropdownMenu,
        LuiNodeKind.contextMenu,
        -> {
            // Menus render through their anchor (stack child, menuTrigger,
            // or context-menu popup); a detached menu renders inline as a
            // surfaced column so its items stay reachable.
            Surface(
                modifier,
                shape = RoundedCornerShape(8.dp),
                tonalElevation = 2.dp,
                shadowElevation = 8.dp,
            ) {
                Column {
                    children.forEachNode { childId -> LuiMenuEntry(backend, childId) }
                }
            }
        }

        LuiNodeKind.menuItem -> LuiMenuItem(backend, node, id, modifier)

        LuiNodeKind.menuTrigger -> LuiMenuTrigger(backend, node, id, modifier)

        LuiNodeKind.listItem -> LuiListItem(backend, node, id, modifier, children, onContextMenu)

        LuiNodeKind.avatar -> LuiAvatar(backend, node, modifier)

        LuiNodeKind.image -> LuiImage(backend, node, modifier)

        LuiNodeKind.fileImage -> LuiFileImage(backend, node, modifier)

        LuiNodeKind.mediaSurface -> LuiMediaSurface(backend, node, modifier)

        LuiNodeKind.stepper -> Row(modifier.wrapContentSize()) {
            children.forEachIndexedNode { index, childId ->
                CompositionLocalProvider(
                    LocalLuiChildSlot provides LuiChildSlot(index, children.size),
                ) {
                    LuiNodeView(backend, childId)
                }
            }
        }

        LuiNodeKind.step -> LuiStep(backend, node, id, modifier)

        LuiNodeKind.timelineItem -> LuiTimelineItem(backend, node, id, modifier)

        LuiNodeKind.inputGroup -> LuiInputGroup(backend, node, modifier, children)

        LuiNodeKind.inputGroupActions -> Row(
            modifier.padding(start = 8.dp, top = 4.dp, end = 8.dp, bottom = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(gapOf(node).dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            children.forEachNode { childId -> GrowChildRow(backend, childId) }
        }

        LuiNodeKind.accordion -> LuiAccordion(backend, node, id, modifier, children)

        LuiNodeKind.tableRow -> LuiTableRow(backend, node, id, modifier, children)

        LuiNodeKind.tableCell -> LuiTableCell(backend, node, id, modifier)

        LuiNodeKind.drawer -> LuiDrawer(backend, node, id, modifier, children)

        LuiNodeKind.split -> LuiSplit(backend, node, id, modifier, children)

        LuiNodeKind.tooltip -> Text(node.text(), modifier)

        LuiNodeKind.toast -> LuiToast(backend, node, id, modifier, children)

        LuiNodeKind.toolbar -> LuiToolbar(backend, node, modifier, children)

        LuiNodeKind.statusBar -> Text(
            node.text(),
            modifier = modifier,
            textAlign = textAlignment(node.propString("text-alignment")),
            style = MaterialTheme.typography.bodySmall.luiInherited(),
            color = luiThemeColor(node.propString("foreground"), foreground = true)
                ?: MaterialTheme.colorScheme.onSurfaceVariant,
        )

        LuiNodeKind.kbd -> Box(
            modifier
                .clip(RoundedCornerShape(4.dp))
                .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f))
                .border(
                    BorderStroke(0.5.dp, MaterialTheme.colorScheme.onSurface.copy(alpha = 0.2f)),
                    RoundedCornerShape(4.dp),
                )
                .padding(horizontal = 6.dp, vertical = 2.dp),
        ) {
            Text(
                node.text(),
                style = MaterialTheme.typography.labelSmall.copy(
                    fontFamily = FontFamily.Monospace,
                ).luiInherited(),
            )
        }

        LuiNodeKind.filePreview,
        -> Unit

        LuiNodeKind.dialog, LuiNodeKind.sheet -> Unit // modal surfaces handled above

        else -> Column(modifier) {
            children.forEachNode { LuiNodeView(backend, it) }
        }
    }
}

private fun mainHorizontalAlignment(name: String?): Alignment.Horizontal = when (name) {
    "center" -> Alignment.CenterHorizontally
    "end" -> Alignment.End
    else -> Alignment.Start
}

private fun mainVerticalAlignment(name: String?): Alignment.Vertical = when (name) {
    "center" -> Alignment.CenterVertically
    "end" -> Alignment.Bottom
    else -> Alignment.Top
}

private fun crossHorizontalAlignment(name: String?): Alignment.Horizontal = when (name) {
    "center" -> Alignment.CenterHorizontally
    "end" -> Alignment.End
    else -> Alignment.Start
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun LuiGrid(
    backend: LuiBackend,
    node: LuiNodeLike,
    modifier: Modifier,
    children: List<Long>,
) {
    val contents = layoutContents(backend, children)
    if (node.prop("grid-template-columns") != null || node.prop("grid-template-rows") != null ||
        node.prop("container-query") != null || children.any { id ->
            val child = backend.node(id)
            child?.prop("grid-row-span") != null || child?.prop("grid-column-span") != null
        }
    ) {
        LuiResponsiveGrid(backend, node, modifier, children, contents)
        return
    }
    val requested = node.propInt("columns")
    val columns = if (requested > 0) requested else maxOf(children.size, 1)
    val gap = gapOf(node)
    FlowRow(
        modifier = modifier,
        horizontalArrangement = Arrangement.spacedBy(gap.dp),
        verticalArrangement = Arrangement.spacedBy(gap.dp),
        maxItemsInEachRow = columns,
    ) {
        children.forEachNode { childId ->
            Box(Modifier.weight(1f)) { contents.getValue(childId)(false) }
        }
    }
}

/**
 * Stack-family renderer: children overlay each other; a dropdown-menu
 * child renders as an anchored popup and a tooltip child (with `anchor`)
 * wraps the stack in a tooltip.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun LuiStackLike(
    backend: LuiBackend,
    node: LuiNodeLike,
    modifier: Modifier,
    children: List<Long>,
) {
    val menuId = children.firstOrNull { backend.node(it)?.kind == LuiNodeKind.dropdownMenu }
    val tooltipId = children.firstOrNull {
        val child = backend.node(it)
        child?.kind == LuiNodeKind.tooltip && child.prop("anchor") != null
    }
    val visible = children.filter { it != menuId && it != tooltipId }

    val stackContent: @Composable () -> Unit = {
        if (node.kind == LuiNodeKind.card || node.kind == LuiNodeKind.panel) {
            LuiColumn(
                modifier = modifier,
                verticalArrangement = if (node.propString("main") == "space_between") Arrangement.SpaceBetween
                    else Arrangement.spacedBy(gapOf(node).dp, alignment = mainVerticalAlignment(node.propString("main"))),
                horizontalAlignment = crossHorizontalAlignment(node.propString("cross")),
            ) {
                visible.forEachNode { childId -> GrowChildColumn(backend, childId, node.propString("cross") in setOf(null, "stretch")) }
            }
        } else {
            Box(modifier) {
                visible.forEachNode { childId ->
                    val child = backend.node(childId)
                    val fill = (child?.prop("grow")?.numberValue ?: 0.0) > 0
                    Box(
                        if (fill) Modifier.fillMaxSize() else Modifier,
                        contentAlignment = child?.propString("alignment")?.let(::overlayAlignment)
                            ?: Alignment.TopStart,
                    ) {
                        LuiNodeView(backend, childId)
                    }
                }
            }
        }
    }

    val withTooltip: @Composable () -> Unit = if (tooltipId != null) {
        {
            val tooltip = backend.node(tooltipId)!!
            TooltipBox(
                positionProvider = TooltipDefaults.rememberPlainTooltipPositionProvider(
                    spacingBetweenTooltipAndAnchor = (
                        tooltip.prop("anchor-offset")?.numberValue ?: 4.0
                        ).dp,
                ),
                tooltip = { Text(tooltip.propString("text") ?: "") },
                state = rememberTooltipState(),
            ) {
                stackContent()
            }
        }
    } else {
        stackContent
    }

    Box {
        withTooltip()
        val menu = menuId?.let(backend::node)
        if (menuId != null && menu != null) {
            LuiMenuPopup(
                expanded = true,
                onDismissRequest = { backend.emit(LuiEvent.Dismiss(menuId)) },
                backend = backend,
                menu = menu,
                menuId = menuId,
                onSelect = { backend.emit(LuiEvent.Dismiss(menuId)) },
                preserveInputFocus = visible.any { backend.node(it)?.kind == LuiNodeKind.combobox },
            )
        }
    }
}

/** edge-inset: first child fills the remaining space; the rest pin to `edge`
 * as a grouped row/column that reserves its measured extent. */
@Composable
private fun LuiEdgePinnedGroup(
    backend: LuiBackend,
    pinned: List<Long>,
    vertical: Boolean,
) {
    if (vertical) {
        Column(Modifier.fillMaxWidth()) {
            pinned.forEachNode { LuiNodeView(backend, it) }
        }
    } else {
        Row(Modifier.fillMaxHeight()) {
            pinned.forEachNode { LuiNodeView(backend, it) }
        }
    }
}

@Composable
private fun LuiEdgeInset(
    backend: LuiBackend,
    node: LuiNodeLike,
    modifier: Modifier,
    children: List<Long>,
) {
    val visible = node.propBool("visible", true)
    val edge = node.propString("edge") ?: "top"
    val gap = gapOf(node)
    val pinned = if (visible) children.drop(1) else emptyList()
    val vertical = edge == "top" || edge == "bottom"

    if (vertical) {
        Column(modifier) {
            if (edge == "top" && pinned.isNotEmpty()) {
                LuiEdgePinnedGroup(backend, pinned, vertical = true)
                if (gap > 0) Spacer(Modifier.height(gap.dp))
            }
            Box(Modifier.weight(1f).fillMaxWidth()) {
                children.firstOrNull()?.let { LuiNodeView(backend, it) }
            }
            if (edge == "bottom" && pinned.isNotEmpty()) {
                if (gap > 0) Spacer(Modifier.height(gap.dp))
                LuiEdgePinnedGroup(backend, pinned, vertical = true)
            }
        }
    } else {
        Row(modifier) {
            if (edge == "leading" && pinned.isNotEmpty()) {
                LuiEdgePinnedGroup(backend, pinned, vertical = false)
                if (gap > 0) Spacer(Modifier.width(gap.dp))
            }
            Box(Modifier.weight(1f).fillMaxHeight()) {
                children.firstOrNull()?.let { LuiNodeView(backend, it) }
            }
            if (edge == "trailing" && pinned.isNotEmpty()) {
                if (gap > 0) Spacer(Modifier.width(gap.dp))
                LuiEdgePinnedGroup(backend, pinned, vertical = false)
            }
        }
    }
}

/** Keep the animation state on the keyed child, and read its changing
 * value only during placement, not when measuring sibling content. */
@Composable
private fun overlayOrigin(child: LuiNodeLike?) = with(LocalDensity.current) {
    if (child == null || child.kind == LuiNodeKind.popover || child.kind == LuiNodeKind.dropdownMenu ||
        (child.prop("x") == null && child.prop("y") == null)) return@with null
    val target = IntOffset(child.propDouble("x").dp.roundToPx(), child.propDouble("y").dp.roundToPx())
    val easing = child.propString("position-easing")
    val duration = child.propInt("position-duration")
    val spec = when (easing) {
        null -> snap<IntOffset>()
        "spring" -> {
            val omega = 2 * Math.PI / child.propDouble("spring-response", 0.28)
            spring<IntOffset>(dampingRatio = child.propDouble("spring-damping", 0.8).toFloat(),
                stiffness = (omega * omega).toFloat())
        }
        "linear" -> tween(duration, easing = LinearEasing)
        "emphasized" -> tween(duration, easing = CubicBezierEasing(0.2f, 0f, 0f, 1f))
        else -> tween(duration, easing = CubicBezierEasing(0.42f, 0f, 0.58f, 1f))
    }
    val animated = animateIntOffsetAsState(target, spec, label = "overlay position")
    if (easing == null) rememberUpdatedState(target) else animated
}

@Composable
private fun LuiOverlay(
    backend: LuiBackend,
    node: LuiNodeLike,
    modifier: Modifier,
    children: List<Long>,
) {
    val fallback = overlayAlignment(node.propString("alignment"))
    val origins = children.map { id -> key(id) { overlayOrigin(backend.node(id)) } }
    Layout(content = {
        children.forEachNode { childId -> Box { LuiNodeView(backend, childId) } }
    }, modifier = modifier) { measurables, constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val items = children.map { backend.node(it) }
        val views = measurables.mapIndexed { index, child ->
            child.measure(if (index == 0 && origins[index] == null) constraints else loose)
        }
        val base = views.firstOrNull()?.takeUnless { origins[0] != null }
        val w = (base?.width ?: constraints.minWidth).coerceIn(constraints.minWidth, constraints.maxWidth)
        val h = (base?.height ?: constraints.minHeight).coerceIn(constraints.minHeight, constraints.maxHeight)
        layout(w, h) {
            views.forEachIndexed { index, view ->
                val child = items[index]
                val origin = origins[index]?.value
                val offset = if (origin != null) {
                    if (child?.propBool("clamp-to-overlay") == true)
                        IntOffset(origin.x.coerceIn(0, maxOf(0, w - view.width)),
                            origin.y.coerceIn(0, maxOf(0, h - view.height))) else origin
                } else if (index == 0) IntOffset.Zero else (child?.propString("alignment")?.let(::overlayAlignment) ?: fallback)
                    .align(IntSize(view.width, view.height), IntSize(w, h), layoutDirection)
                view.place(offset.x, offset.y, zIndex = (child?.propInt("layer", child.propInt("z-index")) ?: 0).toFloat())
            }
        }
    }
}

@Composable
private fun LuiBubble(
    backend: LuiBackend,
    node: LuiNodeLike,
    modifier: Modifier,
    children: List<Long>,
) {
    Column(modifier.width(IntrinsicSize.Max)) {
        Box { children.forEachNode { LuiNodeView(backend, it) } }
        if (node.text().isNotEmpty()) {
            val alignment = when (node.propString("text-alignment")) {
                "start" -> Alignment.Start
                "center" -> Alignment.CenterHorizontally
                else -> Alignment.End
            }
            Surface(
                modifier = Modifier.align(alignment).padding(top = 4.dp),
                shape = RoundedCornerShape(8.dp),
                color = MaterialTheme.colorScheme.secondaryContainer,
            ) {
                Text(
                    node.text(),
                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
                    style = MaterialTheme.typography.labelSmall.luiInherited(),
                )
            }
        }
    }
}

/**
 * Buttons use Material variants; buttons inside tabs use native tab semantics.
 */
@Composable
private fun LuiButton(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    modifier: Modifier,
    children: List<Long>,
) {
    val enabled = node.isEnabled()
    val variant = node.propString("variant") ?: "default"
    val isTabTrigger = node.parent?.let { backend.node(it)?.kind } == LuiNodeKind.tabs
    val selected = node.propBool("selected")
    val foreground = luiThemeColor(node.propString("foreground"), foreground = true)
        ?: if (variant !in setOf("primary", "secondary", "outline", "destructive") && node.text().isNotEmpty()) {
            LocalLuiSemanticColors.current["link"]
        } else null

    val icon = node.propString("icon")?.let { backend.icons.icon(it) }
    val iconSize = when (node.propString("size")) {
        "sm" -> 16.dp
        "lg", "icon" -> 24.dp
        else -> 18.dp
    }
    val defaultContentPadding = androidx.compose.material3.ButtonDefaults.TextButtonContentPadding
    val layoutDirection = LocalLayoutDirection.current
    val horizontalPadding = node.prop("padding-horizontal")?.intValue ?: node.prop("padding")?.intValue
    val verticalPadding = node.prop("padding-vertical")?.intValue ?: node.prop("padding")?.intValue
    val contentPadding = androidx.compose.foundation.layout.PaddingValues(
        start = horizontalPadding?.dp ?: defaultContentPadding.calculateStartPadding(layoutDirection),
        end = horizontalPadding?.dp ?: defaultContentPadding.calculateEndPadding(layoutDirection),
        top = verticalPadding?.dp ?: defaultContentPadding.calculateTopPadding(),
        bottom = verticalPadding?.dp ?: defaultContentPadding.calculateBottomPadding(),
    )

    val label: @Composable () -> Unit = {
        if (children.isNotEmpty()) {
            CompositionLocalProvider(
                LocalButtonTextAlignment provides (node.propString("text-alignment") ?: "center"),
            ) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    children.forEachNode { GrowChildRow(backend, it) }
                }
            }
        } else {
            when {
                node.text().isEmpty() && icon != null -> Icon(
                    icon,
                    contentDescription = node.propString("accessibility-label"),
                    modifier = Modifier.size(iconSize),
                )
                icon == null -> Text(
                    node.text(),
                    textAlign = textAlignment(node.propString("text-alignment") ?: "center"),
                    style = if (node.propString("style-class") != null) {
                        LuiTypography.textStyle(node.propString("size"), node.propString("style-class"))
                    } else MaterialTheme.typography.labelLarge.luiInherited(),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                else -> Row(
                    modifier = Modifier.width(IntrinsicSize.Max),
                    horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (node.propString("icon-placement") == "trailing") {
                        Text(node.text(), modifier = Modifier.weight(1f, fill = false),
                            textAlign = textAlignment(node.propString("text-alignment") ?: "center"),
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Icon(icon, contentDescription = null, modifier = Modifier.size(iconSize))
                    } else {
                        Icon(icon, contentDescription = null, modifier = Modifier.size(iconSize))
                        Text(node.text(), modifier = Modifier.weight(1f, fill = false),
                            textAlign = textAlignment(node.propString("text-alignment") ?: "center"),
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }

    val onClick = { backend.emit(LuiEvent.Press(id)) }

    if (isTabTrigger) {
        Tab(
            onClick = onClick,
            modifier = modifier,
            enabled = enabled,
            selected = selected,
            text = label,
        )
        return
    }

    if (icon != null && node.text().isEmpty() && children.isEmpty()) {
        val content: @Composable () -> Unit = {
            Icon(icon, contentDescription = node.propString("accessibility-label"), modifier = Modifier.size(24.dp))
        }
        when (variant) {
            "primary", "destructive" -> FilledIconButton(
                onClick = onClick, modifier = modifier, enabled = enabled,
                shapes = IconButtonDefaults.shapes(),
                colors = if (variant == "destructive") IconButtonDefaults.filledIconButtonColors(
                    containerColor = MaterialTheme.colorScheme.error, contentColor = MaterialTheme.colorScheme.onError,
                ) else if (foreground != null) IconButtonDefaults.filledIconButtonColors(contentColor = foreground)
                    else IconButtonDefaults.filledIconButtonColors(),
                content = content,
            )
            "secondary" -> FilledTonalIconButton(
                onClick = onClick, modifier = modifier, enabled = enabled,
                shapes = IconButtonDefaults.shapes(),
                colors = if (foreground != null) IconButtonDefaults.filledTonalIconButtonColors(contentColor = foreground)
                    else IconButtonDefaults.filledTonalIconButtonColors(),
                content = content,
            )
            "outline" -> OutlinedIconButton(
                onClick = onClick, modifier = modifier, enabled = enabled,
                shapes = IconButtonDefaults.shapes(),
                colors = if (foreground != null) IconButtonDefaults.outlinedIconButtonColors(contentColor = foreground)
                    else IconButtonDefaults.outlinedIconButtonColors(),
                content = content,
            )
            else -> IconButton(
                onClick = onClick, modifier = modifier, enabled = enabled,
                shapes = IconButtonDefaults.shapes(),
                colors = if (foreground != null) IconButtonDefaults.iconButtonColors(contentColor = foreground)
                    else IconButtonDefaults.iconButtonColors(),
                content = content,
            )
        }
        return
    }

    when (variant) {
        "primary" -> androidx.compose.material3.Button(
            onClick = onClick,
            shapes = ButtonDefaults.shapes(),
            modifier = modifier,
            enabled = enabled,
        ) { label() }
        "secondary" -> androidx.compose.material3.FilledTonalButton(
            onClick = onClick,
            shapes = ButtonDefaults.shapes(),
            modifier = modifier,
            enabled = enabled,
        ) { label() }
        "outline" -> androidx.compose.material3.OutlinedButton(
            onClick = onClick,
            shapes = ButtonDefaults.shapes(),
            modifier = modifier,
            enabled = enabled,
        ) { label() }
        "destructive" -> androidx.compose.material3.Button(
            onClick = onClick,
            shapes = ButtonDefaults.shapes(),
            modifier = modifier,
            enabled = enabled,
            colors = androidx.compose.material3.ButtonDefaults.buttonColors(
                containerColor = MaterialTheme.colorScheme.error,
                contentColor = MaterialTheme.colorScheme.onError,
            ),
        ) { label() }
        else -> {
                TextButton(
                    onClick = onClick,
                    shapes = ButtonDefaults.shapes(),
                    modifier = if (node.propDouble("grow") > 0) modifier.fillMaxWidth() else modifier,
                    enabled = enabled,
                    contentPadding = contentPadding,
                    colors = if (foreground == null) androidx.compose.material3.ButtonDefaults.textButtonColors()
                        else androidx.compose.material3.ButtonDefaults.textButtonColors(contentColor = foreground),
                ) { label() }
        }
    }
}

/** Toggle buttons keep a local selection so taps feel instant; the model
 * `selected` prop re-syncs on the next patch. */
@Composable
private fun LuiToggleButton(backend: LuiBackend, node: LuiNodeLike, id: Long, modifier: Modifier) {
    val enabled = node.isEnabled()
    var selected by remember(id) { mutableStateOf(node.propBool("selected")) }
    val modelSelected = node.propBool("selected")
    LaunchedEffect(modelSelected) { selected = modelSelected }
    FilterChip(
        selected = selected,
        onClick = {
            if (enabled) {
                selected = !selected
                backend.emit(LuiEvent.ToggleChanged(id, selected))
            }
        },
        label = { Text(node.text()) },
        modifier = modifier,
        enabled = enabled,
    )
}

/** Text-entry kinds: text-field, secure-field, input, search-field, textarea, combobox. */
@Composable
private fun LuiTextControl(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    modifier: Modifier,
) {
    val multiline = node.kind == LuiNodeKind.textarea
    val secure = node.kind == LuiNodeKind.secureField
    val search = node.kind == LuiNodeKind.searchField
    val combobox = node.kind == LuiNodeKind.combobox
    val enabled = node.isEnabled()
    val readOnly = node.prop("read-only")?.boolValue == true
    val grouped = node.parent?.let { backend.node(it)?.kind } == LuiNodeKind.inputGroup
    val formField = node.parent?.let { backend.node(it)?.propString("style-class") }
        ?.split(' ')?.contains("form") == true
    val borderless = (node.propString("style-class") ?: "").split(' ')
        .contains("composer-input")
    val focusRequester = remember(id) { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    val autofocus = node.prop("autofocus")?.boolValue == true
    var observedAutofocus by remember(id) { mutableStateOf<Boolean?>(null) }
    LaunchedEffect(autofocus) {
        // The protocol toggles this flag to request focus again on an existing field.
        if (enabled && (autofocus || observedAutofocus != null)) {
            focusRequester.requestFocus()
            keyboard?.show()
        }
        observedAutofocus = autofocus
    }

    // Local text keeps typing responsive. The model echoes our own edits
    // back through the `text` prop, possibly one patch per keystroke, so a
    // stale intermediate echo must not overwrite newer local input. Track
    // the values we emitted and only re-sync on a value we never sent
    // (external clears/sets).
    var localText by remember(id) { mutableStateOf(node.text()) }
    val emitted = remember(id) { mutableSetOf(node.text()) }
    val modelText = node.text()
    LaunchedEffect(modelText) {
        if (modelText in emitted) {
            emitted.remove(modelText)
        } else if (modelText != localText) {
            localText = modelText
            emitted.clear()
        }
    }

    val fieldModifier = modifier.then(
        if (grouped || borderless || formField || search) Modifier.fillMaxWidth() else Modifier.width(240.dp),
    ).focusRequester(focusRequester)
    val fieldTextStyle = (if (borderless) MaterialTheme.typography.bodyLarge
        else MaterialTheme.typography.bodyMedium).copy(
        color = luiThemeColor(node.propString("foreground"), foreground = true)
            ?: MaterialTheme.colorScheme.onSurface,
    ).luiInherited()
    val onValueChange: (String) -> Unit = { value ->
        if (!readOnly) {
            localText = value
            emitted.add(value)
            backend.emit(LuiEvent.TextChanged(id, value))
        }
    }
    val placeholderContent: (@Composable () -> Unit)? =
        node.propString("placeholder")?.let { p -> {
            Text(
                p,
                maxLines = if (multiline) Int.MAX_VALUE else 1,
                overflow = if (multiline) TextOverflow.Clip else TextOverflow.Ellipsis,
            )
        } }
    val transformation = if (secure) {
        androidx.compose.ui.text.input.PasswordVisualTransformation()
    } else {
        androidx.compose.ui.text.input.VisualTransformation.None
    }
    val trailing: (@Composable () -> Unit)? = if (combobox || search) {
        {
            Icon(
                if (combobox) Icons.Filled.KeyboardArrowDown else backend.icons.icon("search") ?: Icons.Filled.Search,
                contentDescription = null,
                modifier = if (combobox && enabled) {
                    Modifier.pointerInput(id) {
                        detectTapGestures { backend.emit(LuiEvent.Press(id)) }
                    }
                } else {
                    Modifier
                },
            )
        }
    } else {
        null
    }

    if (borderless) {
        androidx.compose.material3.TextField(
            value = localText,
            onValueChange = onValueChange,
            modifier = fieldModifier,
            enabled = enabled,
            readOnly = readOnly,
            singleLine = !multiline,
            maxLines = if (multiline) 5 else 1,
            placeholder = placeholderContent,
            visualTransformation = transformation,
            textStyle = fieldTextStyle,
        )
    } else {
        OutlinedTextField(
            value = localText,
            onValueChange = onValueChange,
            modifier = fieldModifier,
            enabled = enabled,
            readOnly = readOnly,
            placeholder = placeholderContent,
            singleLine = !multiline,
            minLines = if (multiline) 3 else 1,
            visualTransformation = transformation,
            trailingIcon = trailing,
            textStyle = fieldTextStyle,
        )
    }
}

@Composable
private fun LuiSelect(backend: LuiBackend, node: LuiNodeLike, id: Long, modifier: Modifier) {
    val enabled = node.isEnabled()
    val title = node.propString("accessibility-label") ?: node.propString("placeholder") ?: ""
    val value = node.text().ifEmpty { node.propString("placeholder") ?: "" }
    ListItem(
        headlineContent = { Text(if (title.isNotEmpty()) title else value) },
        supportingContent = if (title.isNotEmpty() && value != title && value.isNotEmpty()) {
            { Text(value) }
        } else {
            null
        },
        trailingContent = {
            Icon(
                Icons.Filled.KeyboardArrowDown,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        },
        modifier = modifier.clickable(enabled = enabled) {
            backend.emit(LuiEvent.Press(id))
        },
    )
}

/** Share the official Expressive popup and group across retained menu entry points. */
@Composable
private fun LuiMenuPopup(
    backend: LuiBackend,
    menu: LuiNodeLike,
    menuId: Long,
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    onSelect: () -> Unit,
    anchorPosition: MenuAnchorPosition = menuAnchorPosition(menu),
    offset: DpOffset = DpOffset(0.dp, 0.dp),
    preserveInputFocus: Boolean = false,
) {
    DropdownMenuPopup(
        expanded = expanded,
        onDismissRequest = onDismissRequest,
        popupPositionProvider = MenuDefaults.rememberDropdownMenuPopupPositionProvider(anchorPosition, offset),
        // Keep native Back/outside handling without making a non-editable menu an IME target.
        properties = PopupProperties(
            flags = WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
                WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM or
                (if (preserveInputFocus) WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE else 0),
        ),
    ) {
        DropdownMenuGroup(
            shapes = MenuDefaults.groupShapes(),
            modifier = Modifier
                .luiFrameReport(backend, menu, menuId)
                .verticalScroll(rememberScrollState()),
        ) {
            LuiVirtualPortalLifetime()
            menu.children.forEachIndexedNode { index, childId ->
                CompositionLocalProvider(LocalLuiChildSlot provides LuiChildSlot(index, menu.children.size)) {
                    LuiMenuEntry(backend, childId, onSelect)
                }
            }
        }
    }
}

private fun menuAnchorPosition(node: LuiNodeLike): MenuAnchorPosition = when (node.propString("anchor")) {
    "above" -> MenuAnchorPosition.Above
    "left" -> MenuAnchorPosition.Left
    "right" -> MenuAnchorPosition.Right
    else -> MenuAnchorPosition.Below
}

/** A menu entry (used both inside dropdown menus and context menus). */
@Composable
internal fun LuiMenuEntry(backend: LuiBackend, childId: Long, onSelect: () -> Unit = {}) {
    val child = backend.node(childId) ?: return
    when (child.kind) {
        LuiNodeKind.divider -> HorizontalDivider()
        LuiNodeKind.menuItem -> LuiThemeScope(child) {
            LuiMenuItem(backend, child, childId, Modifier.luiChrome(child), onSelect)
        }
        LuiNodeKind.menuTrigger -> LuiMenuTrigger(backend, child, childId, Modifier)
        else -> LuiNodeView(backend, childId)
    }
}

@Composable
private fun nativeContentPadding(node: LuiNodeLike, defaults: PaddingValues): PaddingValues {
    val direction = LocalLayoutDirection.current
    val horizontal = node.prop("padding-horizontal")?.intValue ?: node.prop("padding")?.intValue
    val vertical = node.prop("padding-vertical")?.intValue ?: node.prop("padding")?.intValue
    val compact = node.prop("height") != null
    return PaddingValues.Absolute(
        left = (node.prop("padding-left")?.intValue ?: horizontal)?.dp
            ?: defaults.calculateLeftPadding(direction),
        right = (node.prop("padding-right")?.intValue ?: horizontal)?.dp
            ?: defaults.calculateRightPadding(direction),
        top = (node.prop("padding-top")?.intValue ?: vertical)?.dp
            ?: if (compact) 0.dp else defaults.calculateTopPadding(),
        bottom = (node.prop("padding-bottom")?.intValue ?: vertical)?.dp
            ?: if (compact) 0.dp else defaults.calculateBottomPadding(),
    )
}

@Composable
private fun LuiMenuItem(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    modifier: Modifier,
    onSelect: () -> Unit = {},
) {
    val submenuId =
        node.children.firstOrNull { backend.node(it)?.kind == LuiNodeKind.dropdownMenu }
    val enabled = node.isEnabled()
    val icon = node.propString("icon")?.let { backend.icons.icon(it) }
    val selected = node.propBool("selected")
    val destructive = node.propString("variant") == "destructive"
    val contentPadding = nativeContentPadding(node, MenuDefaults.DropdownMenuSelectableItemContentPadding)
    val iconTint = luiThemeColor(node.propString("foreground"), foreground = true) ?: Color.Unspecified
    val slot = LocalLuiChildSlot.current
    val shapes = if (slot != null) MenuDefaults.itemShape(slot.index, slot.count) else MenuDefaults.itemShapes()
    val leadingIcon: (@Composable () -> Unit)? = icon?.let {
        { Icon(it, null, Modifier.size(MenuDefaults.LeadingIconSize), tint = iconTint) }
    }
    val text: @Composable () -> Unit = {
        Text(
            node.text(),
            style = LuiTypography.textStyle(null, node.propString("style-class")),
            color = if (destructive) MaterialTheme.colorScheme.error else Color.Unspecified,
        )
    }

    if (submenuId != null) {
        var submenuOpen by remember(id) { mutableStateOf(false) }
        Box {
            DropdownMenuItem(
                text = text,
                onClick = { submenuOpen = true },
                enabled = enabled,
                modifier = modifier,
                contentPadding = contentPadding,
                shape = shapes.shape,
                leadingIcon = leadingIcon,
                trailingContent = {
                    Icon(Icons.Filled.KeyboardArrowRight, null, Modifier.size(MenuDefaults.TrailingIconSize))
                },
            )
            val submenu = backend.node(submenuId)
            if (submenu != null) {
                LuiMenuPopup(
                    expanded = submenuOpen,
                    onDismissRequest = { submenuOpen = false },
                    backend = backend,
                    menu = submenu,
                    menuId = submenuId,
                    anchorPosition = MenuAnchorPosition.End,
                    onSelect = {
                        submenuOpen = false
                        onSelect()
                    },
                )
            }
        }
        return
    }

    val onClick = {
        // A shared dismissal can unmount this option and its event handler.
        backend.emit(LuiEvent.Press(id))
        onSelect()
    }
    if (node.prop("selected") != null) {
        SelectableDropdownMenuItem(
            selected = selected,
            onClick = onClick,
            text = text,
            shapes = shapes,
            modifier = modifier,
            contentPadding = contentPadding,
            enabled = enabled,
            leadingIcon = leadingIcon,
            selectedLeadingIcon = { Icon(Icons.Filled.Check, null, Modifier.size(MenuDefaults.LeadingIconSize)) },
        )
    } else {
        DropdownMenuItem(
            onClick = onClick,
            text = text,
            shape = shapes.shape,
            modifier = modifier,
            contentPadding = contentPadding,
            enabled = enabled,
            leadingIcon = leadingIcon,
        )
    }
}

@Composable
private fun LuiMenuTrigger(backend: LuiBackend, node: LuiNodeLike, id: Long, modifier: Modifier) {
    val menuId = node.children.firstOrNull { backend.node(it)?.kind == LuiNodeKind.dropdownMenu }
    val enabled = node.isEnabled()
    val icon = node.propString("icon")?.let { backend.icons.icon(it) }
    val iconSize = if (node.text().isEmpty()) 24.dp else 16.dp
    var open by remember(id) { mutableStateOf(false) }
    val triggerForeground = luiThemeColor(node.propString("foreground"), foreground = true)
    val labelAlignment = node.propString("text-alignment")

    Box {
        if (icon != null && node.text().isEmpty()) {
            IconButton(
                onClick = { open = !open },
                shapes = IconButtonDefaults.shapes(),
                modifier = modifier,
                enabled = enabled,
                colors = if (triggerForeground == null) IconButtonDefaults.iconButtonColors()
                    else IconButtonDefaults.iconButtonColors(contentColor = triggerForeground),
            ) {
                Icon(
                    icon,
                    contentDescription = node.propString("accessibility-label"),
                    modifier = Modifier.size(iconSize),
                )
            }
        } else {
            TextButton(
                onClick = { open = !open },
                shapes = ButtonDefaults.shapes(),
                enabled = enabled,
                modifier = if (labelAlignment != null) modifier.width(IntrinsicSize.Max) else modifier,
                contentPadding = if (labelAlignment != null) androidx.compose.foundation.layout.PaddingValues(0.dp)
                    else ButtonDefaults.TextButtonContentPadding,
                colors = if (triggerForeground == null) androidx.compose.material3.ButtonDefaults.textButtonColors()
                    else androidx.compose.material3.ButtonDefaults.textButtonColors(contentColor = triggerForeground),
            ) {
                Box(
                    modifier = if (labelAlignment != null) Modifier.fillMaxWidth() else Modifier,
                    contentAlignment = when (labelAlignment) {
                        "start" -> Alignment.CenterStart
                        "end" -> Alignment.CenterEnd
                        else -> Alignment.Center
                    },
                ) {
                    if (icon != null) {
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(icon, null, Modifier.size(iconSize))
                            if (node.text().isNotEmpty()) Text(node.text())
                        }
                    } else {
                        Text(node.text())
                    }
                }
            }
        }
        val menu = menuId?.let { backend.node(it) }
        if (menu != null) {
            LuiMenuPopup(
                expanded = open,
                onDismissRequest = {
                    open = false
                    backend.emit(LuiEvent.Dismiss(menuId))
                },
                backend = backend,
                menu = menu,
                // non-null: the menu only exists when menuId does
                menuId = menuId!!,
                onSelect = { open = false },
            )
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun LuiListItem(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    modifier: Modifier,
    children: List<Long>,
    onContextMenu: (() -> Unit)?,
) {
    val enabled = node.isEnabled()
    val colors = if (LocalNavigationDrawerContent.current) {
        ListItemDefaults.colors(
            containerColor = Color.Transparent,
            disabledContainerColor = Color.Transparent,
        )
    } else ListItemDefaults.colors()
    val contentPadding = nativeContentPadding(node, ListItemDefaults.ContentPadding)
    val icon = node.propString("icon")?.let { backend.icons.icon(it) }
    val content: @Composable () -> Unit = {
        if (children.isEmpty()) {
            Text(node.text())
        } else {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (node.text().isNotEmpty()) Text(node.text())
                children.forEachNode { LuiNodeView(backend, it) }
            }
        }
    }
    val leading: (@Composable () -> Unit)? = icon?.let { { Icon(it, null) } }
    val onClick = {
        if (node.propString("role") == "treeitem") {
            if (node.propBool("press-enabled")) {
                backend.emit(LuiEvent.Press(id))
            } else if (node.propBool("change-enabled")) {
                backend.emit(LuiEvent.Change(id))
            }
            if (node.propBool("toggle-enabled")) {
                backend.emit(LuiEvent.ToggleChanged(id, !node.propBool("expanded")))
            }
        } else if (node.propBool("press-enabled")) {
            backend.emit(LuiEvent.Press(id))
        }
    }
    val onLongClick: (() -> Unit)? = onContextMenu ?: if (node.propBool("long-press-enabled")) {
        { backend.emit(LuiEvent.LongPress(id)) }
    } else {
        null
    }
    when {
        node.propBool("double-press-enabled") -> ListItem(
            colors = colors,
            contentPadding = contentPadding,
            modifier = modifier.combinedClickable(
                enabled = enabled,
                onClick = onClick,
                onLongClick = onLongClick,
                onDoubleClick = { backend.emit(LuiEvent.DoublePress(id)) },
            ),
            enabled = enabled,
            leadingContent = leading,
            content = content,
        )
        node.prop("selected") != null -> ListItem(
            colors = colors,
            contentPadding = contentPadding,
            selected = node.propBool("selected"),
            onClick = onClick,
            onLongClick = onLongClick,
            modifier = modifier,
            enabled = enabled,
            leadingContent = leading,
            content = content,
        )
        else -> ListItem(
            colors = colors,
            contentPadding = contentPadding,
            onClick = onClick,
            onLongClick = onLongClick,
            modifier = modifier,
            enabled = enabled,
            leadingContent = leading,
            content = content,
        )
    }
}

@Composable
private fun LuiAvatar(backend: LuiBackend, node: LuiNodeLike, modifier: Modifier) {
    val image = backend.images[node.propInt("image")]
    Box(
        modifier.size(40.dp).clip(CircleShape)
            .background(MaterialTheme.colorScheme.secondaryContainer),
        contentAlignment = Alignment.Center,
    ) {
        if (image != null) {
            Image(
                bitmap = image,
                contentDescription = node.propString("accessibility-label") ?: node.text(),
                modifier = Modifier.fillMaxSize(),
                contentScale = ContentScale.Crop,
            )
        } else if (node.text().isNotEmpty()) {
            Text(node.text(), style = MaterialTheme.typography.labelLarge.luiInherited())
        } else {
            Icon(
                backend.icons.icon("person") ?: Icons.Filled.Person,
                contentDescription = node.propString("accessibility-label"),
                tint = MaterialTheme.colorScheme.onSecondaryContainer,
            )
        }
    }
}

@Composable
private fun LuiImage(backend: LuiBackend, node: LuiNodeLike, modifier: Modifier) {
    val bitmap = backend.images[node.propInt("image")]
    val alt = node.propString("alt") ?: node.propString("accessibility-label")
    if (bitmap != null) {
        Image(
            bitmap = bitmap,
            contentDescription = alt,
            modifier = modifier,
            contentScale = ContentScale.Crop,
        )
    } else {
        // URL loading is intentionally not built in: register pixels via
        // LuiBackend.registerImage, or resolve paths through
        // filePathResolver + file-image. Keeps the module network-free.
        Box(modifier.fillMaxSize())
    }
}

@Composable
private fun LuiFileImage(backend: LuiBackend, node: LuiNodeLike, modifier: Modifier) {
    val path = backend.filePathResolver?.invoke(node.propString("path") ?: "")
        ?: node.propString("path") ?: ""
    val maxPixel = node.propInt("max-pixel-size", 1024)
    var bitmap by remember(path) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(path) {
        if (path.isNotEmpty()) {
            bitmap = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                runCatching { decodeSampled(path, maxPixel) }.getOrNull()
            }
        }
    }
    val radius = node.propInt("corner-radius")
    val clip = if (radius > 0) Modifier.clip(RoundedCornerShape(radius.dp)) else Modifier
    val image = bitmap
    if (image != null) {
        Image(
            bitmap = image,
            contentDescription = node.propString("accessibility-label"),
            modifier = modifier.then(clip),
            contentScale = if (node.propString("image-fit") == "fill") {
                ContentScale.Crop
            } else {
                ContentScale.Fit
            },
        )
    } else {
        Box(modifier.then(clip), contentAlignment = Alignment.Center) {
            Icon(
                backend.icons.icon("image") ?: Icons.Filled.Star,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

private fun decodeSampled(path: String, maxPixel: Int): ImageBitmap? {
    val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
    android.graphics.BitmapFactory.decodeFile(path, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    var sample = 1
    val longest = maxOf(bounds.outWidth, bounds.outHeight)
    while (longest / (sample * 2) > maxPixel) sample *= 2
    val options = android.graphics.BitmapFactory.Options().apply { inSampleSize = sample }
    return android.graphics.BitmapFactory.decodeFile(path, options)?.asImageBitmap()
}

@Composable
private fun LuiMediaSurface(backend: LuiBackend, node: LuiNodeLike, modifier: Modifier) {
    val frame = backend.mediaSurfaces[node.propInt("surface")]
    if (frame != null) {
        Image(
            bitmap = frame,
            contentDescription = node.propString("accessibility-label"),
            modifier = modifier,
            contentScale = ContentScale.Crop,
        )
    } else {
        Box(modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainerHigh))
    }
}

@Composable
private fun LuiStep(backend: LuiBackend, node: LuiNodeLike, id: Long, modifier: Modifier) {
    val slot = LocalLuiChildSlot.current
    val parent = node.parent?.let { backend.node(it) }
    val index = slot?.index ?: parent?.children?.indexOf(id) ?: 0
    val count = slot?.count ?: parent?.children?.size ?: 1
    val active = parent?.propInt("active") ?: 0
    val state = when {
        index < active -> "completed"
        index == active -> "active"
        else -> "pending"
    }
    val activeColor = MaterialTheme.colorScheme.primary
    Row(modifier.wrapContentSize(), verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier.size(24.dp).clip(CircleShape)
                .background(if (state == "pending") Color.Transparent else activeColor)
                .border(
                    BorderStroke(
                        1.dp,
                        if (state == "pending") {
                            MaterialTheme.colorScheme.outline
                        } else {
                            activeColor
                        },
                    ),
                    CircleShape,
                ),
            contentAlignment = Alignment.Center,
        ) {
            if (state == "completed") {
                Icon(
                    Icons.Filled.Check,
                    contentDescription = null,
                    modifier = Modifier.size(14.dp),
                    tint = MaterialTheme.colorScheme.onPrimary,
                )
            } else {
                Text(
                    "${index + 1}",
                    style = MaterialTheme.typography.labelSmall.copy(
                        fontWeight = FontWeight.SemiBold,
                        color = if (state == "active") {
                            MaterialTheme.colorScheme.onPrimary
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                    ).luiInherited(),
                )
            }
        }
        Spacer(Modifier.width(6.dp))
        Text(
            node.text(),
            style = MaterialTheme.typography.bodyMedium.copy(
                fontWeight = if (state == "active") FontWeight.SemiBold else FontWeight.Normal,
                color = if (state == "pending") {
                    MaterialTheme.colorScheme.onSurfaceVariant
                } else {
                    Color.Unspecified
                },
            ).luiInherited(),
        )
        if (index + 1 < count) {
            Spacer(Modifier.width(8.dp))
            Box(Modifier.width(24.dp).height(1.dp).background(MaterialTheme.colorScheme.outlineVariant))
            Spacer(Modifier.width(8.dp))
        }
    }
}

@Composable
private fun LuiTimelineItem(backend: LuiBackend, node: LuiNodeLike, id: Long, modifier: Modifier) {
    val variantColor = when (node.propString("variant")) {
        "primary" -> MaterialTheme.colorScheme.primary
        "destructive" -> MaterialTheme.colorScheme.error
        else -> MaterialTheme.colorScheme.outline
    }
    val connector = node.propBool("connector", true)
    val pressable = node.propBool("press-enabled")
    val enabled = node.isEnabled()

    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(8.dp),
        color = if (node.propBool("selected")) {
            MaterialTheme.colorScheme.secondaryContainer
        } else {
            Color.Transparent
        },
    ) {
        Row(
            Modifier.padding(8.dp).then(
                if (pressable && enabled) {
                    Modifier.pointerInput(id) {
                        detectTapGestures { backend.emit(LuiEvent.Press(id)) }
                    }
                } else {
                    Modifier
                },
            ),
            verticalAlignment = Alignment.Top,
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.size(24.dp), contentAlignment = Alignment.Center) {
                    val iconName = node.propString("icon") ?: ""
                    val indicator = node.propString("indicator") ?: ""
                    when {
                        iconName.isNotEmpty() -> Icon(
                            backend.icons.icon(iconName) ?: Icons.Filled.Star,
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                            tint = variantColor,
                        )
                        indicator.isNotEmpty() -> Text(
                            indicator,
                            style = MaterialTheme.typography.labelSmall.copy(
                                color = variantColor,
                                fontWeight = FontWeight.SemiBold,
                            ).luiInherited(),
                        )
                        else -> Box(Modifier.size(10.dp).clip(CircleShape).background(variantColor))
                    }
                }
                if (connector) {
                    Box(
                        Modifier.width(1.dp).height(28.dp)
                            .background(MaterialTheme.colorScheme.outlineVariant),
                    )
                }
            }
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                val title = node.propString("title") ?: ""
                if (title.isNotEmpty()) {
                    Text(
                        title,
                        style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold).luiInherited(),
                    )
                }
                val description = node.propString("description") ?: ""
                if (description.isNotEmpty()) {
                    Text(
                        description,
                        style = MaterialTheme.typography.bodyMedium.copy(
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        ).luiInherited(),
                    )
                }
                val meta = node.propString("meta") ?: ""
                if (meta.isNotEmpty()) {
                    Text(
                        meta,
                        style = MaterialTheme.typography.bodySmall.copy(
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        ).luiInherited(),
                    )
                }
            }
            if (pressable) {
                Icon(
                    Icons.Filled.KeyboardArrowRight,
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun LuiInputGroup(
    backend: LuiBackend,
    node: LuiNodeLike,
    modifier: Modifier,
    children: List<Long>,
) {
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(8.dp),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        color = MaterialTheme.colorScheme.surface,
    ) {
        Column(Modifier.fillMaxWidth()) {
            children.forEachNode { LuiNodeView(backend, it) }
        }
    }
}

@Composable
private fun LuiBottomTabs(backend: LuiBackend, node: LuiNodeLike, modifier: Modifier) {
    val destinationIds = node.children
    val selectedIndex = destinationIds.indexOfFirst {
        backend.node(it)?.propBool("selected") == true
    }.let { if (it < 0) 0 else it }
    Column(modifier.fillMaxSize()) {
        Box(Modifier.weight(1f)) {
            destinationIds.getOrNull(selectedIndex)?.let { LuiNodeView(backend, it) }
        }
        NavigationBar {
            destinationIds.forEachIndexedNode { index, destId ->
                val dest = backend.node(destId) ?: return@forEachIndexedNode
                NavigationBarItem(
                    selected = index == selectedIndex,
                    onClick = {
                        if (dest.isEnabled() && dest.propBool("press-enabled")) {
                            backend.emit(LuiEvent.Press(destId))
                        }
                    },
                    icon = {
                        backend.icons.icon(dest.propString("icon") ?: "")?.let { Icon(it, contentDescription = null) }
                    },
                    label = { Text(dest.propString("title") ?: "") },
                    enabled = dest.isEnabled(),
                )
            }
        }
    }
}

@Composable
private fun LuiAccordion(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    modifier: Modifier,
    children: List<Long>,
) {
    val expanded = node.propBool("selected") || node.propBool("expanded")
    Column(modifier) {
        Row(
            Modifier.fillMaxWidth()
                .clickable(enabled = node.propBool("toggle-enabled")) {
                    backend.emit(LuiEvent.ToggleChanged(id, !expanded))
                }
                .padding(vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(node.text(), Modifier.weight(1f), style = MaterialTheme.typography.titleSmall.luiInherited())
            Icon(
                if (expanded) Icons.Filled.KeyboardArrowDown else Icons.Filled.KeyboardArrowRight,
                contentDescription = null,
            )
        }
        if (expanded) {
            Column {
                children.forEachNode { LuiNodeView(backend, it) }
            }
        }
    }
}

@Composable
private fun LuiTableRow(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    modifier: Modifier,
    children: List<Long>,
) {
    val isLast = LocalLuiChildSlot.current?.let { it.index == it.count - 1 }
        ?: run {
            val parent = node.parent?.let { backend.node(it) }
            parent == null || parent.children.lastOrNull() == id
        }
    val gap = gapOf(node)
    Column(modifier) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            children.forEachNode { childId ->
                val grow = backend.node(childId)?.prop("grow")?.numberValue ?: 0.0
                val cellModifier = Modifier.padding(horizontal = (gap / 2).dp).let {
                    if (grow > 0) it.weight(grow.toFloat().coerceAtLeast(0.001f)) else it
                }
                Box(cellModifier) { LuiNodeView(backend, childId) }
            }
        }
        if (!isLast) {
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        }
    }
}

@Composable
private fun LuiTableCell(backend: LuiBackend, node: LuiNodeLike, id: Long, modifier: Modifier) {
    val enabled = node.isEnabled()
    Text(
        node.text(),
        modifier = modifier.fillMaxWidth().then(
            if (node.propBool("press-enabled") && enabled) {
                Modifier
                    .pointerInput(id) {
                        detectTapGestures { backend.emit(LuiEvent.Press(id)) }
                    }
                    .padding(vertical = 12.dp)
            } else {
                Modifier
            },
        ),
        textAlign = textAlignment(node.propString("text-alignment")),
        style = LuiTypography.textStyleForSize(node.propString("size")).copy(
            color = luiThemeColor(node.propString("foreground"), foreground = true)
                ?: Color.Unspecified,
        ).luiInherited(),
    )
}

/**
 * drawer: modal side panel over the main content; `selected` controls
 * presentation, scrim tap emits ToggleChanged(false).
 */
@Composable
private fun LuiDrawer(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    modifier: Modifier,
    children: List<Long>,
) {
    var horizontalChildActive by remember { mutableStateOf(false) }
    val reportHorizontalChild: (Boolean) -> Unit = remember { { horizontalChildActive = it } }
    val presented = node.propBool("selected")
    val modelPresented by rememberUpdatedState(presented)
    val toggleEnabled by rememberUpdatedState(node.propBool("toggle-enabled"))
    val drawerState = rememberDrawerState(if (presented) DrawerValue.Open else DrawerValue.Closed)
    LaunchedEffect(presented) {
        if (presented) drawerState.open() else drawerState.close()
    }
    LaunchedEffect(drawerState) {
        snapshotFlow { drawerState.currentValue }.drop(1).collect { value ->
            val open = value == DrawerValue.Open
            if (open != modelPresented && toggleEnabled) backend.emit(LuiEvent.ToggleChanged(id, open))
        }
    }
    ModalNavigationDrawer(
        modifier = modifier,
        drawerState = drawerState,
        gesturesEnabled = node.isEnabled() && toggleEnabled && !horizontalChildActive,
        drawerContent = {
            ModalDrawerSheet(
                drawerState = drawerState,
                modifier = node.prop("width")?.intValue?.let { Modifier.width(it.dp) } ?: Modifier,
            ) {
                CompositionLocalProvider(LocalNavigationDrawerContent provides true) {
                    children.drop(1).forEachNode { LuiNodeView(backend, it) }
                }
            }
        },
    ) {
        CompositionLocalProvider(
            LocalLuiScrollingEnabled provides (drawerState.isClosed && !drawerState.isAnimationRunning),
            LocalHorizontalScrollGesture provides reportHorizontalChild,
        ) {
            children.firstOrNull()?.let { LuiNodeView(backend, it) }
        }
    }
}

/**
 * split: two panes separated by a draggable divider; `value` is the first
 * pane's fraction. Dragging emits ValueChanged continuously (the model may
 * echo the prop back).
 */
@Composable
private fun LuiSplit(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    modifier: Modifier,
    children: List<Long>,
) {
    val fraction = node.propDouble("value").coerceIn(0.05, 0.95)
    val enabled = node.isEnabled()
    // The drag handler outlives individual recompositions, so read the
    // latest fraction/enabled through state instead of captured vals.
    val currentFraction by rememberUpdatedState(fraction)
    val enabledNow by rememberUpdatedState(enabled)
    var totalPx by remember { mutableFloatStateOf(0f) }
    Box(modifier.fillMaxSize().onSizeChanged { totalPx = it.width.toFloat() }) {
        Row(Modifier.fillMaxSize()) {
            Box(Modifier.weight(fraction.toFloat().coerceAtLeast(0.01f))) {
                children.getOrNull(0)?.let { LuiNodeView(backend, it) }
            }
            Box(
                Modifier.width(9.dp).fillMaxHeight().pointerInput(id) {
                    detectHorizontalDragGestures { _, dragAmount ->
                        val total = totalPx
                        if (enabledNow && total > 0) {
                            val next = currentFraction + dragAmount / total
                            backend.emit(LuiEvent.ValueChanged(id, next))
                        }
                    }
                },
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    Modifier.width(1.dp).fillMaxHeight()
                        .background(MaterialTheme.colorScheme.outlineVariant),
                )
            }
            Box(Modifier.weight((1f - fraction).toFloat().coerceAtLeast(0.01f))) {
                children.getOrNull(1)?.let { LuiNodeView(backend, it) }
            }
        }
    }
}

/** toast: card with a timed auto-dismiss; duration 0 stays until dropped. */
@Composable
private fun LuiToast(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    modifier: Modifier,
    children: List<Long>,
) {
    val duration = node.propInt("duration")
    if (duration > 0) {
        LaunchedEffect(id, duration) {
            kotlinx.coroutines.delay(duration.toLong())
            backend.emit(LuiEvent.Dismiss(id))
        }
    }
    Card(modifier) {
        Row(
            Modifier.padding(16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            children.forEachNode { LuiNodeView(backend, it) }
        }
    }
}

/**
 * toolbar: horizontal scroll row (or vertical column); `scroll-leading`
 * pins the last child at the trailing edge.
 */
@Composable
private fun LuiToolbar(
    backend: LuiBackend,
    node: LuiNodeLike,
    modifier: Modifier,
    children: List<Long>,
) {
    val gap = gapOf(node)
    if (node.propString("orientation") == "vertical") {
        Column(modifier, verticalArrangement = Arrangement.spacedBy(gap.dp)) {
            children.forEachNode { LuiNodeView(backend, it) }
        }
        return
    }
    val pinTrailing = (node.propString("style-class") ?: "")
        .split(" ").contains("scroll-leading") && children.size >= 2
    if (!pinTrailing) {
        HorizontalFloatingToolbar(expanded = true, modifier = modifier) {
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(gap.dp)) {
                children.forEachNode { LuiNodeView(backend, it) }
            }
        }
    } else {
        HorizontalFloatingToolbar(expanded = true, modifier = modifier) {
            Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(gap.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Row(
                    Modifier.weight(1f).horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(gap.dp),
                ) {
                    children.dropLast(1).forEachNode { LuiNodeView(backend, it) }
                }
                LuiNodeView(backend, children.last())
            }
        }
    }
}

/**
 * Modal surfaces (dialog, sheet): shown while the node exists; dismissal
 * emits Dismiss so the model drops the node.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun LuiModalSurface(backend: LuiBackend, node: LuiNodeLike, id: Long) {
    LuiVirtualPortalLifetime()
    val onDismiss = { backend.emit(LuiEvent.Dismiss(id)) }
    when (node.kind) {
        LuiNodeKind.dialog -> {
            val actions = node.children.filter { backend.node(it)?.kind == LuiNodeKind.button }
            val iconId = node.children.firstOrNull { backend.node(it)?.kind == LuiNodeKind.icon }
            val body = node.children.filter { it != iconId && backend.node(it)?.kind != LuiNodeKind.button }
            AlertDialog(
                modifier = Modifier.luiFrameReport(backend, node, id).luiChrome(node),
                onDismissRequest = onDismiss,
                icon = if (iconId == null) null else { { LuiNodeView(backend, iconId) } },
                title = if (node.text().isEmpty()) null else { { Text(node.text()) } },
                confirmButton = { actions.lastOrNull()?.let { LuiNodeView(backend, it) } },
                dismissButton = if (actions.size <= 1) null else {
                    {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                            actions.dropLast(1).forEachNode { LuiNodeView(backend, it) }
                        }
                    }
                },
                text = {
                    Column(Modifier.verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        node.propString("description")?.takeIf { it.isNotEmpty() }?.let { Text(it) }
                        body.forEachNode { LuiNodeView(backend, it) }
                    }
                },
            )
        }
        LuiNodeKind.sheet -> {
            val skipPartiallyExpanded = node.prop("detents")?.stringValue
                ?.split(",")?.map { it.trim() }?.contains("medium") != true
            val interactiveDismissDisabled = rememberUpdatedState(
                node.prop("interactive-dismiss-disabled")?.boolValue == true,
            )
            val confirmValueChange = remember<(SheetValue) -> Boolean> {
                { value -> !(interactiveDismissDisabled.value && value == SheetValue.Hidden) }
            }
            val sheetState = rememberModalBottomSheetState(
                skipPartiallyExpanded = skipPartiallyExpanded,
                confirmValueChange = confirmValueChange,
            )
            val scope = rememberCoroutineScope()
            ModalBottomSheet(
                modifier = Modifier.luiFrameReport(backend, node, id).luiChrome(node),
                onDismissRequest = onDismiss,
                sheetState = sheetState,
                properties = ModalBottomSheetProperties(shouldDismissOnBackPress = false),
                containerColor = LocalLuiSemanticColors.current["background"] ?: MaterialTheme.colorScheme.surface,
            ) {
                BackHandler {
                    if (!skipPartiallyExpanded && sheetState.currentValue == SheetValue.Expanded) {
                        scope.launch { sheetState.partialExpand() }
                    } else if (!interactiveDismissDisabled.value) {
                        onDismiss()
                    }
                }
                val imeVisible = WindowInsets.isImeVisible
                LaunchedEffect(imeVisible, sheetState.currentValue) {
                    if (imeVisible && sheetState.currentValue == SheetValue.PartiallyExpanded) {
                        sheetState.expand()
                    }
                }
                LuiColumn(Modifier.fillMaxWidth().heightIn(max = node.prop("height")?.intValue?.dp ?: Dp.Infinity)) {
                    if (node.text().isNotEmpty()) {
                        Text(node.text(), Modifier.padding(horizontal = 24.dp, vertical = 8.dp),
                            style = MaterialTheme.typography.headlineSmall)
                    }
                    node.children.forEachNode { GrowChildColumn(backend, it) }
                }
            }
        }
        else -> Unit
    }
}

@Composable
internal fun List<Long>.forEachNode(content: @Composable (Long) -> Unit) {
    for (id in this) key(id) { content(id) }
}

@Composable
private fun List<Long>.forEachIndexedNode(content: @Composable (Int, Long) -> Unit) {
    forEachIndexed { index, id -> key(id) { content(index, id) } }
}
