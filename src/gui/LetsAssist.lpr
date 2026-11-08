program LetsAssist;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif}
  {$ifdef linux}LinuxQtGlStartup,{$endif}
  Interfaces,
  Forms,
  {$if defined(darwin) or defined(linux)}
  BaseUnix, MainForm;
  {$else}
  Windows, SysUtils, WindowsElevation, LetsAssistSettingsStore, LetsAssistLogPaths,
  MainForm;
  {$endif}

{$ifdef windows}
{$R *.res}
{$endif}

{$ifdef windows}
var StartupStatus: Integer; Restart: TElevationRestart; Failure: string;
{$endif}
begin
  {$if defined(darwin) or defined(linux)}
  { A GUI launched by LaunchServices can inherit a closed pipe. A failed
    native write must return EPIPE, not terminate the whole session process. }
  fpSignal(SIGPIPE, SignalHandler(SIG_IGN));
  {$endif}
  {$ifdef windows}
  StartupStatus := PrepareElevatedStartup;
  if StartupStatus <> 0 then Halt(StartupStatus);
  try
    EnableUnifiedSettings(LetsAssistDataDirectory);
    if LoadAlwaysAdministrator(LetsAssistDataDirectory) and not ProcessIsElevated then
    begin
      { The child validates the same account and executable, then waits for
        this process to exit. No forms, identity or transports exist yet. }
      Restart := TElevationRestart.Create;
      try
        if Restart.Request(0, Failure) then Restart.Accept
        else if Failure <> '' then
          raise Exception.Create(Failure);
      finally Restart.Free; end;
      { Cancelling UAC cancels startup rather than starting a user-mode peer. }
      Halt(0);
    end;
  except on E: Exception do begin
    MessageBoxW(0, PWideChar(UTF8Decode('LetsAssist could not start: ' + E.Message)),
      'LetsAssist', MB_OK or MB_ICONERROR);
    Halt(ELEVATION_STARTUP_FAILED);
  end; end;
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
  {$ifdef windows}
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
