@license{
  Copyright (c) Tijs van der Storm <Centrum Wiskunde & Informatica>.
  All rights reserved.
  This file is licensed under the BSD 2-Clause License, which accompanies this project
  and is available under https://opensource.org/licenses/BSD-2-Clause.
}
@synopsis{Like salix::Index, but also loads and installs the diagram editor's client code.}
module salix::diagram::Index

import salix::Core;
import salix::HTML;

str DIAGRAM_JS = "/salix/diagram/salix-diagram.js";
str DIAGRAM_CSS = "/salix/diagram/salix-diagram.css";

void(&T) withDiagramIndex(str myTitle, str myId, void(&T) view, list[str] css = [],
                          list[str] scripts = [], str inlineCss = "") {
  return void(&T model) {
    diagramIndex(myTitle, myId, () {
      view(model);
    }, css = css, scripts = scripts, inlineCss = inlineCss);
  };
}

void diagramIndex(str myTitle, str myId, void() block, list[str] css = [],
                  list[str] scripts = [], str inlineCss = "") {
  html(() {
    head(() {
      title_(myTitle);
      for (str c <- [DIAGRAM_CSS] + css) {
        link(\rel("stylesheet"), href(c));
      }
      if (inlineCss != "") {
        style_(inlineCss);
      }
      for (str s <- scripts + ["/salix/salix.js", DIAGRAM_JS]) {
        script(\type("text/javascript"), src(s));
      }
      script("document.addEventListener(\"DOMContentLoaded\", function() {
             '  window.$salix = new Salix(\"<myId>\");
             '  SalixDiagram.install($salix);
             '  $salix.start();
             '});");
    });
    body(block);
  });
}
