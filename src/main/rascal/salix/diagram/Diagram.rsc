@license{
  Copyright (c) Tijs van der Storm <Centrum Wiskunde & Informatica>.
  All rights reserved.
  This file is licensed under the BSD 2-Clause License, which accompanies this project
  and is available under https://opensource.org/licenses/BSD-2-Clause.
}
@synopsis{A diagram editor framework for Salix.}
@description{
A diagram is the projection of an arbitrary value (typically an AST) onto
vertices and edges drawn on an SVG canvas. Like any Salix view it is a
function of the model: inside the block of `diagram(...)` the view calls
`vertex(...)` and `edge(...)` for whatever parts of the value should be shown.

The framework splits the editor state in two:

* the *domain value* (e.g., a state machine AST), owned by the application;
  diagram edits that change it (create, connect, delete, edit text)
  arrive as the application's *own* messages, configured with
  `onCreate`, `onConnect`, `onDelete`, `onOpen` and `editable`;
* the *diagram state* (`Diagram`): positions, sizes, selection, viewport.
  It is updated by `diagramUpdate`, which the application calls first in its
  `update`. Vertices that have no position yet are placed by an automatic
  layered layout.

Interaction that does not change any state (dragging previews, panning,
drawing a new edge, routing edges around shape boundaries) runs in the
browser (`salix-diagram.js`); only its outcome is sent as a message.
Pages that use diagrams must load that script: use `withDiagramIndex` from
`salix::diagram::Index` instead of `withIndex`.
}
module salix::diagram::Diagram

import salix::Core;
import salix::Node;

import List;
import Map;
import Node;
import Set;
import String;
import util::Math;

/*
 * Diagram state
 */

alias Pos = tuple[int x, int y];
alias Size = tuple[int w, int h];

@synopsis{The editor state of one diagram (layout, selection, viewport).}
@description{
* `id` identifies the diagram on the page; it must be unique and a valid XML id.
* `positions` and `sizes` record the layout; unmentioned vertices are laid out
   automatically, and get the size declared in their `vertex(...)` call.
* `selection` contains vertex and edge ids.
* `edgeKind` is the kind of edge that is drawn when dragging from a port
  (as chosen by an `edgeTool` in the palette).
* `editItem`/`editToken` request in-place editing of a vertex or edge label
   after the next render (see `editLabel`).
}
data Diagram
  = diagramModel(str id,
      map[str, Pos] positions = (),
      map[str, Size] sizes = (),
      set[str] selection = {},
      str edgeKind = "",
      Pos pan = <0, 0>,
      real zoom = 1.0,
      str editItem = "",
      int editToken = 0);

Diagram newDiagram(str id, str edgeKind = "") = diagramModel(id, edgeKind = edgeKind);

@synopsis{Messages internal to the diagram editor; handled by `diagramUpdate`.}
data DiagramMsg
  = moveNodes(lrel[str id, Pos pos] moves)
  | resizeNode(str id, Size size)
  | selectItem(str id, bool additive) // id == "" clears the selection; additive toggles
  | setView(Pos pan, real zoom)
  | relayout()
  | chooseEdgeKind(str kind)
  ;

data Msg
  = diagramMsg(str diagramId, DiagramMsg msg);

@synopsis{Update the diagram state; call this on every message in the application's `update`.}
Diagram diagramUpdate(Msg msg, Diagram d) {
  if (diagramMsg(str did, DiagramMsg dm) := msg, did == d.id) {
    switch (dm) {
      case moveNodes(lrel[str, Pos] moves): {
        for (<str i, Pos p> <- moves) {
          d.positions = d.positions + (i: p);
        }
      }
      case resizeNode(str i, Size s):
        d.sizes = d.sizes + (i: s);
      case selectItem("", _):
        d.selection = {};
      case selectItem(str i, true):
        d.selection = i in d.selection ? d.selection - {i} : d.selection + {i};
      case selectItem(str i, false):
        d.selection = {i};
      case setView(Pos pan, real z): {
        d.pan = pan;
        d.zoom = z;
      }
      case relayout():
        d.positions = ();
      case chooseEdgeKind(str k):
        d.edgeKind = k;
    }
  }
  return d;
}

@synopsis{Put a vertex at a position (e.g., where a palette item was dropped).}
Diagram place(Diagram d, str id, Pos p) {
  d.positions = d.positions + (id: p);
  return d;
}

@synopsis{Make `id` the only selected item.}
Diagram selectOnly(Diagram d, str id) {
  d.selection = {id};
  return d;
}

@synopsis{Start in-place editing of the first `editable` of a vertex or edge after the next render.}
Diagram editLabel(Diagram d, str id) {
  d.editItem = id;
  d.editToken += 1;
  return d;
}

@synopsis{Drop all layout/selection information of deleted items.}
Diagram forget(Diagram d, set[str] ids) {
  d.positions = domainX(d.positions, ids);
  d.sizes = domainX(d.sizes, ids);
  d.selection = d.selection - ids;
  return d;
}

/*
 * Shapes and arrow heads
 */

@synopsis{The outline of a vertex. All shapes are drawn in a w x h box.}
@description{
`customShape` receives the size and draws (with Salix SVG functions)
whatever it wants; `clip` determines how edges are cut off at its boundary
("rect", "ellipse" or "diamond").
}
data Shape
  = box()
  | roundBox(int radius = 8)
  | pill()
  | oval()
  | doubleOval()
  | diamond()
  | hexagon()
  | parallelogram()
  | cylinder()
  | note()
  | noShape()
  | customShape(void(int, int) draw, str clip = "rect")
  ;

data Arrow
  = noHead()
  | arrowHead()
  | openHead()
  | triangleHead()
  | diamondHead()
  | hollowDiamondHead()
  | circleHead()
  ;

private list[Arrow] ARROWS = [arrowHead(), openHead(), triangleHead(), diamondHead(), hollowDiamondHead(), circleHead()];

str clipOf(oval()) = "ellipse";
str clipOf(doubleOval()) = "ellipse";
str clipOf(diamond()) = "diamond";
str clipOf(Shape s:customShape(_)) = s.clip;
default str clipOf(Shape _) = "rect";

/*
 * Element construction helpers (namespace-correct, avoiding the name
 * clashes between salix::HTML and salix::SVG)
 */

private void sv(str tagName, value vals...)
  = build([prop("namespace", "http://www.w3.org/2000/svg")] + vals, tagName);

private void ht(str tagName, value vals...) = build(vals, tagName);

private list[Attr] userAttrs(list[value] vals)
  = [ a | Attr a <- vals ] + [ *as | list[Attr] as <- vals ];

private bool hasContent(list[value] vals)
  = vals != [] && Attr _ !:= vals[-1] && list[Attr] _ !:= vals[-1];

private void content(value v) {
  if (void() block := v) {
    block();
  }
  else {
    ht("span", attr("class", "dg-label"), "<v>");
  }
}

private Attr onClick_(Msg msg) = event("click", handler("succeed", encode(msg)));

@synopsis{Print a number in a form SVG accepts (Rascal prints the real 60.0 as "60.").}
private str fmt(num n) {
  str s = "<n>";
  return endsWith(s, ".") ? s + "0" : s;
}

private str cls(str base, str extra) = extra == "" ? base : "<base> <extra>";

/*
 * Events
 *
 * The JS side dispatches CustomEvents (named dg:*) whose `detail` is sent
 * to the server as a "json" message; the closures below convert that
 * payload to typed messages. `partial` makes sure the closures are shared
 * between renders, so handlers stay stable.
 */

Hnd dgDetail(Msg(map[str, value]) f) = handler("dgDetail", encode(f));

private Msg _moved(str did, map[str, value] p) {
  lrel[str, Pos] moves = [];
  if (list[value] raw := p["moves"]) {
    for ([str i, int x, int y] <- raw) {
      moves += [<i, <x, y>>];
    }
  }
  return diagramMsg(did, moveNodes(moves));
}

private Msg _resized(str did, map[str, value] p)
  = diagramMsg(did, resizeNode(i, <w, h>))
  when str i := p["item"], int w := p["w"], int h := p["h"];

private Msg _selected(str did, map[str, value] p)
  = diagramMsg(did, selectItem(i, e))
  when str i := p["item"], bool e := p["extend"];

private Msg _viewed(str did, map[str, value] p)
  = diagramMsg(did, setView(<x, y>, toReal(z)))
  when int x := p["x"], int y := p["y"], num z := p["zoom"];

private Msg _created(Msg(str, Pos) f, map[str, value] p)
  = f(k, <x, y>)
  when str k := p["kind"], int x := p["x"], int y := p["y"];

private Msg _connected(Msg(str, str, str) f, map[str, value] p)
  = f(s, t, k)
  when str s := p["src"], str t := p["tgt"], str k := p["kind"];

private Msg _deleted(Msg(set[str]) f, map[str, value] p)
  = f({ i | str i <- ids })
  when list[value] ids := p["ids"];

private Msg _opened(Msg(str) f, map[str, value] p)
  = f(i)
  when str i := p["item"];

private Msg _committed(Msg(str) f, map[str, value] p)
  = f(t)
  when str t := p["text"];

@synopsis{A palette item of `kind` was dropped (or clicked) at the given position.}
Attr onCreate(Msg(str, Pos) f) = event("dg:create", dgDetail(partial(_created, f)));

@synopsis{An edge of `kind` (the diagram's `edgeKind`) was drawn from `src` to `tgt`.}
Attr onConnect(Msg(str, str, str) f) = event("dg:connect", dgDetail(partial(_connected, f)));

@synopsis{The user asked to delete these (selected) vertices and edges.}
Attr onDelete(Msg(set[str]) f) = event("dg:delete", dgDetail(partial(_deleted, f)));

@synopsis{A vertex was double-clicked outside of its editable text.}
Attr onOpen(Msg(str) f) = event("dg:open", dgDetail(partial(_opened, f)));

/*
 * In-place editable text
 */

@synopsis{Text that is edited in place, on double-click (or Enter/F2 on a selected item).}
@description{
Enter commits, Escape cancels; with `multiline=true`, Shift+Enter inserts a newline.
`onCommit` is only sent when the text was changed. If the application rejects the
new text (i.e., the model still says `text`), the old text is restored.
Usable anywhere: in vertices, edge labels, or in ordinary HTML around the canvas.
}
void editable(str text, Msg(str) onCommit, bool multiline = false, str placeholder = "", str classes = "")
  = ht("div",
       attr("class", cls("dg-text", classes)),
       placeholder != "" ? attr("data-placeholder", placeholder) : null(),
       multiline ? attr("data-multiline", "true") : null(),
       // text goes in props, not as a child text node: the browser owns the
       // children of an element while it is being edited.
       prop("dgText", text),
       prop("textContent", text),
       event("dg:commit", dgDetail(partial(_committed, onCommit))));

/*
 * The diagram view
 */

private alias VertexSpec = tuple[str id, int w, int h, void(Pos, Size, bool) render];
private alias EdgeSpec = tuple[str id, str src, str tgt, void(bool) render];

private list[VertexSpec] curVertices = [];
private list[EdgeSpec] curEdges = [];
private bool collecting = false;
private str curDiagram = "";

@synopsis{Render a diagram canvas.}
@description{
`vals` may contain attributes (e.g. `onCreate(...)`, `onConnect(...)`) and ends
with a block that calls `vertex` and `edge`. The order of the calls does not
matter: edges are always drawn below vertices.

* `snap`: grid size to snap positions to (0 = no snapping)
* `vertical`: lay out unplaced vertices top-down instead of left-to-right.
}
void diagram(Diagram d, value vals..., str width = "100%", str height = "600px",
             bool grid = true, int snap = 0, bool vertical = false) {
  if (collecting) {
    throw "diagram(...) cannot be nested";
  }
  collecting = true;
  curVertices = [];
  curEdges = [];
  curDiagram = d.id;
  try {
    if (vals != [], void() block := vals[-1]) {
      block();
    }
  }
  catch value e: {
    collecting = false;
    throw e;
  }
  collecting = false;
  list[VertexSpec] vs = curVertices;
  list[EdgeSpec] es = curEdges;
  curVertices = [];
  curEdges = [];

  map[str, Size] sizes = ( v.id : d.sizes[v.id] ? <v.w, v.h> | VertexSpec v <- vs );
  map[str, Pos] pos = d.positions;
  if (VertexSpec v <- vs, v.id notin pos) {
    pos = layeredLayout([ v.id | VertexSpec v <- vs ], [ <e.src, e.tgt> | EdgeSpec e <- es ],
      sizes, vertical = vertical) + d.positions;
  }

  sv("svg",
    attr("class", "dg-canvas"),
    attr("tabindex", "0"),
    attr("width", width),
    attr("height", height),
    attr("data-diagram", d.id),
    attr("data-edge-kind", d.edgeKind),
    attr("data-pan-x", "<d.pan.x>"),
    attr("data-pan-y", "<d.pan.y>"),
    attr("data-zoom", "<fmt(d.zoom)>"),
    attr("data-snap", "<snap>"),
    attr("data-edit-item", d.editItem),
    attr("data-edit-token", "<d.editToken>"),
    event("dg:move", dgDetail(partial(_moved, d.id))),
    event("dg:resize", dgDetail(partial(_resized, d.id))),
    event("dg:select", dgDetail(partial(_selected, d.id))),
    event("dg:view", dgDetail(partial(_viewed, d.id))),
    userAttrs(vals), () {

    sv("defs", () {
      for (Arrow a <- ARROWS) {
        arrowMarker(d.id, a);
      }
      sv("pattern", attr("id", "<d.id>-grid"), attr("width", "20"), attr("height", "20"),
         attr("patternUnits", "userSpaceOnUse"), () {
        sv("path", attr("d", "M 20 0 L 0 0 0 20"), attr("class", "dg-grid-line"));
      });
    });

    sv("g", attr("class", "dg-viewport"),
       attr("transform", "translate(<d.pan.x>,<d.pan.y>) scale(<fmt(d.zoom)>)"), () {
      sv("rect", attr("class", "dg-bg"), attr("x", "-50000"), attr("y", "-50000"),
         attr("width", "100000"), attr("height", "100000"),
         attr("fill", grid ? "url(#<d.id>-grid)" : "transparent"));
      sv("g", attr("class", "dg-edges"), () {
        for (EdgeSpec e <- es) {
          void(bool) r = e.render;
          r(e.id in d.selection);
        }
      });
      sv("g", attr("class", "dg-nodes"), () {
        for (VertexSpec v <- vs) {
          void(Pos, Size, bool) r = v.render;
          r(pos[v.id], sizes[v.id], v.id in d.selection);
        }
      });
    });
  });
}

@synopsis{Declare a vertex; only valid inside the block of `diagram`.}
@description{
`vals` may contain attributes for the vertex's SVG group (e.g., a `title` or
extra event handlers) and ends with its content: a string (a fixed label),
or a block that renders HTML (it is placed in a `foreignObject` of the
vertex's size; use `editable` for in-place editable text).
}
void vertex(str id, value vals..., Shape shape = box(), int width = 120, int height = 60,
            str fill = "#ffffff", str stroke = "#334155", num strokeWidth = 1.5, str dash = "",
            str classes = "", bool centered = true, bool resizable = true,
            bool connectable = true, bool movable = true) {
  if (!collecting) {
    throw "vertex(<id>) must be called inside the block of diagram(...)";
  }
  list[Attr] style = shapeStyle(fill, stroke, strokeWidth, dash);
  // the content is rendered now, not when the diagram is drawn: the
  // block may refer to (loop) variables that will have changed by then.
  list[Node] body = hasContent(vals)
    ? [render(() { ht("div", attr("class", centered ? "dg-content dg-centered" : "dg-content"), () { content(vals[-1]); }); })]
    : [];
  curVertices += [<id, width, height, void(Pos p, Size s, bool sel) {
    renderVertex(id, userAttrs(vals), body, p, s, sel, shape, style, classes, resizable, connectable, movable);
  }>];
}

@synopsis{Declare an edge; only valid inside the block of `diagram`.}
@description{
`vals` may contain attributes and ends with the edge's label: a string or a
block (typically with an `editable`). Edges whose endpoints are not declared
as vertices are not shown. The `id` defaults to "src--tgt"; give an explicit
one if there can be several edges between the same vertices.
}
void edge(str src, str tgt, value vals..., str id = "", Arrow head = arrowHead(), Arrow tail = noHead(),
          str stroke = "#334155", num strokeWidth = 1.5, str dash = "", str classes = "") {
  if (!collecting) {
    throw "edge(<src>, <tgt>) must be called inside the block of diagram(...)";
  }
  str eid = id == "" ? "<src>--<tgt>" : id;
  str did = curDiagram;
  list[Node] label = hasContent(vals)
    ? [render(() { ht("div", attr("class", "dg-edge-label"), () { content(vals[-1]); }); })]
    : [];
  curEdges += [<eid, src, tgt, void(bool sel) {
    renderEdge(did, eid, src, tgt, userAttrs(vals), label, sel, head, tail, stroke, strokeWidth, dash, classes);
  }>];
}

private list[Attr] shapeStyle(str fill, str stroke, num strokeWidth, str dash)
  = [attr("fill", fill), attr("stroke", stroke), attr("stroke-width", "<fmt(strokeWidth)>")]
  + (dash != "" ? [attr("stroke-dasharray", dash)] : []);

private void renderVertex(str id, list[Attr] attrs, list[Node] body, Pos p, Size s, bool sel, Shape shape,
                          list[Attr] style, str classes, bool resizable, bool connectable, bool movable) {
  sv("g",
    attr("class", cls(cls("dg-node", classes), sel ? "dg-selected" : "")),
    attr("data-id", id),
    attr("data-x", "<p.x>"),
    attr("data-y", "<p.y>"),
    attr("data-w", "<s.w>"),
    attr("data-h", "<s.h>"),
    attr("data-clip", clipOf(shape)),
    attr("data-selected", "<sel>"),
    attr("data-movable", "<movable>"),
    attr("transform", "translate(<p.x>,<p.y>)"),
    attrs, () {
      drawShape(shape, s.w, s.h, [attr("class", "dg-shape")] + style);
      for (Node b <- body) {
        sv("foreignObject", attr("class", "dg-node-fo"), attr("x", "0"), attr("y", "0"),
           attr("width", "<s.w>"), attr("height", "<s.h>"), b);
      }
      if (connectable) {
        for (<int cx, int cy> <- [<s.w / 2, 0>, <s.w, s.h / 2>, <s.w / 2, s.h>, <0, s.h / 2>]) {
          sv("circle", attr("class", "dg-port"), attr("cx", "<cx>"), attr("cy", "<cy>"), attr("r", "5"));
        }
      }
      // selection decorations come last, so that (de)selecting does not
      // disturb the elements above in the DOM.
      if (sel) {
        sv("rect", attr("class", "dg-outline"), attr("x", "-4"), attr("y", "-4"),
           attr("width", "<s.w + 8>"), attr("height", "<s.h + 8>"), attr("rx", "3"));
        if (resizable) {
          sv("rect", attr("class", "dg-resize"), attr("x", "<s.w - 4>"), attr("y", "<s.h - 4>"),
             attr("width", "8"), attr("height", "8"));
        }
      }
  });
}

private void renderEdge(str did, str eid, str src, str tgt, list[Attr] attrs, list[Node] label, bool sel, Arrow head, Arrow tail,
                        str stroke, num strokeWidth, str dash, str classes) {
  sv("g",
    attr("class", cls(cls("dg-edge", classes), sel ? "dg-selected" : "")),
    attr("data-id", eid),
    attr("data-src", src),
    attr("data-tgt", tgt),
    attr("data-selected", "<sel>"),
    attrs, () {
      // the path data ("d") is computed by the client, from the
      // vertices' geometry; see layoutEdges in salix-diagram.js
      sv("path", attr("class", "dg-edge-hit"));
      sv("path", attr("class", "dg-edge-line"),
        attr("fill", "none"),
        attr("stroke", stroke),
        attr("stroke-width", "<fmt(strokeWidth)>"),
        dash != "" ? attr("stroke-dasharray", dash) : null(),
        head is noHead ? null() : attr("marker-end", "url(#<did>-<getName(head)>)"),
        tail is noHead ? null() : attr("marker-start", "url(#<did>-<getName(tail)>)"));
      for (Node l <- label) {
        sv("foreignObject", attr("class", "dg-edge-label-fo"), attr("width", "1"), attr("height", "1"), l);
      }
  });
}

@synopsis{Draw a shape in a w x h box; also used for palette icons.}
void drawShape(Shape shape, int w, int h, list[Attr] style) {
  sv("g", style, () {
    switch (shape) {
      case box():
        sv("rect", attr("width", "<w>"), attr("height", "<h>"));
      case roundBox():
        sv("rect", attr("width", "<w>"), attr("height", "<h>"), attr("rx", "<shape.radius>"));
      case pill():
        sv("rect", attr("width", "<w>"), attr("height", "<h>"), attr("rx", "<h / 2>"));
      case oval():
        sv("ellipse", attr("cx", "<fmt(w / 2.0)>"), attr("cy", "<fmt(h / 2.0)>"), attr("rx", "<fmt(w / 2.0)>"), attr("ry", "<fmt(h / 2.0)>"));
      case doubleOval(): {
        sv("ellipse", attr("cx", "<fmt(w / 2.0)>"), attr("cy", "<fmt(h / 2.0)>"), attr("rx", "<fmt(w / 2.0)>"), attr("ry", "<fmt(h / 2.0)>"));
        sv("ellipse", attr("cx", "<fmt(w / 2.0)>"), attr("cy", "<fmt(h / 2.0)>"), attr("rx", "<fmt(w / 2.0 - 5)>"), attr("ry", "<fmt(h / 2.0 - 5)>"),
           attr("fill", "none"));
      }
      case diamond():
        sv("polygon", attr("points", "<fmt(w / 2.0)>,0 <w>,<fmt(h / 2.0)> <fmt(w / 2.0)>,<h> 0,<fmt(h / 2.0)>"));
      case hexagon(): {
        int i = h / 4;
        sv("polygon", attr("points", "<i>,0 <w - i>,0 <w>,<fmt(h / 2.0)> <w - i>,<h> <i>,<h> 0,<fmt(h / 2.0)>"));
      }
      case parallelogram(): {
        int k = h / 3;
        sv("polygon", attr("points", "<k>,0 <w>,0 <w - k>,<h> 0,<h>"));
      }
      case cylinder(): {
        int ry = h / 5 < 10 ? h / 5 : 10;
        sv("path", attr("d", "M0,<ry> A<fmt(w / 2.0)>,<ry> 0 0 1 <w>,<ry> L<w>,<h - ry> A<fmt(w / 2.0)>,<ry> 0 0 1 0,<h - ry> Z"));
        sv("path", attr("d", "M0,<ry> A<fmt(w / 2.0)>,<ry> 0 0 0 <w>,<ry>"), attr("fill", "none"));
      }
      case note(): {
        int f = 12;
        sv("path", attr("d", "M0,0 L<w - f>,0 L<w>,<f> L<w>,<h> L0,<h> Z"));
        sv("path", attr("d", "M<w - f>,0 L<w - f>,<f> L<w>,<f>"), attr("fill", "none"));
      }
      case noShape():
        sv("rect", attr("width", "<w>"), attr("height", "<h>"), attr("fill", "transparent"), attr("stroke", "none"));
      case customShape(void(int, int) draw):
        draw(w, h);
    }
  });
}

private void markerDef(str mid, int w, int h, int refX, void() block)
  = sv("marker", attr("id", mid), attr("viewBox", "0 0 <w> <h>"),
       attr("markerWidth", "<w>"), attr("markerHeight", "<h>"),
       attr("refX", "<refX>"), attr("refY", "<h / 2>"),
       attr("orient", "auto-start-reverse"), attr("markerUnits", "userSpaceOnUse"), block);

private void arrowMarker(str did, Arrow a) {
  str mid = "<did>-<getName(a)>";
  switch (a) {
    case arrowHead():
      markerDef(mid, 12, 12, 11, () {
        sv("path", attr("d", "M1,1 L11,6 L1,11 Z"), attr("class", "dg-head-filled"));
      });
    case openHead():
      markerDef(mid, 12, 12, 11, () {
        sv("path", attr("d", "M1,1 L11,6 L1,11"), attr("class", "dg-head-open"));
      });
    case triangleHead():
      markerDef(mid, 14, 14, 13, () {
        sv("path", attr("d", "M1,1 L13,7 L1,13 Z"), attr("class", "dg-head-hollow"));
      });
    case diamondHead():
      markerDef(mid, 20, 12, 19, () {
        sv("path", attr("d", "M1,6 L10,1 L19,6 L10,11 Z"), attr("class", "dg-head-filled"));
      });
    case hollowDiamondHead():
      markerDef(mid, 20, 12, 19, () {
        sv("path", attr("d", "M1,6 L10,1 L19,6 L10,11 Z"), attr("class", "dg-head-hollow"));
      });
    case circleHead():
      markerDef(mid, 10, 10, 9, () {
        sv("circle", attr("cx", "5"), attr("cy", "5"), attr("r", "4"), attr("class", "dg-head-hollow"));
      });
  }
}

/*
 * Palette
 */

private str paletteDiagram = "";
private str paletteEdgeKind = "";

@synopsis{A panel of tools for the diagram `d`; the block calls `nodeTool`, `edgeTool` and `paletteGroup`.}
void palette(Diagram d, void() block, str classes = "") {
  str prevDiagram = paletteDiagram;
  str prevKind = paletteEdgeKind;
  paletteDiagram = d.id;
  paletteEdgeKind = d.edgeKind;
  ht("div", attr("class", cls("dg-palette", classes)), attr("data-diagram", d.id), block);
  paletteDiagram = prevDiagram;
  paletteEdgeKind = prevKind;
}

void paletteGroup(str title) = ht("div", attr("class", "dg-palette-group"), title);

@synopsis{A tool to create a vertex of `kind`, by dragging it onto the canvas (or clicking it).}
@description{The shape parameters only determine the icon (and the drop offset); what is
actually created is up to the application's `onCreate` handler.}
void nodeTool(str kind, str label, Shape shape = box(), int width = 120, int height = 60,
              str fill = "#ffffff", str stroke = "#334155", str dash = "") {
  ht("div",
    attr("class", "dg-tool dg-node-tool"),
    attr("draggable", "true"),
    attr("data-kind", kind),
    attr("data-diagram", paletteDiagram),
    attr("data-w", "<width>"),
    attr("data-h", "<height>"),
    attr("title", "Drag onto the canvas, or click, to add a <label>"), () {
      sv("svg", attr("class", "dg-tool-icon"), attr("width", "40"), attr("height", "28"),
         attr("viewBox", "-2 -2 <width + 4> <height + 4>"), () {
        drawShape(shape, width, height, shapeStyle(fill, stroke, 1.5, dash));
      });
      ht("span", attr("class", "dg-tool-label"), label);
  });
}

@synopsis{A tool that selects the `kind` of edge drawn from a vertex's ports.}
void edgeTool(str kind, str label, Arrow head = arrowHead(), Arrow tail = noHead(),
              str stroke = "#334155", str dash = "") {
  str did = paletteDiagram;
  ht("div",
    attr("class", cls("dg-tool dg-edge-tool", paletteEdgeKind == kind ? "dg-active" : "")),
    attr("title", "Draw <label> edges: drag from the handle of a vertex to another vertex"),
    onClick_(diagramMsg(did, chooseEdgeKind(kind))), () {
      sv("svg", attr("class", "dg-tool-icon"), attr("width", "40"), attr("height", "28"),
         attr("viewBox", "0 0 40 28"), () {
        sv("path", attr("d", "M6,14 L34,14"), attr("fill", "none"), attr("stroke", stroke), attr("stroke-width", "1.5"),
          dash != "" ? attr("stroke-dasharray", dash) : null(),
          head is noHead ? null() : attr("marker-end", "url(#<did>-<getName(head)>)"),
          tail is noHead ? null() : attr("marker-start", "url(#<did>-<getName(tail)>)"));
      });
      ht("span", attr("class", "dg-tool-label"), label);
  });
}

/*
 * Toolbar
 */

private void toolbarAction(Diagram d, str action, str label, str title, bool enabled = true)
  = ht("button", attr("class", "dg-btn"), attr("title", title),
       attr("data-dg-action", action), attr("data-dg-diagram", d.id),
       enabled ? null() : attr("disabled", "disabled"), label);

@synopsis{Standard zoom/fit/layout/delete buttons for diagram `d`.}
void diagramToolbar(Diagram d) {
  ht("div", attr("class", "dg-toolbar"), () {
    toolbarAction(d, "zoom-out", "−", "Zoom out (Ctrl+scroll)");
    ht("span", attr("class", "dg-zoom-level"), "<round(d.zoom * 100)>%");
    toolbarAction(d, "zoom-in", "+", "Zoom in (Ctrl+scroll)");
    toolbarAction(d, "zoom-reset", "1:1", "Reset zoom");
    toolbarAction(d, "fit", "Fit", "Fit the diagram in the window");
    ht("button", attr("class", "dg-btn"), attr("title", "Forget all positions and lay out automatically"),
       onClick_(diagramMsg(d.id, relayout())), "Auto-layout");
    toolbarAction(d, "delete", "Delete", "Delete the selection (Del)", enabled = d.selection != {});
  });
}

/*
 * Automatic layout
 */

@synopsis{A simple layered (Sugiyama-style) layout: BFS layers, one barycenter pass to reduce crossings.}
map[str, Pos] layeredLayout(list[str] ids, lrel[str, str] links, map[str, Size] sizes,
                            bool vertical = false, int layerGap = 150, int nodeGap = 50, Pos origin = <40, 40>) {
  if (ids == []) {
    return ();
  }
  set[str] known = toSet(ids);
  map[str, Size] sz = ( i : sizes[i] ? <120, 60> | str i <- ids );
  map[str, list[str]] succs = ( i : [] | str i <- ids );
  map[str, list[str]] preds = ( i : [] | str i <- ids );
  for (<str a, str b> <- links, a in known, b in known, a != b, b notin succs[a]) {
    succs[a] += [b];
    preds[b] += [a];
  }

  // layers by breadth-first search from the roots; vertices on cycles
  // without a root start a new search.
  map[str, int] layerOf = ();
  for (str seed <- [ i | str i <- ids, preds[i] == [] ] + ids, seed notin layerOf) {
    layerOf[seed] = 0;
    list[str] queue = [seed];
    while (queue != []) {
      str n = queue[0];
      queue = queue[1..];
      for (str m <- succs[n], m notin layerOf) {
        layerOf[m] = layerOf[n] + 1;
        queue += [m];
      }
    }
  }

  int maxLayer = max([ layerOf[i] | str i <- ids ]);
  list[list[str]] layers = [ [ i | str i <- ids, layerOf[i] == l ] | int l <- [0..maxLayer + 1] ];

  for (int l <- [1..size(layers)]) {
    map[str, int] prevIndex = ( layers[l - 1][k] : k | int k <- index(layers[l - 1]) );
    map[str, real] bary = ();
    for (str n <- layers[l]) {
      list[int] ps = [ prevIndex[q] | str q <- preds[n], q in prevIndex ];
      bary[n] = ps == [] ? 1000.0 : toReal(sum(ps)) / size(ps);
    }
    layers[l] = sort(layers[l], bool(str a, str b) { return bary[a] < bary[b]; });
  }

  list[int] extents = [];
  for (list[str] ls <- layers) {
    int e = nodeGap * (size(ls) - 1);
    for (str i <- ls) {
      e += vertical ? sz[i].w : sz[i].h;
    }
    extents += [e];
  }
  int maxExtent = max(extents);

  map[str, Pos] result = ();
  int along = vertical ? origin.y : origin.x;
  for (int l <- index(layers)) {
    list[str] ls = layers[l];
    int thickness = max([ vertical ? sz[i].h : sz[i].w | str i <- ls ]);
    int across = (vertical ? origin.x : origin.y) + (maxExtent - extents[l]) / 2;
    for (str i <- ls) {
      Size s = sz[i];
      if (vertical) {
        result[i] = <across, along + (thickness - s.h) / 2>;
        across += s.w + nodeGap;
      }
      else {
        result[i] = <along + (thickness - s.w) / 2, across>;
        across += s.h + nodeGap;
      }
    }
    along += thickness + layerGap;
  }
  return result;
}
