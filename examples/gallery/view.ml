(* Component gallery view. Mirrors the original LG gallery:
   each component gets its own page — a direct child of the root
   column, titled by a level-2 heading — so the iOS host renders
   one master-detail row per component. *)

open Lui_protocol
open Lui_elements

let section title children : t =
  column ~gap:16 ~padding:32
    (heading ~level:`h2 ~value:title [] :: children)

let button_row children =
  row ~gap:12 ~max_width:560 ~flex_wrap:`wrap children

let noop _event = ()

let on_toggle send make checked = ignore (send (make checked))

let value_changed send make value = ignore (send (make value))

(* Layout primitives *)

let row_section : t =
  section "Row"
    [ row ~gap:12
        [ panel ~padding:12 [ text ~value:"First" [] ]
        ; panel ~padding:12 [ text ~value:"Second" [] ]
        ]
    ]

let column_section : t =
  section "Column"
    [ column ~gap:8
        [ text ~value:"First" []
        ; text ~value:"Second" []
        ]
    ]

let grid_cards () =
  List.map (fun (name, title) ->
    row ~gap:8 ~padding:12 ~cross:`center ~min_width:0
      ~background:"card" ~border_color:"border" ~border_width:1 ~corner_radius:10
      [ icon ~name ~size:`sm []
      ; text_field ~grow:1. ~min_width:0 ~padding:0 ~border_width:0
          ~label:title ~text:title [] ])
    [ `eye, "Review"; `file_text, "Plan"; `wrench, "Build"
    ; `check_circle, "Test"; `edit, "Document"; `send, "Ship" ]

let grid_section : t =
  section "Grid"
    [ grid ~columns:2 ~gap:12
        [ card ~padding:12 [ text ~value:"One" [] ]
        ; card ~padding:12 [ text ~value:"Two" [] ]
        ; card ~padding:12 [ text ~value:"Three" [] ]
        ; card ~padding:12 [ text ~value:"Four" [] ]
        ]
    ; heading ~level:`h3 ~value:"Adaptive columns" []
    ; paragraph ~value:"Edit a card, then resize the grid. Each track needs 240 points." []
    ; adaptive_grid ~min_column_width:240 ~gap:6 (grid_cards ())
    ]

let text_section : t =
  section "Text"
    [ text ~value:"A lightweight text label rendered by the native backend." []
    ]

let spacer_section : t =
  section "Spacer"
    [ row ~gap:8 ~max_width:320
        [ text ~value:"Leading" []
        ; spacer ~grow:1.0 []
        ; text ~value:"Trailing" []
        ]
    ]

(* Buttons and groups *)

let button_section model_source send : t =
  let disabled = model_source >|= Model.disabled in
  section "Button"
    [ button_row
        [ button ~variant:`outline ~text:"Toggle disabled"
            ~on_press:(press send Model.ToggleDisabled) []
        ]
    ; if_ ~test:disabled (paragraph ~value:"Controls are disabled." [])
    ; column ~gap:12
        [ button_row
            [ button ~text:"Default" ~disabled:(reactive disabled)
                ~on_press:noop []
            ; button ~variant:`primary ~icon:`download ~text:"Primary"
                ~disabled:(reactive disabled) ~on_press:noop
                ~on_long_press:(press send Model.ToggleDisabled) []
            ; button ~variant:`secondary ~text:"Secondary"
                ~disabled:(reactive disabled) ~on_press:noop []
            ]
        ; button_row
            [ button ~variant:`outline ~text:"Outline"
                ~disabled:(reactive disabled) ~on_press:noop []
            ; button ~variant:`ghost ~text:"Selected" ~selected:true
                ~disabled:(reactive disabled) ~on_press:noop []
            ; button ~variant:`destructive ~text:"Destructive"
                ~disabled:(reactive disabled) ~on_press:noop []
            ]
        ]
    ; button_row
        [ button ~size:`sm ~text:"Small" ~disabled:(reactive disabled)
            ~on_press:noop []
        ; button ~text:"Default" ~disabled:(reactive disabled)
            ~on_press:noop []
        ; button ~size:`lg ~icon:`chevron_right
            ~icon_placement:`trailing ~text:"Large"
            ~disabled:(reactive disabled) ~on_press:noop []
        ; icon_button ~size:`icon ~icon:`plus ~label:"New note"
            ~disabled:(reactive disabled) ~on_press:noop []
        ]
    ; paragraph
        ~value:"Press Primary normally; long-press it for 350 ms to toggle disabled state."
        []
    ]

let toggle_button_section model_source send : t =
  let disabled = model_source >|= Model.disabled in
  section "ToggleButton"
    [ row ~gap:12
        [ reactive
            ~equal:(fun (a : Model.t) (b : Model.t) ->
              a.Model.checked = b.Model.checked)
            (fun (m : Model.t) ->
              toggle_button ~variant:`outline ~size:`sm ~icon:`edit
                ~text:"Controlled" ~selected:m.Model.checked
                ~disabled:(reactive disabled)
                ~on_toggle:(on_toggle send (fun v -> Model.SetChecked v))
                ~on_long_press:(press send Model.ToggleDisabled) [])
            model_source
        ; toggle_button ~variant:`ghost ~text:"Rejected proposal"
            ~disabled:(reactive disabled) ~on_toggle:noop []
        ; toggle_button ~size:`icon ~icon:`check
            ~label:"Toggle approval" ~disabled:(reactive disabled)
            ~on_toggle:noop []
        ]
    ; paragraph
        ~value:"Selection follows the model. A handler that leaves the model unchanged rejects the proposal."
        []
    ]

let button_group_section model_source send : t =
  let disabled = model_source >|= Model.disabled in
  section "ButtonGroup"
    [ button_group ~label:"Document actions"
        [ button ~icon:`save ~text:"Save" ~disabled:(reactive disabled)
            ~on_press:(press send Model.ToggleDisabled) []
        ; reactive
            ~equal:(fun (a : Model.t) (b : Model.t) ->
              a.Model.checked = b.Model.checked)
            (fun (m : Model.t) ->
              toggle_button ~icon:`check ~text:"Pin"
                ~selected:m.Model.checked ~disabled:(reactive disabled)
                ~on_toggle:(on_toggle send (fun v -> Model.SetChecked v)) [])
            model_source
        ]
    ]

let glass_buttons_section model_source send : t =
  let action ?text label icon : Lui_element_combine.action =
    Lui_element_combine.Press
      { label; icon; text; on_press = press send (Model.PerformContextAction label) }
  in
  let menu_action ?text label icon menu : Lui_element_combine.action =
    Lui_element_combine.Menu { label; icon; text; menu; on_dismiss = None }
  in
  let entry name =
    dropdown_menu_item ~text:name
      ~on_press:(press send (Model.PerformContextAction name)) []
  in
  section "Glass Buttons"
    [ paragraph ~value:"A single icon-only glass button" []
    ; Lui_element_combine.buttons
        ~actions:[ action "New note" `plus ]
    ; paragraph ~value:"A single glass button with text" []
    ; Lui_element_combine.buttons
        ~actions:[ action ~text:"New note" "New note" `plus ]
    ; paragraph ~value:"Buttons sharing one glass capsule" []
    ; Lui_element_combine.buttons
        ~actions:[ action "Information" `info; action "Settings" `settings ]
    ; paragraph ~value:"Mixed text and icon actions" []
    ; Lui_element_combine.buttons
        ~actions:
          [ action ~text:"Info" "Information" `info
          ; action "Settings" `settings
          ]
    ; paragraph ~value:"A single icon-only menu action opens a native menu" []
    ; Lui_element_combine.buttons
        ~actions:
          [ menu_action "More actions" `ellipsis
              [ entry "Duplicate"; entry "Rename"; entry "Archive" ] ]
    ; paragraph ~value:"Press and menu actions share one capsule" []
    ; Lui_element_combine.buttons
        ~actions:
          [ action "New note" `plus
          ; menu_action "More actions" `ellipsis
              [ entry "Duplicate"; entry "Rename"; entry "Archive" ] ]
    ; paragraph ~value:(reactive Model.document_action model_source) []
    ]

let toggle_group_section model_source send : t =
  let disabled = model_source >|= Model.disabled in
  section "ToggleGroup"
    [ toggle_group ~label:"View options"
        [ reactive
            ~equal:(fun (a : Model.t) (b : Model.t) ->
              a.Model.checked = b.Model.checked)
            (fun (m : Model.t) ->
              toggle_button ~text:"Controlled" ~selected:m.Model.checked
                ~disabled:(reactive disabled)
                ~on_toggle:(on_toggle send (fun v -> Model.SetChecked v)) [])
            model_source
        ; toggle_button ~text:"Multi-select" ~disabled:(reactive disabled)
            ~on_toggle:noop []
        ; reactive
            ~equal:(fun (a : Model.t) (b : Model.t) ->
              a.Model.checked = b.Model.checked)
            (fun (m : Model.t) ->
              button ~variant:`outline ~text:"Action chip"
                ~selected:m.Model.checked ~disabled:(reactive disabled)
                ~on_press:(press send Model.ToggleDisabled) [])
            model_source
        ]
    ; paragraph
        ~value:"Groups own native layout and focus navigation; each child owns its event and selection state."
        []
    ]

(* Navigation *)

let breadcrumb_section send : t =
  section "Breadcrumb"
    [ breadcrumb ~label:"Component path"
        [ text ~value:"Gallery" ~foreground:"muted-foreground"
            ~on_press:(press send (Model.SelectTab "overview")) []
        ; icon ~name:`chevron_right ~size:`sm
            ~foreground:"muted-foreground" []
        ; text ~value:"Navigation" []
        ]
    ]

let pagination_section model_source send : t =
  let disabled = model_source >|= Model.disabled in
  let tab_button ~text tab =
    reactive
      ~equal:(fun (a : Model.t) (b : Model.t) ->
        a.Model.tab = b.Model.tab && a.Model.disabled = b.Model.disabled)
      (fun (m : Model.t) ->
        button ~variant:`outline ~text ~selected:(m.Model.tab = tab)
          ~disabled:m.Model.disabled
          ~on_press:(press send (Model.SelectTab tab)) [])
      model_source
  in
  section "Pagination"
    [ pagination ~label:"Gallery pages"
        [ button ~variant:`ghost ~icon:`chevron_left ~text:"Previous"
            ~disabled:(reactive disabled)
            ~on_press:(press send (Model.SelectTab "overview")) []
        ; tab_button ~text:"1" "overview"
        ; icon ~name:`ellipsis ~foreground:"muted-foreground" []
        ; tab_button ~text:"2" "activity"
        ; button ~variant:`ghost ~icon:`chevron_right
            ~icon_placement:`trailing ~text:"Next"
            ~disabled:(reactive disabled)
            ~on_press:(press send (Model.SelectTab "activity")) []
        ]
    ; paragraph
        ~value:"Pagination composes native buttons around shared model-owned selection."
        []
    ]

let tabs_buttons model_source send =
  let disabled = model_source >|= Model.disabled in
  let tab_button ~text tab =
    reactive
      ~equal:(fun (a : Model.t) (b : Model.t) -> a.Model.tab = b.Model.tab)
      (fun (m : Model.t) ->
        button ~text ~selected:(m.Model.tab = tab)
          ~disabled:(reactive disabled)
          ~on_press:(press send (Model.SelectTab tab)) [])
      model_source
  in
  [ tab_button ~text:"Overview" "overview"
  ; tab_button ~text:"Activity" "activity"
  ]

let tabs_section model_source send : t =
  section "Tabs"
    [ tabs ~label:"Workspace sections" (tabs_buttons model_source send)
    ; card ~padding:16
        [ paragraph
            ~value:(reactive Model.tab_content model_source) []
        ]
    ; tabs ~label:"Workspace sections vertical" ~orientation:`vertical
        (tabs_buttons model_source send)
    ; paragraph
        ~value:"Tabs owns layout and platform presentation; Signals own selection and content."
        []
    ]

let bottom_tabs_section model_source send : t =
  let home = model_source >|= Model.home_bottom_tab_selected in
  let search = model_source >|= Model.search_bottom_tab_selected in
  let settings = model_source >|= Model.settings_bottom_tab_selected in
  section "BottomTabs"
    [ bottom_tabs ~label:"Primary destinations"
        [ bottom_tab ~title:"Home" ~icon:`folder
            ~selected:(reactive home)
            ~on_press:(press send (Model.SelectBottomTab "home"))
            [ column ~gap:12 ~padding:20
                [ text ~style_class:"headline" ~value:"Home" []
                ; input ~label:"Draft" ~placeholder:"Retained home draft" []
                ; paragraph
                    ~value:"This input stays mounted while another destination is active."
                    []
                ]
            ]
        ; bottom_tab ~title:"Search" ~icon:`search
            ~selected:(reactive search)
            ~on_press:(press send (Model.SelectBottomTab "search"))
            [ column ~gap:12 ~padding:20
                [ text ~style_class:"headline" ~value:"Search" []
                ; paragraph
                    ~value:"Search uses the same retained destination model." []
                ]
            ]
        ; bottom_tab ~title:"Settings" ~icon:`settings
            ~selected:(reactive settings)
            ~on_press:(press send (Model.SelectBottomTab "settings"))
            [ column ~gap:12 ~padding:20
                [ text ~style_class:"headline" ~value:"Settings" []
                ; paragraph
                    ~value:"Platform chrome changes without rebuilding this page." []
                ]
            ]
        ]
    ; paragraph
        ~value:"Apple maps this component to TabView; Android maps it to Material NavigationBar."
        []
    ]

(* Status and indicators *)

let separator_section : t =
  section "Separator"
    [ paragraph ~value:"Horizontal" []
    ; separator []
    ; row ~gap:12
        [ text ~value:"Left" []
        ; separator ~orientation:`vertical []
        ; text ~value:"Right" []
        ]
    ]

let spinner_section : t =
  section "Spinner"
    [ row ~gap:16 ~cross:`center
        [ spinner ~size:`sm []
        ; spinner []
        ; spinner ~size:`lg []
        ; spinner ~size:`icon []
        ]
    ]

let icon_section : t =
  section "Icon"
    [ paragraph
        ~value:"Common actions, navigation, status, files, and media" []
    ; row ~gap:16 ~cross:`center
        [ icon ~name:`search ~size:`sm []
        ; icon ~name:`check_circle []
        ; icon ~name:`git_pull_request []
        ; icon ~name:`folder_open []
        ; icon ~name:`play []
        ; icon ~name:`settings []
        ; icon ~name:`trash ~size:`lg ~foreground:"destructive" []
        ]
    ]

(* Timers come from the application clock, so Drive and tests can pause and
   advance the simulated upload instead of waiting for it. *)
let upload_button model_source send : t =
  scoped (fun context ->
    let upload = ref None in
    let stop () =
      Option.iter Lui_clock.cancel !upload;
      upload := None
    in
    let start _event =
      stop ();
      ignore (send Model.StartUpload);
      upload :=
        Some
          (Lui_ui.every context 300. (fun () ->
             ignore (send Model.AdvanceUpload);
             if Model.progress (get model_source) >= 1.0 then stop ()))
    in
    button ~variant:`outline ~text:"Simulate upload" ~on_press:start [])

let progress_section model_source send : t =
  let progress_value = model_source >|= Model.progress in
  section "Progress"
    [ paragraph ~value:"Uploading files" []
    ; progress ~value:(reactive progress_value) ~width:280 []
    ; text ~value:(reactive Model.progress_label model_source) []
    ; button_row
        [ button ~variant:`outline ~text:"Advance progress"
            ~on_press:(press send Model.AdvanceProgress) []
        ; upload_button model_source send
        ]
    ]

let stepper_steps =
  [ step ~text:"Draft" []
  ; step ~text:"Review" []
  ; step ~text:"Ship" []
  ]

let stepper_section model_source send : t =
  let active = model_source >|= Model.active_step in
  section "Stepper"
    [ stepper ~active:(reactive active) ~label:"Release progress"
        stepper_steps
    ; button_row
        [ button ~variant:`outline ~text:"Advance stage"
            ~on_press:(press send Model.AdvanceStep) []
        ]
    ]

let step_section model_source : t =
  let active = model_source >|= Model.active_step in
  section "Step"
    [ stepper ~active:(reactive active) ~label:"Step states" stepper_steps
    ]

let timeline_section send : t =
  section "Timeline"
    [ timeline ~gap:4 ~label:"Release activity"
        [ timeline_item ~title:"Validated"
            ~description:"All platform checks passed" ~meta:{js|CI · 2m|js}
            ~icon:`check ~variant:`primary
            ~on_press:(press send Model.AdvanceStep) []
        ; timeline_item ~title:"Published"
            ~description:"Waiting for the next model action"
            ~connector:false []
        ]
    ]

let timeline_item_section send : t =
  section "TimelineItem"
    [ timeline ~gap:4 ~label:"Activity item"
        [ timeline_item ~title:"Validated"
            ~description:"One retained timeline row" ~meta:{js|CI · now|js}
            ~icon:`check ~variant:`primary ~connector:false
            ~on_press:(press send Model.AdvanceStep) []
        ]
    ; paragraph
        ~value:"TimelineItem owns its content and interaction inside Timeline." []
    ]

(* Surfaces *)

let stack_section : t =
  section "Stack"
    [ stack ~width:320 ~height:96
        [ panel ~padding:16 [ text ~value:"Stack base layer" [] ]
        ; text ~padding:16 ~value:"Overlay layer" []
        ]
    ]

let panel_section : t =
  section "Panel"
    [ panel ~padding:16
        [ column ~gap:8
            [ text ~value:"Panel" []
            ; paragraph
                ~value:"A raised overlay surface with explicit content padding." []
            ]
        ]
    ]

let card_section model_source : t =
  section "Card"
    [ card
        [ text ~role:`headline ~value:"Card" []
        ; paragraph ~value:(reactive Model.document_action model_source) []
        ; button ~text:"Save changes" ~on_press:noop []
        ]
    ; list ~style:`inset_grouped
        [ Lui.Ui.form_section ~title:"Semantic form"
            [ Lui.Ui.form_row
                (Lui.Ui.form_field ~label:"Name" ~help:"Your display name"
                   (text_field ~placeholder:"Name" []))
            ; Lui.Ui.form_row
                (Lui.Ui.hstack
                   [ text ~role:`caption ~truncate:true ~value:"Single-line caption" []
                   ; button ~text:"Save" ~on_press:noop []
                   ])
            ]
        ]
    ]

let inset_rows n =
  List.init n (fun i ->
      card ~padding:12
        [ text ~value:(Printf.sprintf "Inset demo row %d" (i + 1)) [] ])

let edge_inset_section model_source send : t =
  let checked = model_source >|= Model.checked in
  section "Edge Inset"
    [ switch_ ~text:"Show pinned bar" ~checked:(reactive checked)
        ~on_toggle:(on_toggle send (fun v -> Model.SetChecked v)) []
    ; edge_inset ~edge:`top ~background:"bar" ~max_width:560 ~height:240
        ~visible:(reactive checked)
        [ scroll ~height:200 [ list ~gap:8 ~cross:`stretch (inset_rows 12) ]
        ; row ~padding:8 ~gap:8 ~cross:`center
            [ text ~value:"Pinned top bar" []
            ; spacer []
            ; text ~value:{js|edge-inset · top|js} ~foreground:"muted-foreground" []
            ]
        ]
    ; edge_inset ~edge:`bottom ~background:"bar" ~max_width:560 ~height:180
        [ scroll ~height:150 [ list ~gap:8 ~cross:`stretch (inset_rows 10) ]
        ; row ~padding:8 ~gap:8 ~cross:`center
            [ text ~value:"Pinned bottom bar" []
            ; spacer []
            ; text ~value:{js|edge-inset · bottom|js} ~foreground:"muted-foreground" []
            ]
        ]
    ]

let overlay_section : t =
  section "Overlay"
    [ overlay ~max_width:560
        [ card ~max_width:560 ~height:160 ~padding:16
            [ column ~gap:8
                [ text ~value:{js|Base card — this content sizes the overlay|js} []
                ; paragraph
                    ~value:"Floating children do not shift this layout." []
                ]
            ]
        ; align `top_trailing
            (card ~padding:8 [ text ~value:{js|Float · top-trailing|js} [] ])
        ; align `bottom_leading
            (card ~padding:8 [ text ~value:{js|Float · bottom-leading|js} [] ])
        ]
    ]

let view_that_fits_section : t =
  section "View That Fits"
    [ paragraph
        ~value:"Widen the window for the expanded layout; shrink it below ~700pt wide for the compact fallback."
        []
    ; view_that_fits
        [ card ~width:640 ~padding:16
            [ row ~gap:8 ~cross:`center
                [ text ~value:{js|EXPANDED — wide layout|js} []
                ; spacer []
                ; text ~value:"640pt" ~foreground:"muted-foreground" []
                ]
            ]
        ; text ~value:{js|COMPACT — narrow fallback|js} []
        ]
    ]

let alert_section : t =
  section "Alert"
    [ alert ~text:"Sync paused" ~variant:`secondary
        [ paragraph ~value:"Reconnect to resume model-owned updates." [] ]
    ]

let bubble_section model_source : t =
  section "Bubble"
    [ row ~main:`end_
        [ bubble ~variant:`primary
            [ paragraph
                ~value:(reactive Model.document_action model_source) []
            ]
        ]
    ]

let status_bar_section model_source : t =
  section "StatusBar"
    [ status_bar ~value:(reactive Model.document_action model_source)
        ~text_alignment:`end_ []
    ]

let resizable_section : t =
  section "Resizable"
    [ row ~height:180
        [ resizable ~resizable_width:260 ~min_width:180 ~max_width:480
            ~padding:12 ~label:"Resizable sidebar"
            [ column
                [ text ~value:"Sidebar" ~foreground:"muted-foreground" []
                ; paragraph
                    ~value:"Drag the right edge; unrelated Signal patches keep its native width."
                    []
                ]
            ]
        ]
    ; paragraph
        ~value:"Width seeds backend-owned geometry; a changed width source explicitly resets it."
        []
    ]

let split_section model_source send : t =
  let fraction = model_source >|= Model.split_fraction in
  section "Split"
    [ split ~sizing:(reactive (fun value -> Fraction value) fraction) ~gap:8 ~height:220
        ~motion:{duration_ms = 180; easing = `standard; origin = None}
        ~label:"Gallery workspace"
        ~on_resize:(value_changed send (fun v -> Model.SetSplitFraction v))
        (panel ~min_width:96 ~padding:16
           [ column ~gap:8
               [ text ~value:"Sidebar" []
               ; paragraph
                   ~value:"Drag, use arrow keys, or adjust with assistive controls." []
               ]
           ])
        (panel ~min_width:140 ~padding:16
           [ column ~gap:8
               [ text ~value:"Content" []
               ; paragraph
                   ~value:"The shared model echoes the effective pane fraction." []
               ]
           ])
    ; paragraph
        ~value:"Exactly two retained panes share one model-owned divider fraction." []
    ]

(* Overlays *)

let dialog_section model_source send : t =
  let open_ = model_source >|= Model.dialog_open in
  section "Dialog"
    [ button_row
        [ button ~variant:`outline ~text:"Open dialog"
            ~on_press:(press send Model.OpenDialog) []
        ]
    ; paragraph
        ~value:"The same model-owned conditional drives the native modal on every host."
        []
    ; if_ ~test:open_
        (dialog ~text:"Rename note"
           ~description:"Choose a new name for this note."
           ~width:380 ~padding:24
           ~on_dismiss:(press send Model.CloseDialog)
           [ column ~gap:16
               [ input ~placeholder:"Note name" ~autofocus:true []
               ; row ~gap:8 ~main:`end_
                   [ button ~variant:`ghost ~text:"Cancel"
                       ~on_press:(press send Model.CloseDialog) []
                   ; button ~variant:`primary ~text:"Save"
                       ~on_press:(press send Model.CloseDialog) []
                   ]
               ]
           ])
    ]

let sheet_section model_source send : t =
  let open_ = model_source >|= Model.sheet_open in
  section "Sheet"
    [ button_row
        [ button ~variant:`outline ~text:"Open sheet"
            ~on_press:(press send Model.OpenSheet) []
        ]
    ; paragraph
        ~value:"Sheet uses the host platform's native modal presentation." []
    ; if_ ~test:open_
        (sheet ~title:"Share" ~height:320 ~padding:24
           ~on_dismiss:(press send Model.CloseSheet)
           [ column ~gap:12
               [ box ~height:24 []
               ; paragraph
                   ~value:"Anyone with the link can view this showcase." []
               ; input ~placeholder:"Share link" []
               ; row ~gap:8 ~main:`end_
                   [ button ~variant:`ghost ~text:"Cancel"
                       ~on_press:(press send Model.CloseSheet) []
                   ; button ~variant:`primary ~text:"Done"
                       ~on_press:(press send Model.CloseSheet) []
                   ]
               ]
           ])
    ]

(* Lists *)

let list_section : t =
  section "List"
    [ list ~gap:8 ~cross:`stretch ~max_width:480
        [ card ~padding:16 [ text ~value:"List item one" [] ]
        ; card ~padding:16 [ text ~value:"List item two" [] ]
        ; card ~padding:16 [ text ~value:"List item three" [] ]
        ]
    ]

let scroll_section : t =
  section "Scroll"
    [ scroll ~width:320 ~height:160
        [ list ~gap:8 ~cross:`stretch
            [ card ~padding:16 [ text ~value:"Scrollable item one" [] ]
            ; card ~padding:16 [ text ~value:"Scrollable item two" [] ]
            ; card ~padding:16 [ text ~value:"Scrollable item three" [] ]
            ; card ~padding:16 [ text ~value:"Scrollable item four" [] ]
            ]
        ]
    ]

let list_item_section model_source send : t =
  let report = model_source >|= Model.report_selected in
  let checklist = model_source >|= Model.checklist_selected in
  let disabled = model_source >|= Model.disabled in
  section "ListItem"
    [ list ~gap:2 ~cross:`stretch ~max_width:480
        [ list_item ~icon:`file_text ~text:"Quarterly report.md"
            ~selected:(reactive report) ~disabled:(reactive disabled)
            ~on_press:(press send (Model.SelectDocument "Quarterly report.md"))
            ~on_double_press:(press send (Model.OpenDocument "Quarterly report.md"))
            ~on_submit:(press send (Model.OpenDocument "Quarterly report.md"))
            []
        ; list_item ~selected:(reactive checklist)
            ~disabled:(reactive disabled)
            ~on_press:(press send (Model.SelectDocument "Launch checklist.md"))
            ~on_double_press:(press send (Model.OpenDocument "Launch checklist.md"))
            ~on_submit:(press send (Model.OpenDocument "Launch checklist.md"))
            [ row ~gap:8 ~cross:`center
                [ icon ~name:`check_circle ~size:`sm []
                ; text ~value:"Launch checklist.md" []
                ; spacer []
                ; text ~value:"Ready" ~foreground:"success" []
                ]
            ]
        ; list_item ~icon:`music ~text:"demo-track.wav" ~disabled:true []
        ]
    ; paragraph ~value:(reactive Model.document_action model_source) []
    ; paragraph
        ~value:"Click selects immediately; double click and Enter run the primary action without replacing a row."
        []
    ]

let context_menu_section model_source send : t =
  section "ContextMenu"
    [ list ~gap:2 ~cross:`stretch ~max_width:480
        [ list_item ~text:"Quarterly report.md"
            [ context_menu
                [ context_menu_item ~text:"Rename"
                    ~on_press:(press send (Model.PerformContextAction "Rename")) ()
                ; context_menu_separator ()
                ; context_menu_item ~text:"Archive"
                    ~disabled:(reactive Model.disabled model_source)
                    ~on_press:(press send (Model.PerformContextAction "Archive")) ()
                ]
            ]
        ]
    ; paragraph ~value:(reactive Model.document_action model_source) []
    ; paragraph
        ~value:"Right click on desktop or long press on touch platforms; the deepest retained host owns the native menu."
        []
    ]

let menu_item_section model_source send : t =
  let open_ =
    model_source >|= (fun model -> Model.open_picker model = "menuitem")
  in
  let dismiss = press send Model.ClosePicker in
  section "MenuItem"
    [ stack
        [ button ~text:"Document actions"
            ~on_press:(press send (Model.OpenPicker "menuitem")) []
        ; if_ ~test:open_
            (dropdown_menu_view
               (dropdown_menu
                  ~target:(Menu_anchor { side = `below; align = `start; offset = 6.0 })
                  ~min_width:200 ~on_dismiss:dismiss
               [ dropdown_menu_item ~text:"Rename" ~icon:`edit
                   ~on_press:(press send (Model.PerformContextAction "Rename"))
                   []
               ; dropdown_menu_submenu ~text:"Share" ~on_dismiss:dismiss
                   [ dropdown_menu_item ~text:"Copy link"
                       ~on_press:
                         (press send (Model.PerformContextAction "Copy link"))
                       []
                   ; dropdown_menu_item ~text:"Export"
                       ~on_press:
                         (press send (Model.PerformContextAction "Export")) []
                   ]
               ; dropdown_menu_item ~text:"Archive"
                   ~disabled:(reactive Model.disabled model_source)
                   ~on_press:(press send (Model.PerformContextAction "Archive"))
                   []
               ; dropdown_menu_item ~text:"Delete" ~variant:`destructive ~icon:`trash
                   ~size:`sm
                   ~on_press:(press send (Model.PerformContextAction "Delete"))
                   []
                ]))
        ]
    ; paragraph ~value:(reactive Model.document_action model_source) []
    ]

let table_section model_source send : t =
  let overview = model_source >|= Model.overview_tab_selected in
  let activity = model_source >|= Model.activity_tab_selected in
  let header_cell text_ =
    table_cell ~grow:1.0 ~size:`sm ~foreground:"muted-foreground"
      ~text:text_ []
  in
  section "Table"
    [ table ~grow:1.0 ~max_width:520
        [ table_row ~gap:8
            [ header_cell "Invoice"
            ; header_cell "Status"
            ; table_cell ~grow:1.0 ~size:`sm
                ~foreground:"muted-foreground" ~text_alignment:`end_
                ~text:"Amount" []
            ]
        ; table_row ~gap:8 ~selected:(reactive overview)
            [ table_cell ~grow:1.0 ~text:"INV-002"
                ~on_press:(press send (Model.SelectTab "overview")) []
            ; table_cell ~grow:1.0 ~text:"Pending" []
            ; table_cell ~grow:1.0 ~text_alignment:`end_ ~text:"$150.00" []
            ]
        ; table_row ~gap:8 ~selected:(reactive activity)
            [ table_cell ~grow:1.0 ~text:"INV-003"
                ~on_press:(press send (Model.SelectTab "activity")) []
            ; table_cell ~grow:1.0 ~text:"Paid" []
            ; table_cell ~grow:1.0 ~text_alignment:`end_ ~text:"$275.00" []
            ]
        ]
    ; paragraph
        ~value:"Press an invoice cell to patch only the selected retained rows." []
    ]

let table_row_section : t =
  section "TableRow"
    [ table ~grow:1.0 ~max_width:520
        [ table_row ~gap:8
            [ table_cell ~grow:1.0 ~text:"A retained row" []
            ; table_cell ~grow:1.0 ~text:"Two cells" []
            ]
        ]
    ]

let table_cell_section send : t =
  section "TableCell"
    [ table ~grow:1.0 ~max_width:520
        [ table_row ~gap:8
            [ table_cell ~grow:1.0 ~text:"Pressable cell"
                ~on_press:(press send (Model.SelectTab "overview")) []
            ]
        ]
    ]

let tree_section model_source send : t =
  let open_ = model_source >|= Model.accordion_open in
  section "Tree"
    [ tree ~gap:2 ~label:"Project files" ~max_width:480
        [ reactive_tree
            ~equal:(fun (a : Model.t) (b : Model.t) ->
              a.Model.accordion_open = b.Model.accordion_open)
            (fun (m : Model.t) ->
              tree_list_item ~role:`treeitem ~tree_level:1 ~icon:`folder_open
                ~text:"Documents" ~expanded:m.Model.accordion_open
                ~on_toggle:(on_toggle send (fun v -> Model.SetAccordionOpen v))
                ~on_press:(press send (Model.SelectDocument "Quarterly report.md"))
                [])
            model_source
        ; if_tree ~test:open_
            (tree_column ~padding_horizontal:20
               [ list_item ~role:`treeitem ~tree_level:2 ~icon:`file_text
                   ~text:"Quarterly report.md"
                   ~selected:(reactive Model.report_selected model_source)
                   ~on_press:(press send (Model.SelectDocument "Quarterly report.md"))
                   []
               ; list_item ~role:`treeitem ~tree_level:2
                   ~text:"Launch checklist.md"
                   ~selected:(reactive Model.checklist_selected model_source)
                   ~on_press:(press send (Model.SelectDocument "Launch checklist.md"))
                   []
               ])
        ]
    ; paragraph
        ~value:"Arrow keys move one native focus set; Signals own disclosure and selection."
        []
    ]

(* Media *)

let avatar_section model_source send : t =
  let image = model_source >|= Model.avatar_image in
  section "Avatar"
    [ row ~gap:12 ~cross:`center
        [ avatar ~text:"ZN" ~image:(reactive image)
            ~label:"Registered profile image" []
        ; avatar ~text:"CT" []
        ]
    ; button_row
        [ button ~variant:`outline ~text:"Toggle registered image"
            ~on_press:(press send Model.ToggleAvatarImage) []
        ]
    ; paragraph
        ~value:"The host owns image resources; changing the ImageId Signal retains the Avatar node."
        []
    ]

let image_section model_source : t =
  let resource = model_source >|= Model.media_surface in
  section "Image"
    [ image ~image:(reactive resource) ~width:160 ~height:96
        ~corner_radius:12 ~label:"Registered application icon" []
    ; paragraph ~value:"Image shares the host image registry." []
    ]

let media_surface_section model_source : t =
  let resource = model_source >|= Model.media_surface in
  section "MediaSurface"
    [ media_surface ~surface:(reactive resource) ~width:160 ~height:96
        ~corner_radius:12 ~label:"Producer-owned preview frame" []
    ; paragraph
        ~value:"MediaSurface keeps one SurfaceId while its producer replaces frames."
        []
    ]

(* Text inputs *)

let text_field_section model_source send : t =
  let value = model_source >|= Model.field_value in
  let disabled = model_source >|= Model.disabled in
  section "TextField"
    [ text_field ~text:(reactive value) ~label:"Project name"
        ~placeholder:"Project name" ~disabled:(reactive disabled)
        ~on_input:(on_input send (fun v -> Model.SetFieldValue v)) []
    ]

let input_section model_source send : t =
  let value = model_source >|= Model.field_value in
  let disabled = model_source >|= Model.disabled in
  section "Input"
    [ input ~text:(reactive value) ~label:"Email"
        ~placeholder:"you@example.com" ~disabled:(reactive disabled)
        ~on_input:(on_input send (fun v -> Model.SetFieldValue v)) []
    ]

let search_field_section model_source send : t =
  let value = model_source >|= Model.field_value in
  let disabled = model_source >|= Model.disabled in
  section "SearchField"
    [ search_field ~text:(reactive value) ~label:"Search components"
        ~placeholder:"Search components" ~disabled:(reactive disabled)
        ~on_input:(on_input send (fun v -> Model.SetFieldValue v)) []
    ]

let textarea_section model_source send : t =
  let value = model_source >|= Model.field_value in
  let disabled = model_source >|= Model.disabled in
  section "Textarea"
    [ textarea ~text:(reactive value) ~label:"Notes"
        ~placeholder:"Add notes" ~disabled:(reactive disabled)
        ~on_input:(on_input send (fun v -> Model.SetFieldValue v)) []
    ; paragraph
        ~value:"The native editor owns composition while the shared Signal retains its value."
        []
    ]

let input_group_section model_source send : t =
  let value = model_source >|= Model.field_value in
  let disabled = model_source >|= Model.disabled in
  section "InputGroup"
    [ input_group ~label:"Message composer" ~height:120 ~min_width:240
        ~actions:(input_group_actions ~gap:8
           [ button ~variant:`ghost ~icon:`plus ~text:"Attach"
               ~disabled:(reactive disabled) ~on_press:noop []
           ; spacer ~grow:1.0 []
           ; button ~variant:`primary ~icon:`send ~text:"Send"
               ~disabled:(reactive disabled) ~on_press:noop []
           ])
        (textarea ~text:(reactive value) ~placeholder:"Message the team"
           ~disabled:(reactive disabled)
           ~on_input:(on_input send (fun v -> Model.SetFieldValue v)) [])
    ; paragraph
        ~value:"The textarea and actions share one native focus surface while retaining their own nodes."
        []
    ]

let input_group_actions_section model_source send : t =
  let value = model_source >|= Model.field_value in
  let disabled = model_source >|= Model.disabled in
  section "InputGroupActions"
    [ input_group ~label:"Compact composer" ~min_width:240
        ~actions:(input_group_actions ~gap:8
           [ button ~variant:`ghost ~icon:`plus ~text:"Attach"
               ~disabled:(reactive disabled) ~on_press:noop []
           ; spacer ~grow:1.0 []
           ; button ~variant:`primary ~icon:`send ~text:"Send"
               ~disabled:(reactive disabled) ~on_press:noop []
           ])
        (textarea ~text:(reactive value) ~placeholder:"Write a reply"
           ~disabled:(reactive disabled)
           ~on_input:(on_input send (fun v -> Model.SetFieldValue v)) [])
    ]

(* Anchored overlays *)

let tooltip_section : t =
  section "Tooltip"
    [ row ~gap:16 ~cross:`center
        [ stack
            [ icon_button ~size:`icon ~icon:`edit ~label:"Edit document"
                ~variant:`outline ~on_press:noop []
            ; tooltip ~text:"Edit this document" ~anchor:`above
                ~anchor_alignment:`end_ ~anchor_offset:8.0
                ~tooltip_delay:250 []
            ]
        ; tooltip ~text:"Saved" []
        ]
    ; paragraph
        ~value:"Hover, focus, or long-press the icon to reveal the native anchored Tooltip; the second Tooltip is a static status label."
        []
    ]

let toast_section model_source send : t =
  let open_ = model_source >|= Model.toast_open in
  section "Toast"
    [ button_row
        [ button ~variant:`outline ~text:"Show notification"
            ~disabled:(reactive open_)
            ~on_press:(press send Model.ShowToasts) []
        ]
    ; if_ ~test:open_
        (toast ~duration:4000 ~label:"Draft saved"
           ~on_dismiss:(press send Model.CloseToasts)
           [ column ~gap:2
               [ text ~value:(reactive Model.toast_message model_source) []
               ; paragraph
                   ~value:(reactive Model.toast_description model_source) []
               ]
           ; button ~variant:`outline ~text:"Update notification"
               ~on_press:(press send Model.UpdateToast) []
           ; button ~variant:`ghost ~text:"Close"
               ~on_press:(press send Model.CloseToasts) []
           ])
    ; paragraph
        ~value:"Shows one notification for four seconds. Update keeps the same notification; hover or keyboard focus pauses its timer. Close it, press Escape while focused, or let it expire before showing another."
        []
    ]

let toolbar_section model_source send : t =
  let value = model_source >|= Model.field_value in
  let checked = model_source >|= Model.checked in
  section "Toolbar"
    [ toolbar ~orientation:`horizontal ~label:"Formatting" ~gap:4
        [ toolbar_button ~variant:`ghost ~text:"Bold" ~on_press:noop []
        ; toolbar_button_group ~label:"Text style"
            [ button ~variant:`ghost ~text:"Italic" ~on_press:noop []
            ; button ~variant:`ghost ~text:"Underline" ~on_press:noop []
            ]
        ; toolbar_button ~variant:`ghost ~text:"Redo" ~disabled:true ~on_press:noop []
        ; toolbar_button ~variant:`ghost ~text:"More" ~on_press:noop []
        ; toolbar_input ~text:(reactive value) ~placeholder:"Format value"
            ~label:"Format value"
            ~on_input:(on_input send (fun v -> Model.SetFieldValue v)) []
        ]
    ; toolbar ~orientation:`vertical ~label:"Insert" ~gap:4
        [ toolbar_button ~variant:`ghost ~text:"Link" ~on_press:noop []
        ; toolbar_button ~variant:`ghost ~text:"Image" ~on_press:noop []
        ; toolbar_checkbox ~text:"Locked option" ~checked:(reactive checked)
            ~disabled:true []
        ; toolbar_select ~text:(reactive value) ~placeholder:"Locked picker"
            ~disabled:true []
        ; toolbar_input ~text:(reactive value) ~label:"Locked input"
            ~disabled:true []
        ]
    ; paragraph
        ~value:"Toolbar composes ordinary controls and owns only orientation-aware roving focus."
        []
    ]

let accordion_section model_source send : t =
  let open_ = model_source >|= Model.accordion_open in
  section "Accordion"
    [ accordion ~title:"Do collapsed children stay retained?"
        ~selected:(reactive open_)
        ~on_toggle:(on_toggle send (fun v -> Model.SetAccordionOpen v))
        [ paragraph
            ~value:"Yes. The native disclosure hides this content while LUI preserves its node identity."
            []
        ]
    ; paragraph
        ~value:"The shared Signal owns expansion while each backend uses its native disclosure widget."
        []
    ]

(* Pickers and menus *)

let environment_menu model_source send : t =
  let disabled = model_source >|= Model.disabled in
  let dismiss = press send Model.ClosePicker in
  let production_selected = model_source >|= Model.production_selected in
  let staging_selected = model_source >|= Model.staging_selected in
  dropdown_menu_view
    (dropdown_menu
       ~target:(Menu_anchor { side = `below; align = `stretch; offset = 6.0 })
       ~min_width:200 ~on_dismiss:dismiss
    [ dropdown_menu_item ~text:"Production" ~selected:(reactive production_selected)
        ~disabled:(reactive disabled)
        ~on_press:(press send (Model.SelectEnvironment "Production")) []
    ; dropdown_menu_item ~text:"Staging" ~selected:(reactive staging_selected)
        ~disabled:(reactive disabled)
        ~on_press:(press send (Model.SelectEnvironment "Staging")) []
    ; dropdown_menu_submenu ~text:"More environments" ~disabled:(reactive disabled)
        ~on_dismiss:dismiss
        [ dropdown_menu_item ~text:"Production region"
            ~selected:(reactive production_selected)
            ~on_press:(press send (Model.SelectEnvironment "Production")) []
        ; dropdown_menu_item ~text:"Staging region"
            ~selected:(reactive staging_selected)
            ~on_press:(press send (Model.SelectEnvironment "Staging")) []
        ]
    ; dropdown_menu_item ~text:"Development" ~disabled:true []
    ])

let select_section model_source send : t =
  let environment = model_source >|= Model.environment in
  let open_ = model_source >|= Model.select_open in
  let disabled = model_source >|= Model.disabled in
  section "Select"
    [ stack
        [ select ~text:(reactive environment)
            ~disabled:(reactive disabled)
            ~on_press:(press send (Model.OpenPicker "select"))
            ~on_dismiss:(press send Model.ClosePicker) []
        ; if_ ~test:open_ (environment_menu model_source send)
        ]
    ; paragraph ~value:"Select opens a model-owned retained menu segment." []
    ]

let combobox_section model_source send : t =
  let query = model_source >|= Model.picker_query in
  let open_ = model_source >|= Model.combobox_open in
  let dismiss = press send Model.ClosePicker in
  section "Combobox"
    [ stack
        [ combobox ~text:(reactive query) ~placeholder:"Search environments"
            ~disabled:(reactive Model.disabled model_source)
            ~on_input:(on_input send (fun v -> Model.SetPickerQuery v))
            ~on_submit:(press send Model.CommitPickerQuery)
            ~on_press:(press send (Model.OpenPicker "combobox"))
            ~on_dismiss:dismiss []
        ; if_ ~test:open_
            (dropdown_menu_view
               (dropdown_menu
                  ~target:(Menu_anchor { side = `below; align = `stretch; offset = 6.0 })
                  ~min_width:200 ~on_dismiss:dismiss
               [ if_dropdown_menu_item ~test:(reactive Model.production_visible model_source)
                   (dropdown_menu_item ~text:"Production" ~icon:`check
                      ~disabled:(reactive Model.disabled model_source)
                      ~on_press:(press send (Model.SelectEnvironment "Production")) [])
               ; if_dropdown_menu_item ~test:(reactive Model.staging_visible model_source)
                   (dropdown_menu_item ~text:"Staging"
                      ~disabled:(reactive Model.disabled model_source)
                      ~on_press:(press send (Model.SelectEnvironment "Staging")) [])
                ]))
        ]
    ; row ~gap:8 ~cross:`center
        [ text ~value:"Shared query:" []
        ; text ~value:(reactive query)
            ~style_class:"lui-combobox-query-value" []
        ]
    ; paragraph
        ~value:"Signals filter the retained options while the native input keeps focus and identity."
        []
    ]

let dropdown_menu_section model_source send : t =
  let open_ = model_source >|= (fun model -> Model.open_picker model = "dropdown") in
  section "DropdownMenu"
    [ stack
        [ button ~text:"Choose environment"
            ~on_press:(press send (Model.OpenPicker "dropdown")) []
        ; if_ ~test:open_ (environment_menu model_source send)
        ]
    ; paragraph
        ~value:(reactive (fun model -> "Environment: " ^ Model.environment model)
                  model_source) []
    ; paragraph
        ~value:"DropdownMenu retains its MenuItem children while the host owns presentation."
        []
    ]

(* Toggles *)

let checkbox_section model_source send : t =
  let checked = model_source >|= Model.checked in
  let disabled = model_source >|= Model.disabled in
  section "Checkbox"
    [ checkbox ~text:"Enable notifications" ~checked:(reactive checked)
        ~disabled:(reactive disabled)
        ~on_toggle:(on_toggle send (fun v -> Model.SetChecked v)) []
    ; paragraph ~value:"Checkbox patches its retained native state in place." []
    ]

let switch_section model_source send : t =
  let checked = model_source >|= Model.checked in
  let disabled = model_source >|= Model.disabled in
  section "Switch"
    [ switch_ ~text:"Background sync" ~checked:(reactive checked)
        ~disabled:(reactive disabled)
        ~on_toggle:(on_toggle send (fun v -> Model.SetChecked v)) []
    ; paragraph ~value:"Switch shares the same model-owned Signal." []
    ]

let toggle_section model_source send : t =
  let checked = model_source >|= Model.checked in
  let disabled = model_source >|= Model.disabled in
  section "Toggle"
    [ toggle ~text:"Bold formatting" ~checked:(reactive checked)
        ~disabled:(reactive disabled)
        ~on_toggle:(on_toggle send (fun v -> Model.SetChecked v)) []
    ]

let radio_group_section model_source send : t =
  let comfortable = model_source >|= Model.density_comfortable in
  let compact = model_source >|= Model.density_compact in
  let disabled = model_source >|= Model.disabled in
  section "RadioGroup"
    [ radio_group ~label:"Content density"
        [ radio ~text:"Comfortable" ~checked:(reactive comfortable)
            ~disabled:(reactive disabled)
            ~on_change:(press send (Model.SetDensity "comfortable")) []
        ; radio ~text:"Compact" ~checked:(reactive compact)
            ~disabled:(reactive disabled)
            ~on_change:(press send (Model.SetDensity "compact")) []
        ]
    ]

let radio_section model_source send : t =
  let comfortable = model_source >|= Model.density_comfortable in
  let compact = model_source >|= Model.density_compact in
  let disabled = model_source >|= Model.disabled in
  section "Radio"
    [ radio_group ~label:"Individual radio choices"
        [ radio ~text:"Comfortable" ~checked:(reactive comfortable)
            ~disabled:(reactive disabled)
            ~on_change:(press send (Model.SetDensity "comfortable")) []
        ; radio ~text:"Compact" ~checked:(reactive compact)
            ~disabled:(reactive disabled)
            ~on_change:(press send (Model.SetDensity "compact")) []
        ]
    ]

let slider_section model_source send : t =
  let volume = model_source >|= Model.volume in
  let disabled = model_source >|= Model.disabled in
  section "Slider"
    [ paragraph ~value:(reactive Model.volume_label model_source) []
    ; slider ~value:(reactive volume) ~label:"Volume"
        ~disabled:(reactive disabled)
        ~on_change:(value_changed send (fun v -> Model.SetVolume v)) []
    ; paragraph
        ~value:"The model-owned Signal patches the retained native slider." []
    ]

(* 1:1 app replicas — stock lui APIs only. Visual reference: the iOS
   Spotify and YouTube home screens. *)

let spotify_bg = "#121212"

let spotify_card = "#282828"

let spotify_muted = "#b3b3b3"

let art_tile ~size ~bg : t =
  column ~width:size ~height:size ~padding:0 ~corner_radius:4 ~background:bg
    ~main:`center ~cross:`center
    [ icon ~name:`music ~foreground:"#ffffff" ~size:`lg [] ]

let initial_avatar initial bg : t =
  avatar ~text:initial ~background:bg ~foreground:"#ffffff" ~width:32
    ~height:32 []

let spotify_recent_card title bg : t =
  card ~padding:0 ~corner_radius:4 ~background:spotify_card ~height:56 ~grow:1.0
    [ row ~gap:10 ~cross:`center
        [ column ~width:56 ~height:56 ~corner_radius:4 ~padding:0 ~background:bg
            ~main:`center ~cross:`center
            [ icon ~name:`music ~foreground:"#ffffff" [] ]
        ; text ~value:title ~foreground:"#ffffff" ~style_class:"subheadline" []
        ]
    ]

let spotify_mix_card title subtitle bg : t =
  card ~padding:0 ~corner_radius:6 ~width:112 ~background:"#181818"
    [ column ~gap:8
        [ column ~width:96 ~height:112 ~corner_radius:6 ~padding:0 ~background:bg
            ~main:`center ~cross:`center
            [ icon ~name:`music ~foreground:"#ffffff" ~size:`lg [] ]
        ; column ~gap:2 ~padding_horizontal:8 ~padding_vertical:4
            [ text ~value:title ~foreground:"#ffffff" ~style_class:"subheadline" []
            ; text ~value:subtitle ~foreground:spotify_muted ~style_class:"caption" []
            ]
        ]
    ]

let spotify_shelf title cards : t =
  column ~gap:8 ~padding_horizontal:16
    [ text ~value:title ~foreground:"#ffffff" ~style_class:"headline" []
    ; row ~gap:12 cards
    ]

let spotify_home : t =
  column ~gap:20 ~background:spotify_bg ~padding_vertical:12
    [ row ~gap:16 ~padding_horizontal:16 ~cross:`center
        [ initial_avatar "T" "#5b4ec4"
        ; text ~value:"Good evening" ~foreground:"#ffffff" ~style_class:"headline" []
        ; spacer ~grow:1.0 []
        ; icon ~name:`clock ~foreground:"#ffffff" []
        ; icon ~name:`settings ~foreground:"#ffffff" []
        ]
    ; grid ~columns:2 ~gap:8 ~padding_horizontal:16
        [ spotify_recent_card "Daily Mix 01" "#4f7ec9"
        ; spotify_recent_card "Discover Weekly" "#2e8b8b"
        ; spotify_recent_card "Focus Flow" "#b45f9e"
        ; spotify_recent_card "Release Radar" "#7a6ac9"
        ; spotify_recent_card "Evening Acoustic" "#c9773f"
        ; spotify_recent_card "Top Hits 2026" "#3f8f5f"
        ]
    ; spotify_shelf "Your top mixes"
        [ spotify_mix_card "Daily Mix 01" {js|Bonobo, Róisín Murphy|js} "#4f7ec9"
        ; spotify_mix_card "Daily Mix 02" "Khruangbin, Air" "#b45f9e"
        ; spotify_mix_card "Chill Mix" "Tycho, Boards of Canada" "#2e8b8b"
        ]
    ; spotify_shelf "Made for you"
        [ spotify_mix_card "Discover Weekly" "Your weekly mixtape" "#2e8b8b"
        ; spotify_mix_card "Release Radar" "New releases" "#7a6ac9"
        ; spotify_mix_card "Repeat Rewind" "Tracks on repeat" "#c9773f"
        ]
    ]

let spotify_player_bar : t =
  card ~padding:8 ~corner_radius:8 ~background:"#333333"
    [ row ~gap:10 ~cross:`center
        [ art_tile ~size:40 ~bg:"#4f7ec9"
        ; column ~gap:2
            [ text ~value:"Sunset Lover" ~foreground:"#ffffff"
                ~style_class:"subheadline" []
            ; text ~value:"Petit Biscuit" ~foreground:spotify_muted
                ~style_class:"caption" []
            ]
        ; spacer ~grow:1.0 []
        ; icon ~name:`volume ~foreground:"#ffffff" []
        ; icon ~name:`play ~foreground:"#ffffff" ~size:`lg []
        ]
    ]

let spotify_section : t =
  column ~gap:0 ~padding:0
    [ heading ~level:`h2 ~value:"Spotify" []
    ; bottom_tabs ~label:"Spotify"
        [ bottom_tab ~title:"Home" ~icon:`music ~selected:true ~on_press:noop
            [ column ~gap:8 ~background:spotify_bg
                [ spotify_home
                ; column ~padding_horizontal:8 ~background:spotify_bg
                    [ spotify_player_bar ]
                ]
            ]
        ; bottom_tab ~title:"Search" ~icon:`search ~on_press:noop
            [ column ~padding:32 ~background:spotify_bg ~grow:1.0
                [ text ~value:"Search" ~foreground:"#ffffff" ~style_class:"headline" [] ]
            ]
        ; bottom_tab ~title:"Your Library" ~icon:`folder ~on_press:noop
            [ column ~padding:32 ~background:spotify_bg ~grow:1.0
                [ text ~value:"Your Library" ~foreground:"#ffffff"
                    ~style_class:"headline" []
                ]
            ]
        ]
    ]

let youtube_dark = "#0f0f0f"

let youtube_muted = "#606060"

let youtube_chip label selected : t =
  if selected then
    box ~padding_horizontal:10 ~padding_vertical:6 ~corner_radius:8
      ~background:youtube_dark
      [ text ~value:label ~foreground:"#ffffff" ~style_class:"subheadline" [] ]
  else
    box ~padding_horizontal:10 ~padding_vertical:6 ~corner_radius:8
      ~background:"#f2f2f2"
      [ text ~value:label ~foreground:youtube_dark
          ~style_class:"subheadline single-line" [] ]

let youtube_video title meta bg : t =
  column ~gap:8
    [ column ~padding:0 ~corner_radius:12 ~height:200 ~background:bg
        ~container_relative_frame:`horizontal ~main:`center
        [ row ~main:`center ~container_relative_frame:`horizontal
            [ icon ~name:`play ~foreground:"#ffffff" ~size:`lg [] ]
        ]
    ; row ~gap:12 ~cross:`start ~padding_horizontal:12
        [ initial_avatar "L" "#7755aa"
        ; column ~gap:2 ~grow:1.0
            [ text ~value:title ~foreground:youtube_dark ~style_class:"subheadline" []
            ; text ~value:meta ~foreground:youtube_muted ~style_class:"caption" []
            ]
        ; icon ~name:`ellipsis ~foreground:youtube_dark []
        ]
    ]

let youtube_home : t =
  column ~gap:14 ~background:"#ffffff" ~padding_vertical:8
    [ row ~gap:10 ~padding_horizontal:16 ~cross:`center
        [ icon ~name:`play ~foreground:"#ff0000" []
        ; text ~value:"YouTube" ~foreground:youtube_dark ~style_class:"headline" []
        ; spacer ~grow:1.0 []
        ; icon ~name:`external_link ~foreground:youtube_dark []
        ; icon ~name:`clock ~foreground:youtube_dark []
        ; icon ~name:`search ~foreground:youtube_dark []
        ; initial_avatar "T" "#2e8b8b"
        ]
    ; scroll ~orientation:`horizontal ~gap:8 ~padding_horizontal:16
        [ youtube_chip "All" true
        ; youtube_chip "Music" false
        ; youtube_chip "Gaming" false
        ; youtube_chip "Mixes" false
        ; youtube_chip "Live" false
        ; youtube_chip "Podcasts" false
        ]
    ; youtube_video "OCaml multicore domains, explained"
        {js|Logseq · 24K views · 3 days ago|js} "#8a4f3f"
    ; youtube_video "Building a music app in 10 minutes"
        {js|Devin · 182K views · 1 week ago|js} "#3f5f8a"
    ; youtube_video "Lo-fi beats to ship PRs to"
        {js|chill.fm · 1.1M views · 2 months ago|js} "#4f8a5f"
    ]

let youtube_section : t =
  column ~gap:0 ~padding:0
    [ heading ~level:`h2 ~value:"YouTube" []
    ; bottom_tabs ~label:"YouTube"
        [ bottom_tab ~title:"Home" ~icon:`play ~selected:true ~on_press:noop
            [ column ~background:"#ffffff" [ youtube_home ] ]
        ; bottom_tab ~title:"Shorts" ~icon:`refresh_cw ~on_press:noop
            [ column ~padding:32 ~background:"#ffffff" ~grow:1.0
                [ text ~value:"Shorts" ~foreground:youtube_dark
                    ~style_class:"headline" []
                ]
            ]
        ; bottom_tab ~title:"Create" ~icon:`plus ~on_press:noop
            [ column ~padding:32 ~background:"#ffffff" ~grow:1.0
                [ text ~value:"Create" ~foreground:youtube_dark
                    ~style_class:"headline" []
                ]
            ]
        ; bottom_tab ~title:"Subscriptions" ~icon:`folder ~on_press:noop
            [ column ~padding:32 ~background:"#ffffff" ~grow:1.0
                [ text ~value:"Subscriptions" ~foreground:youtube_dark
                    ~style_class:"headline" []
                ]
            ]
        ; bottom_tab ~title:"You" ~icon:`circle_dot ~on_press:noop
            [ column ~padding:32 ~background:"#ffffff" ~grow:1.0
                [ text ~value:"You" ~foreground:youtube_dark ~style_class:"headline" [] ]
            ]
        ]
    ]

(* Native extensions: mounted through the raw Lui_ui bridge so the
   section stays a plain gallery page on every other platform. *)

let native_extension_section : t =
  custom (fun context parent ->
    let page =
      column ~gap:16 ~padding:32
        [ heading ~level:`h2 ~value:"NativeExtension" []
        ; paragraph
            ~value:"apple-map renders a real MapKit map; its marker children stay retained."
            []
        ]
    in
    let page_id = mount context ?parent page in
    (match Lui_ui.host context with
     | Lui_protocol.WebHost ->
         ignore
           (mount context ~parent:page_id
              (column ~gap:16
                 [ label ~value:"Map" []
                 ; Extension_schemas.simulator_map ~label:"Map of San Francisco"
                     ~latitude:37.7793 ~longitude:(-122.4193) ~latitude_delta:0.08
                     ~longitude_delta:0.08 ~on_region_change:(fun _ -> ())
                     [
                       Extension_schemas.simulator_map_marker ~title:"San Francisco"
                         ~latitude:37.7793 ~longitude:(-122.4193) ();
                     ]
                 ; label ~value:"Camera" []
                 ; Extension_schemas.simulator_camera ~label:"Back camera preview"
                     ~facing:"environment" ~on_state_change:(fun _ -> ())
                     ();
                 ]))
     | _ ->
         ignore
           (mount context ~parent:page_id
              (Extension_schemas.apple_map ~latitude:37.3349 ~longitude:(-122.0090)
                 ~latitude_delta:0.02 ~longitude_delta:0.02
                 [
                   Extension_schemas.apple_map_marker ~title:"Apple Park"
                     ~latitude:37.3349 ~longitude:(-122.0090) ();
                 ])));
    page_id)

let split_panes_section model_source send : t =
  let pane_body (tab : Lui_split.Model.tab) =
    column ~gap:8 ~padding:16
      [ text ~value:tab.Lui_split.Model.tab_title []
      ; paragraph ~value:"Tab bodies stay mounted per tab; selection, splits,
          edge drops and shortcuts dispatch through the shared model." []
      ]
  in
  section "Split Panes (extension)"
    [ paragraph
        ~value:"Bonsplit-style tabbed panes: LUISplit.register renders them
          natively with drag-to-reorder, edge-drop splits and keyboard
          navigation."
        []
    ; reactive
        ~equal:(fun (a : Model.t) (b : Model.t) ->
          a.Model.split_panes == b.Model.split_panes)
        (fun (m : Model.t) ->
          Lui_split.Model.render
            ~build:(fun tab -> [ pane_body tab ])
            ~dispatch:(fun action -> ignore (send (Model.SplitPanes action)))
            m.Model.split_panes)
        model_source
    ]

let tweak_paragraph : t =
  custom (fun context parent ->
    let node = Lui_ui.platform_tweak context "gallery-accent" in
    ignore
      (mount context ~parent:node
         (paragraph
            ~value:"A registered platform tweak wraps exactly one retained child."
            []));
    Lui_elements.attach context parent node;
    node)

let tweak_section : t = section "Tweaks" [ tweak_paragraph ]

(* Composite components (lui_element_combine): generic layouts built
   purely from primitives — composer, banners, settings rows, sidebar. *)

let combine_section ?(picker_available = false) model_source send : t =
  let open Lui_element_combine in
  let dialog_open_ = model_source >|= Model.combine_dialog_open in
  let sheet_open_ = model_source >|= Model.combine_sheet_open in
  let field_value_ = model_source >|= Model.field_value in
  let checked_ = model_source >|= Model.checked in
  let suggestions =
    model_source
    >|= fun m ->
      let q = String.lowercase_ascii m.Model.field_value in
      List.filter
        (fun name ->
           q = ""
           || (let hay = String.lowercase_ascii name in
               let qlen = String.length q in
               let hlen = String.length hay in
               let rec go i =
                 i <= hlen - qlen
                 && (String.sub hay i qlen = q || go (i + 1))
               in
               qlen <= hlen && go 0))
        [ "Production"; "Staging"; "Development"; "Preview" ]
  in
  section "Combine"
    [ section_heading ~icon:`settings ~title:"WORKSPACE" ()
    ; breadcrumb_trail
        ~items:[ "Home", noop; "Docs", noop; "README", noop ] ()
    ; settings_section ~title:"Preferences"
        ~rows:
          [ settings_row ~label:"Account" ~icon:`settings ~on_press:noop ()
          ; labeled_row ~label:"Sync status" ~value:"Synced" ()
          ; toggle_row ~label:"Notifications" ~checked_signal:checked_
              ~on_toggle:(on_toggle send (fun v -> Model.SetChecked v)) ()
          ]
        ()
    ; feedback_banner ~kind:`error ~message:"Sync failed - retrying in 5s" ()
    ; feedback_banner ~kind:`info ~message:"All changes saved" ()
    ; loading ~message:"Loading blocks..." ()
    ; box ~height:96
        [ loading ~message:"Loading page..." ~centered:true () ]
    ; empty_state ~icon:`search ~title:"No results"
        ~description:"Try a different search or clear the filters."
        ~actions:[ button ~variant:`secondary ~text:"Clear filters"
                     ~on_press:noop [] ]
        ()
    ; action_toolbar
        ~items:
          [ toolbar_item ~label:"Edit" ~icon:`edit ~on_press:noop ()
          ; toolbar_item ~label:"Copy" ~icon:`copy ~on_press:noop ()
          ; toolbar_item ~label:"Trash" ~icon:`trash ~on_press:noop ()
          ; toolbar_item ~label:"Open" ~icon:`external_link ~on_press:noop ()
          ]
        ()
    ; composer ~placeholder:"Capture"
        ~attachments_visible_signal:(reactive (fun m -> m.Model.composer_files <> []) model_source)
        ~attachments:(row ~gap:8
          [ reactive (fun m -> row ~gap:8 (List.map
              (fun (file : Lui_picked_files.file) ->
                composer_attachment ~key:file.path ~path:file.path
                  ~title:file.name ~file_type:file.content_type
                  ~disabled:(m.Model.composer_request <> m.Model.composer_completion)
                  ~on_remove:(press send (Model.ComposerRemove file.path)) ())
              m.Model.composer_files)) model_source ])
        ~feedback:(text ~foreground:"muted-foreground"
          ~value:(reactive (fun m -> m.Model.composer_feedback) model_source) [])
        ~text_signal:field_value_
        ~on_input:(on_input send (fun v -> Model.SetFieldValue v))
        ~actions:
          [ icon_button ~variant:`ghost ~icon:`plus ~width:44 ~height:44
              ~label:"Add attachment" ~accessibility_identifier:"button.attachment"
              ~disabled:(reactive (fun m -> not picker_available || m.Model.composer_request <> m.Model.composer_completion) model_source)
              ~on_press:(press send (Model.ComposerRequest `files)) []
          ; button ~variant:`ghost ~text:"Photos" ~width:64 ~height:44
              ~label:"Add photos" ~accessibility_identifier:"button.photos"
              ~disabled:(reactive (fun m -> not picker_available || m.Model.composer_request <> m.Model.composer_completion) model_source)
              ~on_press:(press send (Model.ComposerRequest `photos)) []
          ]
        ~send_disabled_signal:(reactive (fun m ->
          (m.Model.field_value = "" && m.Model.composer_files = [])
          || m.Model.composer_request <> m.Model.composer_completion) model_source)
        ~on_send:(press send Model.ComposerSend) ()
    ; (if not picker_available then
        text ~foreground:"muted-foreground" ~style_class:"caption"
          ~value:"This demo imports files and photos on the Apple host. Other hosts can supply their own attachment actions." []
        else reactive ~equal:(fun a b -> a.Model.composer_request = b.Model.composer_request
        && a.Model.composer_completion = b.Model.composer_completion
        && a.Model.composer_source = b.Model.composer_source)
        (fun m -> file_picker ~source:m.Model.composer_source ~multiple:true
          ~accessibility_identifier:"picker.composer"
          ~request:(`Int m.Model.composer_request)
          ~completion:(`Int m.Model.composer_completion)
          ~on_picked:(fun payload ->
              (match Lui_picked_files.decode payload with
               | Ok batch -> ignore (send (Model.ComposerPicked batch))
               | Error _ -> ignore (send Model.ComposerCancelled)))
          ~on_dismiss:(press send Model.ComposerCancelled) []) model_source)
    ; composer_collapsed ~label:"Capture" ~icon:`plus ~on_press:noop ()
    ; suggestion_list ~source:suggestions ~item_key:(fun s -> s)
        ~label:(fun s -> s)
        ~icon:(fun _ -> `file_text)
        ~on_select:(fun item _ -> ignore (send (Model.SelectEnvironment item)))
        ()
    ; button_row
        [ button ~variant:`outline ~text:"Open confirm dialog"
            ~on_press:(press send Model.OpenCombineDialog) []
        ; button ~variant:`outline ~text:"Open form sheet"
            ~on_press:(press send Model.OpenCombineSheet) []
        ]
    ; if_ ~test:dialog_open_
        (confirm_dialog ~title:"Delete note?"
           ~message:"This cannot be undone." ~destructive:true
           ~on_dismiss:(press send Model.CloseCombineDialog)
           ~on_confirm:(press send Model.CloseCombineDialog) ())
    ; if_ ~test:sheet_open_
        (form_sheet ~title:"New page"
           ~content:
             [ input ~placeholder:"Page title"
                 ~text_signal:(reactive Model.field_value model_source)
                 ~on_input:(on_input send (fun v -> Model.SetFieldValue v)) []
             ; toggle_row ~label:"Add to favorites"
                 ~checked_signal:(reactive Model.checked model_source)
                 ~on_toggle:(on_toggle send (fun v -> Model.SetChecked v)) ()
             ]
           ~cancel:("Cancel", press send Model.CloseCombineSheet)
           ~confirm:("Create", press send Model.CloseCombineSheet)
           ~on_dismiss:(press send Model.CloseCombineSheet) ())
    ]

let combine_sidebar_section model_source send : t =
  let open Lui_element_combine in
  let menu_open_ = model_source >|= Model.combine_menu_open in
  let selected label = model_source >|= (fun model -> Model.document model = label) in
  let choose label event =
    press send (Model.SelectDocument label) event;
    press send Model.CloseCombineMenu event
  in
  let item ?icon label =
    nav_item ~label ?icon ~selected_signal:(selected label)
      ~on_press:(press send (Model.SelectDocument label)) ()
  in
  section "Sidebar"
    [ sidebar
        ~header:
          (menu_button ~label:"Logseq Docs" ~icon:`folder_open
             ~open_:menu_open_
             ~menu:
               [ check_menu_item ~label:"Personal"
                   ~checked_signal:(selected "Personal") ~on_press:(choose "Personal") ()
               ; check_menu_item ~label:"Work"
                   ~checked_signal:(selected "Work") ~on_press:(choose "Work") ()
               ; dropdown_menu_item ~text:"Add workspace" ~on_press:(choose "New workspace") []
               ]
             ~on_dismiss:(press send Model.CloseCombineMenu)
             ~on_press:(press send Model.OpenCombineMenu) ())
        ~items:
          [ item ~icon:`menu "Home"
          ; item ~icon:`search "Search"
          ]
        ~sections:
          [ sidebar_section ~title:"PAGES"
              ~items:
                [ item "Getting started"
                ; item "Changelog"
                ]
              ()
          ; sidebar_section ~title:"FAVORITES"
              ~items:
                [ item ~icon:`file_text "Quarterly report"
                ; item ~icon:`check_circle "Launch checklist"
                ]
              ()
          ]
        ()
    ; paragraph ~value:(reactive (fun m -> "Current: " ^ Model.document m)
                          model_source) []
    ]


(* Milestone 8 macro demos: small self-contained apps embedded as
   gallery pages. Everything below goes through the public Lui_elements
   surface — no store, layout, patch or renderer type appears. *)

let counter_section model_source send : t =
  section "Counter"
    [ text
        ~value:(reactive (fun (m : Model.t) -> Printf.sprintf "count=%d" m.Model.count)
                  model_source)
        []
    ; row ~gap:8
        [ button ~text:"-" ~on_press:(press send Model.CounterDecrement) []
        ; button ~text:"+" ~on_press:(press send Model.CounterIncrement) []
        ; button ~variant:`outline ~text:"Reset"
            ~on_press:(press send Model.CounterReset) []
        ]
    ]

let todo_row send item_source : t =
  let item = sample item_source in
  row ~gap:8 ~cross:`center
    [ text ~grow:1.
        ~value:(reactive
                  (fun (i : Model.todo_item) ->
                     (if i.Model.todo_done then "[x] " else "[ ] ")
                     ^ i.Model.todo_title)
                  item_source)
        []
    ; button ~size:`sm
        ~text:(reactive
                 (fun (i : Model.todo_item) ->
                    if i.Model.todo_done then "Undo" else "Done")
                 item_source)
        ~on_press:(press send (Model.ToggleTodo item.Model.todo_id)) []
    ; button ~variant:`outline ~size:`sm ~text:"Up"
        ~on_press:(press send (Model.MoveTodoUp item.Model.todo_id)) []
    ; button ~variant:`destructive ~size:`sm ~text:"Delete"
        ~on_press:(press send (Model.DeleteTodo item.Model.todo_id)) []
    ]

let todos_section model_source send : t =
  section "Todo List"
    [ row ~gap:8
        [ text_field ~grow:1.
            ~text:(reactive Model.todo_draft model_source)
            ~placeholder:"What needs to be done?" ~label:"New todo"
            ~on_input:(on_input send (fun draft -> Model.SetTodoDraft draft))
            ~on_submit:(press send Model.AddTodo) []
        ; button ~text:"Add" ~on_press:(press send Model.AddTodo) []
        ]
    ; keyed
        ~source:(reactive Model.todo_items model_source)
        ~key:(fun (i : Model.todo_item) -> i.Model.todo_id)
        ~cmp:Int.compare
        ~mount:(todo_row send)
    ; text
        ~value:(reactive Model.todo_summary model_source)
        []
    ]

let block_row _send item_source : t =
  row ~gap:8 ~height:20 ~cross:`center
    [ text ~value:{js|•|js} []
    ; text
        ~value:(reactive (fun (b : Model.block) -> b.Model.block_text)
                  item_source)
        []
    ]

let blocks_section model_source send : t =
  section "10k Blocks"
    [ paragraph
        ~value:("A keyed outliner-style list. Load mounts 10,000 blocks; \
                Edit rewrites one block's text and Insert splices a sibling \
                mid-list " ^ {js|— both exercise the incremental patch path.|js})
        []
    ; row ~gap:8
        [ reactive
            ~equal:(fun (a : Model.t) (b : Model.t) ->
              (a.Model.blocks = []) = (b.Model.blocks = []))
            (fun (m : Model.t) ->
               if m.Model.blocks = [] then
                 button ~text:"Load 10k blocks"
                   ~on_press:(press send Model.LoadBlocks) []
               else
                 button ~variant:`destructive ~text:"Clear"
                   ~on_press:(press send Model.ClearBlocks) [])
            model_source
        ; button ~variant:`outline ~text:"Edit middle"
            ~on_press:(press send Model.EditBlock) []
        ; button ~variant:`outline ~text:"Insert"
            ~on_press:(press send Model.InsertBlock) []
        ]
    ; text ~value:(reactive Model.blocks_summary model_source) []
    ; scroll ~height:320
        [ column
            [ keyed
                ~source:
                  (reactive Model.blocks
                     (Signal.cutoff
                        (fun (a : Model.t) (b : Model.t) ->
                           a.Model.blocks == b.Model.blocks)
                        model_source))
                ~key:(fun (b : Model.block) -> b.Model.block_id)
                ~cmp:Int.compare
                ~mount:(block_row send)
            ]
        ]
    ]

let virtual_row send item_source : t =
  let i = sample item_source in
  list_item ~key:(Printf.sprintf "row-%d" i) ~height:28
    ~text:(Printf.sprintf {js|row %d — virtualized item|js} i)
    ~on_press:(press send (Model.PressVirtualRow i))
    []

let virtual_list_section model_source send : t =
  section "100k Virtual List"
    [ paragraph
        ~value:"A virtual_list keeps 100,000 logical rows while the \
                backend only materializes the visible window. Press any \
                mounted row to round-trip an action."
        []
    ; row ~gap:8
        [ button ~text:"Load 100k"
            ~on_press:(press send (Model.SetVirtualCount 100_000)) []
        ; button ~variant:`outline ~text:"10k"
            ~on_press:(press send (Model.SetVirtualCount 10_000)) []
        ; button ~variant:`destructive ~text:"Clear"
            ~on_press:(press send (Model.SetVirtualCount 0)) []
        ]
    ; row ~gap:8
        [ button ~variant:`outline ~text:"Jump to last"
            ~disabled:(reactive (fun (m : Model.t) -> m.virtual_count = 0) model_source)
            ~on_press:(press send Model.ScrollVirtualToLast) []
        ; button ~variant:`outline ~text:"Back to top"
            ~disabled:(reactive (fun (m : Model.t) -> m.virtual_count = 0) model_source)
            ~on_press:(press send Model.ScrollVirtualToTop) []
        ]
    ; text ~value:(reactive Model.virtual_summary model_source) []
    ; virtual_list ~height:400
        ~scroll_target:(reactive (fun (m : Model.t) -> m.virtual_scroll_target) model_source)
        ~scroll_token:(reactive (fun (m : Model.t) -> m.virtual_scroll_token) model_source)
        ~scroll_animated:false
        [ virtual_rows
            ~source:
              (reactive
                 (fun (m : Model.t) -> List.init m.Model.virtual_count Fun.id)
                 (Signal.cutoff
                    (fun (a : Model.t) (b : Model.t) ->
                       a.Model.virtual_count = b.Model.virtual_count)
                    model_source))
            ~key:Fun.id ~cmp:Int.compare
            ~scroll_key:(fun i -> Printf.sprintf "row-%d" i)
            ~mount:(virtual_row send)
            ()
        ]
    ]

let editor_section model_source send : t =
  section "Editor Input"
    [ textarea ~grow:1. ~height:160
        ~text:(reactive Model.editor_text model_source)
        ~placeholder:{js|Type here — every keystroke round-trips the reducer|js}
        ~label:"Document"
        ~on_input:(on_input send (fun text -> Model.SetEditorText text)) []
    ; text ~value:(reactive Model.editor_stats model_source) []
    ; card ~padding:12
        [ paragraph
            ~value:(reactive Model.editor_text model_source)
            []
        ]
    ]

(* The event page exposes payloads in the model so every host can verify the
   same retained subscription and reducer loop, including its native bridge. *)
let event_payload = function
  | Press _ -> "press"
  | PressModifiers (_, modifiers) -> Printf.sprintf "press-modifiers:%d" modifiers
  | LongPress _ -> "long-press"
  | DoublePress _ -> "double-press"
  | Appear _ -> "appear"
  | EnvironmentChanged (_, width, dark) -> Printf.sprintf "environment:%.2f:%b" width dark
  | FrameChanged (_, x, y, width, height) -> Printf.sprintf "frame:%.2f:%.2f:%.2f:%.2f" x y width height
  | TextChanged (_, value) -> "text-changed:" ^ value
  | Submit _ -> "submit"
  | ToggleChanged (_, value) -> "toggle-changed:" ^ string_of_bool value
  | Change _ -> "change"
  | ValueChanged (_, value) -> Printf.sprintf "value-changed:%.3f" value
  | Dismiss _ -> "dismiss"
  | Picked (_, value) -> "picked:" ^ value
  | (PressDetail (_, detail) | PointerDown (_, detail) | PointerUp (_, detail)
    | ContextMenuPress (_, detail)) as event ->
    let name = match event with
      | PressDetail _ -> "press-detail" | PointerDown _ -> "pointer-down"
      | PointerUp _ -> "pointer-up" | _ -> "context-menu-press" in
    Printf.sprintf "%s:%.2f,%.2f:%d:%d:%s" name detail.x detail.y
      detail.modifiers detail.button detail.target_class
  | PointerEnter _ -> "pointer-enter"
  | PointerLeave _ -> "pointer-leave"
  | Load _ -> "load"
  | NavigatePrevious _ -> "navigate-previous"
  | NavigateNext _ -> "navigate-next"
  | NavigationKey (_, key, shift) ->
    Printf.sprintf "navigation-key:%s:%b" key shift
  | ScrollCompleted (_, token, outcome) ->
    Printf.sprintf "scroll-completed:%d:%s" token outcome
  | VisibleRange (_, first, last) -> Printf.sprintf "visible-range:%d:%d" first last
  | ScrollEdges (_, at_start, at_end) -> Printf.sprintf "scroll-edges:%b:%b" at_start at_end
  | ScrollPhase (_, phase) -> "scroll-phase:" ^ phase
  | VirtualWindow (_, generation, first, last, _) ->
    Printf.sprintf "virtual-window:%d:%d:%d" generation first last
  | ExtensionEvent (_, identifier, name, _) -> "extension:" ^ identifier ^ ":" ^ name
  | FocusWithinChanged (_, within) -> Printf.sprintf "focus-within:%b" within
  | PointerMove _ -> "pointer-move"
  | VirtualRetention _ -> "virtual-retention"
  | SelectionChanged (_, anchor, head) -> Printf.sprintf "selection:%d:%d" anchor head
  | TextEdit (_, from_, to_, insert) -> Printf.sprintf "edit:%d:%d:%s" from_ to_ insert
  | PointerCancel _ -> "pointer-cancel"
  | ToggleChangedDetail (_, checked, modifiers) ->
    Printf.sprintf "toggle-detail:%b:%d" checked modifiers

let event_payloads_section model_source send : t =
  let record event = ignore (send (Model.RecordEvent (event_payload event))) in
  let watch identifier properties build : t =
    custom (fun context parent ->
      let node = mount context ?parent build in
      Lui_ui.string_property context node AccessibilityIdentifier identifier;
      List.iter (fun property -> Lui_ui.bool_property context node property true)
        properties;
      Lui_ui.on_event context node record;
      node)
  in
  section "Event payloads"
    [ text ~accessibility_identifier:"events-status"
        ~value:(reactive (fun model -> "Event: " ^ model.Model.event_message) model_source) []
    ; button_row
        [ watch "events-button"
            [ PressEnabled; PointerEnabled; LongPressEnabled; AppearEnabled; NavigateEnabled ]
            (button ~text:"Inspect event" [])
        ]
    ; watch "events-editor" [ ChangeEnabled; SubmitEnabled; NavigateEnabled; PointerEnabled ]
        (text_field ~text:"Editable event" ~placeholder:"Event input" [])
    ; watch "events-toggle" [ ToggleEnabled; PointerEnabled ]
        (checkbox ~text:"Toggle event" [])
    ; radio_group ~label:"Event radio"
        [ radio ~accessibility_identifier:"events-radio" ~text:"Radio event"
            ~on_change:(fun () -> ignore (send (Model.RecordEvent "change"))) [] ]
    ; watch "events-slider" [ ChangeEnabled; PointerEnabled ]
        (slider ~value:0. ~label:"Event value" [])
    ; watch "events-list" [ PointerEnabled ]
        (virtual_list ~overscan:0 ~item_extent:32. ~height:96
           [ text ~value:"Retained event row" [] ])
    ; watch "events-row" [ DoublePressEnabled; PointerEnabled ]
        (list_item ~text:"Double-click event" [])
    ; watch "events-image" [] (image ~image:0 ~width:32 ~height:32 [])
    (* Retain the native event target without requesting a file dialog. *)
    ; watch "events-picker" [] (file_picker [])
    ]

let view context model_source send : t =
  let sections =
    [ (* Maestro-tested components first, in .maestro/ios-components-interactions.yaml order *)
      button_section model_source send
    ; tabs_section model_source send
    ; dialog_section model_source send
    ; sheet_section model_source send
    ; tree_section model_source send
    ; tooltip_section
    ; text_field_section model_source send
    ; select_section model_source send
    ; combobox_section model_source send
    ; dropdown_menu_section model_source send
    ; checkbox_section model_source send
    ; switch_section model_source send
    ; toggle_section model_source send
    ; radio_group_section model_source send
    ; slider_section model_source send
    ; row_section
    ; column_section
    ; grid_section
    ; edge_inset_section model_source send
    ; overlay_section
    ; view_that_fits_section
    ; text_section
    ; spacer_section
    ; toggle_button_section model_source send
    ; button_group_section model_source send
    ; glass_buttons_section model_source send
    ; toggle_group_section model_source send
    ; breadcrumb_section send
    ; pagination_section model_source send
    ; bottom_tabs_section model_source send
    ; separator_section
    ; spinner_section
    ; icon_section
    ; progress_section model_source send
    ; stepper_section model_source send
    ; step_section model_source
    ; timeline_section send
    ; timeline_item_section send
    ; stack_section
    ; panel_section
    ; card_section model_source
    ; alert_section
    ; bubble_section model_source
    ; status_bar_section model_source
    ; resizable_section
    ; split_section model_source send
    ; list_section
    ; scroll_section
    ; list_item_section model_source send
    ; context_menu_section model_source send
    ; menu_item_section model_source send
    ; table_section model_source send
    ; table_row_section
    ; table_cell_section send
    ; avatar_section model_source send
    ; image_section model_source
    ; media_surface_section model_source
    ; input_section model_source send
    ; search_field_section model_source send
    ; textarea_section model_source send
    ; input_group_section model_source send
    ; input_group_actions_section model_source send
    ; toast_section model_source send
    ; toolbar_section model_source send
    ; accordion_section model_source send
    ; radio_section model_source send
    ; combine_section ~picker_available:(Lui_ui.host context = SwiftUIHost) model_source send
    ; combine_sidebar_section model_source send
    ; spotify_section
    ; youtube_section
    ; counter_section model_source send
    ; todos_section model_source send
    ; blocks_section model_source send
    ; virtual_list_section model_source send
    ; editor_section model_source send
    ; event_payloads_section model_source send
    ]
  in
  let sections =
    match Lui_ui.platform context, Lui_ui.host context with
    | (IOS | MacOS), SwiftUIHost ->
      sections
      @ [
          native_extension_section;
          tweak_section;
          split_panes_section model_source send;
        ]
    | WebOS, WebHost -> sections @ [ native_extension_section; tweak_section ]
    | _ -> sections
  in
  match Lui_ui.host context with
  | GenericHost -> scroll ~grow:1. [ column sections ]
  | WebHost | SwiftUIHost | KotlinHost -> column sections

(* The inspector edits this value. Width changes are deliberately absent:
   they reach the mounted examples through the host's normal frame events. *)
module Playground = struct
  type example =
    | Fixed of int * int
    | Adaptive of int * int
    | Button of variant
    | Split
    | Fit
    | Day
    | Rail

  type model = { example : example; disabled : bool; fraction : float; dark : bool }

  let view _ source send =
    let render model =
      match model.example with
      | Fixed (columns, gap) ->
          let key = Printf.sprintf "fixed-%d-%d" columns gap in
          grid ~key ~columns ~gap (grid_cards ())
      | Adaptive (min_column_width, gap) ->
          let key = Printf.sprintf "adaptive-%d-%d" min_column_width gap in
          adaptive_grid ~key ~min_column_width ~gap (grid_cards ())
      | Button variant ->
          button ~text:"Apply" ~variant
            ~disabled:(reactive (fun state -> state.disabled) source)
            ~on_press:(fun () -> ignore (send `Press)) []
      | Split ->
          split ~height:180 ~gap:8 ~label:"Workspace"
            ~sizing:(reactive (fun state -> Fraction state.fraction) source)
            ~on_resize:(fun value -> ignore (send (`Resize value)))
            (panel ~min_width:64 ~padding:12 [text ~value:"List" []])
            (panel ~min_width:64 ~padding:12 [text ~value:"Editor" []])
      | Fit ->
          view_that_fits
            [ card ~width:420 ~padding:16 [text ~value:"Review   /   Plan   /   Build" []]
            ; card ~padding:16 [text ~value:"Tasks" []] ]
      | Rail ->
          let tint state =
            let base = if state.dark then 0x171923 else 0xffffff in
            Tokens.color_value (Tokens.mix_srgb ~first:0.18 0x6255ee base)
          in
          width_container (fun width ->
            row ~gap:8
              [ column ~width:(reactive (fun w -> Int.max 96 (Int.min 228 (w * 32 / 100))) width)
                  ~background:(reactive tint source) ~padding:12 [text ~value:"Rail" []]
              ; column ~grow:1. ~min_width:0 [text ~value:"List" []] ])
      | Day ->
          width_container (fun width ->
            column ~padding_horizontal:(reactive (fun w -> if w <= 160 then 5 else 10) width)
              ~background:"secondary" ~padding_vertical:10
              [text_field ~label:"Task" ~text:"Review" []])
    in
    column ~min_width:0 ~cross:`stretch
      [ reactive ~equal:(fun a b -> a.example = b.example) render source ]
end
