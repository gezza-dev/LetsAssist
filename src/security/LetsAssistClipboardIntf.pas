unit LetsAssistClipboardIntf;
{$mode objfpc}{$H+}
interface
type
  { All operations are called on the GUI thread. Native sequence numbers let
    the shared policy distinguish our writes from subsequent user copies. }
  ITextClipboard=interface
    ['{78D27D9F-6549-4E72-8A66-136BD54FC7F0}']
    function Sequence:QWord;
    function ReadText(out Text:UTF8String;out Revision:QWord):Boolean;
    function WriteText(const Text:UTF8String):QWord;
    function ClearIfUnchanged(const Text:UTF8String;Revision:QWord):Boolean;
  end;
implementation
end.
