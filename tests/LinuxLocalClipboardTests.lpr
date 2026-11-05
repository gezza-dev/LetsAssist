program LinuxLocalClipboardTests;
{$mode objfpc}{$H+}{$codepage utf8}
uses cthreads,cwstring,Interfaces,Forms,SysUtils,LinuxClipboard,LetsAssistClipboardIntf;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
var Board:ITextClipboard;Text:UTF8String;Revision,Old:QWord;
begin
 Application.Initialize;
 Board:=TLinuxTextClipboard.Create;
 Old:=Board.WriteText('fixture è 😀');Application.ProcessMessages;
 Check(Board.ReadText(Text,Revision) and (Text='fixture è 😀'),'Qt Unicode clipboard readback');
 Check(Revision=Old,'Own Qt write sequence drift');
 Board.WriteText('newer fixture');Application.ProcessMessages;
 Check(not Board.ClearIfUnchanged('fixture è 😀',Old),'Cleared a newer Qt selection');
 Check(Board.ReadText(Text,Revision) and (Text='newer fixture'),'Newer Qt text lost');
 Check(Board.ClearIfUnchanged(Text,Revision),'Unchanged Qt selection was not cleared');
 Board:=nil;
 WriteLn('PASS isolated Qt clipboard: Unicode, sequence, newer-owner protection and sensitive-text cleanup');
end.
