unit MacTokenCheck;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,MacNetBirdSettings,LetsAssistHttpIntf,LetsAssistRendezvousIntf,LetsAssistNetBirdApi;
type
  TMacTokenCheck=class(TThread)
  private
    FTransport:IRendezvousTransport;
    FHTTP:IHttpClient;
    FConfig:TMacNetBirdConfig;
  protected procedure Execute;override;
  public
    Success:Boolean;
    constructor Create(const LibraryPath:string;const Config:TMacNetBirdConfig);
    destructor Destroy;override;
    procedure Cancel;
  end;
implementation
uses MacHttpTransport;
constructor TMacTokenCheck.Create(const LibraryPath:string;const Config:TMacNetBirdConfig);
begin
  inherited Create(True);FreeOnTerminate:=False;
  try
    FConfig:=Config;FTransport:=TMacHttpTransport.Create(LibraryPath,False,1048576,10000,True);
    Supports(FTransport,IHttpClient,FHTTP);Start;
  except Terminate;Start;raise;end;
end;
procedure TMacTokenCheck.Execute;
var API:TNetBirdApi;Standing:TTokenStanding;
begin
  try
    if Terminated then Exit;
    API:=TNetBirdApi.Create(FHTTP,FConfig.ManagementURL,FConfig.Secret);
    try Success:=API.CheckToken(Standing);finally API.Free;end;
  except Success:=False;end;
  ClearMacSecret(FConfig.Secret);
end;
procedure TMacTokenCheck.Cancel;
begin Terminate;if Assigned(FTransport) then FTransport.Cancel;end;
destructor TMacTokenCheck.Destroy;
begin Cancel;WaitFor;ClearMacSecret(FConfig.Secret);inherited Destroy;end;
end.
