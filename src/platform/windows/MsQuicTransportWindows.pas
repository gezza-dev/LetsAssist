unit MsQuicTransportWindows;

{$mode objfpc}{$H+}

interface

uses MsQuicTransport;

type
  { Preserve the Windows caller API while sharing the wire implementation. }
  TMsQuicTransportWindows = TMsQuicTransport;

implementation
end.
