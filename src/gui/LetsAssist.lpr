program LetsAssist;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif}
  Interfaces,
  Forms,
  {$ifdef darwin}
  BaseUnix, MainForm;
  {$else}
  WindowsElevation,
  MainForm;
  {$endif}

{$ifndef darwin}
{$R *.res}
{$endif}

{$ifndef darwin}
var StartupStatus: Integer;
{$endif}
begin
  {$ifdef darwin}
  { A GUI launched by LaunchServices can inherit a closed pipe. A failed
    native write must return EPIPE, not terminate the whole session process. }
  fpSignal(SIGPIPE, SignalHandler(SIG_IGN));
  {$endif}
  {$ifndef darwin}
  StartupStatus := PrepareElevatedStartup;
  if StartupStatus <> 0 then Halt(StartupStatus);
  {$endif}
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
  {$ifndef darwin}
  Application.MainFormOnTaskBar := True;
  {$endif}
  Application.Initialize;
  {$ifdef darwin}
  Application.CreateForm(TLetsAssistMainForm, LetsAssistMainForm);
  {$else}
  Application.CreateForm(TLetsAssistMainForm, LetsAssistMainForm);
  {$endif}
  Application.Run;
end.
