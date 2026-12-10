@synopsis{A class diagram editor: vertices with compartments, several kinds of edges.}
module salix::diagram::demo::ClassDiagram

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

data UmlModel = umlModel(list[Class] classes, list[Relation] relations);

data Class = umlClass(str id, str name, list[str] fields, bool isAbstract = false);

data Relation = relation(str id, str from, str to, str kind, str role);

UmlModel shapes() = umlModel(
  [umlClass("shape", "Shape", ["x: int", "y: int"], isAbstract = true),
   umlClass("circle", "Circle", ["radius: int"]),
   umlClass("rect", "Rectangle", ["width: int", "height: int"]),
   umlClass("group", "Group", [])],
  [relation("r1", "circle", "shape", "inherits", ""),
   relation("r2", "rect", "shape", "inherits", ""),
   relation("r3", "group", "shape", "inherits", ""),
   relation("r4", "group", "shape", "composition", "children")]);

/*
 * The app
 */

alias Model = tuple[UmlModel uml, Diagram dia, int fresh];

Model init() = <shapes(), newDiagram("cd", edgeKind = "association"), 0>;

data Msg
  = create(str kind, Pos at)
  | connect(str from, str to, str kind)
  | deleteItems(set[str] ids)
  | renameClass(str id, str name)
  | editField(str id, int index, str field)
  | addField(str id)
  | editRole(str id, str role)
  | toggleAbstract(str id)
  ;

Model update(Msg msg, Model m) {
  m.dia = diagramUpdate(msg, m.dia);

  switch (msg) {
    case create(str kind, Pos at): {
      m.fresh = nextFresh(m.fresh, "c", ids(m.uml));
      str cid = "c<m.fresh>";
      m.uml.classes += [umlClass(cid, "Class<m.fresh>", [], isAbstract = kind == "abstract")];
      m.dia = editLabel(selectOnly(place(m.dia, cid, at), cid), cid);
    }

    case connect(str from, str to, str kind): {
      if (from == to && kind == "inherits") {
        return m;
      }
      m.fresh = nextFresh(m.fresh, "r", ids(m.uml));
      str rid = "r<m.fresh>";
      m.uml.relations += [relation(rid, from, to, kind, "")];
      m.dia = selectOnly(m.dia, rid);
      if (kind != "inherits") {
        m.dia = editLabel(m.dia, rid);
      }
    }

    case deleteItems(set[str] ids): {
      list[Relation] removed = [ r | Relation r <- m.uml.relations, r.id in ids || r.from in ids || r.to in ids ];
      m.uml.classes = [ c | Class c <- m.uml.classes, c.id notin ids ];
      m.uml.relations = m.uml.relations - removed;
      m.dia = forget(m.dia, ids + { r.id | Relation r <- removed });
    }

    case renameClass(str cid, str name):
      if (/^[A-Z][A-Za-z0-9_]*$/ := trim(name)) { // class names must be capitalized identifiers
        m.uml.classes = [ c.id == cid ? c[name = trim(name)] : c | Class c <- m.uml.classes ];
      }

    case editField(str cid, int i, str field):
      m.uml.classes = [ c.id == cid ? c[fields = updateField(c.fields, i, trim(field))] : c | Class c <- m.uml.classes ];

    case addField(str cid):
      m.uml.classes = [ c.id == cid ? c[fields = c.fields + ["field: str"]] : c | Class c <- m.uml.classes ];

    case editRole(str rid, str role):
      m.uml.relations = [ r.id == rid ? r[role = trim(role)] : r | Relation r <- m.uml.relations ];

    case toggleAbstract(str cid):
      m.uml.classes = [ c.id == cid ? c[isAbstract = !c.isAbstract] : c | Class c <- m.uml.classes ];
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

set[str] ids(UmlModel uml) = { c.id | Class c <- uml.classes } + { r.id | Relation r <- uml.relations };

@synopsis{Editing a field to empty removes it.}
list[str] updateField(list[str] fields, int i, str field) {
  if (field == "") {
    return fields[..i] + fields[i+1..];
  }
  fields[i] = field;
  return fields;
}

/*
 * The view
 */

int classHeight(Class c) = 30 + 19 * size(c.fields) + 26;

void view(Model m) {
  div(class("app"), () {
    div(class("sidebar"), () {
      palette(m.dia, () {
        paletteGroup("Classifiers");
        nodeTool("class", "Class", width = 160, height = 70);
        nodeTool("abstract", "Abstract class", width = 160, height = 70, dash = "4 3");
        paletteGroup("Relations");
        edgeTool("association", "Association", head = openHead());
        edgeTool("inherits", "Inheritance", head = triangleHead());
        edgeTool("composition", "Composition", head = openHead(), tail = diamondHead());
      });
      div(class("inspector"), () {
        h3("Tips");
        ul(() {
          li("Double-click a name, field or role to edit it.");
          li("Clear a field to remove it.");
          li("Pick a relation kind, then drag from a class\'s handle.");
          li("Double-click a class outside its text to toggle abstract.");
        });
      });
    });

    div(class("main"), () {
      div(class("header"), () {
        h2("Class diagram");
        diagramToolbar(m.dia);
      });
      diagram(m.dia, onCreate(create), onConnect(connect), onDelete(deleteItems), onOpen(toggleAbstract), () {
        for (Class c <- m.uml.classes) {
          classVertex(c);
        }
        for (Relation r <- m.uml.relations) {
          relationEdge(r);
        }
      }, height = "100%", vertical = true);
    });

    div(class("source"), () {
      h3("Model");
      pre(prettyModel(m.uml));
    });
  });
}

void classVertex(Class c) {
  Msg(str) rename = partial(renameClass, c.id);
  vertex(c.id, () {
    div(class("uml-name<c.isAbstract ? " uml-abstract" : "">"), () {
      editable(c.name, rename);
    });
    div(class("uml-fields"), () {
      for (int i <- index(c.fields)) {
        Msg(str) onField = partial(editField, c.id, i);
        div(class("uml-field"), () {
          editable(c.fields[i], onField, placeholder = "name: Type");
        });
      }
      button(class("uml-add"), onClick(addField(c.id)), "+ field");
    });
  }, width = 170, height = classHeight(c), centered = false, resizable = false,
     dash = c.isAbstract ? "4 3" : "", classes = "uml-class");
}

void relationEdge(Relation r) {
  Msg(str) onRole = partial(editRole, r.id);
  switch (r.kind) {
    case "inherits":
      edge(r.from, r.to, id = r.id, head = triangleHead());
    case "composition":
      edge(r.from, r.to, () {
        editable(r.role, onRole, placeholder = "role");
      }, id = r.id, head = openHead(), tail = diamondHead());
    default:
      edge(r.from, r.to, () {
        editable(r.role, onRole, placeholder = "role");
      }, id = r.id, head = openHead());
  }
}

str prettyModel(UmlModel uml) {
  str s = "";
  for (Class c <- uml.classes) {
    list[str] supers = [ nameOfClass(uml, r.to) | Relation r <- uml.relations, r.from == c.id, r.kind == "inherits" ];
    s += "<c.isAbstract ? "abstract " : "">class <c.name><supers != [] ? " extends <intercalate(", ", supers)>" : ""> {\n";
    for (str f <- c.fields) {
      s += "  <f>\n";
    }
    for (Relation r <- uml.relations, r.from == c.id, r.kind != "inherits") {
      s += "  <r.kind == "composition" ? "contains" : "refers"> <r.role == "" ? "_" : r.role>: <nameOfClass(uml, r.to)>\n";
    }
    s += "}\n";
  }
  return s;
}

str nameOfClass(UmlModel uml, str id) {
  for (Class c <- uml.classes, c.id == id) {
    return c.name;
  }
  return "?";
}

SalixApp[Model] classDiagramApp(str id = "root")
  = makeApp(id, init, withDiagramIndex("Class diagram editor", id, view,
      css = ["/salix/diagram/demo/demo.css"]), update);

App[Model] classDiagramWebApp()
  = webApp(classDiagramApp(), |project://salix-diagram/src/main/rascal|);
