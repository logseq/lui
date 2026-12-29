let show_error host message =
  Webapi.Dom.Element.setTextContent host message;
  Webapi.Dom.Element.setAttribute "data-error" "true" host

let () =
  Printexc.record_backtrace true;
  match Webapi.Dom.Document.querySelector "#app" Webapi.Dom.document with
  | None -> ()
  | Some host -> (
      try
        match Webapi.Dom.Element.querySelector "lui-playground" host with
        | None -> ignore (Web_main.main host)
        | Some element ->
            (match Webapi.Dom.Element.querySelector ".story-preview" element with
             | Some preview -> Web_main.Playground.mount element preview
             | None -> invalid_arg "missing playground preview")
      with error ->
        show_error host
          (Printexc.to_string error ^ "\n" ^ Printexc.get_backtrace ()))
