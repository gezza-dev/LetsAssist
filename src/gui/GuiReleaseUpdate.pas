unit GuiReleaseUpdate;
{$mode objfpc}{$H+}
interface
uses Classes, LetsAssistRendezvousIntf;

const LatestReleasePage = 'https://github.com/LetsAssistProject/LetsAssist/releases/latest';

function NewerStableRelease(const Response: UTF8String): string;

type
  TReleaseCheck = class(TThread)
  private
    FLock: TRTLCriticalSection;
    FTransport: IRendezvousTransport;
    FVersion: string;
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;
    property Version: string read FVersion;
  end;

implementation
uses SysUtils, fpjson, jsonparser, LetsAssistVersion, LetsAssistHttpIntf,
  {$IFDEF WINDOWS}WindowsWinHttpTransport{$ELSE}
  LetsAssistNativeHttpTransport, LetsAssistNativeRendezvousTransport{$ENDIF};

const
  LatestReleaseAPI = 'https://api.github.com/repos/LetsAssistProject/LetsAssist/releases/latest';
  RequestTimeout = 2500;
  MaxResponse = 262144;
  Current: array[0..2] of Integer = (LETSASSIST_VERSION_MAJOR,
    LETSASSIST_VERSION_MINOR, LETSASSIST_VERSION_PATCH);

function NewerStableRelease(const Response: UTF8String): string;
var Data: TJSONData; Tag, Part: string; I, Start, P: Integer;
  Version: array[0..2] of Integer;
begin
  Result := '';
  try
    Data := GetJSON(Response);
    try
      if not (Data is TJSONObject) then Exit;
      with TJSONObject(Data) do begin
        if Get('draft', True) or Get('prerelease', True) then Exit;
        Tag := Get('tag_name', '');
      end;
      if (Tag <> '') and (Tag[1] in ['v','V']) then Delete(Tag, 1, 1);
      if (Length(Tag) < 5) or (Length(Tag) > 32) then Exit;
      P := 1;
      for I := 0 to 2 do begin
        Start := P;
        while (P <= Length(Tag)) and (Tag[P] in ['0'..'9']) do Inc(P);
        Part := Copy(Tag, Start, P-Start);
        if (Part = '') or not TryStrToInt(Part, Version[I]) then Exit;
        if I < 2 then begin
          if (P > Length(Tag)) or (Tag[P] <> '.') then Exit;
          Inc(P);
        end;
      end;
      if P <= Length(Tag) then Exit;
      for I := 0 to 2 do
        if Version[I] <> Current[I] then begin
          if Version[I] > Current[I] then Result := Tag;
          Exit;
        end;
    finally Data.Free; end;
  except
    { A failed or malformed update response must not affect the app. }
    Result := '';
  end;
end;

constructor TReleaseCheck.Create;
begin
  inherited Create(True);
  InitCriticalSection(FLock);
end;

destructor TReleaseCheck.Destroy;
begin
  Terminate;
  EnterCriticalSection(FLock);
  try
    if Assigned(FTransport) then FTransport.Cancel;
  finally LeaveCriticalSection(FLock); end;
  WaitFor;
  FTransport := nil;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TReleaseCheck.Execute;
var Transport: IRendezvousTransport; HTTP: IHttpClient; Response: UTF8String;
begin
  try
    {$IFDEF WINDOWS}
    Transport := TWindowsWinHttpTransport.Create('LetsAssist/'+LETSASSIST_VERSION,
      False, MaxResponse, RequestTimeout);
    {$ELSE}
    Transport := TNativeHttpTransport.Create(NativeHTTPRuntime, False,
      MaxResponse, RequestTimeout);
    {$ENDIF}
    EnterCriticalSection(FLock);
    try
      if Terminated then Exit;
      FTransport := Transport;
    finally LeaveCriticalSection(FLock); end;
    HTTP := Transport as IHttpClient;
    if HTTP.Send('GET', LatestReleaseAPI, 'Accept: application/vnd.github+json'#13#10,
      '', Response) = 200 then
      FVersion := NewerStableRelease(Response);
  except
    { Offline, rate-limited or no public release: leave the banner hidden. }
  end;
end;
end.
