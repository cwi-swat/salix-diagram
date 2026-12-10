@synopsis{A state machine editor: the diagram is a view of a state machine AST.}
module salix::diagram::demo::StateMachine

import salix::App;
import salix::Core;
import salix::HTML;
import salix::diagram::Diagram;
import salix::diagram::Index;

import List;
import Set;
import String;

/*
 * The AST
 */

data Machine = machine(str name, list[State] states, list[Trans] transitions);

data State = mstate(str id, str name, StateKind kind = normalState());

data StateKind = initialState() | normalState() | finalState();

data Trans = trans(str id, str from, str to, str event);

Machine doors() = machine("Doors",
  [mstate("init", "", kind = initialState()),
   mstate("closed", "closed"),
   mstate("opened", "opened"),
   mstate("locked", "locked"),
   mstate("broken", "broken", kind = finalState())],
  [trans("t0", "init", "closed", ""),
   trans("t1", "closed", "opened", "open"),
   trans("t2", "opened", "closed", "close"),
   trans("t3", "closed", "locked", "lock"),
   trans("t4", "locked", "closed", "unlock"),
   trans("t5", "locked", "locked", "knock"),
   trans("t6", "locked", "broken", "kick")]);

str pretty(Machine m) {
  str s = "machine <m.name>\n";
  for (State st <- m.states, st.kind == initialState(), Trans t <- m.transitions, t.from == st.id) {
    s += "  initial <nameOf(m, t.to)>\n";
  }
  for (State st <- m.states, st.kind != initialState()) {
    s += "  <st.kind == finalState() ? "final " : "">state <st.name>\n";
    for (Trans t <- m.transitions, t.from == st.id) {
      s += "    on <t.event == "" ? "_" : t.event> goto <nameOf(m, t.to)>\n";
    }
  }
  return s + "end\n";
}

str nameOf(Machine m, str id) {
  for (State st <- m.states, st.id == id) {
    return st.name;
  }
  return "?";
}

bool isKind(Machine m, str id, StateKind k) = any(State st <- m.states, st.id == id, st.kind == k);

/*
 * The app
 */

alias Model = tuple[Machine machine, Diagram dia, int fresh];

Model init() = <doors(), newDiagram("sm", edgeKind = "transition"), 0>;

data Msg
  = create(str kind, Pos at)
  | connect(str from, str to, str kind)
  | deleteItems(set[str] ids)
  | renameState(str id, str name)
  | renameEvent(str id, str event)
  | renameMachine(str name)
  | setFinal(str id, bool isFinal)
  ;

Model update(Msg msg, Model m) {
  m.dia = diagramUpdate(msg, m.dia);

  switch (msg) {
    case create(str kind, Pos at): {
      m.fresh = nextFresh(m.fresh, "s", ids(m.machine));
      str sid = "s<m.fresh>";
      switch (kind) {
        case "initial": m.machine.states += [mstate(sid, "", kind = initialState())];
        case "final": m.machine.states += [mstate(sid, freshName(m.machine), kind = finalState())];
        default: m.machine.states += [mstate(sid, freshName(m.machine))];
      }
      m.dia = selectOnly(place(m.dia, sid, at), sid);
      if (kind != "initial") {
        m.dia = editLabel(m.dia, sid); // let the user type the name right away
      }
    }

    case connect(str from, str to, _): {
      // well-formedness is the domain's business: just ignore bad edges
      if (isKind(m.machine, to, initialState()) || isKind(m.machine, from, finalState())) {
        return m;
      }
      bool fromInit = isKind(m.machine, from, initialState());
      if (fromInit && any(Trans t <- m.machine.transitions, t.from == from)) {
        return m;
      }
      m.fresh = nextFresh(m.fresh, "t", ids(m.machine));
      str tid = "t<m.fresh>";
      m.machine.transitions += [trans(tid, from, to, "")];
      m.dia = selectOnly(m.dia, tid);
      if (!fromInit) {
        m.dia = editLabel(m.dia, tid);
      }
    }

    case deleteItems(set[str] ids): {
      set[str] gone = ids & { st.id | State st <- m.machine.states };
      list[Trans] removed = [ t | Trans t <- m.machine.transitions, t.id in ids || t.from in gone || t.to in gone ];
      m.machine.states = [ st | State st <- m.machine.states, st.id notin gone ];
      m.machine.transitions = m.machine.transitions - removed;
      m.dia = forget(m.dia, ids + { t.id | Trans t <- removed });
    }

    case renameState(str sid, str name): {
      name = trim(name);
      // reject empty and duplicate names: the diagram reverts the text
      if (name != "", !any(State st <- m.machine.states, st.name == name, st.id != sid)) {
        m.machine.states = [ st.id == sid ? st[name = name] : st | State st <- m.machine.states ];
      }
    }

    case renameEvent(str tid, str event):
      m.machine.transitions = [ t.id == tid ? t[event = trim(event)] : t | Trans t <- m.machine.transitions ];

    case renameMachine(str name):
      if (trim(name) != "") {
        m.machine.name = trim(name);
      }

    case setFinal(str sid, bool isFinal):
      m.machine.states = [ st.id == sid ? st[kind = isFinal ? finalState() : normalState()] : st
                         | State st <- m.machine.states ];
  }

  return m;
}

@synopsis{The next counter value that gives an id not in use yet.}
int nextFresh(int n, str prefix, set[str] used) {
  n += 1;
  while ("<prefix><n>" in used) {
    n += 1;
  }
  return n;
}

set[str] ids(Machine m) = { st.id | State st <- m.states } + { t.id | Trans t <- m.transitions };

str freshName(Machine m) {
  set[str] names = { st.name | State st <- m.states };
  int i = 1;
  while ("S<i>" in names) {
    i += 1;
  }
  return "S<i>";
}

/*
 * The view
 */

void view(Model m) {
  div(class("app"), () {
    div(class("sidebar"), () {
      palette(m.dia, () {
        paletteGroup("States");
        nodeTool("state", "State", shape = roundBox(radius = 14), width = 120, height = 50,
                 fill = "#eef2ff", stroke = "#4f46e5");
        nodeTool("final", "Final state", shape = doubleOval(), width = 120, height = 56,
                 fill = "#fef3c7", stroke = "#b45309");
        nodeTool("initial", "Initial state", shape = oval(), width = 22, height = 22,
                 fill = "#1e293b", stroke = "#1e293b");
        paletteGroup("Relations");
        edgeTool("transition", "Transition");
      });
      inspector(m);
    });

    div(class("main"), () {
      div(class("header"), () {
        h2(() {
          span("Machine ");
          editable(m.machine.name, renameMachine);
        });
        diagramToolbar(m.dia);
      });
      diagram(m.dia, onCreate(create), onConnect(connect), onDelete(deleteItems), () {
        for (State st <- m.machine.states) {
          stateVertex(st);
        }
        for (Trans t <- m.machine.transitions) {
          if (isKind(m.machine, t.from, initialState())) {
            edge(t.from, t.to, id = t.id);
          }
          else {
            Msg(str) onEvent = partial(renameEvent, t.id);
            edge(t.from, t.to, () {
              editable(t.event, onEvent, placeholder = "event");
            }, id = t.id);
          }
        }
      }, height = "100%", snap = 10);
    });

    div(class("source"), () {
      h3("Textual view");
      pre(pretty(m.machine));
    });
  });
}

void stateVertex(State st) {
  Msg(str) rename = partial(renameState, st.id);
  switch (st.kind) {
    case initialState():
      vertex(st.id, shape = oval(), width = 22, height = 22, fill = "#1e293b", stroke = "#1e293b",
             resizable = false);
    case finalState():
      vertex(st.id, () {
        editable(st.name, rename);
      }, shape = doubleOval(), width = 120, height = 56, fill = "#fef3c7", stroke = "#b45309");
    default:
      vertex(st.id, () {
        editable(st.name, rename);
      }, shape = roundBox(radius = 14), width = 120, height = 50, fill = "#eef2ff", stroke = "#4f46e5");
  }
}

void inspector(Model m) {
  div(class("inspector"), () {
    h3("Inspector");
    if ({str sel} := m.dia.selection) {
      if (State st <- m.machine.states, st.id == sel) {
        if (st.kind == initialState()) {
          p("Initial pseudo-state");
          return;
        }
        Msg(str) rename = partial(renameState, st.id);
        Msg(bool) makeFinal = partial(setFinal, st.id);
        label("Name");
        input(\type("text"), \value(st.name), onChange(rename));
        label(() {
          input(\type("checkbox"), checked(st.kind == finalState()), onChange(makeFinal));
          span(" final state");
        });
        p(class("hint"), "Outgoing:");
        ul(() {
          for (Trans t <- m.machine.transitions, t.from == st.id) {
            li("<t.event == "" ? "_" : t.event> → <nameOf(m.machine, t.to)>");
          }
        });
      }
      else if (Trans t <- m.machine.transitions, t.id == sel) {
        p("Transition <nameOf(m.machine, t.from)> → <nameOf(m.machine, t.to)>");
        Msg(str) onEvent = partial(renameEvent, t.id);
        label("Event");
        input(\type("text"), \value(t.event), onChange(onEvent));
      }
    }
    else if (m.dia.selection == {}) {
      p(class("hint"), "Select a state or transition. Double-click a name to edit it in place;
                       ' drag from the handles of a state to draw a transition.");
    }
    else {
      p("<size(m.dia.selection)> items selected");
    }
  });
}

SalixApp[Model] stateMachineApp(str id = "root")
  = makeApp(id, init, withDiagramIndex("State machine editor", id, view,
      css = ["/salix/diagram/demo/demo.css"]), update);

App[Model] stateMachineWebApp()
  = webApp(stateMachineApp(), |project://salix-diagram/src/main/rascal|);
