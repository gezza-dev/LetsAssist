unit ShellMetrics;

{$mode objfpc}{$H+}

{ The size of the main window, in one place.

  The settings live inside that window rather than in one of their own, so
  whether their controls fit is a question about this size and not about
  whatever a test happens to make a host window. Sharing the numbers is what
  lets the layout test measure the page at the width it will really have. }

interface

const
  { Design units. The application is not DPI-aware, so Windows scales the
    whole window and these stay as written. }
  SHELL_ENTRY_FONT_HEIGHT = -19;
  SHELL_ENTRY_HEIGHT = 40;
  SHELL_BUTTON_FONT_HEIGHT = -15;
  SHELL_WIDTH = 692;
  SHELL_HEIGHT = 545;
  HEADER_HEIGHT = 56;
  STATUS_HEIGHT = 32;
  { What is left between the header and the status bar: the space a page has
    to fit into. }
  SHELL_CONTENT_HEIGHT = SHELL_HEIGHT - HEADER_HEIGHT - STATUS_HEIGHT;

implementation

end.
