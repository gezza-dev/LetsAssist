unit DiagnosticsForm;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  Controls,
  ExtCtrls,
  Forms,
  LetsAssistStrings,
  LetsAssistTheme,
  StdCtrls,
  SysUtils;

type
  { Holds the controls the main window used to carry: the log, the bench
    commands and the fields that only a developer needs. They are not
    recreated here - the main form still owns and drives them, and this window
    only becomes their parent - so every handler, every reference and every
    piece of behaviour they already had continues to work untouched.

    Most of these are meant to disappear. The log already goes to
    LetsAssist-session.log, the video profile is to become automatic from the
    measured bandwidth and both peers' hardware, and the bench buttons exist
    for a phase of the project that is ending. Monitor selection is the one
    that stays, and it will move to a settings page of its own. }
  TLetsAssistDiagnosticsForm = class(TForm)
  private
    FHost: TScrollBox;
    FClamping: Boolean;
    FClampQueued: Boolean;
    procedure ClampToMonitor;
    procedure QueueClamp;
    procedure DeferredClamp(Data: PtrInt);
  protected
    procedure DoShow; override;
    procedure DoOnChangeBounds; override;
  public
    constructor CreateNew(AOwner: TComponent; ADummy: Integer = 0); override;
    destructor Destroy; override;
    { Reparents a control into this window and places it at AColumn/ATop,
      returning the vertical position the next control should use. }
    function Adopt(AControl: TControl; ALeft, ATop: Integer;
      AWidth: Integer = 0; AHeight: Integer = 0): Integer;
    { The control the log memo should fill once everything else is placed. }
    procedure AdoptFilling(AControl: TControl; ATop: Integer);
    property Host: TScrollBox read FHost;
  end;

implementation

uses Types, Windows, LetsAssistWindowGeometry;

procedure TLetsAssistDiagnosticsForm.ClampToMonitor;
var R: TRect;
begin
  if FClamping or not HandleAllocated or (WindowState <> wsNormal) then Exit;
  FClamping := True;
  try
    HandleNeeded;
    Windows.GetWindowRect(Handle, R);
    R := FitWindowBounds(R, Monitor.WorkareaRect, 0, 0, 0, 0);
    Windows.SetWindowPos(Handle, 0, R.Left, R.Top, R.Right - R.Left,
      R.Bottom - R.Top, SWP_NOZORDER or SWP_NOACTIVATE);
  finally FClamping := False; end;
end;

procedure TLetsAssistDiagnosticsForm.DoShow;
begin inherited DoShow; ClampToMonitor; QueueClamp; end;

procedure TLetsAssistDiagnosticsForm.DoOnChangeBounds;
begin inherited DoOnChangeBounds; QueueClamp; end;

procedure TLetsAssistDiagnosticsForm.QueueClamp;
begin
  if FClamping or FClampQueued or (csDestroying in ComponentState) then Exit;
  FClampQueued := True;
  Application.QueueAsyncCall(@DeferredClamp, 0);
end;

procedure TLetsAssistDiagnosticsForm.DeferredClamp(Data: PtrInt);
begin FClampQueued := False; ClampToMonitor; end;

destructor TLetsAssistDiagnosticsForm.Destroy;
begin Application.RemoveAsyncCalls(Self); inherited Destroy; end;

constructor TLetsAssistDiagnosticsForm.CreateNew(AOwner: TComponent;
  ADummy: Integer);
begin
  inherited CreateNew(AOwner, ADummy);
  Caption := StrDiagnosticsCaption;
  BorderStyle := bsSizeable;
  Position := poScreenCenter;
  ClientWidth := 1020;
  ClientHeight := 700;
  FHost := TScrollBox.Create(Self);
  FHost.Parent := Self;
  FHost.Align := alClient;
  FHost.BorderStyle := bsNone;
  { A window of leftovers is going to be crowded, and a scroll box is honest
    about that in a way a clipped layout is not. }
  FHost.AutoScroll := False;
  FHost.HorzScrollBar.Visible := False;
  FHost.VertScrollBar.Visible := False;
  ApplyTheme(Self);
end;

function TLetsAssistDiagnosticsForm.Adopt(AControl: TControl;
  ALeft, ATop: Integer; AWidth: Integer; AHeight: Integer): Integer;
begin
  Result := ATop;
  if not Assigned(AControl) then
    Exit;
  AControl.Parent := FHost;
  AControl.Anchors := [akLeft, akTop];
  AControl.Left := ALeft;
  AControl.Top := ATop;
  if AWidth > 0 then
    AControl.Width := AWidth;
  if AHeight > 0 then
    AControl.Height := AHeight;
  AControl.Visible := True;
  Result := ATop + AControl.Height + 8;
end;

procedure TLetsAssistDiagnosticsForm.AdoptFilling(AControl: TControl;
  ATop: Integer);
begin
  if not Assigned(AControl) then
    Exit;
  AControl.Parent := FHost;
  { Use the actual host client area, including after DPI changes and resize.
    The memo provides its own scrolling; an outer scroll box must not expand
    its virtual canvas to the old memo bounds. }
  AControl.Anchors := [akLeft, akTop];
  AControl.BorderSpacing.Around := 16;
  AControl.BorderSpacing.Top := ATop;
  AControl.Align := alClient;
  AControl.Visible := True;
end;

end.
