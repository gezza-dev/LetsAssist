unit FileTransferPaths;
{$mode objfpc}{$H+}
interface
{ Peer paths belong to the peer's OS, not necessarily the viewer's OS. }
function TransferChildPath(const Parent, Name: string): string;
function TransferParentPath(const Path: string): string;
function SameTransferPath(const Left, Right: string): Boolean;
function TransferNameAllowed(const Name:string):Boolean;
implementation
uses SysUtils, LazUTF8;
function TransferNameAllowed(const Name:string):Boolean;
var I:Integer;
begin
  Result:=False;
  if (Name='') or (Name='.') or (Name='..') or (Length(Name)>1024) then Exit;
  for I:=1 to Length(Name) do
    if (Ord(Name[I])<32) or (Name[I] in ['/', '\', ':']) then Exit;
  Result:=True;
end;
function Separator(const Path: string): Char;
begin
  if (Length(Path)>=3) and (Path[2]=':') and (Path[3]='\') then Result:='\'
  else Result:='/';
end;
function TransferChildPath(const Parent, Name: string): string;
var Sep: Char;
begin
  Sep:=Separator(Parent); Result:=Parent;
  if (Result<>'') and (Result[Length(Result)]<>Sep) then Result:=Result+Sep;
  Result:=Result+Name;
end;
function TransferParentPath(const Path: string): string;
var I: Integer; Sep: Char;
begin
  Sep:=Separator(Path); I:=Length(Path);
  while (I>0) and (Path[I]<>Sep) do Dec(I);
  if (I=1) or ((Sep='\') and (I=3)) then Result:=Copy(Path,1,I)
  else Result:=Copy(Path,1,I-1);
end;
function SameTransferPath(const Left, Right: string): Boolean;
begin
  if (Separator(Left)='\') and (Separator(Right)='\') then
    Result:=UTF8CompareText(Left,Right)=0
  else Result:=Left=Right;
end;
end.
