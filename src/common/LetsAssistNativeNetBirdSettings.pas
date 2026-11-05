unit LetsAssistNativeNetBirdSettings;
{$mode objfpc}{$H+}
interface
uses SysUtils,Dynlibs;
type
  TNativeNetBirdCredential=(nckToken,nckSetupKey);
  TNativeNetBirdConfig=record
    ManagementURL:string;
    Kind:TNativeNetBirdCredential;
    Secret:string;
    OtherSecret:string;
  end;
  TNativeNetBirdSettings=class
  private
    FLibrary:TLibHandle;
    FAccount:string;
    FReadable:Boolean;
    FRead:function(Account:PChar;Buffer:Pointer;Capacity:Cardinal;Length:PCardinal):LongInt;cdecl;
    FWrite:function(Account:PChar;Buffer:Pointer;Length:Cardinal):LongInt;cdecl;
    FDelete:function(Account:PChar):LongInt;cdecl;
    function Symbol(const Name:string):Pointer;
  public
    constructor Create(const LibraryPath:string;const Account:string='configuration-v1');
    destructor Destroy;override;
    function Load(out Config:TNativeNetBirdConfig):Boolean;
    procedure Save(const Config:TNativeNetBirdConfig);
    procedure Delete;
  end;
procedure ValidateNativeNetBirdConfig(const Config:TNativeNetBirdConfig);
procedure ClearNativeSecret(var S:string);overload;
procedure ClearNativeSecret(var S:UTF8String);overload;
function EncodeNativeNetBirdConfig(const Config:TNativeNetBirdConfig):UTF8String;
function DecodeNativeNetBirdConfig(const Value:UTF8String):TNativeNetBirdConfig;
implementation
uses fpjson,jsonparser,URIParser;
procedure ClearNativeSecret(var S:string);overload;
begin UniqueString(S);if Length(S)>0 then FillChar(S[1],Length(S),0);S:='';end;
procedure ClearNativeSecret(var S:UTF8String);overload;
begin UniqueString(S);if Length(S)>0 then FillChar(S[1],Length(S),0);S:='';end;
procedure ValidateNativeNetBirdConfig(const Config:TNativeNetBirdConfig);
var URL:TURI;C:Char;
begin
  if (Length(Config.Secret)=0) or (Length(Config.Secret)>4096) then raise Exception.Create('Enter a NetBird token or setup key.');
  for C in Config.Secret do if Ord(C)<=32 then raise Exception.Create('The credential must not contain spaces or control characters.');
  if Config.ManagementURL='' then Exit;
  if Length(Config.ManagementURL)>2048 then raise Exception.Create('The server address is too long.');
  for C in Config.ManagementURL do if (Ord(C)<=32) or (Ord(C)>=127) or (C='\') then raise Exception.Create('Enter an HTTPS server address without spaces.');
  URL:=ParseURI(Config.ManagementURL);
  if (LowerCase(URL.Protocol)<>'https') or (URL.Host='') or (URL.Username<>'') or
    (URL.Password<>'') or (URL.Params<>'') or (URL.Bookmark<>'') then
    raise Exception.Create('Use an HTTPS server URL without credentials, query or fragment.');
end;
procedure ValidateStoredConfig(const Config:TNativeNetBirdConfig);
var Check:TNativeNetBirdConfig;
begin
 Check:=Config;
 try
   { An empty selected credential is allowed by the original settings UI. }
   if Check.Secret='' then Check.Secret:='empty-placeholder';
   ValidateNativeNetBirdConfig(Check);
   if Config.OtherSecret<>'' then begin Check.Secret:=Config.OtherSecret;ValidateNativeNetBirdConfig(Check);end;
 finally ClearNativeSecret(Check.Secret);ClearNativeSecret(Check.OtherSecret);end;
end;
function EncodeNativeNetBirdConfig(const Config:TNativeNetBirdConfig):UTF8String;
var O:TJSONObject;
begin
  ValidateStoredConfig(Config);
  O:=TJSONObject.Create(['version',1,'server',Config.ManagementURL,'kind',Ord(Config.Kind),'secret',Config.Secret]);
  if (Config.OtherSecret<>'') or (Config.Secret='') then begin O.Integers['version']:=2;O.Add('otherSecret',Config.OtherSecret);end;
  try Result:=UTF8String(O.AsJSON);finally O.Free;end;
end;
function DecodeNativeNetBirdConfig(const Value:UTF8String):TNativeNetBirdConfig;
var D:TJSONData;O:TJSONObject;Kind:Integer;
begin
  Result:=Default(TNativeNetBirdConfig);D:=GetJSON(Value);
  try
    if not(D is TJSONObject) then raise Exception.Create('Invalid saved NetBird configuration.');
    O:=TJSONObject(D);Kind:=O.Get('kind',-1);
    if not(((O.Count=4) and (O.Get('version',0)=1)) or ((O.Count=5) and (O.Get('version',0)=2))) or not(Kind in [0,1]) then raise Exception.Create('Unsupported saved NetBird configuration.');
    Result.ManagementURL:=O.Get('server','');Result.Secret:=O.Get('secret','');Result.Kind:=TNativeNetBirdCredential(Kind);
    Result.OtherSecret:=O.Get('otherSecret','');
    if O.Get('version',0)=1 then ValidateNativeNetBirdConfig(Result) else ValidateStoredConfig(Result);
  finally D.Free;end;
end;
function TNativeNetBirdSettings.Symbol(const Name:string):Pointer;
begin Result:=GetProcedureAddress(FLibrary,Name);if Result=nil then raise Exception.Create('Missing settings ABI symbol: '+Name);end;
constructor TNativeNetBirdSettings.Create(const LibraryPath:string;const Account:string);
var ABI:function:LongInt;cdecl;
begin
  inherited Create;FAccount:=Account;
  FLibrary:=LoadLibrary(LibraryPath);if FLibrary=NilHandle then raise Exception.Create('Cannot load credential storage support.');
  Pointer(ABI):=Symbol('la_settings_abi');if ABI()<>1 then raise Exception.Create('Unsupported settings ABI.');
  Pointer(FRead):=Symbol('la_settings_read');Pointer(FWrite):=Symbol('la_settings_write');Pointer(FDelete):=Symbol('la_settings_delete');
end;
destructor TNativeNetBirdSettings.Destroy;
begin if FLibrary<>NilHandle then UnloadLibrary(FLibrary);inherited Destroy;end;
function TNativeNetBirdSettings.Load(out Config:TNativeNetBirdConfig):Boolean;
var Raw:UTF8String;N:Cardinal;Status:LongInt;
begin
  FReadable:=False;Config:=Default(TNativeNetBirdConfig);SetLength(Raw,16384);
  try
    Status:=FRead(PChar(FAccount),@Raw[1],Length(Raw),@N);
    if Status=1 then begin FReadable:=True;Exit(False);end;
    if Status<>0 then raise Exception.CreateFmt('Cannot read NetBird settings from the user archive (%d).',[Status]);
    SetLength(Raw,N);Config:=DecodeNativeNetBirdConfig(Raw);FReadable:=True;Result:=True;
  finally ClearNativeSecret(Raw);end;
end;
procedure TNativeNetBirdSettings.Save(const Config:TNativeNetBirdConfig);
var Raw:UTF8String;Status:LongInt;
begin
  if not FReadable then raise Exception.Create('Read the current settings before replacing them.');
  Raw:=EncodeNativeNetBirdConfig(Config);
  try Status:=FWrite(PChar(FAccount),PChar(Raw),Length(Raw));
    if Status<>0 then raise Exception.CreateFmt('Cannot save NetBird settings in the user archive (%d).',[Status]);
  finally ClearNativeSecret(Raw);end;
end;
procedure TNativeNetBirdSettings.Delete;
var Status:LongInt;
begin
  if not FReadable then raise Exception.Create('Cannot remove unreadable NetBird settings.');
  Status:=FDelete(PChar(FAccount));if Status<>0 then raise Exception.CreateFmt('Cannot remove NetBird settings (%d).',[Status]);
end;
end.
