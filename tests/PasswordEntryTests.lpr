program PasswordEntryTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Interfaces,Forms,Controls,ExtCtrls,SysUtils,
  GuiPasswordEntry,LetsAssistCrypto;
type THarness=class
  Driver:TPasswordEntry;Timer:TTimer;Allowed:Boolean;
  CaseNo,Submits,Cancels,Notices,Ticks:Integer;Value:string;
  function Valid:Boolean;
  procedure Submit(const Password:string);
  procedure Cancel;
  procedure Notice(const Detail:string);
  procedure Tick(Sender:TObject);
end;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
function THarness.Valid:Boolean;begin Result:=Allowed;end;
procedure THarness.Submit(const Password:string);
begin
  Inc(Submits);Value:=Password;
  if (CaseNo=3) and (Submits=1) then raise Exception.Create('fixture retry');
end;
procedure THarness.Cancel;begin Inc(Cancels);end;
procedure THarness.Notice(const Detail:string);begin Inc(Notices);end;
procedure THarness.Tick(Sender:TObject);
begin
  Inc(Ticks);if Ticks>100 then begin Driver.Close;Exit;end;
  if not Assigned(Driver.Prompt) then Exit;
  case CaseNo of
    0,3:begin
      Driver.Prompt.FPasswordEdit.Text:=' abc23456 ';
      Driver.Prompt.ConfirmClicked(nil);
    end;
    1:Driver.Prompt.CancelClicked(nil);
    2:begin Allowed:=False;Driver.Prompt.CheckValidity(nil);end;
    4:Driver.Close;
    5:Driver.Prompt.Close;
  end;
end;
procedure Run(Modal:Boolean;CaseNo:Integer);
var H:THarness;Owner:TForm;Deadline:QWord;Admitted:string;
begin
  H:=THarness.Create;Owner:=TForm.CreateNew(nil);H.Allowed:=True;H.CaseNo:=CaseNo;
  H.Driver:=TPasswordEntry.Create(Owner,Modal,@H.Valid,@H.Submit,@H.Cancel,@H.Notice);
  H.Timer:=TTimer.Create(nil);H.Timer.Enabled:=False;H.Timer.Interval:=20;H.Timer.OnTimer:=@H.Tick;
  try
    H.Timer.Enabled:=True;H.Driver.Request;
    Deadline:=GetTickCount64+5000;
    if not Modal then repeat
      Application.ProcessMessages;H.Driver.Poll;Sleep(1);
    until not Assigned(H.Driver.Prompt) or (GetTickCount64>=Deadline);
    H.Timer.Enabled:=False;
    Check(not Assigned(H.Driver.Prompt),'dialog retained after completion');
    Check(H.Ticks<=100,'dialog timed out');
    case CaseNo of
      0:Check((H.Submits=1) and (H.Value='abc23456') and (H.Cancels=0),'accept/normalization');
      1,5:Check((H.Submits=0) and (H.Cancels=1),'cancel/close not delivered exactly once');
      2,4:Check((H.Submits=0) and (H.Cancels=0),'stale dialog changed session');
      3:Check((H.Submits=2) and (H.Notices=1) and (H.Cancels=0),'retry failed');
    end;
    H.Allowed:=True;H.CaseNo:=0;H.Submits:=0;
    Admitted:='abc23456';H.Driver.RequestWithAdmitted(Admitted);
    Check((Admitted='') and (H.Submits=1) and not Assigned(H.Driver.Prompt),'admitted password not consumed');
    H.Allowed:=False;Admitted:='abc23456';H.Driver.RequestWithAdmitted(Admitted);
    Check((Admitted='') and (H.Submits=1) and not Assigned(H.Driver.Prompt),'stale admitted password submitted');
    WriteLn('PASS password entry modal=',Modal,' case=',CaseNo);
  finally H.Timer.Free;H.Driver.Free;Owner.Free;H.Free;end;
end;
var I:Integer;
begin
  Application.Initialize;Application.ShowMainForm:=False;
  try for I:=0 to 5 do begin Run(False,I);Run(True,I);end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
