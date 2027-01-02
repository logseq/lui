// Generated from schema/components.json. Do not edit by hand.
package dev.lui

enum class LuiNodeKind(val wireName: String, val isContainer: Boolean) {
    root("root", true),
    row("row", true),
    column("column", true),
    grid("grid", true),
    stack("stack", true),
    edgeInset("edge-inset", true),
    overlay("overlay", true),
    viewThatFits("view-that-fits", true),
    panel("panel", true),
    card("card", true),
    alert("alert", true),
    bubble("bubble", true),
    box("box", true),
    text("text", true),
    heading("heading", true),
    paragraph("paragraph", true),
    label("label", true),
    button("button", true),
    toggleButton("toggle-button", false),
    toggle("toggle", false),
    radioGroup("radio-group", true),
    radio("radio", false),
    slider("slider", false),
    numberStepper("number-stepper", false),
    textField("text-field", false),
    secureField("secure-field", false),
    input("input", false),
    searchField("search-field", false),
    textarea("textarea", false),
    checkbox("checkbox", false),
    switchControl("switch", false),
    progress("progress", false),
    paint("paint", false),
    divider("divider", false),
    scroll("scroll", true),
    list("list", true),
    virtualList("virtual-list", true),
    tabs("tabs", true),
    bottomTabs("bottom-tabs", true),
    bottomTab("bottom-tab", true),
    buttonGroup("button-group", true),
    toggleGroup("toggle-group", true),
    spacer("spacer", false),
    spinner("spinner", false),
    icon("icon", false),
    select("select", true),
    combobox("combobox", true),
    dropdownMenu("dropdown-menu", true),
    contextMenu("context-menu", true),
    menuItem("menu-item", true),
    menuTrigger("menu-trigger", true),
    listItem("list-item", true),
    avatar("avatar", false),
    image("image", false),
    mediaSurface("media-surface", false),
    stepper("stepper", true),
    step("step", false),
    timeline("timeline", true),
    timelineItem("timeline-item", false),
    inputGroup("input-group", true),
    inputGroupActions("input-group-actions", true),
    breadcrumb("breadcrumb", true),
    pagination("pagination", true),
    accordion("accordion", true),
    table("table", true),
    tableRow("table-row", true),
    tableCell("table-cell", false),
    tree("tree", true),
    resizable("resizable", true),
    split("split", true),
    dialog("dialog", true),
    drawer("drawer", true),
    sheet("sheet", true),
    tooltip("tooltip", false),
    toast("toast", true),
    toolbar("toolbar", true),
    statusBar("status-bar", false),
    listSection("list-section", true),
    listSectionHeader("list-section-header", true),
    listSectionFooter("list-section-footer", true),
    swipeActions("swipe-actions", true),
    swipeAction("swipe-action", false),
    filePicker("file-picker", true),
    kbd("kbd", false),
    link("link", true),
    fileImage("file-image", false),
    filePreview("file-preview", false),
    popover("popover", true),
    ;

    companion object {
        private val byWire: Map<String, LuiNodeKind> = entries.associateBy { it.wireName }

        fun fromWire(wire: String): LuiNodeKind? = byWire[wire]
    }
}

enum class LuiSemanticRole(val wireName: String) {
    group("group"),
    text("text"),
    heading("heading"),
    button("button"),
    switch("switch"),
    checkbox("checkbox"),
    radio("radio"),
    radioGroup("radio-group"),
    slider("slider"),
    spinButton("spin-button"),
    textInput("text-input"),
    searchInput("search-input"),
    progress("progress"),
    separator("separator"),
    list("list"),
    listItem("list-item"),
    combobox("combobox"),
    tabGroup("tab-group"),
    tab("tab"),
    menu("menu"),
    menuItem("menu-item"),
    image("image"),
    table("table"),
    tableRow("table-row"),
    tableCell("table-cell"),
    tree("tree"),
    dialog("dialog"),
    alert("alert"),
    tooltip("tooltip"),
    status("status"),
    toolbar("toolbar"),
    navigation("navigation"),
    link("link"),
    custom("custom"),
    ;
}

data class LuiNodeSemantics(
    val role: LuiSemanticRole,
    val interactive: Boolean,
    val focusable: Boolean,
    val textInput: Boolean,
    val scrollContainer: Boolean,
    val requiresAccessibleName: Boolean,
    val layoutOnly: Boolean,
)

val LuiNodeKind.semantics: LuiNodeSemantics
    get() = when (this) {
        LuiNodeKind.root -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.row -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.column -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.grid -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.stack -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.edgeInset -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.overlay -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.viewThatFits -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.panel -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.card -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.alert -> LuiNodeSemantics(LuiSemanticRole.alert, false, false, false, false, true, false)
        LuiNodeKind.bubble -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.box -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.text -> LuiNodeSemantics(LuiSemanticRole.text, false, false, false, false, false, false)
        LuiNodeKind.heading -> LuiNodeSemantics(LuiSemanticRole.heading, false, false, false, false, false, false)
        LuiNodeKind.paragraph -> LuiNodeSemantics(LuiSemanticRole.text, false, false, false, false, false, false)
        LuiNodeKind.label -> LuiNodeSemantics(LuiSemanticRole.text, false, false, false, false, false, false)
        LuiNodeKind.button -> LuiNodeSemantics(LuiSemanticRole.button, true, true, false, false, true, false)
        LuiNodeKind.toggleButton -> LuiNodeSemantics(LuiSemanticRole.button, true, true, false, false, true, false)
        LuiNodeKind.toggle -> LuiNodeSemantics(LuiSemanticRole.switch, true, true, false, false, true, false)
        LuiNodeKind.radioGroup -> LuiNodeSemantics(LuiSemanticRole.radioGroup, false, false, false, false, true, false)
        LuiNodeKind.radio -> LuiNodeSemantics(LuiSemanticRole.radio, true, true, false, false, true, false)
        LuiNodeKind.slider -> LuiNodeSemantics(LuiSemanticRole.slider, true, true, false, false, true, false)
        LuiNodeKind.numberStepper -> LuiNodeSemantics(LuiSemanticRole.spinButton, true, true, false, false, true, false)
        LuiNodeKind.textField -> LuiNodeSemantics(LuiSemanticRole.textInput, true, true, true, false, true, false)
        LuiNodeKind.secureField -> LuiNodeSemantics(LuiSemanticRole.textInput, true, true, true, false, true, false)
        LuiNodeKind.input -> LuiNodeSemantics(LuiSemanticRole.textInput, true, true, true, false, true, false)
        LuiNodeKind.searchField -> LuiNodeSemantics(LuiSemanticRole.searchInput, true, true, true, false, true, false)
        LuiNodeKind.textarea -> LuiNodeSemantics(LuiSemanticRole.textInput, true, true, true, false, true, false)
        LuiNodeKind.checkbox -> LuiNodeSemantics(LuiSemanticRole.checkbox, true, true, false, false, true, false)
        LuiNodeKind.switchControl -> LuiNodeSemantics(LuiSemanticRole.switch, true, true, false, false, true, false)
        LuiNodeKind.progress -> LuiNodeSemantics(LuiSemanticRole.progress, false, false, false, false, false, false)
        LuiNodeKind.paint -> LuiNodeSemantics(LuiSemanticRole.custom, false, false, false, false, false, false)
        LuiNodeKind.divider -> LuiNodeSemantics(LuiSemanticRole.separator, false, false, false, false, false, false)
        LuiNodeKind.scroll -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, true, false, false)
        LuiNodeKind.list -> LuiNodeSemantics(LuiSemanticRole.list, false, false, false, true, false, false)
        LuiNodeKind.virtualList -> LuiNodeSemantics(LuiSemanticRole.list, false, false, false, true, false, false)
        LuiNodeKind.tabs -> LuiNodeSemantics(LuiSemanticRole.tabGroup, false, false, false, false, false, false)
        LuiNodeKind.bottomTabs -> LuiNodeSemantics(LuiSemanticRole.tabGroup, false, false, false, false, false, false)
        LuiNodeKind.bottomTab -> LuiNodeSemantics(LuiSemanticRole.tab, true, true, false, false, true, false)
        LuiNodeKind.buttonGroup -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.toggleGroup -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.spacer -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.spinner -> LuiNodeSemantics(LuiSemanticRole.progress, false, false, false, false, false, false)
        LuiNodeKind.icon -> LuiNodeSemantics(LuiSemanticRole.image, false, false, false, false, false, false)
        LuiNodeKind.select -> LuiNodeSemantics(LuiSemanticRole.combobox, true, true, false, false, true, false)
        LuiNodeKind.combobox -> LuiNodeSemantics(LuiSemanticRole.combobox, true, true, true, false, true, false)
        LuiNodeKind.dropdownMenu -> LuiNodeSemantics(LuiSemanticRole.menu, false, false, false, false, false, false)
        LuiNodeKind.contextMenu -> LuiNodeSemantics(LuiSemanticRole.menu, false, false, false, false, false, false)
        LuiNodeKind.menuItem -> LuiNodeSemantics(LuiSemanticRole.menuItem, true, true, false, false, true, false)
        LuiNodeKind.menuTrigger -> LuiNodeSemantics(LuiSemanticRole.button, true, true, false, false, true, false)
        LuiNodeKind.listItem -> LuiNodeSemantics(LuiSemanticRole.listItem, false, false, false, false, false, false)
        LuiNodeKind.avatar -> LuiNodeSemantics(LuiSemanticRole.image, false, false, false, false, false, false)
        LuiNodeKind.image -> LuiNodeSemantics(LuiSemanticRole.image, false, false, false, false, false, false)
        LuiNodeKind.mediaSurface -> LuiNodeSemantics(LuiSemanticRole.custom, false, false, false, false, false, false)
        LuiNodeKind.stepper -> LuiNodeSemantics(LuiSemanticRole.list, false, false, false, false, false, false)
        LuiNodeKind.step -> LuiNodeSemantics(LuiSemanticRole.listItem, false, false, false, false, false, false)
        LuiNodeKind.timeline -> LuiNodeSemantics(LuiSemanticRole.list, false, false, false, false, false, false)
        LuiNodeKind.timelineItem -> LuiNodeSemantics(LuiSemanticRole.listItem, false, false, false, false, false, false)
        LuiNodeKind.inputGroup -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.inputGroupActions -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.breadcrumb -> LuiNodeSemantics(LuiSemanticRole.navigation, false, false, false, false, false, false)
        LuiNodeKind.pagination -> LuiNodeSemantics(LuiSemanticRole.navigation, false, false, false, false, false, false)
        LuiNodeKind.accordion -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.table -> LuiNodeSemantics(LuiSemanticRole.table, false, false, false, false, false, false)
        LuiNodeKind.tableRow -> LuiNodeSemantics(LuiSemanticRole.tableRow, false, false, false, false, false, false)
        LuiNodeKind.tableCell -> LuiNodeSemantics(LuiSemanticRole.tableCell, false, false, false, false, false, false)
        LuiNodeKind.tree -> LuiNodeSemantics(LuiSemanticRole.tree, false, false, false, false, false, false)
        LuiNodeKind.resizable -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, true)
        LuiNodeKind.split -> LuiNodeSemantics(LuiSemanticRole.separator, true, true, false, false, true, false)
        LuiNodeKind.dialog -> LuiNodeSemantics(LuiSemanticRole.dialog, false, false, false, false, true, false)
        LuiNodeKind.drawer -> LuiNodeSemantics(LuiSemanticRole.dialog, false, false, false, false, true, false)
        LuiNodeKind.sheet -> LuiNodeSemantics(LuiSemanticRole.dialog, false, false, false, false, true, false)
        LuiNodeKind.tooltip -> LuiNodeSemantics(LuiSemanticRole.tooltip, false, false, false, false, false, false)
        LuiNodeKind.toast -> LuiNodeSemantics(LuiSemanticRole.status, false, false, false, false, false, false)
        LuiNodeKind.toolbar -> LuiNodeSemantics(LuiSemanticRole.toolbar, false, false, false, false, false, false)
        LuiNodeKind.statusBar -> LuiNodeSemantics(LuiSemanticRole.status, false, false, false, false, false, false)
        LuiNodeKind.listSection -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.listSectionHeader -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.listSectionFooter -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.swipeActions -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.swipeAction -> LuiNodeSemantics(LuiSemanticRole.button, true, true, false, false, true, false)
        LuiNodeKind.filePicker -> LuiNodeSemantics(LuiSemanticRole.button, true, true, false, false, true, false)
        LuiNodeKind.kbd -> LuiNodeSemantics(LuiSemanticRole.text, false, false, false, false, false, false)
        LuiNodeKind.link -> LuiNodeSemantics(LuiSemanticRole.link, true, true, false, false, true, false)
        LuiNodeKind.fileImage -> LuiNodeSemantics(LuiSemanticRole.image, false, false, false, false, false, false)
        LuiNodeKind.filePreview -> LuiNodeSemantics(LuiSemanticRole.group, false, false, false, false, false, false)
        LuiNodeKind.popover -> LuiNodeSemantics(LuiSemanticRole.dialog, false, false, false, false, true, false)
    }

enum class LuiProperty(val wireName: String) {
    text("text"),
    enabled("enabled"),
    gap("gap"),
    main("main"),
    cross("cross"),
    grow("grow"),
    columns("columns"),
    padding("padding"),
    paddingHorizontal("padding-horizontal"),
    paddingVertical("padding-vertical"),
    paddingTop("padding-top"),
    paddingRight("padding-right"),
    paddingBottom("padding-bottom"),
    paddingLeft("padding-left"),
    margin("margin"),
    marginHorizontal("margin-horizontal"),
    marginVertical("margin-vertical"),
    marginTop("margin-top"),
    marginRight("margin-right"),
    marginBottom("margin-bottom"),
    marginLeft("margin-left"),
    background("background"),
    foreground("foreground"),
    borderColor("border-color"),
    borderWidth("border-width"),
    cornerRadius("corner-radius"),
    width("width"),
    height("height"),
    minWidth("min-width"),
    maxWidth("max-width"),
    minHeight("min-height"),
    maxHeight("max-height"),
    containerRelativeFrame("container-relative-frame"),
    containerRelativeFrameInset("container-relative-frame-inset"),
    placeholder("placeholder"),
    accessibilityLabel("accessibility-label"),
    accessibilityHint("accessibility-hint"),
    accessibilityValue("accessibility-value"),
    accessibilityIdentifier("accessibility-identifier"),
    styleClass("style-class"),
    headingLevel("heading-level"),
    checked("checked"),
    progressValue("value"),
    paintOps("paint-ops"),
    orientation("orientation"),
    placement("placement"),
    size("size"),
    propName("name"),
    variant("variant"),
    icon("icon"),
    iconPlacement("icon-placement"),
    selectionPlacement("selection-placement"),
    selected("selected"),
    autofocus("autofocus"),
    submitOnEnter("submit-on-enter"),
    longPressEnabled("long-press-enabled"),
    changeEnabled("change-enabled"),
    toggleEnabled("toggle-enabled"),
    pressEnabled("press-enabled"),
    submitEnabled("submit-enabled"),
    doublePressEnabled("double-press-enabled"),
    appearEnabled("appear-enabled"),
    image("image"),
    surface("surface"),
    active("active"),
    title("title"),
    description("description"),
    meta("meta"),
    indicator("indicator"),
    connector("connector"),
    sourceX("source-x"),
    sourceY("source-y"),
    sourceWidth("source-width"),
    sourceHeight("source-height"),
    anchor("anchor"),
    anchorTarget("anchor-target"),
    anchorAlignment("anchor-alignment"),
    anchorOffset("anchor-offset"),
    tooltipDelay("tooltip-delay"),
    duration("duration"),
    textAlignment("text-alignment"),
    role("role"),
    treeLevel("tree-level"),
    expanded("expanded"),
    resizeDuration("resize-duration"),
    resizeEasing("resize-easing"),
    resizeOrigin("resize-origin"),
    theme("theme"),
    themeMode("theme-mode"),
    key("key"),
    separator("separator"),
    style("style"),
    scrollTarget("scroll-target"),
    scrollAnchor("scroll-anchor"),
    scrollToken("scroll-token"),
    scrollAnimated("scroll-animated"),
    trackVisibleRange("track-visible-range"),
    edge("edge"),
    request("request"),
    types("types"),
    multiple("multiple"),
    source("source"),
    completion("completion"),
    minValue("min"),
    maxValue("max"),
    stepValue("step"),
    detents("detents"),
    sizing("sizing"),
    interactiveDismissDisabled("interactive-dismiss-disabled"),
    path("path"),
    url("url"),
    maxPixelSize("max-pixel-size"),
    imageFit("image-fit"),
    visible("visible"),
    alignment("alignment"),
    pointerEnabled("pointer-enabled"),
    dataAttrs("data-attrs"),
    asTag("as"),
    alt("alt"),
    loading("loading"),
    referrerPolicy("referrer-policy"),
    target("target"),
    opacity("opacity"),
    display("display"),
    tooltip("tooltip"),
    tooltipKeys("tooltip-keys"),
    inputType("input-type"),
    pickerAccept("accept"),
    pickerDirectory("directory"),
    popupX("x"),
    popupY("y"),
    availableHeight("available-height"),
    fontSize("font-size"),
    fontWeight("font-weight"),
    fontStyle("font-style"),
    lineHeight("line-height"),
    letterSpacing("letter-spacing"),
    position("position"),
    inset("inset"),
    insetTop("inset-top"),
    insetRight("inset-right"),
    insetBottom("inset-bottom"),
    insetLeft("inset-left"),
    zIndex("z-index"),
    whiteSpace("white-space"),
    textOverflow("text-overflow"),
    overflow("overflow"),
    userSelect("user-select"),
    cursor("cursor"),
    shadow("shadow"),
    hoverBackground("hover-background"),
    hoverOpacity("hover-opacity"),
    hoverShadow("hover-shadow"),
    pressedBackground("pressed-background"),
    pressedOpacity("pressed-opacity"),
    pressedShadow("pressed-shadow"),
    focusShadow("focus-shadow"),
    focusWithinBackground("focus-within-background"),
    focusWithinBorder("focus-within-border"),
    selectedBackground("selected-background"),
    selectedShadow("selected-shadow"),
    selectedHoverShadow("selected-hover-shadow"),
    disabledOpacity("disabled-opacity"),
    widthViewport("width-viewport"),
    heightViewport("height-viewport"),
    minWidthViewport("min-width-viewport"),
    maxWidthViewport("max-width-viewport"),
    minHeightViewport("min-height-viewport"),
    maxHeightViewport("max-height-viewport"),
    fontFamily("font-family"),
    textDecoration("text-decoration"),
    listStyle("list-style"),
    flexWrap("flex-wrap"),
    hoverForeground("hover-foreground"),
    hoverBorder("hover-border"),
    transition("transition"),
    inert("inert"),
    navigateEnabled("navigate-enabled"),
    navigationKeyEnabled("navigation-key-enabled"),
    firstPaneWidth("first-pane-width"),
    gridColumnSpan("grid-column-span"),
    labelOpacity("label-opacity"),
    submitOnBlur("submit-on-blur"),
    anchorAlignmentOffset("anchor-alignment-offset"),
    anchorRect("anchor-rect"),
    resizeHandleWidth("resize-handle-width"),
    resizeHandleOffset("resize-handle-offset"),
    indicatorBorderColor("indicator-border-color"),
    checkedIndicatorBorderColor("checked-indicator-border-color"),
    collisionPadding("collision-padding"),
    lineClamp("line-clamp"),
    readOnly("read-only"),
    overscan("overscan"),
    itemExtent("item-extent"),
    virtualTotalCount("virtual-total-count"),
    virtualGeneration("virtual-generation"),
    virtualIndices("virtual-indices"),
    virtualScrollIndex("virtual-scroll-index"),
    pointerCapture("pointer-capture"),
    indeterminate("indeterminate"),
    toggleDetailEnabled("toggle-detail-enabled"),
    focusWithinEnabled("focus-within-enabled"),
    shrink("shrink"),
    virtualViewportEpoch("virtual-viewport-epoch"),
    virtualOwnerNode("virtual-owner-node"),
    virtualOwnerEpoch("virtual-owner-epoch"),
    virtualRowKeys("virtual-row-keys"),
    virtualRetentions("virtual-retentions"),
    virtualRetentionReleases("virtual-retention-releases"),
    selectionEnabled("selection-enabled"),
    selectionAnchor("selection-anchor"),
    selectionHead("selection-head"),
    editEnabled("edit-enabled"),
    iconOpacity("icon-opacity"),
    hoverIconOpacity("hover-icon-opacity"),
    pressedIconOpacity("pressed-icon-opacity"),
    layer("layer"),
    clampToOverlay("clamp-to-overlay"),
    positionDuration("position-duration"),
    positionEasing("position-easing"),
    springResponse("spring-response"),
    springDamping("spring-damping"),
    pointerDownEnabled("pointer-down-enabled"),
    scrollStartThreshold("scroll-start-threshold"),
    scrollEndThreshold("scroll-end-threshold"),
    scrollEndPin("scroll-end-pin"),
    frameEnabled("frame-enabled"),
    refreshCompletion("refresh-completion"),
    gridTemplateColumns("grid-template-columns"),
    gridTemplateRows("grid-template-rows"),
    gridRowSpan("grid-row-span"),
    flexBasis("flex-basis"),
    flexLayout("flex-layout"),
    containerQuery("container-query"),
    environmentEnabled("environment-enabled"),
    contextMenuEnabled("context-menu-enabled"),
    ;

    companion object {
        private val byWire: Map<String, LuiProperty> = entries.associateBy { it.wireName }

        fun fromWire(wire: String): LuiProperty? = byWire[wire]
    }
}

/**
 * Mirrors schema/components.json kindProperties: kinds listed here admit
 * ONLY the given kind-specific props (plus the shared/common set), instead of
 * the default "common set" behaviour for unlisted kinds. Absence means the
 * kind follows the common-property rules in the backend.
 */
object LuiSchemaMatrix {
    val webOnly: Set<String> = setOf()
    val mainCrossKinds: Set<LuiNodeKind> = setOf(LuiNodeKind.box, LuiNodeKind.breadcrumb, LuiNodeKind.button, LuiNodeKind.buttonGroup, LuiNodeKind.card, LuiNodeKind.checkbox, LuiNodeKind.column, LuiNodeKind.grid, LuiNodeKind.link, LuiNodeKind.list, LuiNodeKind.listItem, LuiNodeKind.menuItem, LuiNodeKind.pagination, LuiNodeKind.panel, LuiNodeKind.popover, LuiNodeKind.radio, LuiNodeKind.row, LuiNodeKind.tabs, LuiNodeKind.toggleGroup, LuiNodeKind.virtualList)
    val modalSurfaceKinds: Set<LuiNodeKind> = setOf(LuiNodeKind.dialog, LuiNodeKind.drawer, LuiNodeKind.sheet)
    val restrictive: Map<LuiNodeKind, Set<LuiProperty>> = mapOf(
        LuiNodeKind.accordion to setOf(LuiProperty.text, LuiProperty.selected, LuiProperty.toggleEnabled, LuiProperty.height, LuiProperty.pointerEnabled, LuiProperty.contextMenuEnabled, LuiProperty.styleClass),
        LuiNodeKind.stepper to setOf(LuiProperty.active, LuiProperty.accessibilityLabel, LuiProperty.pointerEnabled),
        LuiNodeKind.step to setOf(LuiProperty.text, LuiProperty.pointerEnabled),
        LuiNodeKind.timeline to setOf(LuiProperty.gap, LuiProperty.grow, LuiProperty.accessibilityLabel, LuiProperty.pointerEnabled),
        LuiNodeKind.timelineItem to setOf(LuiProperty.title, LuiProperty.description, LuiProperty.meta, LuiProperty.indicator, LuiProperty.icon, LuiProperty.variant, LuiProperty.connector, LuiProperty.selected, LuiProperty.pressEnabled, LuiProperty.pointerEnabled),
        LuiNodeKind.inputGroup to setOf(LuiProperty.accessibilityLabel, LuiProperty.width, LuiProperty.height, LuiProperty.minWidth, LuiProperty.grow, LuiProperty.pointerEnabled),
        LuiNodeKind.inputGroupActions to setOf(LuiProperty.gap, LuiProperty.pointerEnabled),
        LuiNodeKind.toast to setOf(LuiProperty.duration, LuiProperty.accessibilityLabel, LuiProperty.styleClass, LuiProperty.dataAttrs, LuiProperty.pointerEnabled, LuiProperty.padding, LuiProperty.paddingHorizontal, LuiProperty.paddingVertical, LuiProperty.paddingTop, LuiProperty.paddingRight, LuiProperty.paddingBottom, LuiProperty.paddingLeft, LuiProperty.margin, LuiProperty.marginHorizontal, LuiProperty.marginVertical, LuiProperty.marginTop, LuiProperty.marginRight, LuiProperty.marginBottom, LuiProperty.marginLeft),
        LuiNodeKind.toolbar to setOf(LuiProperty.height, LuiProperty.padding, LuiProperty.background, LuiProperty.borderWidth, LuiProperty.cornerRadius, LuiProperty.orientation, LuiProperty.accessibilityLabel, LuiProperty.gap, LuiProperty.styleClass, LuiProperty.dataAttrs, LuiProperty.placement, LuiProperty.pointerEnabled),
        LuiNodeKind.bottomTabs to setOf(LuiProperty.accessibilityLabel, LuiProperty.styleClass, LuiProperty.dataAttrs, LuiProperty.grow, LuiProperty.width, LuiProperty.height, LuiProperty.minWidth, LuiProperty.maxWidth, LuiProperty.minHeight, LuiProperty.maxHeight, LuiProperty.pointerEnabled),
        LuiNodeKind.bottomTab to setOf(LuiProperty.title, LuiProperty.icon, LuiProperty.selected, LuiProperty.enabled, LuiProperty.pressEnabled, LuiProperty.pointerEnabled),
        LuiNodeKind.menuTrigger to setOf(LuiProperty.text, LuiProperty.textAlignment, LuiProperty.icon, LuiProperty.iconOpacity, LuiProperty.hoverIconOpacity, LuiProperty.pressedIconOpacity, LuiProperty.accessibilityLabel, LuiProperty.enabled, LuiProperty.background, LuiProperty.foreground, LuiProperty.styleClass, LuiProperty.dataAttrs, LuiProperty.pointerEnabled),
        LuiNodeKind.listSection to setOf(LuiProperty.key, LuiProperty.separator, LuiProperty.pointerEnabled),
        LuiNodeKind.swipeActions to setOf(),
        LuiNodeKind.swipeAction to setOf(LuiProperty.text, LuiProperty.icon, LuiProperty.variant, LuiProperty.edge, LuiProperty.enabled, LuiProperty.background, LuiProperty.pressEnabled, LuiProperty.pointerEnabled),
        LuiNodeKind.filePicker to setOf(LuiProperty.request, LuiProperty.types, LuiProperty.multiple, LuiProperty.source, LuiProperty.completion, LuiProperty.pickerAccept, LuiProperty.pickerDirectory, LuiProperty.enabled, LuiProperty.appearEnabled, LuiProperty.pointerEnabled),
        LuiNodeKind.filePreview to setOf(LuiProperty.path, LuiProperty.pointerEnabled),
        LuiNodeKind.kbd to setOf(LuiProperty.text, LuiProperty.styleClass, LuiProperty.dataAttrs, LuiProperty.pointerEnabled, LuiProperty.background, LuiProperty.borderColor, LuiProperty.borderWidth, LuiProperty.cornerRadius, LuiProperty.foreground, LuiProperty.grow, LuiProperty.padding, LuiProperty.paddingHorizontal, LuiProperty.paddingVertical, LuiProperty.paddingTop, LuiProperty.paddingRight, LuiProperty.paddingBottom, LuiProperty.paddingLeft, LuiProperty.width, LuiProperty.height, LuiProperty.minWidth, LuiProperty.maxWidth, LuiProperty.minHeight, LuiProperty.maxHeight, LuiProperty.opacity, LuiProperty.fontSize, LuiProperty.fontWeight, LuiProperty.fontStyle, LuiProperty.lineHeight, LuiProperty.letterSpacing, LuiProperty.fontFamily, LuiProperty.textDecoration, LuiProperty.whiteSpace, LuiProperty.textOverflow, LuiProperty.userSelect, LuiProperty.cursor, LuiProperty.shadow, LuiProperty.hoverBackground, LuiProperty.hoverOpacity, LuiProperty.hoverShadow, LuiProperty.pressedBackground, LuiProperty.pressedOpacity, LuiProperty.pressedShadow, LuiProperty.focusShadow, LuiProperty.focusWithinBackground, LuiProperty.focusWithinBorder, LuiProperty.selectedBackground, LuiProperty.selectedShadow, LuiProperty.selectedHoverShadow, LuiProperty.disabledOpacity, LuiProperty.transition),
    )

    val extra: Map<LuiNodeKind, Set<LuiProperty>> = mapOf(
        LuiNodeKind.paint to setOf(LuiProperty.paintOps),
        LuiNodeKind.image to setOf(LuiProperty.imageFit),
        LuiNodeKind.checkbox to setOf(LuiProperty.gap, LuiProperty.labelOpacity, LuiProperty.indicatorBorderColor, LuiProperty.checkedIndicatorBorderColor),
        LuiNodeKind.radio to setOf(LuiProperty.gap, LuiProperty.labelOpacity),
        LuiNodeKind.grid to setOf(LuiProperty.main, LuiProperty.cross, LuiProperty.gridTemplateColumns, LuiProperty.gridTemplateRows, LuiProperty.containerQuery),
        LuiNodeKind.row to setOf(LuiProperty.orientation, LuiProperty.focusWithinEnabled, LuiProperty.shrink, LuiProperty.flexBasis, LuiProperty.flexLayout, LuiProperty.containerQuery),
        LuiNodeKind.column to setOf(LuiProperty.focusWithinEnabled, LuiProperty.shrink, LuiProperty.flexBasis, LuiProperty.flexLayout, LuiProperty.containerQuery),
        LuiNodeKind.listItem to setOf(LuiProperty.display),
        LuiNodeKind.dialog to setOf(LuiProperty.accessibilityLabel, LuiProperty.description, LuiProperty.background, LuiProperty.foreground, LuiProperty.borderColor, LuiProperty.borderWidth, LuiProperty.cornerRadius, LuiProperty.gap, LuiProperty.transition),
        LuiNodeKind.drawer to setOf(LuiProperty.transition),
        LuiNodeKind.sheet to setOf(LuiProperty.transition),
        LuiNodeKind.box to setOf(LuiProperty.inert, LuiProperty.focusWithinEnabled, LuiProperty.shrink, LuiProperty.flexBasis),
        LuiNodeKind.popover to setOf(LuiProperty.collisionPadding),
        LuiNodeKind.dropdownMenu to setOf(LuiProperty.collisionPadding),
        LuiNodeKind.tooltip to setOf(LuiProperty.collisionPadding),
        LuiNodeKind.switchControl to setOf(LuiProperty.foreground),
        LuiNodeKind.virtualList to setOf(LuiProperty.overscan, LuiProperty.itemExtent, LuiProperty.virtualTotalCount, LuiProperty.virtualGeneration, LuiProperty.virtualIndices, LuiProperty.virtualScrollIndex, LuiProperty.virtualOwnerNode, LuiProperty.virtualOwnerEpoch, LuiProperty.virtualRowKeys),
        LuiNodeKind.scroll to setOf(LuiProperty.virtualViewportEpoch, LuiProperty.virtualRetentions, LuiProperty.virtualRetentionReleases),
        LuiNodeKind.textField to setOf(LuiProperty.readOnly),
        LuiNodeKind.secureField to setOf(LuiProperty.readOnly),
        LuiNodeKind.input to setOf(LuiProperty.readOnly),
        LuiNodeKind.searchField to setOf(LuiProperty.readOnly),
        LuiNodeKind.textarea to setOf(LuiProperty.readOnly, LuiProperty.navigationKeyEnabled),
        LuiNodeKind.combobox to setOf(LuiProperty.readOnly),
    )
}
