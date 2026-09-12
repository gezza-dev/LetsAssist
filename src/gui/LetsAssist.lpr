program LetsAssist;

{$mode objfpc}{$H+}

uses
  Interfaces,
  Forms,
  WindowsElevation,
  MainForm;

{$R *.res}

var StartupStatus: Integer;
begin
  StartupStatus := PrepareElevatedStartup;
  if StartupStatus <> 0 then Halt(StartupStatus);
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  { The main window owns the taskbar button, rather than a hidden window
    behind it owning one on its behalf.

    Without this a session minimised both main windows into the old-style
    caption stub Windows parks at the bottom left of the desktop - measured at
    0,2472, eighty-three pixels of title bar sitting above the taskbar for the
    rest of the session - instead of into the button that was already there.
    With it they minimise off-screen, to the button, as anything else does.

    It has to be said before the first form is created, which is why it is
    here and not in the window it is about. }
  Application.MainFormOnTaskBar := True;
  Application.Initialize;
  Application.CreateForm(TLetsAssistMainForm, LetsAssistMainForm);
  Application.Run;
end.
