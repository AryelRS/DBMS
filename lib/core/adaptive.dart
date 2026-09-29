/// El tamaño pertenece a la ventana disponible, nunca al modelo del dispositivo.
enum WorkspaceSize { compact, medium, expanded }

const compactBreakpoint = 600.0;
const expandedBreakpoint = 840.0;

WorkspaceSize workspaceSizeFor(double width) => width < compactBreakpoint
    ? WorkspaceSize.compact
    : width < expandedBreakpoint
    ? WorkspaceSize.medium
    : WorkspaceSize.expanded;
