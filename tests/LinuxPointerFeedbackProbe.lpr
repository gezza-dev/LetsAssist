program LinuxPointerFeedbackProbe;
{$mode objfpc}{$H+}
uses cthreads,cwstring,Interfaces,Forms,BaseUnix,MainForm;
begin
 fpUmask(&77);Application.Initialize;
 DesktopEmbeddedCursorTest:=True;DesktopClipboardTestDisabled:=True;
 DesktopPublicReceiverTestDisabled:=True;
 Application.CreateForm(TLetsAssistMainForm,LetsAssistMainForm);
 LetsAssistMainForm.Caption:='LetsAssist - embedded cursor diagnostic';
 Application.Run;
end.
