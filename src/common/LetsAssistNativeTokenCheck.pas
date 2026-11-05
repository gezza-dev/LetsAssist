unit LetsAssistNativeTokenCheck;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,LetsAssistNativeNetBirdSettings,LetsAssistHttpIntf,LetsAssistRendezvousIntf,LetsAssistNetBirdApi;
type
  TNativeTokenCheck=class(TThread)
  private
    FTransport:IRendezvousTransport;
    FHTTP:IHttpClient;
    FConfig:TNativeNetBirdConfig;
  protected procedure Execute;override;
  public
    Success:Boolean;
    constructor Create(const LibraryPath:string;const Config:TNativeNetBirdConfig);
    destructor Destroy;override;
    procedure Cancel;
  end;
implementation
uses LetsAssistNativeHttpTransport;
constructor TNativeTokenCheck.Create(const LibraryPath:string;const Config:TNativeNetBirdConfig);
begin
  inherited Create(True);FreeOnTerminate:=False;
  try
    FConfig:=Config;FTransport:=TNativeHttpTransport.Create(LibraryPath,False,1048576,10000,True);
    Supports(FTransport,IHttpClient,FHTTP);Start;
  except Terminate;Start;raise;end;
end;
procedure TNativeTokenCheck.Execute;
var API:TNetBirdApi;Standing:TTokenStanding;
begin
  try
    if Terminated then Exit;
    API:=TNetBirdApi.Create(FHTTP,FConfig.ManagementURL,FConfig.Secret);
    try Success:=API.CheckToken(Standing);finally API.Free;end;
  except Success:=False;end;
  ClearNativeSecret(FConfig.Secret);
end;
procedure TNativeTokenCheck.Cancel;
begin Terminate;if Assigned(FTransport) then FTransport.Cancel;end;
destructor TNativeTokenCheck.Destroy;
begin Cancel;WaitFor;ClearNativeSecret(FConfig.Secret);inherited Destroy;end;
end.
