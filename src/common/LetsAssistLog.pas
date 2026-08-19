unit LetsAssistLog;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  SysUtils;

type
  TLogLevel = (
    llDebug,
    llInfo,
    llWarning,
    llError
  );

  ILogger = interface
    procedure Log(ALevel: TLogLevel; const AMessage: string);
  end;

  TNullLogger = class(TObject, ILogger)
  public
    procedure Log(ALevel: TLogLevel; const AMessage: string);
  end;

  TConsoleLogger = class(TObject, ILogger)
  private
    function LevelName(ALevel: TLogLevel): string;
  public
    procedure Log(ALevel: TLogLevel; const AMessage: string);
  end;

implementation

procedure TNullLogger.Log(ALevel: TLogLevel; const AMessage: string);
begin
end;

function TConsoleLogger.LevelName(ALevel: TLogLevel): string;
begin
  case ALevel of
    llDebug:
      Result := 'DEBUG';
    llInfo:
      Result := 'INFO';
    llWarning:
      Result := 'WARN';
    llError:
      Result := 'ERROR';
  end;
end;

procedure TConsoleLogger.Log(ALevel: TLogLevel; const AMessage: string);
begin
  WriteLn(FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now), ' [',
    LevelName(ALevel), '] ', AMessage);
end;

end.
