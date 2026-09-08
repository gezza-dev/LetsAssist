unit LetsAssistRetiringThreads;

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils;

type
  { UI-thread owner of cancelled workers. Never frees a running worker or
    drops its ownership merely because a shutdown timeout elapsed. }
  TRetiringThreads = class
  private
    FItems: TList;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add(AThread: TThread);
    function Pending: Integer;
  end;

implementation

constructor TRetiringThreads.Create;
begin
  inherited Create;
  FItems := TList.Create;
end;

procedure TRetiringThreads.Add(AThread: TThread);
begin
  if Assigned(AThread) then FItems.Add(AThread);
end;

function TRetiringThreads.Pending: Integer;
var I: Integer; Worker: TThread;
begin
  for I := FItems.Count - 1 downto 0 do
  begin
    Worker := TThread(FItems[I]);
    if not Worker.Finished then Continue;
    Worker.WaitFor;
    Worker.Free;
    FItems.Delete(I);
  end;
  Result := FItems.Count;
end;

destructor TRetiringThreads.Destroy;
var I: Integer; Worker: TThread;
begin
  for I := FItems.Count - 1 downto 0 do
  begin
    Worker := TThread(FItems[I]);
    Worker.WaitFor;
    Worker.Free;
  end;
  FItems.Free;
  inherited Destroy;
end;

end.
