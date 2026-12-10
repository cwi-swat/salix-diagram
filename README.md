# salix-diagram

A diagram editor framework for [Salix](https://github.com/usethesource/salix-core).
In Salix, a view is a function of the model. Here a diagram is a view too: the
block of `diagram(...)` turns any value, typically an AST, into calls to
`vertex(...)` and `edge(...)`. Edits made on the canvas come back to the
application as its own messages.

```rascal
diagram(m.dia, onCreate(create), onConnect(connect), onDelete(deleteItems), () {
  for (State s <- m.machine.states) {
    Msg(str) rename = partial(renameState, s.id);
    vertex(s.id, () { editable(s.name, rename); },
           shape = roundBox(radius = 14), width = 120, height = 50, fill = "#eef2ff");
  }
  for (Trans t <- m.machine.transitions) {
    Msg(str) relabel = partial(renameEvent, t.id);
    edge(t.from, t.to, () { editable(t.event, relabel, placeholder = "event"); }, id = t.id);
  }
});
```

## Running the demos

```rascal
import Main;
main();   // state machines at http://localhost:9091, class diagrams at :9092
```

In the VS Code Rascal REPL you can also evaluate `stateMachineWebApp()` (from
`salix::diagram::demo::StateMachine`) or `classDiagramWebApp()` (from
`salix::diagram::demo::ClassDiagram`). Each demo shows the diagram next to a
textual rendering of the AST, so you can see that the diagram edits the value.

## Concepts

**Two kinds of state.**
- The *domain value* belongs to the application. Every edit that changes it
  arrives as one of the application's own messages:
  - `onCreate(Msg(str kind, Pos at))`: a palette item was dropped or clicked.
  - `onConnect(Msg(str src, str tgt, str kind))`: an edge was drawn from a vertex port.
  - `onDelete(Msg(set[str] ids))`: the user pressed Del or the toolbar's Delete button.
  - `onOpen(Msg(str id))`: a vertex was double-clicked outside its text.
  - `editable(text, Msg(str) onCommit)`: text was edited in place.

  The application decides what each edit means and can reject it, for example
  by refusing a duplicate name. If it does, the diagram falls back to what the
  model says.
- The *diagram state* (`Diagram`) holds positions, sizes, selection, viewport
  and the current edge kind. Call `m.dia = diagramUpdate(msg, m.dia)` first
  in `update`. Vertices without a position are placed by an automatic layered
  layout (`vertical = true` lays them out top-down). The helpers `place`,
  `selectOnly`, `editLabel` (start editing a new item's text) and `forget`
  (after a delete) cover the common cases.

**View API** (`salix::diagram::Diagram`):

| function | purpose |
|---|---|
| `diagram(Diagram d, value vals..., width, height, grid, snap, vertical)` | The canvas. Takes attributes and a block that declares vertices and edges. |
| `vertex(str id, value vals..., shape, width, height, fill, stroke, strokeWidth, dash, classes, centered, resizable, connectable, movable)` | A vertex. Its content is a string or a block of arbitrary Salix HTML. |
| `edge(str src, str tgt, value vals..., id, head, tail, stroke, strokeWidth, dash, classes)` | An edge. Its label is a string or a block. |
| `editable(str text, Msg(str) onCommit, multiline, placeholder, classes)` | Text edited in place. Works anywhere, not only on the canvas. |
| `palette(Diagram d, void() block)` with `paletteGroup`, `nodeTool`, `edgeTool` | The tool panel. |
| `diagramToolbar(Diagram d)` | Buttons for zoom, fit, auto-layout and delete. |

Shapes: `box()`, `roundBox(radius=)`, `pill()`, `oval()`, `doubleOval()`, `diamond()`,
`hexagon()`, `parallelogram()`, `cylinder()`, `note()`, `noShape()` and
`customShape(void(int w, int h) draw, clip = "rect"|"ellipse"|"diamond")`.
Arrow heads: `noHead()`, `arrowHead()`, `openHead()`, `triangleHead()`,
`diamondHead()`, `hollowDiamondHead()`, `circleHead()`.

Pages need the client code. Use `withDiagramIndex` from `salix::diagram::Index`
instead of `withIndex`; it loads `salix-diagram.js` and `salix-diagram.css`
and installs them into Salix.

## Interaction

- Drag a vertex to move it. If it is part of a multi-selection, the whole
  selection moves. Shift-click adds an item to the selection; arrow keys nudge
  the selected vertices.
- Drag from one of the round handles on a vertex to another vertex (or to the
  same one) to draw an edge of the current edge kind.
- Drag the square handle of a selected vertex to resize it.
- Double-click text to edit it. Enter or F2 also edits the text of the
  selected item. Enter commits, Escape cancels.
- Drag the background, or scroll, to pan. Ctrl-scroll or pinch zooms.
- Del or Backspace deletes the selection. Escape clears it.

## How it works

The server renders every vertex with its position and size, and every edge
with only its endpoints, style and label. `salix-diagram.js` handles what is
transient:
- drag previews and pan/zoom;
- edge routing: clipping edges at the vertex shapes, fanning out parallel
  edges, drawing self-loops and placing labels;
- `contenteditable` editing;
- dropping palette tools.

When an interaction finishes, the script dispatches a `CustomEvent` (`dg:*`).
Salix listens for these like for any other DOM event, and a single generic
decoder sends the event's `detail` to the server as a `json` message. No
custom message parser is needed.

Editable text is set as a property (`textContent`), not as a child text node,
so the browser can own the element's children while the user edits without
breaking Salix's positional patching.

Content blocks of vertices and edges are rendered when `vertex`/`edge` is
called, so they can safely refer to loop variables.

## Notes and limitations

- With constructors, the type checker needs `partial(...)` bound to a typed
  variable, e.g. `Msg(str) f = partial(rename, id);`, as in salix-core's
  demos.
- Vertex and edge ids share one namespace, the selection, and they must be
  unique. If several edges connect the same two vertices, give each an
  explicit `id`.
- Edges are routed as straight lines, or as curves for parallel edges. There
  is no obstacle avoidance and no reconnecting of an existing edge's
  endpoints yet.
- Vertices do not grow to fit their content. Set their size in the view, as
  the class diagram demo does, or let users resize them.
