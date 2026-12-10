module Main

import IO;
import salix::App;
import salix::diagram::demo::StateMachine;
import salix::diagram::demo::ClassDiagram;

@synopsis{Serve the demos: state machines on :9091, class diagrams on :9092.}
@description{
In the VS Code REPL you can also just evaluate `stateMachineWebApp()` or
`classDiagramWebApp()` to open a demo in a web view.
}
void main() {
  standalone(|http://localhost:9091|, stateMachineWebApp()).serve();
  standalone(|http://localhost:9092|, classDiagramWebApp()).serve();
  println("State machine editor: http://localhost:9091");
  println("Class diagram editor: http://localhost:9092");
}
