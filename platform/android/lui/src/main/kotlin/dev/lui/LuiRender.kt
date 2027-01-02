package dev.lui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.roundToInt

internal fun LuiNodeLike.prop(name: String): LuiWireValue? = properties[name]

internal fun LuiNodeLike.propString(name: String): String? = properties[name]?.stringValue

internal fun LuiNodeLike.propBool(name: String, default: Boolean = false): Boolean =
    properties[name]?.boolValue ?: default

internal fun LuiNodeLike.propInt(name: String, default: Int = 0): Int =
    properties[name]?.intValue ?: default

internal fun LuiNodeLike.propDouble(name: String, default: Double = 0.0): Double =
    properties[name]?.doubleValue ?: default

internal fun LuiNodeLike.text(): String = propString("text") ?: ""

internal fun LuiNodeLike.isEnabled(): Boolean = propBool("enabled", true)

internal fun LuiNodeLike.contextMenuCallbackEnabled(): Boolean =
    isEnabled() && propBool("context-menu-enabled") && prop("pointer-enabled")?.boolValue != false &&
        (LuiKindRules.isContextMenuHost(kind) || propString("role") == "treeitem")

internal fun LuiBackend.notifyContextMenu(node: LuiNodeLike, id: Long, position: Offset) {
    if (!node.contextMenuCallbackEnabled()) return
    emit(LuiEvent.ContextMenuPress(id, LuiPointerDetail(
        x = position.x.toDouble(),
        y = position.y.toDouble(),
        modifiers = 8,
        button = 2,
        targetClass = node.propString("style-class") ?: "",
    )))
}


internal fun overlayAlignment(name: String?): Alignment = when (name) {
    "top-leading" -> Alignment.TopStart
    "top" -> Alignment.TopCenter
    "top-trailing" -> Alignment.TopEnd
    "leading" -> Alignment.CenterStart
    "trailing" -> Alignment.CenterEnd
    "bottom-leading" -> Alignment.BottomStart
    "bottom" -> Alignment.BottomCenter
    "bottom-trailing" -> Alignment.BottomEnd
    else -> Alignment.Center
}

internal fun textAlignment(name: String?): TextAlign = when (name) {
    "center" -> TextAlign.Center
    "end" -> TextAlign.End
    else -> TextAlign.Start
}

/** Default inner padding by kind, mirroring the Flutter backend. */
private fun defaultPadding(kind: LuiNodeKind): Int = when (kind) {
    LuiNodeKind.card -> 16
    LuiNodeKind.panel -> 12
    LuiNodeKind.alert -> 16
    LuiNodeKind.bubble -> 12
    LuiNodeKind.tabs -> 4
    else -> 0
}

/**
 * Shared visual chrome for a node: sizing, padding, background, border,
 * corner radius, opacity. Ordering mirrors Flutter's Container: the
 * decoration paints under the padding.
 */
@Composable
internal fun Modifier.luiChrome(node: LuiNodeLike): Modifier {
    // On `drawer` the `width` prop is the side panel's width (LuiDrawer reads
    // it for the Surface), not the element's own size — the drawer container
    // always fills its parent. Mirrors the SwiftUI backend where width only
    // reaches the panel.
    val width = if (node.kind == LuiNodeKind.drawer) null else node.prop("width")?.intValue
    // Sheets constrain their content height inside the native surface. A fixed
    // outer height also constrains Material's IME padding and can erase the body.
    val height = if (node.kind == LuiNodeKind.sheet) null else node.prop("height")?.intValue
    val minWidth = node.prop("min-width")?.intValue ?: 0
    val maxWidth = node.prop("max-width")?.intValue ?: Int.MAX_VALUE
    val minHeight = node.prop("min-height")?.intValue ?: 0
    val maxHeight = node.prop("max-height")?.intValue ?: Int.MAX_VALUE
    var modifier: Modifier = this
    // Margin = space outside the visual box: applied first so background,
    // border and clip stay inside it. Compose PaddingValues can't go
    // negative — negative margins are clamped to 0 (nearest supported form;
    // collapsing space is unexpressible on this backend). start/end stand in
    // for left/right — identical in LTR and mirrored in RTL.
    val marginBase = node.prop("margin")?.intValue ?: 0
    val marginH = node.prop("margin-horizontal")?.intValue ?: marginBase
    val marginV = node.prop("margin-vertical")?.intValue ?: marginBase
    val marginTop = maxOf(0, node.prop("margin-top")?.intValue ?: marginV)
    val marginBottom = maxOf(0, node.prop("margin-bottom")?.intValue ?: marginV)
    val marginStart = maxOf(0, node.prop("margin-left")?.intValue ?: marginH)
    val marginEnd = maxOf(0, node.prop("margin-right")?.intValue ?: marginH)
    if (marginTop > 0 || marginBottom > 0 || marginStart > 0 || marginEnd > 0) {
        modifier = modifier.padding(
            start = marginStart.dp,
            top = marginTop.dp,
            end = marginEnd.dp,
            bottom = marginBottom.dp,
        )
    }
    if (width != null) modifier = modifier.width(width.dp)
    if (height != null) modifier = modifier.height(height.dp)
    if (minWidth > 0 || maxWidth != Int.MAX_VALUE || minHeight > 0 || maxHeight != Int.MAX_VALUE) {
        modifier = modifier.sizeIn(
            minWidth = minWidth.dp,
            minHeight = minHeight.dp,
            maxWidth = if (maxWidth == Int.MAX_VALUE) Dp.Infinity else maxWidth.dp,
            maxHeight = if (maxHeight == Int.MAX_VALUE) Dp.Infinity else maxHeight.dp,
        )
    }
    if (node.prop("width")?.stringValue == "100%") modifier = modifier.fillMaxWidth()
    val isSurface = LuiKindRules.isOverlaySurface(node.kind)
    val padding = node.prop("padding")?.intValue ?: defaultPadding(node.kind)
    val paddingH = node.prop("padding-horizontal")?.intValue ?: padding
    val paddingV = node.prop("padding-vertical")?.intValue ?: padding
    val paddingLeft = node.prop("padding-left")?.intValue ?: paddingH
    val paddingRight = node.prop("padding-right")?.intValue ?: paddingH
    val paddingTop = node.prop("padding-top")?.intValue ?: paddingV
    val paddingBottom = node.prop("padding-bottom")?.intValue ?: paddingV
    val radius = node.prop("corner-radius")?.intValue
        ?: if (isSurface) 12 else if (node.kind == LuiNodeKind.tabs) 8 else 0
    val borderWidth = node.prop("border-width")?.intValue ?: if (isSurface) 1 else 0
    val background = node.propString("background")?.let { luiThemeColor(it) }
    val borderColor = node.propString("border-color")?.let { luiThemeColor(it) }
    val shape: Shape = if (radius > 0) {
        androidx.compose.foundation.shape.RoundedCornerShape(radius.dp)
    } else {
        RectangleShape
    }
    val effectiveBackground = background ?: when {
        node.kind == LuiNodeKind.box && node.propBool("selected") ->
            MaterialTheme.colorScheme.secondaryContainer
        node.kind == LuiNodeKind.tabs -> MaterialTheme.colorScheme.secondaryContainer
        node.kind == LuiNodeKind.bubble && node.propString("variant") == "primary" ->
            MaterialTheme.colorScheme.primary
        isSurface -> MaterialTheme.colorScheme.surface
        else -> null
    }
    if (effectiveBackground != null) {
        modifier = modifier.background(effectiveBackground, shape)
    }
    if (borderWidth > 0) {
        modifier = modifier.border(
            BorderStroke(borderWidth.dp, borderColor ?: MaterialTheme.colorScheme.outlineVariant),
            shape,
        )
    }
    if (radius > 0) modifier = modifier.clip(shape)
    // Native controls own content padding so their full surface stays interactive.
    val ownsContentPadding = node.kind == LuiNodeKind.listItem || node.kind == LuiNodeKind.menuItem ||
        (node.kind == LuiNodeKind.button && node.propString("variant") == "ghost")
    if (!ownsContentPadding && (paddingLeft > 0 || paddingRight > 0 || paddingTop > 0 || paddingBottom > 0)) {
        modifier = modifier.absolutePadding(
            left = paddingLeft.dp, top = paddingTop.dp,
            right = paddingRight.dp, bottom = paddingBottom.dp,
        )
    }
    node.prop("opacity")?.numberValue?.let { opacity ->
        if (opacity < 1) modifier = modifier.alpha(opacity.toFloat())
    }
    val identifier = node.propString("accessibility-identifier")
    when (node.propString("role")) {
        "navigation" -> modifier = modifier.semantics { role = Role.Tab }
        "navigation-heading" -> modifier = modifier.semantics { heading() }
    }
    val label = node.propString("accessibility-label")
    val accessibilityValue = node.propString("accessibility-value")
    if (identifier != null || label != null || accessibilityValue != null) {
        // Dialogs and sheets own separate semantics roots, so the activity's
        // testTagsAsResourceId setting does not reach their controls.
        modifier = modifier.semantics {
            if (identifier != null) {
                testTag = identifier
                testTagsAsResourceId = true
            }
            if (label != null) contentDescription = label
            if (accessibilityValue != null) stateDescription = accessibilityValue
        }
    }
    return modifier
}

/**
 * Interaction chrome: press/long-press/double-press on kinds that render
 * gestures (column, text, tableCell, fileImage, tree rows, etc.), pointer
 * detail when `pointer-enabled`, and an attached context-menu child shown
 * on long-press.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun Modifier.luiGestures(
    backend: LuiBackend,
    node: LuiNodeLike,
    id: Long,
    onContextMenu: (Offset) -> Unit = {},
): Modifier {
    val enabled = node.isEnabled()
    if (!enabled) return this

    val contextMenuId = node.children.firstOrNull { backend.nodeKind(it) == LuiNodeKind.contextMenu }
    val contextMenuCallback = node.contextMenuCallbackEnabled()
    val handlesContextMenu = contextMenuId != null || contextMenuCallback
    val pressEnabled = node.propBool("press-enabled")
    val reportPointer = node.propBool("pointer-enabled") &&
        (LuiKindRules.supportsPointerDownUp(node.kind) || node.propString("role") == "treeitem")
    val pressDetailEnabled = pressEnabled && reportPointer
    val pressable =
        pressEnabled ||
            (node.propBool("change-enabled") && LuiKindRules.isTreeRowKind(node.kind)) ||
            (node.propBool("toggle-enabled") && LuiKindRules.isTreeRowKind(node.kind))
    val longPressable = node.propBool("long-press-enabled")
    val doublePressable = node.propBool("double-press-enabled")
    if (!pressable && !longPressable && !doublePressable && !handlesContextMenu && !reportPointer) {
        return this
    }
    val pointerPosition = if (handlesContextMenu || pressDetailEnabled) {
        remember(id) { object { var value = Offset.Zero } }
    } else null
    val targetClass by rememberUpdatedState(node.propString("style-class") ?: "")
    var modifier: Modifier = this
    val menuOnly = handlesContextMenu && !pressable && !doublePressable &&
        node.kind in listOf(LuiNodeKind.row, LuiNodeKind.column, LuiNodeKind.box, LuiNodeKind.card)
    val showMenu by rememberUpdatedState<(Offset) -> Unit> { position ->
        if (contextMenuId != null) onContextMenu(position)
        backend.notifyContextMenu(node, id, position)
    }
    if (menuOnly) {
        // A long press alone must not consume a short tap meant for an ancestor.
        modifier = modifier.semantics { onLongClick { showMenu(Offset.Zero); true } }
    } else if (pressable || longPressable || doublePressable || handlesContextMenu) {
        modifier = modifier.combinedClickable(
            onClick = {
                if (pressEnabled) {
                    backend.emit(LuiEvent.Press(id))
                    if (pressDetailEnabled) {
                        val pos = pointerPosition?.value ?: Offset.Zero
                        backend.emit(
                            LuiEvent.PressDetail(
                                id,
                                LuiPointerDetail(
                                    x = pos.x.toDouble(),
                                    y = pos.y.toDouble(),
                                    button = 0,
                                    targetClass = targetClass,
                                ),
                            ),
                        )
                    }
                } else if (node.propBool("change-enabled")) {
                    backend.emit(LuiEvent.Change(id))
                }
                if (node.propBool("toggle-enabled") && LuiKindRules.isTreeRowKind(node.kind)) {
                    backend.emit(LuiEvent.ToggleChanged(id, !node.propBool("expanded")))
                }
            },
            onLongClick = if (handlesContextMenu) {
                { showMenu(pointerPosition?.value ?: Offset.Zero) }
            } else if (longPressable) {
                { backend.emit(LuiEvent.LongPress(id)) }
            } else {
                null
            },
            onDoubleClick = if (doublePressable) {
                { backend.emit(LuiEvent.DoublePress(id)) }
            } else {
                null
            },
        )
    }
    // Material buttons install an inner clickable that owns the Main pass.
    // Observe their long press in Initial, then consume the remaining gesture
    // so releasing a context menu cannot also activate the button.
    if (menuOnly || ((handlesContextMenu || longPressable) &&
        (node.kind == LuiNodeKind.button || node.kind == LuiNodeKind.toggleButton))) {
        modifier = modifier.pointerInput(id, contextMenuId, contextMenuCallback, longPressable) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                val releasedOrMoved = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
                    while (true) {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        val pointer = event.changes.firstOrNull { it.id == down.id }
                        if (pointer == null || !pointer.pressed ||
                            (pointer.position - down.position).getDistance() > viewConfiguration.touchSlop) break
                    }
                    true
                }
                if (releasedOrMoved == null) {
                    if (handlesContextMenu) {
                        showMenu(down.position)
                    } else backend.emit(LuiEvent.LongPress(id))
                    do {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        event.changes.forEach { it.consume() }
                    } while (event.changes.any { it.pressed })
                }
            }
        }
    }
    if (reportPointer || handlesContextMenu || pressDetailEnabled) {
        modifier = modifier.pointerInput(id, reportPointer, handlesContextMenu, pressDetailEnabled) {
            awaitEachGesture {
                // Observe without consuming the touch needed by native click handlers.
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                val detail = LuiPointerDetail(
                    x = down.position.x.toDouble(),
                    y = down.position.y.toDouble(),
                    targetClass = targetClass,
                )
                pointerPosition?.value = down.position
                if (reportPointer) backend.emit(LuiEvent.PointerDown(id, detail))
                var lastPosition = down.position
                do {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    event.changes.firstOrNull { it.id == down.id }?.let {
                        lastPosition = it.position
                        pointerPosition?.value = it.position
                    }
                } while (event.changes.any { it.pressed })
                if (reportPointer) {
                    backend.emit(
                        LuiEvent.PointerUp(
                            id,
                            LuiPointerDetail(
                                x = lastPosition.x.toDouble(),
                                y = lastPosition.y.toDouble(),
                                targetClass = targetClass,
                            ),
                        ),
                    )
                }
            }
        }
    }
    return modifier
}


/** Emits the node's laid-out frame in dp relative to its Compose parent. */
@Composable
internal fun Modifier.luiFrameReport(backend: LuiBackend, node: LuiNodeLike, id: Long): Modifier {
    if (!node.propBool("frame-enabled")) return this
    val density = LocalDensity.current
    val last = remember(id) { object { var value: LuiEvent.FrameChanged? = null } }
    return onGloballyPositioned { coordinates ->
        val position = coordinates.positionInParent()
        val scale = density.density
        val event = LuiEvent.FrameChanged(
            id,
            (position.x / scale).toDouble(),
            (position.y / scale).toDouble(),
            (coordinates.size.width / scale).toDouble(),
            (coordinates.size.height / scale).toDouble(),
        )
        if (last.value != event) {
            last.value = event
            backend.emit(event)
        }
    }
}

/** Emits `Appear` once when an `appear-enabled` node first composes. */
@Composable
internal fun LuiAppear(backend: LuiBackend, node: LuiNodeLike, id: Long) {
    if (node.propBool("appear-enabled")) {
        LaunchedEffect(id) { backend.emit(LuiEvent.Appear(id)) }
    }
}

/**
 * Applies a node's theme, foreground, and typography to its subtree.
 */
@Composable
internal fun LuiThemeScope(node: LuiNodeLike, content: @Composable () -> Unit) {
    val props = node.properties
    val themeSource = props["theme"]?.stringValue
    val themeMode = props["theme-mode"]?.stringValue
    val foreground = props["foreground"]?.stringValue?.takeUnless { it.isBlank() }
    val hasTypography = props.isNotEmpty() && props.keys.any { it in LuiTypography.propNames }
    val ambientDark = LocalLuiThemeDark.current
    if (themeSource == null && themeMode == null && foreground == null && !hasTypography && ambientDark != null) {
        content()
        return
    }
    // Decode once per changed property map, not once per recomposition:
    // nodeSpec runs regexes, string splits and a native Typeface lookup.
    val relativeSize = hasTypography && props["font-size"]?.stringValue?.trim()?.endsWith("em") == true
    val bodySize = if (relativeSize) MaterialTheme.typography.bodyLarge.fontSize else 16.sp
    val inheritedSize = if (relativeSize) {
        LocalLuiTypography.current.fontSize.let { if (it == TextUnit.Unspecified) bodySize else it }
    } else bodySize
    val typography = if (hasTypography) {
        remember(props, inheritedSize, bodySize) {
            LuiTypography.nodeSpec(props, inheritedSize, bodySize)
        }
    } else null
    val inherited = LocalLuiSemanticColors.current
    val host = LocalLuiHostPalette.current
    val dark = when (themeMode) {
        "system" -> host?.effectiveDark ?: isSystemInDarkTheme()
        else -> LuiThemeTokenDecoder.colorScheme(themeMode)
            ?: (ambientDark ?: isSystemInDarkTheme())
    }
    val scopedScheme = if (themeMode != null && dark != ambientDark) {
        if (dark) host?.dark ?: LuiThemeDefaults.darkScheme()
        else host?.light ?: LuiThemeDefaults.lightScheme()
    } else null
    // colors() is a full JSON DOM parse — decode once per (source, dark).
    val own = if (themeSource != null) {
        remember(themeSource, dark) {
            LuiThemeTokenDecoder.colors(themeSource, dark)
        }
    } else emptyMap()
    val inheritedForeground = LocalLuiInheritedForeground.current
    val contentColor = if (scopedScheme != null) {
        inheritedForeground ?: scopedScheme.onSurface
    } else LocalContentColor.current
    val inheritedTypography = LocalLuiTypography.current
    val inheritedTextStyle = LocalTextStyle.current
    val themedContent: @Composable () -> Unit = {
        val nextColors = if (own.isEmpty()) inherited else inherited + own
        val nextTypography = if (typography == null) inheritedTypography else inheritedTypography.merge(typography)
        val nextTextStyle = if (typography == null) inheritedTextStyle else inheritedTextStyle.merge(typography)
        CompositionLocalProvider(
            LocalLuiSemanticColors provides nextColors,
            LocalLuiThemeDark provides dark,
            LocalLuiTypography provides nextTypography,
            LocalTextStyle provides nextTextStyle,
        ) {
            val resolved = if (foreground != null) luiThemeColor(foreground, foreground = true) else null
            CompositionLocalProvider(
                LocalLuiInheritedForeground provides (resolved ?: inheritedForeground),
                LocalContentColor provides (resolved ?: contentColor),
            ) { content() }
        }
    }
    // Keep MaterialExpressiveTheme mounted on the root (ambientDark == null) and on
    // nodes that declare theme-mode so toggling light/dark does not remount children,
    // without wrapping every descendant container.
    if ((themeMode != null || ambientDark == null) && LuiKindRules.canContainChildren(node.kind)) {
        MaterialExpressiveTheme(
            colorScheme = scopedScheme ?: MaterialTheme.colorScheme,
            typography = MaterialTheme.typography,
            shapes = MaterialTheme.shapes,
        ) { themedContent() }
    } else {
        themedContent()
    }
}
